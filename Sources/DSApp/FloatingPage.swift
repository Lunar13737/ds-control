// FloatingPage.swift — a page of the interface in a window of its own beside the main one: its language, its theme and the
// calls into it, for both systems. The window is the system's (`PageWindow`, PAL).
import DSConfig
import DSRuntime
import Foundation
import PAL

/// Calls into a page of the app that floats beside the main window.
package enum PageCall {
    package static func script(_ function: String, _ argument: Any?) -> String? {
        guard let argument else { return function + "()" }
        return json([argument]).map { function + "(...\($0))" }
    }
    /// TASTE-103: the page wears the app's theme.
    package static func wear(_ theme: DerivedTheme) -> String? {
        String(data: theme.source, encoding: .utf8).map { "(theme => window.__dsTheme ? window.__dsTheme(theme) : (window.__dsThemePending = theme))(\($0))" }
    }
    package static func json(_ values: [Any]) -> String? { (try? JSONSerialization.data(withJSONObject: values)).flatMap { String(data: $0, encoding: .utf8) } }
}

/// On the engine.
package final class FloatingPage {
    package private(set) var window: (any PageWindow)!
    private var following: ThemeHub.Following?, language: String?, spoken = "", ending: Cancellation?, ways = 0
    private var way: (path: @Sendable (Double) -> PageWindowLook, began: Double, seconds: Double)?

    /// Loaded at once, so that showing it later is only a move. `loaded`: after each load, once it wears the theme.
    package convenience init(_ page: String, size: CGSize, shadow: Bool = false, in windows: any PageWindows, pressed: ((CGPoint) -> Void)? = nil, loaded: @escaping () -> Void = {}) {
        self.init({ windows.overlay(page, size: size, shadow: shadow, pressed: pressed, loaded: $0) }, loaded: loaded)
    }
    package init(_ make: (_ loaded: @escaping () -> Void) -> any PageWindow, loaded: @escaping () -> Void = {}) {
        window = make { [weak self] in self?.wear(ThemeHub.shared.current); loaded() }
        load()
        following = ThemeHub.shared.follow { [weak self] in self?.wear($0) }
    }
    deinit { window.close() }

    /// The page from its beginning, in the language of now.
    package func load() {
        loaded = true
        language = L10n.locked(); spoken = L10n.appLanguage
        window.load([AppWindowLanguage.script(asked: nil, locked: language)])
    }
    /// Lets go of the page and what it holds in memory; `load` starts it again.
    package func unload() { loaded = false; window.unload() }
    package private(set) var loaded = false
    /// The language lock changed since the page started (设置 › 通用 › 语言).
    package var outdated: Bool { L10n.locked() != language }
    /// The language lock changed while the page is in view: true when it speaks another language now and has to start over.
    package func relock() -> Bool { language = L10n.locked(); return L10n.appLanguage != spoken }
    /// `PageWindow.animate` for so many seconds. `done` comes even when the screen it runs with is gone and never beats again;
    /// not when another way has begun, or `stop`.
    package func animate(for seconds: Double, _ path: @escaping @Sendable (Double) -> PageWindowLook, _ done: @escaping () -> Void) {
        ways += 1; ending?.cancel()
        let ways = ways, end = { [weak self] in
            guard let self, ways == self.ways, let ending else { return }
            ending.cancel(); self.ending = nil; way = nil
            done()
        }
        way = (path, AppEngine.clock.now, seconds)
        ending = AppEngine.loop.schedule(after: seconds + Self.patience, end)
        window.animate({ $0 < seconds ? path($0) : nil }, end)
    }
    /// It stays where it is on its way.
    package func stop() {
        guard way != nil else { return }
        ways += 1; ending?.cancel(); ending = nil; way = nil
        window.animate({ _ in nil }, {})
    }
    /// How it looks now on its way, so that the next one begins there; nil when it is on none.
    package var look: PageWindowLook? {
        guard let way else { return nil }
        let gone = AppEngine.clock.now - way.began
        return gone < way.seconds ? way.path(gone) : nil
    }
    package static let patience = 0.3
    /// Where a window of `size` points stands, by the pointer (the loadout, the microphone notice): around the centre asked for,
    /// or the middle of the pointer's screen, kept whole on that screen. `centre`: from the pointer, the window's size and the
    /// screen, in the screen's units.
    static func place(_ size: CGSize, pointer: CGPoint?, screens: any Screens, centre: (_ pointer: CGPoint, _ size: CGSize, _ screen: Screen) -> CGPoint?) -> (CGRect, Double)? {
        guard let screen = pointer.flatMap({ screens.screen(at: $0) }) ?? screens.primary else { return nil }
        let frame = screen.frame, size = CGSize(width: ScreenGeometry.units(points: size.width, on: screen), height: ScreenGeometry.units(points: size.height, on: screen))
        let at = pointer.flatMap { centre($0, size, screen) } ?? CGPoint(x: frame.midX, y: frame.midY)
        return (CGRect(x: max(frame.minX, min(at.x - size.width / 2, frame.maxX - size.width)), y: max(frame.minY, min(at.y - size.height / 2, frame.maxY - size.height)),
                       width: size.width, height: size.height), screen.unitsPerPoint)
    }
    package func call(_ function: String, _ argument: Any?) { if let script = PageCall.script(function, argument) { window.run(script, nil) } }
    private func wear(_ theme: DerivedTheme?) { if let script = theme.flatMap(PageCall.wear) { window.run(script, nil) } }
}

/// TSK-WHEEL R2/R8: the floating wheel's window. What it shows and when, and its cues: `WheelOverlay` (DSRuntime).
package final class WheelPage {
    private let page: FloatingPage, wheel: WheelOverlay

    package init(in windows: any PageWindows) {
        var again = {}
        let page = FloatingPage("wheel.html", size: CGSize(width: WheelOverlay.size, height: WheelOverlay.size), in: windows) { again() }
        self.page = page
        wheel = WheelOverlay(show: { position in
            if let (frame, scale) = Self.place(position, pointer: windows.pointer, screens: windows.screens) { page.window.put(frame, scale: scale) }
            page.window.show()
        }, hide: { page.window.hide() }, update: { page.call("window.__dsWheel?.update", $0) })
        again = { [weak self] in self?.wheel.again() }
    }
    /// From `InputCoordinator.onWheel`.
    package func handle(_ event: SkillWheel.Event, _ state: SkillWheel, _ cells: [SkillWheel.Slot: SkillWheel.Cell]) { wheel.handle(event, state, cells) }

    /// Centred on the pointer (or on the pointer's screen), kept whole on that screen.
    static func place(_ position: Configuration.Wheels.Position, pointer: CGPoint?, screens: any Screens) -> (CGRect, Double)? {
        FloatingPage.place(CGSize(width: WheelOverlay.size, height: WheelOverlay.size), pointer: pointer, screens: screens) { pointer, _, _ in position == .center ? nil : pointer }
    }
}
