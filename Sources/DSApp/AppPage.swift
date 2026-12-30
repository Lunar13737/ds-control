// AppPage.swift — the main window's page: what it is told, what it may ask for, the controller working it, and a long press
// of PS that calls it up. Both systems use this one; what only a system can do for the page is `PageParts`.
import DSAudio
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PickCore

package struct PageParts {
    /// By the page's names for them: "authorized", "denied", "needsRestart"… A system without a question has it "authorized".
    package let permissions: () -> [String: Any]
    /// Opens the system's page for a permission; nil when there is no such page.
    package let permissionPane: (String) -> [String: Any]?
    /// Whether the page has already led the user through the permissions, and that it has.
    package let firstRun: Part<FirstRunParts>
    package let version: String
    /// The installed programs, as the page lists them. Off the engine: it may take seconds.
    package let applications: () -> [[String: String]]
    /// One JSON file in and out, chosen in a panel.
    package let openFile: () -> Data?
    package let saveFile: (Data, String) -> Bool
    package let openLogs: () -> Bool
    package let copyDiagnostics: () -> Bool
    /// Quits and opens the app again; false when it cannot.
    package let relaunch: () -> Bool
    package let notes: MemoAccess
    package let microphoneLock: MicrophoneLock
    package let audioHelper: Part<AudioHelperPageParts>
    /// Whether the system's firewall lets the other computer in ("ask", "allowed", "blocked"); nil: nothing to say now.
    package let firewall: Part<() -> String?>
    /// The browser extension's installation.
    package let browsers: BrowserParts
    /// What this build can do beyond the key table (`BridgeContract.hello`).
    package let reported: [String: Bool]
    package init(permissions: @escaping () -> [String: Any], permissionPane: @escaping (String) -> [String: Any]?, firstRun: Part<FirstRunParts>, version: String,
                 applications: @escaping () -> [[String: String]], openFile: @escaping () -> Data?, saveFile: @escaping (Data, String) -> Bool,
                 openLogs: @escaping () -> Bool, copyDiagnostics: @escaping () -> Bool, relaunch: @escaping () -> Bool, notes: MemoAccess,
                 microphoneLock: MicrophoneLock, audioHelper: Part<AudioHelperPageParts>, firewall: Part<() -> String?>,
                 browsers: BrowserParts, reported: [String: Bool]) {
        self.permissions = permissions; self.permissionPane = permissionPane; self.firstRun = firstRun; self.version = version
        self.applications = applications; self.openFile = openFile; self.saveFile = saveFile; self.openLogs = openLogs
        self.copyDiagnostics = copyDiagnostics; self.relaunch = relaunch; self.notes = notes; self.microphoneLock = microphoneLock
        self.audioHelper = audioHelper; self.firewall = firewall; self.browsers = browsers; self.reported = reported
    }
}

package struct FirstRunParts {
    package let seen: () -> Bool, see: () -> Void
    package init(seen: @escaping () -> Bool, see: @escaping () -> Void) { self.seen = seen; self.see = see }
}

package struct AudioHelperPageParts {
    /// nil before it is started.
    package let status: () -> [String: Any]?
    /// Has the system's audio service started again.
    package let restart: () -> Bool
    /// The window came to the front: the user may have allowed the helper meanwhile.
    package let refresh: () -> Void
    package init(status: @escaping () -> [String: Any]?, restart: @escaping () -> Bool, refresh: @escaping () -> Void) {
        self.status = status; self.restart = restart; self.refresh = refresh
    }
}

/// The windows over the app in front that the controller moves around in while they have the keyboard: AIDA's chat and the
/// first-run guide. One at a time; the one before hears that it is over before the next begins.
package final class PadCards {
    package typealias Card = (reach: () -> AidaKeys.Reach, pad: (PadMessage) -> Void)
    package var cards: [Card] = []
    private var holder: Int?, on = false
    package init() {}
    package var reach: AidaKeys.Reach {
        let next = cards.firstIndex { $0.reach() != .away }
        if on, next != holder { return .away }
        return next.map { cards[$0].reach() } ?? .away
    }
    package func pad(_ message: PadMessage) {
        if case .mode(let active, _, _) = message {
            if active { holder = cards.firstIndex { $0.reach() != .away } }
            on = active
        }
        if let holder { cards[holder].pad(message) }
    }
    /// One of them has the keyboard, whoever it was a moment ago.
    package var any: Bool { cards.contains { $0.reach() != .away } }
}

/// The page's commands on one system's parts.
package final class PageHost: PageSystemHost {
    package let system: PageSystem, commandParts: [[String: PageBridge.Command]], commands: [String: PageBridge.Command]

    package init(_ parts: PageParts, login: LoginSwitch, update: UpdateFlow, haptics: @escaping () -> HapticPlayback, play: @escaping (String) -> Bool, pad: PadRequests?, handoff: Handoff.Runtime) {
        var system = PageSystem()
        system.applications = parts.applications; system.permissionPane = parts.permissionPane
        system.openFile = parts.openFile; system.saveFile = parts.saveFile
        system.openLogs = parts.openLogs; system.copyDiagnostics = parts.copyDiagnostics
        system.playHaptic = play; system.relaunch = parts.relaunch
        if let firstRun = parts.firstRun.value { system.seeFirstRun = firstRun.see }
        if let helper = parts.audioHelper.value { system.restartAudio = helper.restart }
        let lock = parts.microphoneLock
        system.microphoneLock = { lock }
        system.setStartAtLogin = { (login.set($0), login.status) }
        system.setUpdateCheck = { update.set($0); return update.on }
        system.pad = pad; system.handoff = handoff
        self.system = system
        commandParts = PageBridge.sharedParts(memo: parts.notes, haptics: haptics, openFile: parts.openFile, saveFile: parts.saveFile, reported: parts.reported)
            + [parts.browsers.commands]
        commands = PageBridge.merged(commandParts)
    }
    /// One page context's; invalidating it never cancels control operations.
    package func bridge(store: ConfigurationStore, runtime: ConnectionRuntime, refresher: ConnectionRefresher, coordinator: InputCoordinator,
                        snapshot: @escaping () -> [String: Any], startupArguments: [String]) -> PageBridge {
        PageBridge(store: store, runtime: runtime, refresher: refresher, coordinator: coordinator, snapshot: snapshot, startupArguments: startupArguments,
                   commands: commands, host: { self })
    }
}

package final class AppPage {
    package let window: AppWindow
    /// What a page asks of the interface mode; the pages of the windows beside this one ask it too.
    package let pad: PadRequests
    /// The note panel and AIDA, once they are made: the controller works them before the window.
    package var note: MemoPanelFlow?, aida: AidaFlow?
    package let cards = PadCards()
    /// The guide asks for real pointer clicks on its model. A still-visible
    /// settings window must not turn these into navigation or confirmation.
    var practisingPointer: () -> Bool = { false }

    package init(_ parts: PageParts, login: LoginSwitch, update: UpdateFlow, session: PadSession, store: ConfigurationStore, refresher: ConnectionRefresher, resources: AppResources,
                 record: @escaping (AppLogEvent) -> Void, surface: @escaping (AppWindowCallbacks) -> AppWindowSurface?) {
        let runtime = session.connection, coordinator = session.controller.desk().coordinator, output = session.controller.output, hid = session.controller.hid
        let pad = PadRequests(cue: { HapticEvents.shared.emit($0.event, pan: $1) }, dictation: { coordinator.tapDictation() },
                              native: { coordinator.padNative($0, at: AppEngine.clock.now) }, edit: { coordinator.padEditing($0) },
                              claim: { coordinator.padClaim($0) }, trigger: { coordinator.padTrigger($0) })
        pad.canStartDictation = { [weak runtime] in runtime?.xboxIsPaused == false }
        self.pad = pad
        let snapshot: () -> [String: Any] = {
            Self.status(parts, login: login, update: update, runtime: runtime, store: store, refresher: refresher, coordinator: coordinator, transport: hid().transport, uiAvailable: resources.available)
        }
        let host = PageHost(parts, login: login, update: update, haptics: { output.haptics }, play: { HapticEvents.shared.emit("page-" + $0) }, pad: pad, handoff: Handoff.shared)
        let window = AppWindow(resources: resources, makeBridge: {
            host.bridge(store: store, runtime: runtime, refresher: refresher, coordinator: coordinator, snapshot: snapshot, startupArguments: Configuration.launchArguments)
        }, snapshot: snapshot, liveInput: { PageStatus.liveInput(runtime) }, record: record, create: surface)
        self.window = window

        // TSK-PAD-NATIVE: the interface mode. The note panel's page, once it can be driven, comes before the window, unless AIDA or the guide has the keyboard.
        let cards = self.cards
        coordinator.aidaReach = { [weak self] in self?.practisingPointer() == true ? .away : cards.reach }
        coordinator.padSurface = { [weak self] in
            if self?.practisingPointer() == true { return nil }
            if self?.note?.padReady == true, !cards.any { return .memoPanel }
            // Not before the page says it handles the navigation events (spec §7.2 `padReady`).
            return pad.windowReady && window.front ? .window : nil
        }
        coordinator.onPad = { [weak self] message, surface in
            if surface != .aida, case .mode(let active, _, _) = message {
                if !active { pad.modeEnded() }
                output.haptics.padSections(active)   // the front step on L2 / R2 (PADUI v2)
            }
            switch surface {
            case .window: window.pad(message)
            case .memoPanel: self?.note?.pad(message)
            case .aida: cards.pad(message)
            }
        }
        window.onReload = {
            pad.windowReady = false
            coordinator.padClaim([]); coordinator.padTrigger(false); coordinator.padChanged(at: AppEngine.clock.now)
        }
        window.onFront = { (front: Bool) in
            // Either may have been changed in the system's settings meanwhile.
            if front {
                if !runtime.xboxActive { parts.audioHelper.value?.refresh() }
                login.read()
            }
            coordinator.padChanged(at: AppEngine.clock.now)
        }
        // TSK-INPUT: a long press of PS brings the window up; in front, it puts it away and the controller is the mouse again.
        coordinator.showApp = {
            guard window.available else { return }
            if window.inFront { window.minimize(); HapticEvents.shared.emit("app-dismiss"); return }
            window.show()
            HapticEvents.shared.emit("app-summon")
        }
    }

    /// What the page is told, four times a second.
    package static func status(_ parts: PageParts, login: LoginSwitch, update: UpdateFlow, runtime: ConnectionRuntime, store: ConfigurationStore, refresher: ConnectionRefresher,
                               coordinator: InputCoordinator, transport: ControllerTransport?, uiAvailable: Bool) -> [String: Any] {
        var value = PageStatus.common(runtime: runtime, store: store, refresher: refresher, coordinator: coordinator, transport: transport,
                                      version: parts.version, uiAvailable: uiAvailable)
        var handoff = Handoff.shared.status
        if let firewall = parts.firewall.value { handoff["firewall"] = firewall() }
        let battery = runtime.xboxActive ? nil : Reminders.shared.battery.map { ["level": $0.level, "charging": $0.charging] as [String: Any] }
        var permissions = parts.permissions()
        if runtime.xboxActive { permissions.removeValue(forKey: "bluetoothAudio") }
        let helper = runtime.xboxActive ? nil : parts.audioHelper.value?.status()
        value.merge(["permissions": permissions, "firstRunSeen": parts.firstRun.value?.seen() ?? true, "handoff": handoff,
                     "microphone": parts.microphoneLock.status, "audioHelper": helper as Any? ?? NSNull(),
                     "haptics": VoiceCoilHaptics.shared.status, "combo": ComboLog.shared.events, "memo": MemoSession.shared.status,
                     "recordingStop": RecordingStops.shared.status, "battery": battery as Any? ?? NSNull(), "startAtLogin": login.status as Any? ?? NSNull(), "updateCheck": update.on as Any? ?? NSNull(), "reminders": Reminders.shared.status]) {
            _, _ in preconditionFailure("a part of the status is given twice")
        }
        return value
    }
}
