// AppRun.swift — the application from launch to quit: what is made, in which order, what starts, and what stops first. It was
// the second half of both `main.swift`; they hand over `ProgramParts` now.
import DSAudio
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PickCore

package struct ProgramParts {
    package let page: PageParts, work: WorkParts, pick: PickParts, tools: ToolParts, menu: MenuParts, guide: GuideParts, update: UpdateParts
    /// The main window; nil when it cannot be made.
    package let surface: (AppWindowCallbacks) -> AppWindowSurface?
    /// The windows beside it. Not asked for when the interface's files are missing.
    package let panels: () -> PanelParts
    /// Says when `config.json` was written.
    package let watch: (_ path: String) -> any ConfigFileSource
    /// The events of the run's own log.
    package let record: (AppLogEvent) -> Void
    /// Just before the connection starts.
    package let starting: () -> Void
    /// Last, when the program quits: lets go of whatever this system still holds down or keeps open.
    package let letGo: () -> Void
    package init(page: PageParts, work: WorkParts, pick: PickParts, tools: ToolParts, menu: MenuParts, guide: GuideParts, update: UpdateParts,
                 surface: @escaping (AppWindowCallbacks) -> AppWindowSurface?, panels: @escaping () -> PanelParts,
                 watch: @escaping (_ path: String) -> any ConfigFileSource, record: @escaping (AppLogEvent) -> Void, starting: @escaping () -> Void,
                 letGo: @escaping () -> Void) {
        self.page = page; self.work = work; self.pick = pick; self.tools = tools; self.menu = menu; self.guide = guide; self.update = update
        self.surface = surface; self.panels = panels; self.watch = watch; self.record = record
        self.starting = starting; self.letGo = letGo
    }
}

package struct PanelParts {
    /// How an Agent is started for a message to AIDA.
    package let launchAida: (_ agent: String, _ text: String, _ front: String?, _ thread: String?, _ options: AidaSettings.Options) -> MemoTidyRunner.Launch?
    /// For the pages whose windows are DSApp's: the note panel, AIDA, the guide, the wheel, the floating keyboard.
    package let windows: any PageWindows
    package let keyboard: KeyboardParts
    package init(launchAida: @escaping (_ agent: String, _ text: String, _ front: String?, _ thread: String?, _ options: AidaSettings.Options) -> MemoTidyRunner.Launch?,
                 windows: any PageWindows,
                 keyboard: KeyboardParts) {
        self.launchAida = launchAida; self.windows = windows; self.keyboard = keyboard
    }
}

/// The first-run guide.
package struct GuideParts {
    /// What this system asks for, as the guide names it.
    package let permissions: () -> [String: String]
    /// Doubao's input method is installed. Not called on the engine.
    package let doubao: () -> Bool
    package let open: (GuideFlow.Place) -> Void
    /// The keyboard driver voice input needs.
    package let driver: Part<VoiceDriver>
    /// The setup guide for Agents that came with this program.
    package let document: String
    /// What waits until the guide has asked for the language, or was put away over that question.
    package let asked: Part<() -> Void>
    package init(permissions: @escaping () -> [String: String], doubao: @escaping () -> Bool, open: @escaping (GuideFlow.Place) -> Void, driver: Part<VoiceDriver>, document: String,
                 asked: Part<() -> Void>) {
        self.permissions = permissions; self.doubao = doubao; self.open = open; self.driver = driver; self.document = document; self.asked = asked
    }
}

/// Putting a newer version in this one's place (`UpdateFlow`).
package struct UpdateParts {
    /// This version, as releases count them; nil where there is no package around the program.
    package let current: String?
    /// How the name of this system's package ends.
    package let ending: String
    package let folder: URL
    /// These three as `UpdateFlow.Port` has them.
    package let fetch: (_ address: URL, _ file: URL, _ progress: @escaping (Int64, Int64) -> Bool) -> Bool
    package let signed: (_ data: Data, _ signature: Data, _ key: Data) -> Bool
    package let replace: (_ package: URL) -> Bool
    package init(current: String?, ending: String, folder: URL, fetch: @escaping (_ address: URL, _ file: URL, _ progress: @escaping (Int64, Int64) -> Bool) -> Bool,
                 signed: @escaping (_ data: Data, _ signature: Data, _ key: Data) -> Bool, replace: @escaping (_ package: URL) -> Bool) {
        self.current = current; self.ending = ending; self.folder = folder; self.fetch = fetch; self.signed = signed; self.replace = replace
    }
}

/// On the engine.
package final class AppRun {
    package let page: AppPage, work: AppWork, refresher: ConnectionRefresher, picking: AgentPicking, menu: AppMenuModel
    package private(set) var guide: GuideFlow?
    package let update: UpdateFlow
    private let parts: ProgramParts, session: PadSession, settings: AppSettings, panels: PanelParts?, say: (String) -> Void
    private var tools: ToolService?, stopped = false

    /// After `WorkParts.wire`. Nothing is running yet when it returns, so nothing arrives before there is someone to take it.
    package init(_ parts: ProgramParts, session: PadSession, settings: AppSettings, resources: AppResources, stores: WorkStores, say: @escaping (String) -> Void) {
        self.parts = parts; self.session = session; self.settings = settings; self.say = say
        let store = settings.store, runtime = session.connection, coordinator = session.controller.desk().coordinator, hid = session.controller.hid()
        // It starts the connection, and reads the file again when it changes.
        let watcher = ConfigWatcher(path: store.path, environment: .live(store: store, runtime: runtime), source: parts.watch(store.path))
        let refresher = ConnectionRefresher(runtime: runtime, store: store, watcher: watcher)
        store.record = parts.record; refresher.record = parts.record
        self.refresher = refresher
        if !resources.available { parts.record(.uiUnavailable) }
        let login = LoginSwitch(parts.menu.login)
        let new = parts.update
        let update = UpdateFlow(port: .init(current: new.current, ending: new.ending, folder: new.folder, fetch: new.fetch, signed: new.signed, install: new.replace, log: say), local: stores.local)
        self.update = update
        let page = AppPage(parts.page, login: login, update: update, session: session, store: store, refresher: refresher, resources: resources, record: parts.record, surface: parts.surface)
        self.page = page
        let window = page.window
        work = AppWork(parts.work, session: session, store: store, stores: stores, showWindow: { window.show() }, say: say)
        // `dsctl keyboard` asks for it even when there is no page to show.
        PadKeyboardService.shared.coordinator = { coordinator }
        panels = resources.available ? parts.panels() : nil
        menu = AppMenuModel(parts.menu, login: login, problem: settings.problem, status: {
            let link = runtime.xboxActive ? L10n.t("app.xbox.state.status", ["state": runtime.xboxTransport.label]) : hid.transport?.label
            return .init(link: link, accepting: runtime.accepting,
                         enabled: runtime.desktopEnabled && !runtime.xboxIsPaused && session.controller.desk().session.state.enabled,
                         windowAvailable: window.available)
        }, actions: .init(unlock: { runtime.requestDesktopEnable(coordinator) }, open: { window.show() }, refresh: { refresher.refresh($0) }))
        // Before the picking: AIDA hears from its service.
        if let panels {
            Self.keyboard(panels.keyboard, KeyboardPage(in: panels.windows), front: { parts.pick.apps.front()?.name }, coordinator: coordinator)
            PageFront.shared.follow(panels.windows)
            let wheel = WheelPage(in: panels.windows)      // TSK-WHEEL: L2+R2 to the end opens the skill wheel at the pointer
            coordinator.onWheel = { wheel.handle($0, $1, $2) }
            MicrophoneNotice.over(panels.windows, lock: parts.work.microphoneLock, connection: runtime, transport: { hid.transport }, local: stores.local)
            page.note = Self.note(NotePage(in: panels.windows, local: stores.local), parts, page: page, coordinator: coordinator)
            let suspended = runtime.onSuspend
            runtime.onSuspend = { [weak runtime, weak page] in
                // A stop or device loss ends controller-owned input immediately. A configuration
                // swap can suspend this same connection briefly without ending the recording.
                if let runtime, runtime.device?.isXbox == true,
                   runtime.isStopped || !runtime.xboxActive || runtime.xboxIsPaused || !runtime.xboxOutputAllowed() {
                    page?.pad.modeEnded()
                    page?.note?.end()
                }
                suspended()
            }
            page.aida = Self.aida(panels, parts, page: page, coordinator: coordinator, folder: stores.tidying, local: stores.local)
            guide = Self.guide(GuidePage(in: panels.windows, local: stores.local), parts, page: page, coordinator: coordinator, runtime: runtime, hid: hid, store: store, menu: menu, update: update, local: stores.local)
        } else {
            coordinator.toggleMemo = { MemoSession.shared.toggle() }   // no page: recorded, then transcribed
        }
        // TSK-VIMIUM, PICK-AGENT: picking in pages and windows, the person's with the controller and the Agent's.
        picking = AgentPicking(parts.pick, browsers: parts.tools.browsers, session: session)
        session.onStatus = { [weak menu] in menu?.update() }
        login.onChange = { [weak menu] in menu?.update() }
        menu.update()
    }

    /// `usage`: the log of this run; nil: none. `background`: started by the system, not by the person.
    package func start(usage: UsageOptions?, budget: UsageWriter.Budget?, background: Bool, preferMainWindow: Bool = false) {
        let running = { [refresher, parts] in parts.starting(); HIDStats.shared.start(); refresher.start() }
        if let usage { UsageRuntime.start(options: usage, budget: budget, completion: running) } else { running() }
        // `dsctl`, and the Skill in this computer's Agents.
        InstalledApps.warm()
        tools = parts.tools.start(store: settings.store, runtime: session.connection, log: say)
        // The first time it is the guide that opens, and one that was left in the middle goes on, after a restart too.
        // Without its page the window opens by itself: someone new does not know the icon.
        let fresh = parts.page.firstRun.value.map { !$0.seen() } ?? settings.fresh
        // On the loop's next turn, when the system can show a window.
        AppEngine.loop.post { [self] in
            // An explicit Xbox launch opens the main layout and its quick
            // start. Leave an unfinished hands-on lesson intact for later.
            if preferMainWindow && page.window.available { page.window.show() }
            else if guide?.launch(fresh: fresh) == true { parts.page.firstRun.value?.see() }
            else if !background || fresh { page.window.show() }
            if guide != nil { update.start() }
        }
    }

    /// DS Control was started while it runs: what it shows comes to the front. After a restart the entry that starts it with the
    /// session and the one that opens it once may both run, in either order, so the guide is not covered by the window.
    package func openAgain() {
        // After what `start` has left for the loop's next turn.
        AppEngine.loop.post { [self] in if let guide, guide.visible { guide.focus() } else { page.window.show() } }
    }

    /// Lets go of everything, the controller first of all. `done` is called once the log is written, on any thread.
    package func stop(_ done: @escaping () -> Void) {
        session.lifecycle.shutdown(release: {
            update.stop(); tools?.stop(); refresher.stop(); session.connection.stop(); parts.letGo()
        }, drain: { UsageRuntime.finish(done) })
    }

    // MARK: The windows beside the main one

    /// X2 (GH#4): the floating keyboard follows its input owner and types into the window in front.
    private static func keyboard(_ parts: KeyboardParts, _ page: KeyboardPage, front: @escaping () -> String?, coordinator: InputCoordinator) {
        let service = PadKeyboardService.shared
        service.switchInput = { [unowned service] in parts.switchInput(service) }
        service.inputSource = parts.inputSource; service.frontApp = front
        service.place = { [unowned page] in page.place($0, caret: parts.caret()) }; service.screenOf = { [unowned page] in page.screen(of: $0) }
        service.page = page
        coordinator.onKeyboard = { service.handle($0, $1) }
    }
    /// Design VOICE R16: 录音 opens the side panel, and the user's voice input method types into it.
    static func note(_ panel: NotePage, _ parts: ProgramParts, page: AppPage, coordinator: InputCoordinator) -> MemoPanelFlow {
        let notes = parts.page.notes, pad = page.pad
        let flow = MemoPanelFlow(session: .shared, port: .init(
            startDictation: { pad.canStartDictation() && coordinator.host.canStartDictation() && coordinator.tapDictation() }, endDictation: { _ = coordinator.tapDictation() },
            dropped: notes.dropped, chosen: notes.chosen, open: { _ = notes.open($0) }, pad: { pad.handle($0, $1) }), surface: panel)
        flow.onPadChanged = { coordinator.padChanged(at: AppEngine.clock.now) }
        panel.attach(flow)
        coordinator.toggleMemo = { flow.toggle() }
        return flow
    }
    /// AIDA: L1 + R1 opens the chat over the program in front.
    static func aida(_ panels: PanelParts, _ parts: ProgramParts, page: AppPage, coordinator: InputCoordinator, folder: URL, local: LocalStore) -> AidaFlow {
        let pad = page.pad, pick = AgentPickService.shared, notes = parts.work.notes, panel = AidaPage(in: panels.windows, local: local)
        let flow = AidaFlow(folder: folder, port: .init(
            agents: { notes.agents().usableIDs }, launch: panels.launchAida, start: notes.start, front: { parts.pick.apps.front()?.name },
            clipboard: { _ = parts.pick.input.copy($0) }, finished: { pick.agentFinished($0) }, pad: { pad.handle($0, $1) }), surface: panel, local: local)
        pick.onWorking = { [weak flow] in flow?.working($0) }
        panel.attach(flow)
        coordinator.toggleAida = { flow.toggle() }
        coordinator.aidaOpen = { flow.visible && !flow.folded }; coordinator.dragAida = { flow.drag($0) }
        page.cards.cards.append((reach: { flow.reach }, pad: { flow.pad($0) }))
        return flow
    }
    /// ONBOARD: the first-run guide, for someone who does not yet know the controller.
    static func guide(_ panel: GuidePage, _ parts: ProgramParts, page: AppPage, coordinator: InputCoordinator,
                              runtime: ConnectionRuntime, hid: HIDConnection, store: ConfigurationStore, menu: AppMenuModel, update: UpdateFlow, local: LocalStore) -> GuideFlow {
        let guide = parts.guide, window = page.window, pad = page.pad, notes = parts.work.notes, browsers = parts.page.browsers
        var port = GuideFlow.Port(facts: { [weak page] in
            var facts = GuideFlow.Facts()
            facts.xbox = runtime.xboxActive
            facts.pad = runtime.xboxActive || hid.transport != nil
            facts.permissions = guide.permissions()
            if runtime.xboxActive || L10n.xboxLayout { facts.pointerBlock = runtime.xboxPointerBlock }
            facts.app = window.inFront; facts.recording = MemoSession.shared.recording != nil
            facts.keyboard = coordinator.padKeyboard.isOpen; facts.aida = page?.aida?.visible == true
            facts.picking = coordinator.webOpen; facts.linked = browsers.linked
            if let old = browsers.outdated() {
                facts.outdated = browsers.connected([old.peer]).first?.browser ?? ""; facts.offered = old.offered
            }
            (facts.microphone, facts.listening) = parts.page.microphoneLock.named(hid.transport)
            if let driver = guide.driver.value?.status {
                facts.driver = driver["state"] as? String ?? ""; facts.driverResult = driver["result"] as? String ?? ""
                facts.holdKey = driver["holdKey"] as? String ?? ""; facts.toggleKey = driver["toggleKey"] as? String ?? ""
            } else { facts.holdKey = GuideFlow.keys("dictation"); facts.toggleKey = GuideFlow.keys("dictation_toggle") }
            facts.update = update.state
            return facts
        }, look: {
            .init(doubao: guide.doubao(), agents: notes.agents().guideAgentIDs, browser: browsers.installed().first?.name ?? "", folder: browsers.folder()?.path ?? "")
        }, open: guide.open, link: { _ = parts.page.notes.open($0) })
        port.relaunch = parts.page.relaunch; port.pad = { pad.handle($0, $1) }
        port.driver = { if $0 == "install" { guide.driver.value?.install() } else if $0 == "restart" { _ = guide.driver.value?.restart() } }
        port.installExtension = { let answer = browsers.answer("install"); return answer?["openedBrowser"] as? Bool == true && answer?["shownFolder"] as? Bool == true }
        port.updateExtension = { browsers.openForUpdate() }
        port.document = guide.document
        port.update = { [weak update] in update?.answer($0) ?? false }
        // The one setting of 设置 › 通用 › 语言, which the Windows installer writes too: whoever chose there is not asked again.
        port.languageChosen = { store.current.appearance.language != "system" }
        port.choose = { [weak menu] language, done in
            var next = store.current
            next.appearance.language = language
            store.replace(next, expectedRevision: store.revision, runtime: runtime, actor: .ui) {
                guard case .success = $0 else { done(false); return }
                L10n.relock(); menu?.update()
                done(true)
            }
        }
        port.asked = guide.asked.value ?? {}
        port.held = { runtime.frame.map(PageStatus.held) ?? [] }
        port.github = { IssueTracker.access(MemoSession.feedbackRepository, done: $0) }
        let flow = GuideFlow(port: port, surface: panel, local: local)
        runtime.onXboxSample = { [weak flow] in flow?.observeInput() }
        page.practisingPointer = { [weak flow] in flow?.practisingPointer == true }
        flow.onPointerChanged = { [weak coordinator] in coordinator?.padChanged(at: AppEngine.clock.now) }
        panel.attach(flow); PageBridge.guide = flow
        WebControl.shared.onMissingExtension = { [weak flow] in flow?.missingExtension() }
        update.onOffer = { [weak flow] in flow?.offerUpdate() }
        WebControl.shared.onPeers = { [weak flow] in flow?.outdatedExtension() }
        page.cards.cards.append((reach: { flow.reach }, pad: { flow.pad($0) }))
        // L1 + R1 is the guide's own in the step that teaches it.
        let aida = coordinator.toggleAida
        coordinator.toggleAida = { if !flow.toggle() { aida() } }
        return flow
    }
}
