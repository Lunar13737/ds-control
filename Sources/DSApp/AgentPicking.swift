// AgentPicking.swift — the Agent (and the person, with L1 twice) at work in other programs' windows: PickCore decides,
// and this is all that joins it to the application. A system hands over `PickParts`. It was ds-pad's PickWiring and
// WebControl+ThisMac, and WindowsPick.attach.
import DSAudio
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PickCore

package struct PickParts {
    package let apps: PickAppParts
    package let input: PickInputParts
    /// One reader of other programs' windows; asked for twice, the person's and the Agent's.
    package let source: () -> any PickSourcing
    /// Whether the program with this name in the configuration is picked as a page, through the extension.
    package let isBrowser: (WebLink) -> (String?) -> Bool
    /// What shows it on the screen; nil when the pages that draw it are missing.
    package let marks: () -> PickMarks?
    package let speech: () -> any AgentSpeechPlaying
    /// How long a page glides on after a scroll: places are read after that.
    package let scrollSettles: Double
    package let screen: PickScreenParts
    package init(apps: PickAppParts, input: PickInputParts, source: @escaping () -> any PickSourcing, isBrowser: @escaping (WebLink) -> (String?) -> Bool,
                 marks: @escaping () -> PickMarks?, speech: @escaping () -> any AgentSpeechPlaying, scrollSettles: Double, screen: PickScreenParts) {
        self.apps = apps; self.input = input; self.source = source; self.isBrowser = isBrowser
        self.marks = marks; self.speech = speech; self.scrollSettles = scrollSettles; self.screen = screen
    }
}

package struct PickMarks {
    package let canvas: any PickCanvas, presence: any PickPresenceDisplay
    package init(canvas: any PickCanvas, presence: any PickPresenceDisplay) { self.canvas = canvas; self.presence = presence }
}

/// The running programs. What subscribes answers what keeps it going.
package struct PickAppParts {
    package let front: () -> AgentPickService.AppRef?
    package let running: () -> [AgentPickService.AppRef]
    package let activate: (Announced, ProcessID) -> Bool
    /// The stronger way, tried once when the first did not take.
    package let activateHarder: Part<(Announced, ProcessID) -> Bool>
    /// Another program came to the front. On the engine.
    package let onFront: (@escaping (AgentPickService.AppRef?) -> Void) -> Any
    package let onQuit: (@escaping (ProcessID) -> Void) -> NSObjectProtocol?
    /// The program whose window is on top at a point.
    package let owner: (CGPoint) -> (pid: ProcessID, name: String?)?
    package init(front: @escaping () -> AgentPickService.AppRef?, running: @escaping () -> [AgentPickService.AppRef],
                 activate: @escaping (Announced, ProcessID) -> Bool, activateHarder: Part<(Announced, ProcessID) -> Bool>,
                 onFront: @escaping (@escaping (AgentPickService.AppRef?) -> Void) -> Any, onQuit: @escaping (@escaping (ProcessID) -> Void) -> NSObjectProtocol?,
                 owner: @escaping (CGPoint) -> (pid: ProcessID, name: String?)?) {
        self.front = front; self.running = running; self.activate = activate; self.activateHarder = activateHarder
        self.onFront = onFront; self.onQuit = onQuit; self.owner = owner
    }
}

/// The pointer, the keys and the clipboard, as the Agent uses them. Points are the screen's.
package struct PickInputParts {
    package let click: (CGPoint) -> Void
    /// Pixels in the web layer's signs: +dy shows what is further down.
    package let scroll: (Double, Double, CGPoint) -> Void
    package let escape: () -> Void
    package let drag: PickDragPointer
    /// One combination, as key codes.
    package let chord: ([Int]) -> Void
    package let type: (String) -> Void
    /// Through the clipboard, which has its own content back when `done` is called.
    package let paste: (String, PickTextMode, _ done: @escaping () -> Void) -> Void
    package let copy: (String) -> Bool
    package let clipboard: () -> CLIPickClipboard
    /// Lets go of what the Agent holds down; the coordinator has let go of the controller's.
    package let release: () -> Void
    /// The keys and mouse buttons held down now, by the names `k` takes.
    package let held: () -> [String]
    /// The person's own mouse and keyboard, not the Agent's. Answers what keeps it going.
    package let onPerson: (@escaping () -> Void) -> [Any]
    package init(click: @escaping (CGPoint) -> Void, scroll: @escaping (Double, Double, CGPoint) -> Void, escape: @escaping () -> Void, drag: PickDragPointer,
                 chord: @escaping ([Int]) -> Void, type: @escaping (String) -> Void, paste: @escaping (String, PickTextMode, @escaping () -> Void) -> Void,
                 copy: @escaping (String) -> Bool, clipboard: @escaping () -> CLIPickClipboard, release: @escaping () -> Void, held: @escaping () -> [String],
                 onPerson: @escaping (@escaping () -> Void) -> [Any]) {
        self.click = click; self.scroll = scroll; self.escape = escape; self.drag = drag; self.chord = chord; self.type = type; self.paste = paste
        self.copy = copy; self.clipboard = clipboard; self.release = release; self.held = held; self.onPerson = onPerson
    }
}

package struct PickScreenParts {
    package let frames: () -> [CGRect]
    /// The session is in front and not locked, read now.
    package let open: () -> Bool
    /// It may have been locked. On the engine.
    package let onLock: (@escaping () -> Void) -> Any
    package init(frames: @escaping () -> [CGRect], open: @escaping () -> Bool, onLock: @escaping (@escaping () -> Void) -> Any) {
        self.frames = frames; self.open = open; self.onLock = onLock
    }
}

package final class AgentPicking {
    private var kept: [Any] = []

    /// After the session. Listens for the browser extension, takes over the coordinator's picking, and answers `dsctl`.
    package init(_ parts: PickParts, browsers: BrowserParts, service: AgentPickService = .shared, hand: WebControl = .shared, session: PadSession) {
        let coordinator = session.controller.desk().coordinator, hid = session.controller.hid()
        let marks = parts.marks(), overlay = marks.map { PickOverlay(canvas: $0.canvas) }
        connect(hand, parts, browsers, overlay: overlay, coordinator: coordinator)
        live(service, parts, hid: hid, coordinator: coordinator)
        service.axSource = parts.source()
        service.webBridge = browsers.bridge(hand.link)
        // One set of marks: the person's picking and the Agent's take turns.
        service.overlay = overlay
        service.isBrowser = hand.pick.isBrowser
        if let marks { service.attachPresence(display: marks.presence) }
        join(service, hand, coordinator)
        kept += parts.input.onPerson { [weak service] in service?.personInput() }
        kept.append(parts.screen.onLock { [weak service] in service?.sessionMayHaveLocked() })
        guardStillness(service)

        let front = parts.apps.front()
        if let front, front.pid != service.ownPid, front.bundle != Configuration.selfApp { service.lastObservedFront = front }
        hand.pick.frontChanged(pid: front?.pid, bundle: front?.bundle)
        kept.append(parts.apps.onFront { [weak hand, weak service] app in
            hand?.pick.frontChanged(pid: app?.pid, bundle: app?.bundle)
            service?.frontmostDidChange()
        })
    }

    /// PICK-PAD, TSK-VIMIUM: the person picks with the controller, in a page or in any other window.
    private func connect(_ hand: WebControl, _ parts: PickParts, _ browsers: BrowserParts, overlay: PickOverlay?, coordinator: InputCoordinator) {
        hand.link.server = browsers.server; hand.link.resolveApp = browsers.owner
        PickWebActivation.place = browsers.place.value
        hand.frontmost = { parts.apps.front().map { ($0.pid, $0.bundle) } }
        hand.realClick = parts.input.click
        hand.pick.screens = parts.screen.frames
        hand.pick.scroll = parts.input.scroll
        hand.pick.escape = parts.input.escape
        hand.pick.isBrowser = parts.isBrowser(hand.link)
        hand.pick.source = parts.source()
        hand.pick.overlay = overlay
        // Asked at every cue: switching the haptics on needs no new start.
        let cue = hand.cue
        hand.cue = { if Configuration.live.haptics.enabled { cue($0, $1) } }
        hand.connect(haptics: true, coordinator: coordinator)
        browsers.register { [weak hand] in hand?.log($0) }
    }

    /// The system and the real input behind the service, which has none of its own.
    private func live(_ service: AgentPickService, _ parts: PickParts, hid: HIDConnection, coordinator: InputCoordinator) {
        let apps = parts.apps, input = parts.input, screen = parts.screen
        service.timing.scrollSettleDelay = parts.scrollSettles
        service.frontmost = apps.front; service.runningApps = apps.running
        service.activateApp = apps.activate; service.escalateActivation = apps.activateHarder.value
        // As a key or the wheel opens it.
        service.openApp = { [weak coordinator] _, id in coordinator.map { $0.host.pointer().dryRun || $0.host.open(id) } ?? false }
        service.observeQuit = apps.onQuit; service.windowOwnerAt = apps.owner
        service.screens = screen.frames
        service.nativeScroll = { _, dx, dy, point in input.scroll(dx, dy, point) }
        service.realClick = { _, point in input.click(point) }
        service.dragPointer = input.drag
        service.pasteText = { _, text, mode, done in input.paste(text, mode, done) }
        service.sendKeys = { _, codes in input.chord(codes) }
        service.typeKeys = { _, text in input.type(text) }
        service.clipboardWrite = { _, text in input.copy(text) }
        service.clipboardRead = input.clipboard
        service.heldInputs = input.held
        service.releaseHeldInput = { [weak coordinator] in
            _ = coordinator?.interrupt(at: AppEngine.clock.now)
            input.release()
        }
        if service.speech is NoAgentSpeech { service.speech = parts.speech() }
        // GO-3: a locked screen is the person leaving.
        service.screenLocked = { !screen.open() }
        // GO-5: a `dsctl go` run's tier colour and progress on the controller's light.
        service.goLight = { PickGoLight.shared.apply($0) }
        // Here: this computer holds the controller, its own or another computer's, and is not lending it.
        service.controllerHere = { hid.ready && hid.transport != nil && !Handoff.shared.forwarding }
        service.cueFailureReason = { cue in
            let haptics = Configuration.live.haptics
            if !haptics.enabled { return "cli.pick.cueReason.hapticsOff.label" }
            return haptics.events[cue.rawValue]?.enabled == false && !Configuration.Haptics.alwaysOn.contains(cue.rawValue) ? "cli.pick.cueReason.cueOff.label" : nil
        }
    }

    /// The person's picking and the Agent's know of each other: one waits, and is told what the other did.
    private func join(_ service: AgentPickService, _ hand: WebControl, _ coordinator: InputCoordinator) {
        service.isUserLayerOpen = { [weak coordinator, weak hand] in coordinator?.webOpen == true || hand?.pick.isOpen == true || hand?.route != nil }
        service.onTakeover = { [weak coordinator] in coordinator?.stage = TriggerStage(); coordinator?.cancelOptions() }
        hand.onUserLayerClosed = { [weak service] in service?.userLayerDidClose() }
        hand.onPersonInput = { [weak service] in service?.personUsedController() }
        hand.onPersonDid = { [weak service] in service?.personDid($0) }
        hand.onWebEvent = { [weak service] peer, event, data in service?.webDidEmitEvent(peer: peer, event: event, data: data) }
        coordinator.onAgentPick = { [weak service] input, time, enabled in service?.receive(&input, at: time, enabled: enabled) }
    }

    private func guardStillness(_ service: AgentPickService) {
        let still = service.stillnessGuard ?? .shared
        service.stillnessGuard = still
        still.environment.isAgentActive = { [weak service] in service?.hasActiveSession == true }
        still.onBlocked = { [weak service] in service?.handleControllerStillnessBlocked() }
        still.start()
    }
}
