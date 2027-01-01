import AppKit
import PAL
import PlatformXboxMac

/// One Xbox session per DS Control application. The host owns the menu, the
/// application delegate and the decision about when to start controller input.
@MainActor
public final class XboxSession: NSObject {
    private enum State { case idle, running, finished }
    private var state = State.idle
    private let dashboard: Dashboard
    private let wiring: ControllerWiring

    package var testWiredGrips: ((UInt64) -> Bool)? {
        get { wiring.testWiredGrips }
        set { wiring.testWiredGrips = newValue }
    }
    package var releaseWiredGrips: () -> Void {
        get { wiring.releaseWiredGrips }
        set { wiring.releaseWiredGrips = newValue }
    }

    public var emergencyStopped: () -> Void {
        get { wiring.emergencyStopped }
        set { wiring.emergencyStopped = newValue }
    }

    public var returnToMain: () -> Void {
        get { dashboard.returnToMain }
        set { dashboard.returnToMain = newValue }
    }
    public var statusChanged: (String) -> Void {
        get { wiring.statusChanged }
        set { wiring.statusChanged = newValue }
    }

    /// The host may give a different controller priority. A blocked session
    /// cannot take ownership back until the user explicitly enables it again.
    public var outputBlocked: () -> Bool {
        get { wiring.outputBlocked }
        set { wiring.outputBlocked = newValue }
    }

    /// A read-only snapshot. No device identifiers, input, text or enable tokens.
    public var diagnostics: [String: Any] {
        var result = wiring.diagnostics
        result["pageReady"] = dashboard.ready
        result["windowVisible"] = isVisible
        return result
    }

    public var isVisible: Bool { dashboard.window.isVisible && !dashboard.window.isMiniaturized }

    private static var page: URL? {
        Bundle.main.url(forResource: "xbox", withExtension: "html", subdirectory: "ui")
    }

    public init?(title: String = ProcessInfo.processInfo.processName, localBuild: Bool = true) {
        guard let page = Self.page else { return nil }
        dashboard = Dashboard(page: page, title: title)
        wiring = ControllerWiring(dashboard, store: .installation(localBuild: localBuild))
        super.init()
    }

    public func start(show: Bool) {
        if state == .idle {
            state = .running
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
            NotificationCenter.default.addObserver(self, selector: #selector(terminating),
                                                    name: NSApplication.willTerminateNotification, object: nil)
            wiring.start()
        }
        if show { self.show() }
    }

    public func show() {
        guard state == .running else { return }
        dashboard.show()
        wiring.focusChanged()
    }

    public func pause() {
        guard state == .running else { return }
        wiring.pause()
    }

    public func finish() {
        guard state != .finished else { return }
        state = .finished
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        wiring.statusChanged = { _ in }
        wiring.finish()
        dashboard.finish()
    }

    @objc private func sleep(_ notification: Notification) { wiring.sleep() }
    @objc private func wake(_ notification: Notification) { wiring.wake() }
    @objc private func focus(_ notification: Notification) { wiring.focusChanged() }
    @objc private func terminating(_ notification: Notification) { finish() }

    /// Explicit, process-exclusive diagnostics. Run before the ordinary application
    /// bootstrap so neither path registers the other controller or requests access.
    public static func runDiagnosticsIfRequested(localBuild: Bool = true) {
        let arguments = CommandLine.arguments
        if arguments.contains("--xbox-probe") {
            probe(live: arguments.contains("--live"))
            exit(0)
        }
        guard arguments.contains("--xbox-smoke") else { return }
        guard let page else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.async {
            let dashboard = Dashboard(page: page)
            let host = arguments.contains("--host") ? ControllerWiring(dashboard, store: .installation(localBuild: localBuild)) : nil
            // The optional host can feed real status but can't receive an action.
            dashboard.received = { _, _ in }
            host?.start()
            dashboard.window.orderBack(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                host?.finish()
                dashboard.smoke()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(3) }
        app.run()
        exit(3)
    }

    private static func probe(live: Bool) {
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
            if live {
                print(Int((ProcessInfo.processInfo.systemUptime - start) * 1000), sample.buttons.sorted(), sample.lx, sample.ly, sample.rx, sample.ry, sample.lt, sample.rt)
            }
        }
        observer.start()
        RunLoop.main.run(until: Date().addingTimeInterval(live ? 120 : 2))
        observer.onStatus = { _,_,_ in }
        print("hapticLocalities", observer.hapticLocalities)
        print("buttons", seen.sorted(), "maxLS_RS_LT_RT", travel, "stopOverlaps", overlaps)
        observer.stop()
        print("samples=\(edges)")
    }
}
