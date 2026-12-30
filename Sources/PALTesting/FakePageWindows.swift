// The windows of the interface's floating pages for tests: nothing is shown, and what was asked of each is kept.
import Foundation
import PAL

public final class FakePageWindows: PageWindows {
    public var screens: any Screens = FakeScreens()
    public var pointer: CGPoint?, working: Screen?, reduceMotion = false
    public private(set) var panels: [FakePagePanel] = []
    public private(set) var made: [FakePageWindow] = []
    public init() {}
    /// Something else came in front.
    public private(set) var fronts: [() -> Void] = []
    public func onFront(_ changed: @escaping () -> Void) -> Any { fronts.append(changed); return fronts.count }
    public func overlay(_ page: String, size: CGSize, shadow: Bool, pressed: ((CGPoint) -> Void)?, loaded: @escaping () -> Void) -> any PageWindow {
        let window = FakePageWindow(page, size, loaded)
        window.pressed = pressed
        made.append(window)
        return window
    }
    public private(set) var groups: [FakePageGroup] = []
    public func group(_ page: String, part: String, _ events: PageGroupEvents) -> any PageGroup {
        let group = FakePageGroup(page, part, events)
        groups.append(group)
        return group
    }
    public func panel(_ spec: PagePanelSpec, _ events: PagePanelEvents) -> any PagePanel {
        let panel = FakePagePanel(spec, events)
        panels.append(panel)
        return panel
    }
}

public final class FakePagePanel: FakePageWindow, PagePanel {
    public let spec: PagePanelSpec, events: PagePanelEvents
    public private(set) var focused = false, passing = false
    init(_ spec: PagePanelSpec, _ events: PagePanelEvents) { self.spec = spec; self.events = events; super.init(spec.page, spec.size, events.loaded) }
    public override func appear() { super.appear(); focused = true; passing = false }
    public override func vanish() { super.vanish(); focused = false }
    public private(set) var ground: PageGround?, focuses = 0
    public func focus() { focuses += 1 }
    public func dress(_ ground: PageGround) { self.ground = ground }
    public func handBack() { focused = false; passing = true }
}

public final class FakePageGroup: PageGroup {
    public let page: String, part: String, events: PageGroupEvents
    public private(set) var windows: [String: FakePageWindow] = [:], loads: [[String]] = [], runs: [String] = [], empty = true, closed = false
    /// What a script answers, as JSON.
    public var answers: (String) -> Data? = { _ in nil }
    /// Its windows as they lie, the lowest first.
    public private(set) var stack: [String] = []
    init(_ page: String, _ part: String, _ events: PageGroupEvents) { self.page = page; self.part = part; self.events = events }
    public func load(_ scripts: [String], parts windows: [String]) {
        loads.append(windows); empty = false
        self.windows = Dictionary(uniqueKeysWithValues: windows.map { ($0, FakePageWindow(part, .zero, {})) })
        for (name, window) in self.windows { window.shows = { [weak self] in self?.stack.removeAll { $0 == name }; self?.stack.append(name) } }
    }
    public func unload() { empty = true; windows.values.forEach { $0.vanish() } }
    public func run(_ script: String, _ answer: ((Data?) -> Void)?) { runs.append(script); answer?(answers(script)) }
    public func spot(_ name: String) -> (any PageSpot)? { windows[name] }
    public func close() { closed = true }
}

public class FakePageWindow: PageWindow {
    public let page: String, size: CGSize, loaded: () -> Void
    public var loads: [[String]] = [], runs: [String] = []
    /// A click on it; nil when the pointer goes through.
    public fileprivate(set) var pressed: ((CGPoint) -> Void)?
    /// What a script answers, as JSON.
    public var answers: (String) -> Data? = { _ in nil }
    public private(set) var frame = CGRect.zero, scale = 1.0, alpha = 1.0, visible = false, closed = false
    init(_ page: String, _ size: CGSize, _ loaded: @escaping () -> Void) { self.page = page; self.size = size; self.loaded = loaded }
    public func load(_ scripts: [String]) { loads.append(scripts); empty = false }
    public private(set) var empty = true
    public func unload() { empty = true }
    public func run(_ script: String, _ answer: ((Data?) -> Void)?) { runs.append(script); answer?(answers(script)) }
    public func put(_ frame: CGRect, scale: Double) { self.frame = frame; self.scale = scale }
    public func fade(_ alpha: Double) { self.alpha = alpha }
    /// The way it is on: a test goes along it with `follow`.
    public private(set) var way: (path: @Sendable (Double) -> PageWindowLook?, done: () -> Void)?
    public func animate(_ path: @escaping @Sendable (Double) -> PageWindowLook?, _ done: @escaping () -> Void) { way = (path, done); follow(0) }
    /// What it is like that many seconds after the start of its way.
    public func follow(_ seconds: Double) {
        guard let way else { return }
        if let look = way.path(seconds) { frame = look.frame; alpha = look.alpha } else { self.way = nil; way.done() }
    }
    var shows: () -> Void = {}
    public func appear() { visible = true; risen = Self.count(); shows() }
    public func rise() { if visible { risen = Self.count() } }
    public func vanish() { visible = false }
    /// When it last came to the front: the greater, the later.
    public private(set) var risen = 0
    nonisolated(unsafe) private static var times = 0
    private static func count() -> Int { times += 1; return times }
    public func close() { closed = true; visible = false }
}
