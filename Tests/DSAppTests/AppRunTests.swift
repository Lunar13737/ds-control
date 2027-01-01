// The menu, the settings at launch and the windows beside the main one, on fakes: both systems run this same code.
import DSAudio
import DSBase
import DSProtocol
@testable import DSConfig
import PAL
import PALTesting
import PickCore
import XCTest
@testable import DSTesting
@testable import DSApp
@testable import DSRuntime

final class AppMenuModelTests: XCTestCase {
    private final class Rig {
        var status = AppMenuModel.Status(), login = LoginItemState.off, loginError: String?, unavailable: String?, did: [String] = [], drawn: [TrayContent] = []
        var refreshed: ((Result<[String: Any], Error>) -> Void)?
        lazy var menu = AppMenuModel(MenuParts(
            name: "Pad", version: "9", login: .init(state: { [unowned self] in login }, unavailable: { [unowned self] in unavailable },
                                                    set: { [unowned self] on in did.append("login \(on)"); if loginError == nil { login = on ? .on : .off }; return loginError },
                                                    settings: { [unowned self] in did.append("settings") }, byInstaller: .absent(because: "a test")),
            openLogs: { [unowned self] in did.append("logs") }, more: .here(.init(lines: { [.init(id: MenuParts.own + "x", title: "More")] }, choose: { [unowned self] in did.append($0) })),
            notices: { ["Wrong"] }, show: { [unowned self] in drawn.append($0) }, quit: { [unowned self] in did.append("quit") }), problem: "Broken", status: { [unowned self] in status },
            actions: .init(unlock: { [unowned self] in did.append("unlock") }, open: { [unowned self] in did.append("open") }, refresh: { [unowned self] in refreshed = $0 }))
        var ids: [String] { menu.content.items.map(\.id).filter { !$0.isEmpty } }
        var titles: [String] { menu.content.items.map(\.title) }
    }

    func testItSaysWhatIsTrueNow() {
        let rig = Rig()
        XCTAssertEqual(rig.ids, ["open", "refresh", "login", "loginSettings", "own.x", "logs", "quit"])
        XCTAssertEqual(rig.titles.first, L10n.t("app.appMenu.disconnected.status"))
        rig.status.link = "USB"; XCTAssertEqual(rig.titles.first, L10n.t("app.appMenu.disconnected.status"), "there, but not DS Control's")
        XCTAssertTrue(rig.titles.contains("Broken") && rig.titles.contains("Wrong"), "a configuration file that cannot be used is said on both systems")
        rig.status = .init(link: "USB", accepting: true, enabled: false, windowAvailable: false); rig.login = .unavailable
        XCTAssertEqual(rig.ids, ["unlock", "refresh", "own.x", "logs", "quit"])
        XCTAssertEqual(rig.titles.first, L10n.t("app.appMenu.connectedVia.status", ["label": "USB"]))
        rig.unavailable = "Cannot"; XCTAssertTrue(rig.titles.contains("Cannot"))
        rig.menu.update(); rig.menu.update(); XCTAssertEqual(rig.drawn.count, 1, "drawn again only when it says something else")
    }

    func testChoosing() {
        let rig = Rig()
        for id in ["unlock", "open", "logs", "own.x", "nothing", "quit"] { rig.menu.choose(id) }
        XCTAssertEqual(rig.did, ["unlock", "open", "logs", "own.x", "quit"]); rig.did = []
        rig.menu.choose("login"); rig.menu.choose("login"); XCTAssertEqual(rig.did, ["login true", "login false"]); rig.did = []
        rig.login = .offBySystem; rig.menu.choose("login"); XCTAssertEqual(rig.did, ["settings"], "only the system's list turns it on again")
        rig.login = .off; rig.loginError = "No"; rig.menu.choose("login"); XCTAssertTrue(rig.titles.contains("No"))
    }

    /// Looking for the controller again says what came of it.
    func testTheRefreshIsAnswered() {
        let rig = Rig()
        rig.menu.choose("refresh")
        rig.refreshed?(.success(["connection": ["outcome": "notDetected"], "configuration": ["outcome": "reloaded"]]))
        XCTAssertTrue(rig.titles.contains(L10n.t("app.main.refresh.result.status", ["link": L10n.t("app.main.notDetected.name"), "config": L10n.t("app.main.reloaded.name")])))
        rig.refreshed?(.failure(ConfigurationStore.Failure.busy)); XCTAssertTrue(rig.titles.contains(L10n.t("app.main.refresh.busy.status")))
        XCTAssertTrue(rig.drawn.last?.items.contains { $0.title == L10n.t("app.main.refresh.busy.status") } == true)
    }
}

final class AppSettingsTests: XCTestCase {
    func testTheSettingsAtLaunch() throws {
        let kept = (Assets.shared, Configuration.live, ConfigurationStore.writer)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-settings-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { (Assets.shared, Configuration.live, ConfigurationStore.writer) = kept; try? FileManager.default.removeItem(at: folder) }
        let path = Paths.standardized(folder.path) + "/config.json"
        var said: [String] = [], moved: String?
        func open(_ found: Configuration.Resolution, move: Part<(String, ConfigTransaction) -> Configuration> = .absent(because: "a test")) -> AppSettings {
            AppSettings.open(found, arguments: ["--config", path], writer: "test", local: LocalStore(), secrets: SecretSettings(FakeSecretStore(), say: { XCTFail($0) }), move: move, say: { said.append($0) })
        }
        let first = open(.init(configuration: .shipped, diagnostics: [], path: nil), move: .here({ path, _ in
            moved = path
            var configuration = Configuration.shipped; configuration.haptics.enabled = false; return configuration
        }))
        XCTAssertTrue(first.fresh); XCTAssertNil(first.problem); XCTAssertEqual(first.store.path, path); XCTAssertEqual(moved, path)
        XCTAssertFalse(first.store.current.haptics.enabled); XCTAssertFalse(Configuration.live.haptics.enabled)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(Configuration.localFile))
        let broken = open(.init(configuration: .shipped, diagnostics: ["line 3"], path: nil))
        XCTAssertFalse(broken.fresh, "something is kept beside it: this is not the first time"); XCTAssertNotNil(broken.problem); XCTAssertEqual(said.last, "line 3")
    }

    /// 2026-12-29: on Windows nothing kept the passphrase, and Hop was off after every quit and update.
    func testThePassphraseIsThereAfterTheNextStart() throws {
        let kept = (Assets.shared, Configuration.live, ConfigurationStore.writer)
        let folder = try ConfigFixture.directory(), store = FakeSecretStore(), key = "handoffPassphrase"
        defer { (Assets.shared, Configuration.live, ConfigurationStore.writer) = kept; try? FileManager.default.removeItem(at: folder) }
        let path = Paths.standardized(folder.path) + "/config.json"
        var said = 0
        func launch() -> LocalStore {
            let local = LocalStore()
            _ = AppSettings.open(Configuration.resolve(arguments: ["--config", path]), arguments: ["--config", path], writer: "test", local: local,
                                 secrets: SecretSettings(store, say: { _ in said += 1 }), move: .absent(because: "a test"), say: { _ in })
            return local
        }
        XCTAssertNil(launch().string(forKey: key))
        launch().set("not a real 口令", forKey: key)
        XCTAssertEqual(launch().string(forKey: key), "not a real 口令"); XCTAssertEqual(said, 0)
        launch().set("", forKey: key)
        XCTAssertNil(store.secrets[key], "turned off: nothing is kept")
        store.refuses = true
        launch().set("another", forKey: key); XCTAssertEqual(said, 1, "a refusal is said")
    }

    /// The Windows installer asks for the language before DS Control has run: the guide still begins, in that language.
    func testTheInstallersLanguageIsNotAnEarlierRun() throws {
        let kept = (Assets.shared, Configuration.live, ConfigurationStore.writer)
        let folder = try ConfigFixture.directory()
        defer { (Assets.shared, Configuration.live, ConfigurationStore.writer) = kept; try? FileManager.default.removeItem(at: folder) }
        let path = Paths.standardized(folder.path) + "/config.json"
        func launch(_ body: String?) throws -> AppSettings {
            if let body { try Data(body.utf8).write(to: URL(fileURLWithPath: path)) }
            return AppSettings.open(Configuration.resolve(arguments: ["--config", path]), arguments: ["--config", path], writer: "test", local: LocalStore(), secrets: SecretSettings(FakeSecretStore(), say: { XCTFail($0) }), move: .absent(because: "a test"), say: { XCTFail($0) })
        }
        let first = try launch(#"{"schemaVersion":1,"appearance":{"language":"en"}}"#)
        var expected = Configuration.shipped; expected.appearance.language = "en"
        XCTAssertTrue(first.fresh); XCTAssertEqual(try first.store.current.encoded(differencesOnly: true), try expected.encoded(differencesOnly: true))
        // It is not a configuration from before AIDA either: the shipped keys are all there, and one deleted now stays deleted.
        let chord = Bindings.Trigger("chord:l1+r1")!
        XCTAssertEqual(first.store.current.triggers[chord], .aida_toggle)
        let second = try launch(nil)
        XCTAssertFalse(second.fresh); XCTAssertEqual(try second.store.current.encoded(differencesOnly: true), try expected.encoded(differencesOnly: true), "the shipped configuration is in the file")
        XCTAssertNotEqual(try launch(#"{"schemaVersion":1,"appearance":{"language":"en"}}"#).store.current.encoded(differencesOnly: true), try expected.encoded(differencesOnly: true), "written later by the person: read as it is")
        XCTAssertNil(try launch(#"{"schemaVersion":1,"appearance":{"language":"en"},"triggers":{"double:r1":"memo_record"}}"#).store.current.triggers[chord], "deleted: not given again")
    }

    /// A configuration from before AIDA gets L1 + R1 once, saved; deleted afterwards, it stays deleted.
    func testAnOlderConfigurationGetsTheAidaShortcutOnce() throws {
        let kept = (Assets.shared, Configuration.live, ConfigurationStore.writer)
        let folder = try ConfigFixture.directory()   // written to: on a Mac the temporary folder lies behind a link, which is refused
        defer { (Assets.shared, Configuration.live, ConfigurationStore.writer) = kept; try? FileManager.default.removeItem(at: folder) }
        let path = Paths.standardized(folder.path) + "/config.json", chord = Bindings.Trigger("chord:l1+r1")!
        func launch(_ body: String?) throws -> Configuration {
            if let body { try Data("{\"schemaVersion\":1,\"triggers\":{\(body)}}".utf8).write(to: URL(fileURLWithPath: path)) }
            let found = Configuration.resolve(arguments: ["--config", path])
            XCTAssertEqual(found.diagnostics, [])
            return AppSettings.open(found, arguments: ["--config", path], writer: "test", local: LocalStore(), secrets: SecretSettings(FakeSecretStore(), say: { XCTFail($0) }), move: .absent(because: "a test"), say: { XCTFail($0) }).store.current
        }
        XCTAssertEqual(try launch("\"double:r1\":\"memo_record\"").triggers[chord], .aida_toggle)
        XCTAssertEqual(try Configuration.validated(Data(contentsOf: URL(fileURLWithPath: path))).triggers[chord], .aida_toggle, "it is in the file")
        XCTAssertEqual(try launch(nil).triggers[chord], .aida_toggle)
        XCTAssertNil(try launch("\"double:r1\":\"memo_record\"").triggers[chord], "deleted: not given again")
    }
}

/// The whole application on fakes: what is made and joined, what the first start shows, and what quitting lets go of.
final class AppRunTests: XCTestCase {
    private final class Window: AppWindowSurface {
        let name: String, note: (String) -> Void
        init(_ name: String, _ note: @escaping (String) -> Void) { self.name = name; self.note = note }
        func show() { note(name) }
        func hide() { note(name + " away") }
        func focus() {}
        func hint(_ text: String) {}
        func call(_ function: String, _ argument: Any?) {}
        var visible: Bool { true }
        var focused: Bool { true }
        var inFront: Bool { false }
        func load() { note(name) }
        func messaging(_ enabled: Bool) {}
        func activity(_ active: Bool, generation: Int, completion: @escaping (Bool) -> Void) { completion(true) }
        func fail() {}
        func send(_ data: Data, completion: @escaping () -> Void) { completion() }
        func minimize() {}
    }
    private final class Sound: MicrophoneFeed, MemoPlaying, Transcriber {
        var name: String?
        var status: Any { [String: Any]() }
        var running: Bool { true }
        func start() throws {}
        func stop() {}
        func play(_ audio: URL, name: String) throws {}
        func setRate(_ rate: Float) {}
        func pause() {}
        func seek(_ seconds: Double) {}
        func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) {}
    }
    private final class File: ConfigFileSource {
        let note: (String) -> Void
        init(_ note: @escaping (String) -> Void) { self.note = note }
        func start(_ changed: @escaping () -> Void) { note("watch") }
        func stop() { note("unwatch") }
    }

    func testFromLaunchToQuit() throws {
        try exerciseLaunch(preferMainWindow: false)
    }

    func testXboxLaunchAndPointerPracticeWithMainWindowStillFront() throws {
        try exerciseLaunch(preferMainWindow: true)
    }

    private func exerciseLaunch(preferMainWindow: Bool) throws {
        let rig = PadRig(), folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-run-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("page".utf8).write(to: folder.appendingPathComponent("index.html"))
        defer { rig.close(); PageBridge.guide = nil; try? FileManager.default.removeItem(at: folder) }
        AgentPickService.shared.stillnessGuard = AgentStillnessGuard(environment: .init(observe: { _ in {} }, now: { 0 }, every: { _, _ in {} }, emit: { _ in }, log: { _ in }, isAgentActive: { false }))
        var did: [String] = [], drawn: TrayContent?
        let note: (String) -> Void = { did.append($0) }
        let lock = MicrophoneLock(audio: .init(devices: { [] }, defaultInput: { nil }, setDefaultInput: { _ in 0 }, listen: { _, _ in }))
        let page = PageParts(permissions: { [:] }, permissionPane: { _ in nil }, firstRun: .absent(because: "a test"), version: "7", applications: { [] }, openFile: { nil },
                             saveFile: { _, _ in false }, openLogs: { true }, copyDiagnostics: { true }, relaunch: { false },
                             notes: .init(dropped: { [] }, chosen: { [] }, folder: { nil }, program: { nil }, reveal: { _ in false }, open: { _ in false }), microphoneLock: lock,
                             audioHelper: .absent(because: "a test"), firewall: .absent(because: "a test"), browsers: .none(), reported: [:])
        let work = WorkParts(
            notes: .init(microphone: { _, _ in Sound() }, player: { Sound() }, transcriber: { Sound() }, encoder: .absent(because: "a test"), tracker: { _, _, _, _, _ in },
                         agents: { MemoTidyAgents(home: folder, codexHome: nil, skillState: { _ in nil }, dsctl: nil, log: { _ in }) }, launch: { _, _, _, _ in nil }, start: { _, _, _, _ in .init {} }),
            clips: .init(pick: { [] }, dropped: { [] }, outputs: { [] }, play: { _, _ in 0 }, stop: {}, microphone: { _, _ in Sound() }), coilSounds: .init(decode: { _ in ([], []) }, pick: { nil }, saveTo: { _ in nil }),
            wheelPictures: .init(pick: { nil }, app: { _ in nil }), setup: .init(), microphoneLock: lock, reminderVoices: { nil })
        work.wire()
        let pick = PickParts(
            apps: .init(front: { nil }, running: { [] }, activate: { _, _ in true }, activateHarder: .absent(because: "a test"), onFront: { _ in 0 }, onQuit: { _ in nil }, owner: { _ in nil }),
            input: .init(click: { _ in }, scroll: { _, _, _ in }, escape: {}, drag: .none, chord: { _ in }, type: { _ in }, paste: { _, _, done in done() }, copy: { _ in true },
                         clipboard: { CLIPickClipboard(text: "") }, release: {}, held: { [] }, onPerson: { _ in [] }),
            source: { AXSourceless() }, isBrowser: { _ in { _ in false } }, marks: { nil }, speech: { NoAgentSpeech() }, scrollSettles: 0,
            screen: .init(frames: { [] }, open: { true }, onLock: { _ in 0 }))
        let stores = WorkStores(local: LocalStore(), confirmed: ConfirmedValues(file: folder.appendingPathComponent("confirmed.json")), tidying: folder,
                                versions: MemoVersions(root: folder.appendingPathComponent("memo-versions", isDirectory: true)))
        stores.local.set(folder.path, forKey: "memoFolder")
        let windows = FakePageWindows()
        var visibility: ((Bool) -> Void)?
        let parts = ProgramParts(
            page: page, work: work, pick: pick, tools: ToolParts(browsers: .none(), microphoneLock: lock, screens: { [] }),
            menu: MenuParts(name: "Pad", version: nil, login: .init(state: { .off }, unavailable: { nil }, set: { _ in nil }, settings: {}, byInstaller: .absent(because: "a test")), openLogs: {}, more: .absent(because: "a test"),
                            notices: { [] }, show: { drawn = $0 }, quit: {}),
            guide: GuideParts(permissions: { [:] }, doubao: { false }, open: { _ in }, driver: .absent(because: "a test"), document: "", asked: .absent(because: "a test")),
            update: UpdateParts(current: nil, ending: ".dmg", folder: folder, fetch: { _, _, _ in false }, signed: { _, _, _ in false }, replace: { _ in false }),
            surface: { callbacks in visibility = callbacks.visibility; return Window("window", note) }, panels: {
                PanelParts(launchAida: { _, _, _, _, _ in nil }, windows: windows,
                           keyboard: .init(switchInput: { _ in false }, inputSource: { ("", false) }, caret: { nil }))
            }, watch: { _ in File(note) }, record: { _ in }, starting: { note("starting") }, letGo: { note("let go") })
        let store = ConfigurationStore(current: .shipped, path: folder.path + "/config.json")
        let run = AppRun(parts, session: rig.pad, settings: AppSettings(store: store, fresh: true, problem: nil), resources: AppResources(root: folder), stores: stores, say: { _ in })
        XCTAssertEqual(did, [], "nothing runs before everything is made"); XCTAssertEqual(windows.panels.map(\.page), ["memo-editor.html"])

        if preferMainWindow {
            stores.local.set("guide", "state", "on")
            stores.local.set("guide", "step", "speak")
        }
        run.start(usage: nil, budget: nil, background: true, preferMainWindow: preferMainWindow)
        XCTAssertEqual(did, ["starting", "watch"]); rig.clock.runDue()
        if preferMainWindow {
            defer { run.stop {} }
            XCTAssertTrue(did.contains("window"))
            XCTAssertEqual(windows.panels.map(\.page), ["memo-editor.html"])
            let guide = try XCTUnwrap(run.guide), runtime = rig.pad.connection
            let c = rig.desk.coordinator
            runtime.xboxConnected(true, transport: .usb)
            runtime.xboxInput(.init())
            visibility?(true)
            run.page.pad.windowReady = true
            rig.clock.advance(by: 0.05)
            XCTAssertEqual(c.padSurface(), .window)
            func tell(_ type: String, _ text: String = "") {
                guide.receive(["type":type, "text":text]) { _, error in XCTAssertNil(error) }
            }
            for (lesson, key) in [("move", "a"), ("right", "b")] {
                XCTAssertTrue(guide.practise(lesson))
                tell("ready")
                XCTAssertTrue(guide.practisingPointer)
                XCTAssertNil(c.padSurface())
                run.openAgain(); rig.clock.runDue()
                XCTAssertTrue(guide.practisingPointer)
                runtime.xboxInput(.init())
                let origin = rig.injector.pointerLocation
                runtime.xboxInput(.init(lx: 0.85))
                rig.clock.advance(by: 0.12)
                runtime.xboxInput(.init())
                XCTAssertNotEqual(rig.injector.pointerLocation, origin)
                runtime.xboxInput(.init(buttons: [key]))
                runtime.xboxInput(.init())
                rig.clock.advance(by: 0.35)
                XCTAssertTrue(guide.practisingPointer, "a button alone is not a successful hit")
                tell("cue", "tutorial-success")
                XCTAssertFalse(guide.practisingPointer)
                XCTAssertEqual(c.padSurface(), .window)
                tell("chapters")
                XCTAssertFalse(guide.visible)
            }
            let clicks = rig.injector.sent.compactMap { intent -> String? in
                guard case .button(let button, let down, _, _) = intent else { return nil }
                return button.rawValue + (down ? "+" : "-")
            }
            XCTAssertEqual(clicks, ["left+", "left-", "right+", "right-"])
            XCTAssertTrue(rig.injector.nothingHeld)
            XCTAssertEqual(stores.local.value("guide", "step") as? String, "speak")
            XCTAssertEqual(stores.local.value("guide", "state") as? String, "on")
            visibility?(false)
            return
        }
        XCTAssertEqual(did, ["starting", "watch"]); did = []
        XCTAssertEqual(windows.panels.map(\.page), ["memo-editor.html", "guide.html"]); XCTAssertTrue(windows.panels[1].focused, "someone new gets the guide, also when the system started it")
        run.openAgain(); rig.clock.runDue(); XCTAssertEqual(did, [], "started a second time: the guide stays in front, the window does not cover it")
        run.guide?.close(); did = []
        run.openAgain(); rig.clock.runDue(); XCTAssertFalse(did.isEmpty, "without the guide it is the window"); did = []

        let coordinator = rig.desk.coordinator
        XCTAssertEqual(windows.made.map(\.page), ["keyboard.html", "wheel.html"]); XCTAssertNotNil(coordinator.onWheel)
        coordinator.toggleAida(); XCTAssertEqual(windows.panels.map(\.page), ["memo-editor.html", "guide.html", "aida.html"]); XCTAssertTrue(coordinator.aidaOpen()); did = []
        let runtime = rig.pad.connection
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        runtime.xboxPaused(true)
        let xbox = L10n.t("app.xbox.state.status", ["state": ControllerTransport.bluetooth.label])
        XCTAssertEqual(drawn?.items.first?.title, L10n.t("app.appMenu.connectedVia.status", ["label": xbox]))
        XCTAssertEqual(drawn?.items.filter { $0.id == "unlock" }.count, 1)
        XCTAssertFalse(lock.controllerHasMicrophone())
        XCTAssertEqual(Lab.shared.transport(), ControllerTransport.bluetooth.rawValue)
        runtime.xboxResumeRequested = { [weak runtime] in runtime?.xboxPaused(false) }
        run.menu.choose("unlock")
        XCTAssertFalse(runtime.xboxIsPaused)
        runtime.xboxConnected(false)
        XCTAssertTrue(lock.controllerHasMicrophone())
        let before = drawn
        rig.plugIn(); XCTAssertNotEqual(drawn, before, "the menu follows the controller")
        XCTAssertTrue(drawn?.items.contains { $0.title == L10n.t("app.appMenu.connectedVia.status", ["label": ControllerTransport.usb.label]) } == true)

        var ended = 0
        run.stop { ended += 1 }; run.stop { ended += 1 }
        XCTAssertEqual(did, ["unwatch", "let go"]); XCTAssertEqual(ended, 1); XCTAssertTrue(rig.pad.connection.isStopped)
    }
}

/// The pages beside the main window, in windows that are not there.
final class FloatingPageTests: XCTestCase {
    func testThePageWearsTheThemeAndTheLanguageEachTimeItLoads() {
        let windows = FakePageWindows(), page = FloatingPage("wheel.html", size: CGSize(width: 10, height: 10), in: windows), window = windows.made[0]
        XCTAssertEqual(window.loads, [[AppWindowLanguage.script(asked: nil, locked: L10n.locked())]])
        ThemeHub.shared.current.map { _ in XCTAssertEqual(window.runs.count, 1) }
        window.runs = []; window.loaded()
        XCTAssertEqual(window.runs, ThemeHub.shared.current.flatMap(PageCall.wear).map { [$0] } ?? [])
        window.runs = []; page.call("window.f", ["a": 1]); page.call("window.g", nil)
        XCTAssertEqual(window.runs, ["window.f(...[{\"a\":1}])", "window.g()"])
    }
    func testTheWheelStandsOnThePointerAndWholeOnItsScreen() throws {
        let screens = FakeScreens([Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), isPrimary: true),
                                   Screen(id: 2, frame: CGRect(x: 1920, y: -200, width: 3840, height: 2160), unitsPerPoint: 2)])
        func at(_ position: Configuration.Wheels.Position, _ pointer: CGPoint?) -> CGRect? { WheelPage.place(position, pointer: pointer, screens: screens)?.0 }
        XCTAssertEqual(at(.cursor, CGPoint(x: 900, y: 500)), CGRect(x: 640, y: 240, width: 520, height: 520))
        XCTAssertEqual(at(.cursor, CGPoint(x: 5, y: 1075)), CGRect(x: 0, y: 560, width: 520, height: 520))
        XCTAssertEqual(at(.center, CGPoint(x: 5, y: 5)), CGRect(x: 700, y: 280, width: 520, height: 520))
        XCTAssertEqual(at(.cursor, CGPoint(x: 1921, y: -199)), CGRect(x: 1920, y: -200, width: 1040, height: 1040), "as large on a screen with finer pixels")
        XCTAssertEqual(WheelPage.place(.center, pointer: CGPoint(x: 2000, y: 0), screens: screens)?.1, 2)
        XCTAssertEqual(at(.cursor, nil), CGRect(x: 700, y: 280, width: 520, height: 520))
        XCTAssertNil(WheelPage.place(.center, pointer: nil, screens: FakeScreens([])))
    }
    func testTheKeyboardStandsUnderTheCaretAndFades() throws {
        let clock = VirtualLoop(), was = (AppEngine.clock, AppEngine.loop); AppEngine.clock = clock; AppEngine.loop = clock; defer { (AppEngine.clock, AppEngine.loop) = was }
        let windows = FakePageWindows(), keyboard = KeyboardPage(in: windows), window = windows.made[0]
        // A screen with two pixels in a point: 1920 by 1080 points, y up from its bottom left.
        windows.screens = FakeScreens([Screen(id: 7, frame: CGRect(x: 0, y: 0, width: 3840, height: 2160), unitsPerPoint: 2, isPrimary: true)])
        let size = keyboard.size, at = keyboard.place(size, caret: CGRect(x: 1920, y: 400, width: 2, height: 40))
        XCTAssertTrue(at.byField)
        XCTAssertEqual(at.origin, PadKeyboardFrame.place(size, anchor: CGRect(x: 960, y: 200, width: 1, height: 20), screens: [(CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 1920, height: 1080))], primaryHeight: 1080).origin)
        XCTAssertEqual(keyboard.screen(of: CGRect(origin: at.origin, size: size))?.key, "7@3840x2160")

        keyboard.show(at: at.origin)
        XCTAssertTrue(window.visible); XCTAssertEqual(window.alpha, 0); XCTAssertEqual(window.scale, 2)
        XCTAssertEqual(window.frame, CGRect(x: at.origin.x * 2, y: (1080 - at.origin.y - size.height) * 2, width: size.width * 2, height: size.height * 2))
        window.follow(0.05); XCTAssertGreaterThan(window.alpha, 0.5); XCTAssertLessThan(window.alpha, 1)
        window.follow(1); XCTAssertEqual(window.alpha, 1)

        // A glide is overtaken by the next one from where it is, and closing it waits for the fade.
        let there = CGPoint(x: at.origin.x + 100, y: at.origin.y)
        keyboard.move(to: there, animated: true); XCTAssertEqual(window.frame.minX, at.origin.x * 2)
        window.follow(1); XCTAssertEqual(window.frame.minX, there.x * 2); XCTAssertEqual(keyboard.origin, there)
        keyboard.hide(); window.follow(0.05); XCTAssertTrue(window.visible)
        keyboard.show(at: there); window.follow(1); XCTAssertTrue(window.visible, "opened again while it faded"); XCTAssertEqual(window.alpha, 1)
        keyboard.hide(); window.follow(1); XCTAssertFalse(window.visible)

        // The page answers a step; one that is not there answers nothing.
        window.answers = { $0.contains("move(...[\"right\"])") ? Data(#"{"code":3,"pan":0.5}"#.utf8) : nil }
        var step: PadKeyboardStep?
        keyboard.move(.right) { step = $0 }; XCTAssertEqual(step?.code, 3); XCTAssertEqual(step?.pan, 0.5)
        keyboard.home { step = $0 }; XCTAssertNil(step)

        // The page started over while it was open: it shows what it showed. Closed, it is told nothing.
        window.runs = []; window.loaded(); XCTAssertFalse(window.runs.contains { $0.contains("__dsKeyboard") })
        keyboard.update(PadKeyboardLook(open: true, shift: true)); window.runs = []; window.loaded()
        XCTAssertEqual(window.runs.filter { $0.contains("__dsKeyboard") }.count, 2); XCTAssertTrue(window.runs.last?.contains("focus(...[3])") == true)

        // The screen it fades on is taken away: no more beats, and it goes all the same.
        keyboard.show(at: there); window.follow(1); keyboard.hide()
        clock.advance(by: 1); XCTAssertFalse(window.visible); XCTAssertEqual(window.alpha, 0)
        keyboard.show(at: there); clock.advance(by: 1); XCTAssertTrue(window.visible)
        window.follow(1); XCTAssertTrue(window.visible); XCTAssertEqual(window.alpha, 1)
    }
    func testTheEasingCurve() {
        XCTAssertEqual(ThemeCurve.ease(-1), 0); XCTAssertEqual(ThemeCurve.ease(2), 1)
        XCTAssertEqual(ThemeCurve.bezier([0, 0, 1, 1], 0.3), 0.3, accuracy: 1e-5)
        XCTAssertGreaterThan(ThemeCurve.ease(0.3), 0.6, "fast at first")
    }
    /// The microphone notice: made when there is something to say, over the program in front without taking its keyboard, gone after.
    func testTheMicrophoneNoticeStandsAboveThePointerAndAsksItsPageWhatWasPressed() throws {
        let clock = VirtualLoop(), was = (AppEngine.clock, AppEngine.loop); AppEngine.clock = clock; AppEngine.loop = clock; defer { (AppEngine.clock, AppEngine.loop) = was }
        let windows = FakePageWindows(), page = MicrophoneNoticePage(in: windows)
        windows.screens = FakeScreens([Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 3840, height: 2160), visibleFrame: CGRect(x: 0, y: 60, width: 3840, height: 2000), unitsPerPoint: 2, isPrimary: true)])
        var quiet = 0
        page.quiet = { quiet += 1 }
        windows.pointer = CGPoint(x: 1000, y: 900)
        XCTAssertTrue(windows.made.isEmpty)
        page.show("Mac", "Pad")
        let window = try XCTUnwrap(windows.made.first)
        XCTAssertEqual(window.page, "microphone.html"); XCTAssertFalse(window.visible, "not before its page is there"); XCTAssertTrue(windows.panels.isEmpty)
        window.loaded()
        XCTAssertTrue(window.visible); XCTAssertEqual(window.frame, CGRect(x: 560, y: 756, width: 880, height: 104)); XCTAssertEqual(window.scale, 2)
        XCTAssertTrue(window.runs.contains { $0.contains("__dsMicrophone?.show") && $0.contains("Mac") && $0.contains("Pad") })
        window.follow(1); XCTAssertEqual(window.alpha, 1)
        let pressed = try XCTUnwrap(window.pressed)
        window.answers = { $0.contains("press") ? Data("false".utf8) : nil }; pressed(CGPoint(x: 20, y: 30)); XCTAssertEqual(quiet, 0)
        window.answers = { $0.contains("press(...[400,30])") ? Data("true".utf8) : nil }; pressed(CGPoint(x: 400, y: 30)); XCTAssertEqual(quiet, 1)
        page.hide(); window.follow(1)
        XCTAssertFalse(window.visible); XCTAssertTrue(window.closed)
        windows.pointer = CGPoint(x: 10, y: 180)
        XCTAssertEqual(MicrophoneNoticePage.place(windows)?.0, CGRect(x: 0, y: 220, width: 880, height: 104), "under the pointer with no room above, whole on the screen")
        page.show("Mac", "Pad"); page.hide()
        XCTAssertEqual(windows.made.count, 2); XCTAssertTrue(windows.made[1].closed, "put away before it was seen")
    }
    /// The loadout, the keyboard, Snap Memo, AIDA and the guide: another program in front, and all that are seen come in front of it
    /// again, the ones that are only looked at over the ones the user works in.
    func testEveryFloatingWindowStaysInFrontTheSameWay() throws {
        let clock = VirtualLoop(), was = (AppEngine.clock, AppEngine.loop); AppEngine.clock = clock; AppEngine.loop = clock; defer { (AppEngine.clock, AppEngine.loop) = was }
        let windows = FakePageWindows(), local = LocalStore()
        windows.screens = FakeScreens([Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 3840, height: 2160), visibleFrame: CGRect(x: 0, y: 0, width: 3840, height: 2080), unitsPerPoint: 2, isPrimary: true)])
        PageFront.shared.follow(windows)
        let wheel = FloatingPage("wheel.html", size: CGSize(width: 10, height: 10), in: windows), keyboard = KeyboardPage(in: windows)
        let note = NotePage(in: windows, local: local), aida = AidaPage(in: windows, local: local), guide = GuidePage(in: windows, local: local)
        wheel.window.show(); keyboard.show(at: .zero); note.show(); aida.show(); guide.show()
        let over = windows.made, under: [FakePageWindow] = windows.panels
        XCTAssertEqual(over.count, 2); XCTAssertEqual(under.count, 3)
        func inOrder(_ line: UInt = #line) {
            XCTAssertTrue((over + under).allSatisfy(\.visible), line: line)
            XCTAssertLessThan(under.map(\.risen).max()!, over.map(\.risen).min()!, "the keyboard types into AIDA", line: line)
        }
        inOrder()
        // The system puts the one that took the keyboard in front a moment later: all of them once more.
        for _ in PageFront.settling {
            let first = (over + under).map(\.risen).max()!
            clock.advance(by: 0.15)
            XCTAssertGreaterThan((over + under).map(\.risen).min()!, first); inOrder()
        }
        for wait in [0, PageFront.later] {   // at once, and when it has filled the screen
            let before = (over + under).map(\.risen).max()!
            if wait == 0 { windows.fronts.forEach { $0() } } else { clock.advance(by: wait) }
            XCTAssertGreaterThan((over + under).map(\.risen).min()!, before); inOrder()
        }
        // Away is away.
        wheel.window.hide(); let last = over[0].risen
        windows.fronts.forEach { $0() }
        XCTAssertFalse(over[0].visible); XCTAssertEqual(over[0].risen, last)
    }
    /// The guide's window: at the right the first time, kept on its screen, and where the user left it the next time.
    func testAPanelOpensWhereItWasLeft() throws {
        let windows = FakePageWindows(), local = LocalStore()
        windows.screens = FakeScreens([Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 3840, height: 2160), visibleFrame: CGRect(x: 0, y: 0, width: 3840, height: 2080), unitsPerPoint: 2, isPrimary: true)])
        let spec = PagePanelSpec(page: "guide.html", title: "T", size: CGSize(width: 400, height: 600), solid: [CGRect(x: 20, y: 100, width: 360, height: 480)], handle: .zero)
        func open(side: PanelPage.Spec.Side = .right(24)) -> (PanelPage, FakePagePanel) { let page = PanelPage(.init(spec, key: "guidePlace", side: side), in: windows, local: local); page.show(); return (page, windows.panels.last!) }
        XCTAssertEqual(open(side: .corner).1.frame, CGRect(x: 3040, y: 880, width: 800, height: 1200))
        let (page, window) = open()
        XCTAssertEqual(window.frame, CGRect(x: 2992, y: 440, width: 800, height: 1200)); XCTAssertEqual(window.scale, 2); XCTAssertTrue(page.focused)

        // Right and up, in points; its body stops at the side, the clear margin round it goes past.
        XCTAssertFalse(page.move(x: -10, y: 20)); XCTAssertEqual(window.frame.origin, CGPoint(x: 2972, y: 400))
        XCTAssertTrue(page.move(x: 5000, y: 0)); XCTAssertEqual(window.frame.minX, 3840 - 760)
        page.placed(); XCTAssertEqual(local.string(forKey: "guidePlace"), "3080,400")
        window.events.moved(CGRect(x: 100, y: 50, width: 800, height: 1200)); XCTAssertEqual(local.string(forKey: "guidePlace"), "100,50")
        XCTAssertEqual(open().1.frame, CGRect(x: 100, y: 50, width: 800, height: 1200))
        // The screen it was on is gone.
        local.set("9000,50", forKey: "guidePlace"); XCTAssertEqual(open().1.frame.minX, 2992)
        XCTAssertNil(PanelPage.corner("1")); XCTAssertNil(PanelPage.corner(nil)); XCTAssertEqual(PanelPage.corner("-20,7"), CGPoint(x: -20, y: 7))

        // The page's process went: its flow hears of it before the page is started again.
        var said: [String] = []
        page.startedOver = { said.append("over \(window.loads.count)") }; page.asked = { said.append("close") }
        page.heard = { message, reply in said.append(message["type"] as? String ?? ""); reply(1, nil) }
        window.events.ended(); XCTAssertEqual(window.loads.count, 2)
        window.events.message(["type": "ready"]) { value, _ in XCTAssertEqual(value as? Int, 1) }; window.events.closing()
        XCTAssertEqual(said, ["over 1", "ready", "close"])
    }
    /// The note panel: there from the start, at the side each time, as large as it was left, and it never lets its page go.
    func testTheNotePanelIsACardAtTheSide() throws {
        let clock = VirtualLoop(), was = (AppEngine.clock, AppEngine.loop); AppEngine.clock = clock; AppEngine.loop = clock; defer { (AppEngine.clock, AppEngine.loop) = was }
        let windows = FakePageWindows(), local = LocalStore()
        windows.screens = FakeScreens([Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 3840, height: 2160), visibleFrame: CGRect(x: 0, y: 0, width: 3840, height: 2080), unitsPerPoint: 2, isPrimary: true)])
        let note = NotePage(in: windows, local: local), window = try XCTUnwrap(windows.panels.first)
        XCTAssertEqual(window.loads.count, 1); XCTAssertFalse(note.visible); XCTAssertNotNil(window.ground)
        note.show(); XCTAssertTrue(note.visible); XCTAssertEqual(window.frame, CGRect(x: 3840 - 880 - 32, y: 480, width: 880, height: 1120))
        window.events.moved(CGRect(x: 200, y: 100, width: 1000, height: 1200)); note.hide(); clock.advance(by: PanelPage.rest * 2); XCTAssertFalse(window.empty)
        note.show(); XCTAssertEqual(window.frame, CGRect(x: 3840 - 1000 - 32, y: 440, width: 1000, height: 1200))
        // What it says under the page is said again to a page that starts over; one that went while away is there again at once.
        note.hint("听写中"); note.hide(); window.runs = []; window.events.ended(); XCTAssertEqual(window.loads.count, 2)
        window.events.message(["type": "ready"]) { _, _ in }; XCTAssertTrue(window.runs.contains { $0.contains("hint") && $0.contains("听写中") })
    }
    /// AIDA goes the way of its page: up, down past the edge and cut there, and the keyboard is the app's from the start.
    func testAidaLeapsAndDivesAndBecomesTheStrip() throws {
        let clock = VirtualLoop(), was = (AppEngine.clock, AppEngine.loop); AppEngine.clock = clock; AppEngine.loop = clock; defer { (AppEngine.clock, AppEngine.loop) = was }
        let windows = FakePageWindows()
        windows.screens = FakeScreens([Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 3840, height: 2160), visibleFrame: CGRect(x: 0, y: 0, width: 3840, height: 2080), unitsPerPoint: 2, isPrimary: true)])
        let aida = AidaPage(in: windows, local: LocalStore())
        XCTAssertNil(aida.hide(), "not open")
        aida.show()
        let window = try XCTUnwrap(windows.panels.last), home = CGRect(x: 3840 - 816, y: 2080 - 1368, width: 816, height: 1368)
        XCTAssertEqual(window.frame, home); XCTAssertTrue(aida.keyboard)
        let dive = try XCTUnwrap(aida.hide()), whole = AidaExit.time(toFall: (2160 - home.minY) / 2)
        XCTAssertFalse(aida.keyboard); XCTAssertTrue(window.passing); XCTAssertTrue(window.visible); XCTAssertLessThan(dive, whole)
        window.follow(AidaExit.jump + AidaExit.rise); XCTAssertEqual(window.frame.minY, home.minY - 200, accuracy: 1e-6); XCTAssertEqual(window.frame.height, home.height)
        window.follow(dive); XCTAssertEqual(window.frame.maxY, 2160, accuracy: 1e-6); XCTAssertEqual(window.frame.minY, 2160 - 120, accuracy: 1e-6)
        window.follow(whole + 0.01); XCTAssertFalse(window.visible); XCTAssertEqual(window.frame, home)

        // Called again on its way down, it is back in its place.
        aida.show(); _ = aida.hide(); window.follow(0.5); aida.show()
        XCTAssertEqual(window.frame, home); XCTAssertTrue(window.visible); XCTAssertTrue(aida.keyboard); clock.advance(by: 5); XCTAssertTrue(window.visible)

        // Into the strip, whose place is the shell's in the window's bottom left corner, and back out of it.
        aida.fold(true); XCTAssertTrue(window.passing); XCTAssertTrue(window.runs.last?.contains("fold") == true)
        let time = ThemeScale.Motion.page / 1000
        window.follow(time * 0.9999)
        XCTAssertEqual(window.frame.minX + 24 * 2, 24 * 2, accuracy: 1); XCTAssertEqual(window.frame.maxY - 28 * 2, 2080 - 24 * 2, accuracy: 1)
        window.follow(1); XCTAssertFalse(window.visible)
        clock.advance(by: PanelPage.rest * 2); XCTAssertFalse(window.empty, "it comes back by itself")
        aida.fold(false); XCTAssertTrue(window.visible); XCTAssertEqual(window.frame.minX, 0, accuracy: 1); XCTAssertTrue(aida.keyboard)
        window.follow(1); XCTAssertEqual(window.frame, home)

        windows.reduceMotion = true
        XCTAssertNil(aida.hide()); XCTAssertFalse(window.visible)
        aida.show(); aida.fold(true); XCTAssertFalse(window.visible); aida.fold(false); XCTAssertTrue(window.visible); XCTAssertEqual(window.frame, home)
    }
    /// Away for a while its page is let go of, with what was typed and not sent kept for the next one.
    func testAPageLongAwayIsLetGoOf() throws {
        let clock = VirtualLoop(), was = (AppEngine.clock, AppEngine.loop); AppEngine.clock = clock; AppEngine.loop = clock; defer { (AppEngine.clock, AppEngine.loop) = was }
        let windows = FakePageWindows(), spec = PagePanelSpec(page: "aida.html", title: "T", size: CGSize(width: 400, height: 600), solid: [CGRect(x: 0, y: 0, width: 400, height: 600)], handle: .zero)
        let page = PanelPage(.init(spec, key: "aidaPlace", side: .corner, kept: ("draft()", "restore")), in: windows, local: LocalStore())
        var over = 0
        page.startedOver = { over += 1 }; page.heard = { $1(nil, nil) }
        page.show(); let window = try XCTUnwrap(windows.panels.last); window.answers = { $0 == "draft()" ? Data(#""half a""#.utf8) : nil }
        page.hide(); clock.advance(by: PanelPage.rest - 1); page.show(); clock.advance(by: 5); XCTAssertFalse(window.empty)
        page.hide(); clock.advance(by: PanelPage.rest + 1); XCTAssertTrue(window.empty); XCTAssertEqual(over, 1)
        page.show(); XCTAssertFalse(window.empty); XCTAssertEqual(window.loads.count, 2); XCTAssertEqual(windows.panels.count, 1)
        window.runs = []; window.events.message(["type": "ready"]) { _, _ in }; XCTAssertEqual(window.runs, [PageCall.script("restore", "half a")])
        window.runs = []; window.events.message(["type": "ready"]) { _, _ in }; XCTAssertEqual(window.runs, [])
        // Its process ends while nobody sees it: it waits until it is wanted.
        page.hide(); window.events.ended(); XCTAssertTrue(window.empty); XCTAssertEqual(over, 2); XCTAssertEqual(window.loads.count, 2)
    }
}
