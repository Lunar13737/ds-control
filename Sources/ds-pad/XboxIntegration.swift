import AppKit
import DSBase
import PAL
import PlatformMac
import PlatformXboxMac
import WebKit
import XboxDesk

/// Keep already open panels current without reloading a draft or interrupting a recording.
/// Only the main window installs a command handler. Other views receive display state only.
enum XboxPresentation {
    private static let views = NSHashTable<WKWebView>.weakObjects()
    private static weak var main: WKWebView?
    private static var chaptersPending = false
    private(set) static var paused = false
    private(set) static var preference: ConnectionRuntime.InputFamily = .auto
    // Only the opt-in local acceptance run reports rendering milestones.
    private(set) static var diagnostics = false
    private(set) static var layout = "loading"
    private(set) static var guideOpen = false
    private(set) static var modelSeen = false
    private(set) static var modelInput = false
    static func loading(diagnostics: Bool) {
        main = nil
        self.diagnostics = diagnostics
        layout = "loading"
        guideOpen = false
        modelSeen = false
        modelInput = false
    }
    static func rendered(_ milestone: String) {
        guard diagnostics else { return }
        switch milestone {
        case "layoutXbox": layout = "xbox"
        case "layoutSony": layout = "dualsense"
        case "guideOpen": guideOpen = true
        case "guideClosed": guideOpen = false
        case "modelSeen": modelSeen = true
        case "modelInput": modelInput = true
        default: break
        }
    }
    // Main window only. Its WebKit data store does not persist between launches.
    private static let seen = "xbox.quickStart.seen"
    static func quickStart(_ defaults: UserDefaults = .standard) -> String {
        "window.__dsXboxFirstVisit=\(!defaults.bool(forKey: seen));window.__dsXboxDiagnostics=\(diagnostics);window.__dsXboxPlan=\(ControllerPreferences(store: defaults).plan);"
    }
    static func didReadQuickStart(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seen)
    }
    static var bootstrap: String {
        "window.__dsXbox=\(L10n.xboxLayout);window.__dsXboxPaused=\(paused);window.__dsControllerPreference='\(preference.rawValue)';"
    }
    static func track(_ view: WKWebView) { views.add(view) }
    static func ready(_ view: WKWebView) {
        main = view
        synchronize(view)
        if chaptersPending { showChapters() }
    }
    /// The guide can be the only loaded page. Wait for the main document
    /// in that case, and let React consume the request once it is active.
    static func showChapters() {
        guard let main else { chaptersPending = true; return }
        chaptersPending = false
        let script = "window.__dsXboxChapters = true; window.dispatchEvent(new Event('ds-xbox-chapters'));"
        main.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page, completionHandler: nil)
    }
    // The document-start script was frozen when WKWebView was created. An
    // attachment during navigation may have been delivered to about:blank.
    // Replay the current values when the real document is ready, including
    // after a reload. Only notify subscribers when a flag actually changed.
    static func synchronize(_ view: WKWebView) {
        let script = """
        const family = window.__dsXbox, paused = window.__dsXboxPaused, selection = window.__dsControllerPreference;
        \(bootstrap)
        if (selection !== window.__dsControllerPreference) window.dispatchEvent(new Event('ds-controller-preference'));
        if (family !== window.__dsXbox) window.dispatchEvent(new CustomEvent('ds-xbox',{detail:window.__dsXbox}));
        if (paused !== window.__dsXboxPaused) window.dispatchEvent(new CustomEvent('ds-xbox-paused',{detail:window.__dsXboxPaused}));
        """
        view.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page, completionHandler: nil)
    }
    static func update(xbox: Bool, paused: Bool, preference: ConnectionRuntime.InputFamily = .auto) {
        let showXbox = preference == .auto ? xbox : preference == .xbox
        guard L10n.xboxLayout != showXbox || paused != self.paused || preference != self.preference else { return }
        L10n.xboxLayout = showXbox
        self.preference = preference
        self.paused = paused
        for view in views.allObjects { synchronize(view) }
    }
}

/// Only one consumer owns the GameController queue. The optional Fusion panel
/// borrows it after the main runtime has released every held input.
@MainActor
final class XboxIntegration {
    static func diagnosticsIfRequested() { XboxSession.runDiagnosticsIfRequested(localBuild: AppFolders.localBuild) }
    private let backend = XboxControllerBackend()
    private let grips = MacXboxGrips()
    private let preferences = ControllerPreferences()
    private var notice: XboxDesk.HUD?
    private var resuming = false
    private var lastWait: String?
    private var session: XboxSession?
    private var status = ""
    private var timer: Timer?
    private var openMain: () -> Void = {}
    private var report: URL?
    private var lastWasXbox = false
    private var link = "unknown"
    private var state = "disconnected"
    private var samples = 0
    private var stops = 0
    private var connections = 0
    private var gripTests = 0
    private var hadButtons = false
    private var hadStick = false
    private var previousReport = Data()
    private var access = false
    private var posting = false
    private(set) var paused = false
    var preferred: Bool { session != nil }
    var connected: Bool { session?.diagnostics["connected"] as? Bool ?? (state == "connected") }
    var statusLine: String? {
        let text: String
        if preferred { text = status }
        else if state == "conflict" { text = L10n.t("xbox.state.conflict") }
        else if paused { text = L10n.t("xbox.state.paused") }
        else if let wait = waiting { text = wait }
        else { return nil }
        return text.isEmpty ? nil : L10n.t("app.xbox.state.status", ["state": text])
    }

    private var waiting: String? {
        switch connection.xboxWait {
        case .buttons: return L10n.t("app.xbox.releaseButtons.status")
        case .triggers: return L10n.t("app.xbox.releaseTriggers.status")
        case .leftStick: return L10n.t("app.xbox.centerLeft.status")
        case .rightStick: return L10n.t("app.xbox.centerRight.status")
        case nil: return nil
        }
    }

    private func announce(_ text: String, warning: Bool = true) {
        guard !connection.handedBack, SessionAvailability.shared.allowed else { return }
        if notice == nil { notice = XboxDesk.HUD() }
        notice?.showStatus(text, warning: warning)
    }

    private func updateResume() {
        guard resuming else { return }
        guard connected, !paused, !preferred, !connection.xboxIsPaused else {
            resuming = false
            return
        }
        if connection.xboxAwaitingNeutral {
            if let waiting, waiting != lastWait {
                lastWait = waiting
                announce(waiting)
            }
            return
        }
        resuming = false
        if !Desktop.coordinator.session.state.enabled {
            announce(L10n.t("app.xbox.desktopLocked.status"))
        } else if !Desktop.coordinator.session.state.sticksEnabled {
            announce(L10n.t("xbox.quick.lock.status"))
        } else {
            announce(Desktop.coordinator.pad == nil ? L10n.t("app.xbox.resumed.status")
                     : L10n.t("app.xbox.navigation.status"), warning: false)
            HapticEvents.shared.emit("desktop-on")
        }
    }

    init?(disabled: Bool) {
        guard !disabled, Bundle.main.url(forResource: "xbox", withExtension: "html", subdirectory: "ui") != nil else { return nil }
    }

    func start(openMain: @escaping () -> Void, showXbox: Bool, report directory: URL?) {
        self.openMain = openMain
        lastWasXbox = preferences.offlineXbox(showXbox: showXbox)
        connection.selectInputFamily(preferences.family)
        report = directory?.appendingPathComponent("xbox-launch.json")
        XboxOutputObservation.enabled = report != nil
        backend.onStatus = { [weak self] family, state, link in
            guard let self else { return }
            if family != "xbox" || state != "connected" || link != "usb" { self.grips.detach() }
            self.state = family == "xbox" ? state : "disconnected"
            if state == "connected" || state == "conflict" { self.lastWasXbox = family == "xbox" }
            self.link = link
            if self.state == "connected" { self.connections += 1 }
            connection.xboxConnected(self.state == "connected", transport: link == "usb" ? .usb : .bluetooth)
            self.refresh()
        }
        backend.onSample = { [weak self] sample in
            guard let self, !self.preferred else { return }
            if self.report != nil {
                self.samples &+= 1
                self.hadButtons = self.hadButtons || !sample.buttons.isEmpty
                self.hadStick = self.hadStick || max(hypot(sample.lx, sample.ly), hypot(sample.rx, sample.ry)) > 0.3
            }
            connection.xboxInput(sample)
        }
        connection.xboxOutputAllowed = { [weak self] in
            guard let self, !self.preferred, self.access, self.posting else { return false }
            return SessionAvailability.shared.allowed
        }
        connection.onXboxStop = { [weak self] in
            self?.stopFeedback()
            self?.stops += 1
            self?.paused = true
            self?.refresh()
            self?.announce(L10n.t("app.xbox.stopped.status"))
            HapticEvents.shared.emit("desktop-off")
        }
        connection.xboxResumeRequested = { [weak self] in self?.resume() }
        connection.xboxPulse = { [weak self] intensity, sharpness, duration in
            guard let self, connected, !preferred, !paused, !connection.xboxIsPaused,
                  connection.xboxOutputAllowed() else { return false }
            if link == "usb" {
                guard let id = backend.physicalSession else { return false }
                return grips.play(id, intensity, sharpness, duration)
            }
            return backend.pulse(locality: "default", intensity: intensity, sharpness: sharpness, duration: duration)
        }
        connection.xboxStopPulse = { [weak self] in self?.stopFeedback() }
        SessionAvailability.shared.onRevoked { [weak self] in
            self?.stopFeedback()
            connection.xboxRevoke()
            self?.session?.pause()
        }
        refresh()
        if connection.inputFamily != .dualsense { backend.start() }
        let monitor = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer = monitor
        RunLoop.main.add(monitor, forMode: .common)
    }

    private func stopFeedback() {
        grips.stop()
        backend.stopPulse()
    }

    /// Own discovery as well as the model. An offline choice never routes
    /// the other controller's events through a mismatched layout.
    func choose(_ family: ConnectionRuntime.InputFamily) {
        guard !preferred, connection.inputFamily != family, !connection.handedBack,
              !connection.cleanupPending, !(paused && connected), SessionAvailability.shared.allowed,
              Desktop.coordinator.recorder == nil else { return }
        stopFeedback()
        connection.selectInputFamily(family)
        preferences.family = family
        if family == .dualsense {
            backend.stop()
        } else {
            if family == .auto && !connected {
                lastWasXbox = preferences.offlineXbox(showXbox: lastWasXbox)
            }
            backend.start()
        }
        refresh()
    }

    private func refresh() {
        notice?.tick(ProcessInfo.processInfo.systemUptime)
        access = AXIsProcessTrusted()
        posting = CGPreflightPostEventAccess()
        backend.captureGestures(connected && !preferred && !paused && !connection.handedBack && access && posting)
        if connection.accepting, let device = connection.device {
            preferences.rememberConnected(xbox: device.isXbox)
        }
        // Keep a disconnected Xbox editor in place until a Sony controller actually takes over.
        if connection.device?.isXbox == false { lastWasXbox = false }
        XboxPresentation.update(xbox: connected || lastWasXbox || preferred, paused: paused || preferred,
                                preference: connection.inputFamily)
        updateResume()
        guard let report else { return }
        // Opt-in local acceptance check. No device identifiers, keys, axes or text.
        let fields: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier, "state": state, "link": link,
            "connected": connected, "trusted": access, "posting": posting,
            "samples": samples, "paused": paused, "fusion": preferred,
            "runtime": connection.xboxActive, "gated": connection.xboxIsPaused,
            "renderedLayout": XboxPresentation.layout, "quickStartOpen": XboxPresentation.guideOpen,
            "preferredFamily": connection.inputFamily.rawValue,
            "xboxModelSeen": XboxPresentation.modelSeen, "xboxModelInput": XboxPresentation.modelInput,
            "haptics": backend.hapticLocalities, "stops": stops, "connections": connections,
            "motor": backend.hapticDiagnostics, "gripTests": gripTests, "wiredMotor": grips.diagnostics,
            "buttonActivity": hadButtons, "stickActivity": hadStick,
            "interface": Desktop.coordinator.pad != nil, "desktop": Desktop.coordinator.session.state.enabled,
            "sticks": Desktop.coordinator.session.state.sticksEnabled,
            "visibleWindows": NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.count,
            "awaitingNeutral": connection.xboxAwaitingNeutral, "game": connection.handedBack, "output": XboxOutputObservation.counts
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys),
              data != previousReport else { return }
        do { try data.write(to: report, options: .atomic); previousReport = data } catch {}
    }

    func show() {
        guard connection.inputFamily != .dualsense, !paused, !connection.handedBack else { return }
        if let session { session.show(); return }
        guard let host = XboxSession(title: L10n.t("xbox.window.title"), localBuild: AppFolders.localBuild) else { return }
        backend.stop()
        host.testWiredGrips = { [weak self] id in
            guard let self, preferred, !paused, SessionAvailability.shared.allowed else { return false }
            let settings = Configuration.live.haptics
            guard settings.enabled, settings.rumbleStrength > 0 else { return false }
            let gain = settings.strength * Double(settings.rumbleStrength) / 255
            gripTests &+= 1
            return grips.play(id, min(1, gain * 0.9), 0.45, 0.24)
        }
        host.releaseWiredGrips = { [weak self] in self?.grips.detach() }
        host.outputBlocked = {
            connection.cleanupPending || connection.accepting || connection.handedBack ||
            connection.inputFamily == .dualsense || DualSenseHID.connection.transport != nil
        }
        host.statusChanged = { [weak self] value in self?.status = value }
        host.emergencyStopped = { [weak self] in
            self?.stops += 1
            self?.pause()
        }
        host.returnToMain = { [weak self] in
            guard let self else { return }
            self.useMainWindow()
            self.openMain()
        }
        session = host
        host.start(show: true)
        refresh()
    }

    func useMainWindow() {
        guard let session else { return }
        session.finish()
        self.session = nil
        status = ""
        backend.start()
        refresh()
    }

    func showChapters() {
        guard L10n.xboxLayout else { return }
        useMainWindow()
        openMain()
        HapticEvents.shared.emit("app-summon")
        XboxPresentation.showChapters()
    }

    func testGrips() {
        let settings = Configuration.live.haptics
        guard settings.enabled, settings.rumbleStrength > 0 else {
            announce(L10n.t("app.xbox.motorOff.status")); return
        }
        guard connected, !preferred, !paused, !connection.xboxIsPaused,
              connection.accepting, connection.xboxOutputAllowed(), !connection.xboxAwaitingNeutral else {
            announce(L10n.t("app.xbox.motorBlocked.status")); return
        }
        gripTests &+= 1
        let gain = settings.strength * Double(settings.rumbleStrength) / 255
        let accepted = VoiceCoilHaptics.shared.rumble()?.testGrips(gain: gain) == true
        announce(L10n.t(accepted ? "app.xbox.motorRequested.status" : "app.xbox.motorRejected.status"), warning: !accepted)
    }

    func pause() {
        session?.pause()
        stopFeedback()
        paused = true
        connection.xboxPaused(true)
        refresh()
    }

    func resume() {
        useMainWindow()
        refresh()
        guard connected, access, posting, SessionAvailability.shared.allowed else {
            if !access || !posting { _ = AppSystemAccess().permissionPane("accessibility") }
            return
        }
        // Do not change the latch during hand-back or cleanup. A rejected
        // resume must not enable desktop output on the next foreground change.
        guard connection.xboxActive, connection.accepting, !connection.handedBack, !connection.cleanupPending else { return }
        connection.xboxPaused(false)
        guard !connection.xboxIsPaused else {
            if let waiting { announce(waiting) }
            return
        }
        paused = false
        lastWait = nil
        resuming = true
        refresh()
    }

    func finish() {
        grips.detach()
        notice?.clear()
        timer?.invalidate()
        timer = nil
        session?.finish()
        session = nil
        backend.stop()
    }
}

/// Count categories only, on the explicit local test launch. A posted event
/// still needs confirmation by the person observing its effect on the Mac.
enum XboxOutputObservation {
    static var enabled = false
    private(set) static var counts: [String: Int] = [:]
    static func voice(_ pressed: Bool) {
        if enabled { counts[pressed ? "voicePress" : "voiceRelease", default: 0] &+= 1 }
    }
    static func posted(_ type: CGEventType) {
        guard enabled else { return }
        let category: String
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged: category = "move"
        case .leftMouseDown, .rightMouseDown: category = "press"
        case .leftMouseUp, .rightMouseUp: category = "release"
        case .scrollWheel: category = "scroll"
        default: return
        }
        counts[category, default: 0] &+= 1
    }
}
