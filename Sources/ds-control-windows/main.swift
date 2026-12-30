// DS Control on Windows: the composition root (XP-201). It makes the platform, hands it
// to the runtime, and runs the interface thread's message loop; the engine has a thread of its own.
//
// So far: the controller drives the pointer, the keyboard and the windows, with its lights, triggers and coils
// (WindowsDesk), as config.json says; the main window (WindowsPage) shows and changes that; an icon in the notification
// area opens it and quits. The rest arrives with XP-208 to XP-211.
import DSApp
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore
import PlatformWindows
import WindowsDesk
import WinSDK

WindowsKeyWatch.watchIfAsked()
guard WindowsRelaunch.waitForPrevious() else { exit(14) }
// Started with the session beside one that is there already: nobody asked to see anything.
guard let instance = WindowsSingleInstance() else { exit(CommandLine.arguments.contains("--background") ? 0 : WindowsSingleInstance.askRunningToOpen() ? 0 : 13) }
let engine = WindowsEngineLoop()
guard let interface = WindowsInterface() else { exit(10) }
AppEngine.loop = engine
AppEngine.clock = WindowsEngineClock()
guard engine.start() else { exit(11) }
// The packaged program has nobody to print to; a build started from a terminal has.
let run = WindowsRun()
// XP-312: `--usage-report` and the like answer and end here; otherwise the usage log of this run.
let usage = WindowsUsage.options(arguments: Configuration.launchArguments, logs: run.logs)
if let code = usage.exit { exit(code) }
if WindowsProgram.version != nil { run.begin(changed: { engine.post { app?.menu.update() } }) }

let tray = WindowsTray(interface: interface, engine: engine)
let name = "DS Control"
/// The icon first: one whose window is gone stays in the notification area until the pointer passes over it.
func quit() {
    tray.remove()
    interface.quit()
}
func openWindow() { engine.post { app?.page.window.show() } }
tray.onOpen = openWindow
tray.onAction = { app?.menu.choose($0) }
interface.onOpen = { engine.post { app?.openAgain() } }
interface.onQuit = { sessionEnding in
    // At the end of a session the process may be gone when this returns, so the icon goes now.
    if sessionEnding { tray.removeNow(); run.end() } else { quit() }
}

// Whatever is pressed is let go of whenever this session is no longer the one in front, and when this program is gone.
let screens = WindowsScreens(interface: interface, engine: engine)
let session = WindowsSession(interface: interface, engine: engine)
let apps = WindowsApps(interface: interface, engine: engine)
let keyWatch = WindowsKeyWatch(engine: engine)
keyWatch?.start()
let injector = WindowsInjector(engine: engine, screens: screens, session: session, watch: keyWatch)
let sessionEvents = session.subscribe { event in
    switch event {
    case .locked, .switchedAway, .willSleep, .willQuit: injector.releaseAll()
    default: break
    }
}

// The interface's files lie beside the program; `--ui <folder>` takes them from elsewhere (development).
let resources = AppResources(root: URL(fileURLWithPath: CommandLine.arguments.firstIndex(of: "--ui").flatMap { CommandLine.arguments.dropFirst($0 + 1).first }
                                           ?? (WindowsProgram.path as NSString).deletingLastPathComponent + "/ui", isDirectory: true))
let version = WindowsProgram.version ?? "dev"
let browser = WindowsWebEnvironment(interface: interface, folder: AppFolders.data() + "/WebView2", scheme: "dscontrol", origin: "dscontrol://app",
                                    language: { L10n.language })
/// On the engine, like everything they hold.
nonisolated(unsafe) var app: AppRun?, desk: WindowsDesk?, surface: WindowsAppWindow?, marks: MarksPage?
engine.post {
    let settings = AppSettings.open(Configuration.startup, arguments: Configuration.launchArguments, writer: version, local: .shared, secrets: SecretSettings(WindowsSecretStore(), say: { print($0) }),
                                    move: .absent(because: "no version kept its settings elsewhere on Windows"), say: { print($0) })
    // The controller of the other computer, while it drives this one, is one more device (XP-307).
    let hid = HIDConnection(system: .combined(.live(), Handoff.shared.pad.system))
    let made = WindowsDesk(engine: engine, clock: AppEngine.clock, hid: hid, injector: injector, screens: screens, session: session, apps: apps,
                           configuration: settings.store.current, tell: { print("⚠️ \($0)：\($1)"); tray.say($0, $1) })
    desk = made
    WindowsVoiceDriver.use(desk: made)
    // PICK-EGO: what the Agent does in other programs' windows is shown on the screen; without the pages that show it nothing is done.
    let windows = WindowsPageWindows(engine: engine, environment: browser, resources: resources, screens: screens)
    if resources.available { marks = MarksPage(in: windows) }
    // A file panel belongs to the window it was asked for in.
    let panels = WindowsPanels(interface: interface, engine: engine) { WindowsPanelWindow.front ?? surface?.handle }
    let work = WindowsPage.work(apps: apps, panels: panels)
    work.wire()
    let whole = AppRun(ProgramParts(
        page: WindowsPage.page(version: version, apps: apps, run: run, clipboard: WindowsClipboard(interface: interface), panels: panels,
                               relaunch: { guard WindowsRelaunch().relaunchAfterExit() else { return false }; quit(); return true }),
        work: work, pick: WindowsPick(engine: engine, interface: interface, injector: injector, apps: apps, screens: screens, session: session)
            .parts(marks: marks, keyboard: made.desk.coordinator.keyboard),
        tools: ToolParts(browsers: .thisComputer, microphoneLock: WindowsPage.microphoneLock, screens: { screens.all.map(\.frame) }),
        menu: MenuParts(name: name, version: WindowsProgram.version, login: .thisComputer, openLogs: { WindowsPanels.reveal(run.logs) },
                        more: .absent(because: "there are no permissions to ask for from here"), notices: { run.notices }, show: { tray.show($0) }, quit: quit),
        guide: .thisComputer, update: .thisComputer, surface: { callbacks in
            let window = WindowsAppWindow(engine: engine, environment: browser, resources: resources, name: name)
            surface = window
            return AppWindowPage(window, name: name, callbacks: callbacks)
        }, panels: {
            PanelParts(launchAida: WindowsAida.launch,
                       windows: windows, keyboard: WindowsKeyboard().parts)
        }, watch: { PolledFileSource(path: $0) }, record: { print("window: \($0)") }, starting: {}, letGo: { made.stop(); injector.releaseAll() }),
        session: made.pad, settings: settings, resources: resources, stores: .app, say: { print($0) })
    app = whole
    // Opened by the user, not at sign-in (XP-211 starts it with --background).
    whole.start(usage: usage.options, budget: .init(dataBytes: 1_048_576), background: CommandLine.arguments.contains("--background"))
}

interface.run()
let stopped = DispatchSemaphore(value: 0)
engine.post { if let app { app.stop { stopped.signal() } } else { injector.releaseAll(); stopped.signal() } }
_ = stopped.wait(timeout: .now() + 3)
run.end()
exit(withExtendedLifetime(instance) { engine.stop() ? 0 : 12 })
