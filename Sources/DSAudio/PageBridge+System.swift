// PageBridge+System.swift — the page's commands that need something of the system (files, logs, permissions, the
// audio service), checked and answered the same way everywhere. What the system does is the app's `PageSystem`.
import DSBase
import DSConfig
import DSRuntime
import Foundation

/// What the page may ask of this system. Each part does nothing until the app gives it.
package struct PageSystem {
    /// The installed programs, as the page lists them. Called off the engine: it may take seconds.
    package var applications: () -> [[String: String]] = { [] }
    /// Opens the system's page for a permission; nil when there is no such page.
    package var permissionPane: (String) -> [String: Any]? = { _ in nil }
    /// One Profile file in and out. The page builds and checks the content; these only touch the disk.
    package var saveFile: (Data, String) -> Bool = { _, _ in false }
    package var openFile: () -> Data? = { nil }
    package var openLogs: () -> Bool = { false }
    package var copyDiagnostics: () -> Bool = { false }
    package var playHaptic: (String) -> Bool = { _ in false }
    package var seeFirstRun: () -> Void = {}
    /// Opens the first-run guide (`GuideFlow`); false when this app has none.
    package var openGuide: () -> Bool = { PageBridge.guide.map { $0.open(); return true } ?? false }
    package var practise: (String) -> Bool = { PageBridge.guide?.practise($0) ?? false }
    /// Quits and opens the app again; false when it cannot.
    package var relaunch: () -> Bool = { false }
    package var restartAudio: () -> Bool = { false }
    package var microphoneLock: () -> MicrophoneLock? = { nil }
    /// Starting with the session: what went wrong, and what the page is told of it from now on.
    package var setStartAtLogin: (Bool) -> (error: String?, status: [String: Any]?) = { _ in (nil, nil) }
    /// Looking for a newer version (`UpdateFlow.on`): what it is from now on; nil: this program cannot.
    package var setUpdateCheck: (Bool) -> Bool? = { _ in nil }
    /// `padCue`, `padFocus`, `padText`…; nil: this app has no interface mode.
    package var pad: PadRequests?
    /// XP-307: the link to another computer; nil: this app has none.
    package var handoff: Handoff.Runtime?
    package init() {}
}

/// The object a `PageBridge` holds as its host gives the system's parts.
package protocol PageSystemHost: AnyObject {
    var system: PageSystem { get }
}

extension PageBridge {
    /// Feedback the page may ask for. Nothing else in the preset catalog is reachable from the UI.
    package static let pageHaptics: Set<String> = ["tutorial-tick", "tutorial-success", "tutorial-fail", "tutorial-clear", "speech-release"]

    /// The first-run guide, once the app has made it.
    package static weak var guide: GuideFlow?

    static func system(_ request: Request) -> PageSystem { (request.host as? any PageSystemHost)?.system ?? PageSystem() }

    package static let systemCommands: [String: Command] = [
        "getInstalledApplications": .init([]) { request in
            // Also names the Profile the front app is using, for the page's marker.
            let active = request.bridge.runtime.activeProfile, applications = system(request).applications
            DispatchQueue.global(qos: .userInitiated).async {
                let found = Array(applications().prefix(2000))
                AppEngine.loop.post { request.finish(true, ["applications": found, "active": active ?? NSNull()]) }
            }
        },
        /// `url` is null when there is no icon to show.
        "getAppIcon": .init(["id"]) { request in
            guard let id = request.payload["id"] as? String, (1...1024).contains(id.utf8.count) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.wheel.appIcon.target.error")); return
            }
            AppIcons.icon(id) { request.finish(true, ["url": $0 ?? NSNull()]) }
        },
        "openPermissionPane": .init(["pane"]) { request in
            if let pane = request.payload["pane"] as? String, let result = system(request).permissionPane(pane) { request.finish(true, result) }
            else { request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.unknownPane.error")) }
        },
        "exportProfile": .init(["name", "file"]) { request in
            guard let name = request.payload["name"] as? String, (1...128).contains(name.utf8.count), !name.contains("/"),
                  let file = request.payload["file"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: file, options: [.sortedKeys, .prettyPrinted]) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.export.error")); return
            }
            request.finish(true, ["saved": system(request).saveFile(data, name)])
        },
        "importProfile": .init([]) { request in
            let file = system(request).openFile().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            request.finish(true, ["file": file ?? NSNull()])
        },
        "openLogs": .init([]) { request in request.finish(true, ["opened": system(request).openLogs()]) },
        "copyDiagnostics": .init([]) { request in request.finish(true, ["copied": system(request).copyDiagnostics()]) },
        "playHaptic": .init(["name"]) { request in
            if let name = request.payload["name"] as? String, pageHaptics.contains(name) { request.finish(true, ["played": system(request).playHaptic(name)]) }
            else { request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.unknownCue.error")) }
        },
        "setFirstRunSeen": .init([]) { request in system(request).seeFirstRun(); request.finish(true, ["seen": true]) },
        "openGuide": .init([], optional: ["practice"]) { request in
            if let item = request.payload["practice"] {
                guard let id = item as? String, system(request).practise(id) else {
                    request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.guide.error")); return
                }
            } else if !system(request).openGuide() { request.fail("IO_ERROR", L10n.t("app.appBridge.guide.error")); return }
            request.finish(true, ["opened": true])
        },
        "relaunchApp": .init([]) { request in
            // TASTE-902: on macOS, Input Monitoring given after launch only reaches a new process.
            guard system(request).relaunch() else { request.fail("IO_ERROR", L10n.t("app.appBridge.relaunch.error")); return }
            request.finish(true, ["relaunching": true])
        },
        "restartAudio": .init([]) { request in
            // The system audio service stopped answering (2026-11-19): on macOS the root helper restarts it.
            let system = system(request)
            guard system.restartAudio() else { request.fail("IO_ERROR", L10n.t("app.appBridge.restartAudio.error")); return }
            request.finish(true, system.microphoneLock()?.status ?? [:])
        },
        "setStartAtLogin": .init(["enabled"]) { request in
            guard let enabled = request.payload["enabled"] as? Bool else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.startAtLogin.error")); return
            }
            let result = system(request).setStartAtLogin(enabled)
            if let error = result.error { request.fail("IO_ERROR", error) }
            else { request.finish(true, ["startAtLogin": result.status as Any? ?? NSNull()]) }
        },
        "setUpdateCheck": .init(["enabled"]) { request in
            guard let enabled = request.payload["enabled"] as? Bool else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.updateCheck.error")); return
            }
            request.finish(true, ["updateCheck": system(request).setUpdateCheck(enabled) as Any? ?? NSNull()])
        },
        "setMicLock": .init(["enabled", "fallback"]) { request in
            // Design VOICE R1: the switch and the device used when no controller is plugged in.
            let payload = request.payload
            guard let enabled = payload["enabled"] as? Bool,
                  payload["fallback"] is NSNull || (payload["fallback"] as? String).map({ $0.utf8.count <= 256 }) == true else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.settings.microphoneLock.error")); return
            }
            let lock = system(request).microphoneLock()
            lock?.configure(enabled: enabled, fallback: payload["fallback"] as? String)
            request.bridge.writeSettings(request, { $0.dictation.micLock = enabled }) { lock?.status ?? [:] }
        },
    ]

    /// TSK-PAD-NATIVE (spec §7.2): what the page asks of the interface mode.
    package static let padCommands: [String: Command] = Dictionary(uniqueKeysWithValues: PadRequests.types.map { type, fields in
        (type, Command(fields) { request in
            guard let pad = system(request).pad else { request.fail("INVALID_MESSAGE", L10n.t("app.pad.unavailable.error")); return }
            if let reason = pad.handle(type, request.payload) { request.fail("INVALID_MESSAGE", reason) } else { request.finish(true, [:]) }
        })
    })

    /// Every domain's table that is the same on all systems (D1 pattern: the list of parts is the only central thing). An
    /// app adds its own parts and merges them.
    package static func sharedParts(memo: MemoAccess, haptics: @escaping () -> HapticPlayback, openFile: @escaping () -> Data?,
                                    saveFile: @escaping (_ data: Data, _ name: String) -> Bool, reported: [String: Bool]) -> [[String: Command]] {
        [configurationCommands, systemCommands, memoCommands(memo), padCommands, reminderCommands, settingsCommands, workshopCommands,
         labCommands, hapticCommands, triggerCommands(haptics: haptics, openFile: openFile, saveFile: saveFile), setupCommands, lightCommands,
         wheelCommands, physicalConfirmCommands, agentCommands, agentPickCommands, resetCommands, keyFactCommands, memoTidyCommands,
         themeCommands, filterCommands, helloCommands(reported: reported), handoffCommands, voiceDriverCommands]
    }
    package static func merged(_ parts: [[String: Command]]) -> [String: Command] {
        var all: [String: Command] = [:]
        for part in parts { all.merge(part) { _, _ in preconditionFailure("CFG-CORE: a page command is defined twice") } }
        return all
    }
}
