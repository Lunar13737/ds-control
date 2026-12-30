// AudioHelper.swift — the App's link to its root helper ds-control-audiod (Drivers/BluetoothAudio/shared/include/ds5_shared.h).
//
// The helper is a plain system daemon (/Library/LaunchDaemons), copied to /Library/PrivilegedHelperTools: installing it
// asks for an administrator's password once. From then on it keeps itself and the HAL plug-in up to date from this
// App, and accepts only files signed with the App's own certificate. No Apple developer certificate is involved
// (maintainer 2026-11-23): SMAppService could not start a daemon whose App has no Apple team identifier
// (`copy_bundle_path … Invalid or missing Program` on every spawn).
// The helper relays the plug-in's IO as leases; the App answers with its controller presence and the link rhythm.
//
// XP-110: the install state and the rules of
// the self-check are DSAudio's `HelperService` (tested on every system); `Check` is PAL's `HelperCheck`. What is left
// here is the macOS helper itself — PAL's `PrivilegedHelper`, `VirtualAudioDevices` and `LinkTuning` in substance.

import DSAudio
import Foundation
import PAL
import PadAudioShared
import ServiceManagement
import XPC

final class AudioHelper {
    static let shared = AudioHelper()
    static let label = "com.lunar13737.ds-control.audio"
    static let daemonPlist = "/Library/LaunchDaemons/\(label).plist"
    static let installedHelper = "/Library/PrivilegedHelperTools/com.lunar13737.ds-control.audiod"

    /// What the plug-in's clients need now.
    var onLease: (_ mic: Bool, _ speaker: Bool) -> Void = { _, _ in }
    var log: (String) -> Void = { _ in }
    private(set) var app: OpaquePointer?          // ds5_app over the shared region; changed under `regionLock`
    /// The microphone writes from the HID thread (BT-CAPTURE D1); a new region replaces the old one on the main thread.
    private let regionLock = NSLock()
    /// Uses the shared region, which stays mapped for the call.
    func withApp<T>(_ body: (OpaquePointer?) -> T) -> T { regionLock.lock(); defer { regionLock.unlock() }; return body(app) }
    private(set) var connected = false
    private(set) var started = false
    private(set) var helperBuild: String?
    private var connection: xpc_connection_t?
    private var region: (UnsafeMutableRawPointer, Int)?
    private var presence = false, fast = false, quiet = false
    private var retry: DispatchWorkItem?

    typealias Install = HelperInstall

    /// BT-REPAIR: the self-check of the Bluetooth audio component. "Installed" alone said nothing about a helper that
    /// never took the App's update (another signer) or a plug-in that was never put in place. The cases are PAL's.
    typealias Check = HelperCheck
    /// Where the check looks; `thisApp` for the real install, a folder of fixtures in tests.
    struct Files {
        var daemonPlist = AudioHelper.daemonPlist
        var installedHelper = AudioHelper.installedHelper
        var installedPlugin = "/Library/Audio/Plug-Ins/HAL/DSControlAudio.driver"
        var app = Bundle.main.bundlePath
        static var thisApp: Files { Files() }
    }
    /// Reads files only (all readable without a password). The plug-in is compared by its build stamp
    /// (`CFBundleVersion`), the helper byte for byte, as the helper itself decides to replace them.
    static func check(_ files: Files) -> Check {
        let manager = FileManager.default, app = URL(fileURLWithPath: files.app)
        guard manager.isExecutableFile(atPath: files.installedHelper),
              let plist = NSDictionary(contentsOfFile: files.daemonPlist),
              plist["ProgramArguments"] as? [String] == [files.installedHelper, "--app", files.app] else { return .missing }
        let bundledHelper = app.appendingPathComponent("Contents/MacOS/ds-control-audiod").path
        if let want = manager.contents(atPath: bundledHelper), manager.contents(atPath: files.installedHelper) != want { return .helperDiffers }
        func version(_ bundle: String) -> String? {
            NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist")?["CFBundleVersion"] as? String
        }
        if let want = version(app.appendingPathComponent("Contents/Library/Audio/DSControlAudio.driver").path) {
            guard let have = version(files.installedPlugin) else { return .pluginMissing }
            if have != want { return .pluginDiffers }
        }
        return .ok
    }

    /// The self-check's file part, off the main thread (BT-CAPTURE D2: never on the status path).
    var selfCheck: () -> Check = { AudioHelper.check(.thisApp) }
    /// The install state and the self-check's rules (DSAudio); on the main thread.
    private var rules = HelperService()
    private var service: Install { get { rules.service } set { rules.service = newValue } }
    /// The last thing the self-check found (diagnostics and the reason the page shows).
    var lastCheck: Check? { rules.lastCheck }
    /// A failure seen once. Right after an App update the old helper and plug-in are still there for a moment (the
    /// helper replaces both after the App's hello and restarts), so only the same failure found again counts.
    private var suspect: Check? { get { rules.suspect } set { rules.suspect = newValue } }
    var recheckDelay: TimeInterval = 5
    /// Whether the daemon answers; `connected` unless a test says otherwise.
    var answering: (() -> Bool)?
    /// A failed check, and a repair that worked (their voice-coil cues are set in main.swift).
    var onBroken: () -> Void = {}
    var onRepaired: () -> Void = {}
    private let asking = DispatchQueue(label: "ds-control.audio-helper.service")

    /// Runs the self-check again, off the main thread: at start, on connecting or losing the helper, after an install,
    /// and when the window opens.
    func refreshService() {
        guard !AppPolicy.localBuild else { return }
        asking.async { [self] in
            let found = selfCheck()
            AppEngine.loop.post { self.settle(found) }
        }
    }

    private func settle(_ files: Check) {
        switch rules.settle(files: files, answering: answering?() ?? connected) {
        case .none: break
        case .recheck: AppEngine.loop.schedule(after: recheckDelay) { [weak self] in self?.refreshService() }
        case .broken(let found, let ask):
            log("蓝牙麦克风组件自检未通过：\(found.rawValue)")
            onBroken()
            if ask { installUnasked() }
        }
    }

    /// Install state for the UI.
    var status: [String: Any] {
        let state = rules.serviceState
        return ["service": state, "connected": connected, "build": helperBuild as Any? ?? NSNull(), "check": lastCheck?.rawValue as Any? ?? NSNull()]
    }

    /// The helper as a permission row: installed and answering, failing its self-check, declined by the user, or not
    /// installed yet.
    var permission: String { rules.permission(connected: connected) }

    /// The permission row's state in the menu bar menu: the same states as the page, with why a repair is needed.
    var stateText: String {
        switch service {
        case .installed: return AppPolicy.permissionText(connected ? .authorized : .unknown)
        case .needsRepair(let found): return L10n.t("app.audioHelper.repair.status", ["reason": L10n.of("app.audioHelper.check", found.rawValue + ".status", fallback: found.rawValue)])
        case .declined: return AppPolicy.permissionText(.denied)
        case .installing, .missing: return AppPolicy.permissionText(.notRequested)
        }
    }

    /// Installs the helper if this App has none yet (one password prompt) and connects. Only the packaged App carries
    /// the helper.
    func start() {
        // There is only one system daemon. A local copy must never remove its
        // registration, change the installed audio driver or request an installer.
        guard !AppPolicy.localBuild else { return }
        started = true
        removeLoginItemHelper()
        if selfCheck() == .missing { installUnasked() } else { service = .installed }
        connect()
        refreshService()
    }

    /// The very first launch: the guide asks for the language before the system asks for the administrator's password.
    var held = false
    private func installUnasked() { if !held { install() } }
    /// The language is chosen, or the guide was put away.
    func letGo() {
        guard held else { return }
        held = false
        if started, selfCheck() == .missing { install() }
    }

    /// Whether the system daemon is installed for this copy of the App (the self-check's first step).
    static func installedForThisApp() -> Bool { check(.thisApp) != .missing }

    /// Up to 2026-11-23 the helper was an SMAppService daemon; that record only fails to start now, and it holds the
    /// same label and Mach service. Removing it needs no password.
    private func removeLoginItemHelper() {
        let old = SMAppService.daemon(plistName: "\(Self.label).plist")
        guard old.status == .enabled || old.status == .requiresApproval else { return }
        do { try old.unregister(); log("已移除旧的蓝牙麦克风组件登记") }
        catch { log("旧的蓝牙麦克风组件登记移除失败：\(error.localizedDescription)") }
    }

    /// Asks macOS for an administrator once and lets the bundled helper install itself as a system daemon. Never by
    /// itself again after the user declines: the permission row (`openApprovalSettings`) asks again. It is a clean
    /// reinstall (`--reinstall`): the old daemon, helper and plug-in (unless it is already this App's own) are removed whatever their signer, then this
    /// App's are installed.
    func install() {
        // Never for a translocated temporary copy: that path is gone after the App quits.
        guard !AppPolicy.localBuild, service != .installing, AppInstallation.translocatedOriginal() == nil,
              let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("ds-control-audiod").path,
              FileManager.default.isExecutableFile(atPath: helper) else { return }
        service = .installing
        func literal(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let script = "do shell script (quoted form of \(literal(helper))) & \" --reinstall \" & (quoted form of \(literal(Bundle.main.bundlePath))) "
            + "with prompt " + literal(L10n.t("app.audioHelper.install.hint")) + " with administrator privileges"
        log("请求安装蓝牙麦克风组件")
        asking.async { [self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let errors = Pipe(); process.standardError = errors
            var code: Int32 = -1
            do { try process.run(); process.waitUntilExit(); code = process.terminationStatus } catch {}
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let found = selfCheck()
            AppEngine.loop.post {
                // Cancelling the prompt for a working install changes nothing: the check below puts it back.
                if code == 0 && found != .missing {
                    self.service = .installed; self.suspect = nil; self.log("蓝牙麦克风组件已安装"); self.onRepaired(); self.connect()
                } else {
                    self.service = .declined
                    self.log(code == 0 ? "蓝牙麦克风组件安装没有完成" : "蓝牙麦克风组件没有安装：\(message.trimmingCharacters(in: .whitespacesAndNewlines))")
                }
                self.refreshService()
            }
        }
    }

    /// The permission row's action (the page's row, and the menu bar's): install again now, whatever the self-check
    /// says. The user asked; the old helper, daemon and plug-in are replaced with this App's (one password).
    func openApprovalSettings() { install() }

    func setPresence(_ bluetooth: Bool) {
        presence = bluetooth
        send([DS5_XPC_OP: DS5_OP_PRESENCE, DS5_XPC_CONNECTED: bluetooth])
    }
    /// HANDOFF-RADIO: hold AirDrop / Handoff's peer-to-peer radio down while the two Macs are linked (the helper
    /// gives it back when asked, or when this App goes away).
    func quietRadio(_ on: Bool) {
        guard on != quiet else { return }
        quiet = on
        send([DS5_XPC_OP: Self.quietRadioOp, Self.quietRadioOn: on])
    }
    /// Not in ds5_shared.h (the helper defines the same names).
    static let quietRadioOp = "quiet_radio", quietRadioOn = "on"
    func setLink(fast: Bool) {
        guard fast != self.fast else { return }
        self.fast = fast
        send([DS5_XPC_OP: DS5_OP_LINK, DS5_XPC_FAST: fast])
    }
    /// Asks the root helper to restart coreaudiod (at most once a minute there). False when the helper is not connected.
    func restartAudio() -> Bool {
        guard connected else { return false }
        send([DS5_XPC_OP: "restart_audio"]); return true
    }
    func report(capture state: String) { send([DS5_XPC_OP: DS5_OP_CAPTURE, DS5_XPC_STATE: state]) }

    // MARK: XPC

    private func connect() {
        retry?.cancel(); retry = nil
        let conn = xpc_connection_create_mach_service(DS5_HELPER_MACH_SERVICE, .main, UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED))
        if let requirement = Self.helperRequirement() { _ = xpc_connection_set_peer_code_signing_requirement(conn, requirement) }
        xpc_connection_set_event_handler(conn) { [weak self] event in self?.handle(event, from: conn) }
        connection = conn
        xpc_connection_activate(conn)
        let hello = Self.message([DS5_XPC_OP: DS5_OP_HELLO,
                                  DS5_XPC_BUILD: Bundle.main.object(forInfoDictionaryKey: "DSControlBuild") as? String ?? "dev"])
        xpc_connection_send_message_with_reply(conn, hello, .main) { [weak self] reply in
            guard let self, self.connection === conn else { return }
            guard xpc_get_type(reply) == XPC_TYPE_DICTIONARY, let shm = xpc_dictionary_get_value(reply, DS5_XPC_SHM) else {
                self.lost("helper did not answer"); return
            }
            var address: UnsafeMutableRawPointer?
            let size = xpc_shmem_map(shm, &address)
            guard let address, size > 0, let app = ds5_app_attach(address, size) else {
                if let address { munmap(address, size) }
                self.lost("shared region unusable"); return
            }
            self.regionLock.lock()
            self.detachRegion()
            self.region = (address, size); self.app = app
            self.regionLock.unlock()
            self.connected = true
            self.helperBuild = xpc_dictionary_get_string(reply, DS5_XPC_BUILD).map { String(cString: $0) }
            self.log("蓝牙麦克风组件已连接（\(self.helperBuild ?? "?")）")
            self.refreshService()
            // A restarted helper knows nothing: tell it again.
            self.send([DS5_XPC_OP: DS5_OP_PRESENCE, DS5_XPC_CONNECTED: self.presence])
            if self.fast { self.send([DS5_XPC_OP: DS5_OP_LINK, DS5_XPC_FAST: true]) }
            if self.quiet { self.send([DS5_XPC_OP: Self.quietRadioOp, Self.quietRadioOn: true]) }
        }
    }

    private func handle(_ event: xpc_object_t, from conn: xpc_connection_t) {
        guard connection === conn else { return }
        if xpc_get_type(event) == XPC_TYPE_ERROR { lost(event === XPC_ERROR_CONNECTION_INVALID ? "helper not available" : "helper restarted"); return }
        guard xpc_get_type(event) == XPC_TYPE_DICTIONARY,
              let op = xpc_dictionary_get_string(event, DS5_XPC_OP), String(cString: op) == DS5_OP_LEASE else { return }
        onLease(xpc_dictionary_get_bool(event, DS5_XPC_MIC), xpc_dictionary_get_bool(event, DS5_XPC_SPEAKER))
    }

    private func lost(_ why: String) {
        if connected { log("蓝牙麦克风组件断开：\(why)"); refreshService() }
        connected = false
        if let connection { xpc_connection_cancel(connection) }
        connection = nil
        onLease(false, false)
        // The region stays mapped until a new one replaces it: the capture may still be writing this turn.
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        retry = work
        AppEngine.loop.schedule(after: 2) { if !work.isCancelled { work.perform() } }
    }

    private func detachRegion() {
        if let app { ds5_app_detach(app) }
        if let (address, size) = region { munmap(address, size) }
        app = nil; region = nil
    }

    private func send(_ fields: [String: Any]) {
        guard connected, let connection else { return }
        xpc_connection_send_message(connection, Self.message(fields))
    }

    private static func message(_ fields: [String: Any]) -> xpc_object_t {
        let message = xpc_dictionary_create(nil, nil, 0)
        for (key, value) in fields {
            switch value {
            case let value as Bool: xpc_dictionary_set_bool(message, key, value)
            case let value as String: xpc_dictionary_set_string(message, key, value)
            default: break
            }
        }
        return message
    }

    /// Hex SHA-1 of the leaf certificate this App is signed with (what `certificate leaf = H"…"` names).
    private static let signerHash = AppInstallation.signerLeaf(Bundle.main.bundleURL)?.map { String(format: "%02X", $0) }.joined()
    /// The helper must carry the same signing certificate as this App (nil for an ad-hoc build: nothing to pin).
    /// Pinned by the certificate's hash, so any certificate works, DS Control's own self-signed one included.
    static func helperRequirement() -> String? {
        guard let hash = signerHash else { return nil }
        return "identifier \"com.lunar13737.ds-control.audiod\" and certificate leaf = H\"\(hash)\""
    }
}
