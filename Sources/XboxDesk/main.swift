import AppKit
import PlatformXboxMac
import PAL

// Process-level routing happens before any original application object can exist.
if CommandLine.arguments.contains("--probe") {
    let observer = XboxControllerBackend()
    var edges = 0
    let start = ProcessInfo.processInfo.systemUptime
    var stopDown = false
    var overlaps = 0
    var travel = [Double](repeating: 0, count: 4)
    var seen = Set<String>()
    observer.onStatus = { family, state, link in print("family=\(family) state=\(state) link=\(link)") }
    observer.onSample = { sample in
        edges += 1
        let chord = sample.buttons.isSuperset(of: ["view", "menu"])
        if chord && !stopDown { overlaps += 1 }
        stopDown = chord
        seen.formUnion(sample.buttons)
        let axes = [hypot(sample.lx, sample.ly), hypot(sample.rx, sample.ry), sample.lt, sample.rt]
        travel = zip(travel, axes).map(max)
        if CommandLine.arguments.contains("--live") {
            print(Int((ProcessInfo.processInfo.systemUptime - start) * 1000), sample.buttons.sorted(), sample.lx, sample.ly, sample.rx, sample.ry, sample.lt, sample.rt)
        }
    }
    observer.start()
    RunLoop.main.run(until: Date().addingTimeInterval(CommandLine.arguments.contains("--live") ? 120 : 2))
    observer.onStatus = { _,_,_ in }
    print("hapticLocalities", observer.hapticLocalities)
    print("buttons", seen.sorted(), "maxLS_RS_LT_RT", travel, "stopOverlaps", overlaps)
    observer.stop()
    print("samples=\(edges)")
    exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var dashboard: Dashboard?
    private var wiring: ControllerWiring?
    private var item: NSStatusItem?
    private let smoke = CommandLine.arguments.contains("--smoke")

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let page = Bundle.main.url(forResource: "xbox", withExtension: "html", subdirectory: "ui") else {
            print("Launch the bundled Xbox Desk.app or use --probe")
            exit(2)
        }
        if !smoke, let id = Bundle.main.bundleIdentifier,
           let prior = NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                   !$0.isTerminated && $0.activationPolicy == .regular }) {
            prior.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        let dashboard = Dashboard(page: page)
        self.dashboard = dashboard
        if smoke {
            if CommandLine.arguments.contains("--host") {
                // Exercise real lifecycle and telemetry in a non-key window.
                // No UI actions can grant output or prompt for permissions.
                let host = ControllerWiring(dashboard)
                self.wiring = host
                host.start()
            }
            dashboard.window.orderBack(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                self.wiring?.finish()
                dashboard.smoke()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(3) }
            return
        }
        let wiring = ControllerWiring(dashboard)
        self.wiring = wiring
        let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        bar.button?.image = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: Copy["title"])
        let menu = NSMenu()
        menu.addItem(withTitle: Copy["show"], action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: Copy["pause"], action: #selector(pause), keyEquivalent: "").target = self
        menu.addItem(withTitle: Copy["quit"], action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        bar.button?.imagePosition = .imageLeading
        wiring.statusChanged = { [weak bar] text in bar?.button?.title = text }
        bar.menu = menu
        item = bar
        let main = NSMenu()
        let app = NSMenuItem()
        main.addItem(app)
        app.submenu = menu.copy() as? NSMenu
        NSApp.mainMenu = main
        wiring.languageChanged = { [weak bar, weak app] in
            bar?.button?.image?.accessibilityDescription = Copy["title"]
            for target in [bar?.menu, app?.submenu] {
                for (index, key) in ["show","pause","quit"].enumerated() {
                    target?.item(at: index)?.title = Copy[key]
                }
            }
        }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(focus), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            nc.addObserver(self, selector: #selector(sleep), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            nc.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(sleep), name: .init("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(wake), name: .init("com.apple.screenIsUnlocked"), object: nil)
        wiring.start()
        dashboard.show()
    }
    @objc func show() { dashboard?.show() }
    @objc func pause() { wiring?.pause() }
    @objc func sleep() { wiring?.sleep() }
    @objc func wake() { wiring?.wake() }
    @objc func focus() { wiring?.focusChanged() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { wiring?.finish() }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.setActivationPolicy(CommandLine.arguments.contains("--smoke") ? .accessory : .regular)
application.delegate = delegate
application.run()
