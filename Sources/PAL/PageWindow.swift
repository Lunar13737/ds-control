// PageWindow.swift — a window with one page of the interface in it and nothing of its own:
// the wheel, the floating keyboard, the Agent's marks. What it shows, where it stands and how it moves is shared code's
// (`FloatingPage`, DSApp); a system only makes the window and the browser in it. Called on the engine, and answers there.
import Foundation

/// Where a window stands and how much of it is seen, at one moment of its way.
public struct PageWindowLook: Equatable, Sendable {
    public var frame: CGRect, alpha: Double
    public init(frame: CGRect, alpha: Double) { self.frame = frame; self.alpha = alpha }
}

/// A place on the screen that is drawn in.
public protocol PageSpot: AnyObject {
    /// Where it is, as `Screen` counts, and how many of those units a point of the page has.
    func put(_ frame: CGRect, scale: Double)
    /// On the screen, in front of everything there now, full screens too; a panel with the keyboard, anything else without it.
    /// Only `PageFront` (DSApp) asks for this and the next two: the rest of the App says `show()` and `hide()`, which are written
    /// there once for every window and both systems.
    func appear()
    /// In front of everything again, the keyboard left where it is. Nothing for one that is not seen, or on its way out.
    func rise()
    /// Off the screen; the page is told that it is out of sight.
    func vanish()
}

/// A window on the screen, whoever draws in it.
public protocol PageStand: PageSpot {
    /// 0 not to be seen, 1 as the page draws it.
    func fade(_ alpha: Double)
    /// Moves it with the screen's own beat: `path` says what it is like that many seconds after the start, on any thread; nil: the
    /// way is over. `done` then, unless another way began before.
    func animate(_ path: @escaping @Sendable (Double) -> PageWindowLook?, _ done: @escaping () -> Void)
}

public protocol PageWindow: PageStand {
    /// Ends the page that is there, if any, and starts it anew, each of `scripts` run before its own.
    func load(_ scripts: [String])
    /// Ends the page and gives back what it held in memory; the window stays, empty, until `load`.
    func unload()
    /// `answer`: the script's value as JSON; nil when it could not run.
    func run(_ script: String, _ answer: ((Data?) -> Void)?)
    func close()
}

/// Parts of the screen the pointer goes through, all drawn by one page. Whether each has a window of its own (macOS) or they
/// share one over each screen (Windows) is the system's: it is what a window costs there. They live and end together.
public protocol PageGroup: AnyObject {
    /// Ends what is there and starts the page anew, `scripts` run before its own and before each window's. Then it is told the
    /// parts, the lowest first: `window.__dsOpen(names)`, a window for each; or `window.__dsOver(names, screens, glow)`, one over each
    /// screen, and later `window.__dsPut(places)` (ui/src/pick/main.ts). It opens each window as the group's `part` with `#` and a name.
    func load(_ scripts: [String], parts: [String])
    /// Ends all the pages and gives back what they held in memory; nothing is seen, and nothing there until `load`.
    func unload()
    /// In the page that draws. `answer`: the script's value as JSON; nil when it could not run.
    func run(_ script: String, _ answer: ((Data?) -> Void)?)
    /// Where the part of that name is, one of those last given to `load`. What was asked of it is done before a later `run`.
    /// Shown one after another, the later one lies on top.
    func spot(_ name: String) -> (any PageSpot)?
    func close()
}
public struct PageGroupEvents {
    /// What the page that draws says.
    public var message: ([String: Any]) -> Void
    /// Every window's page has come to the one that draws (`{type: 'part', name}`; that one can be asked from `{type: 'ready'}` on); the pages' process ended (all are gone, and not loaded again by themselves).
    public var loaded: () -> Void, ended: () -> Void
    public init(message: @escaping ([String: Any]) -> Void, loaded: @escaping () -> Void, ended: @escaping () -> Void) {
        self.message = message; self.loaded = loaded; self.ended = ended
    }
}

/// A window the user works in: the note panel, the guide, AIDA. Clear where its page paints nothing, or a card; over the other programs' windows, and it
/// takes the keyboard without bringing DS Control forward. `appear`: with the keyboard in the page; `vanish`: the program that
/// had it before has it again. A frame shorter than the page cuts it from below.
public protocol PagePanel: PageWindow {
    /// The keyboard goes back at once and the pointer goes through, while the window can still be seen; until `appear`.
    func handBack()
    /// The keyboard to the page, when the window has it.
    func focus()
    /// The keyboard is in it.
    var focused: Bool { get }
    /// What a card is made of.
    func dress(_ ground: PageGround)
}
/// A window with a ground of its own round the page, rounded and with the system's shadow: dragged by that ground, sized by
/// its edges, and then as large as the user left it. In points.
public struct PageCard {
    public var margin: Double, corner: Double, least: CGSize
    public init(margin: Double, corner: Double, least: CGSize) { self.margin = margin; self.corner = corner; self.least = least }
}
/// `opacity`: how much the ground hides of what is behind the window, where the system can show that blurred.
public struct PageGround: Equatable, Sendable {
    public var red: Double, green: Double, blue: Double, opacity: Double, dark: Bool
    public init(red: Double, green: Double, blue: Double, opacity: Double, dark: Bool) { self.red = red; self.green = green; self.blue = blue; self.opacity = opacity; self.dark = dark }
}
public struct PagePanelSpec {
    public var page: String, title: String, size: CGSize
    /// In points of the page, from its top left: where the pointer meets the window, and what it is dragged by.
    public var solid: [CGRect], handle: CGRect
    public var card: PageCard?
    public init(page: String, title: String, size: CGSize, card: PageCard) {
        self.init(page: page, title: title, size: size, solid: [CGRect(origin: .zero, size: size)], handle: .zero)
        self.card = card
    }
    public init(page: String, title: String, size: CGSize, solid: [CGRect], handle: CGRect) {
        self.page = page; self.title = title; self.size = size; self.solid = solid; self.handle = handle
    }
}
public struct PagePanelEvents {
    /// What the page says, and its answer: a value, or the reason there is none.
    public var message: ([String: Any], @escaping (Any?, String?) -> Void) -> Void
    /// A page has loaded; the page's process ended (it is not loaded again by itself).
    public var loaded: () -> Void, ended: () -> Void
    /// The user asks to close it: Esc that the page did not take, or the system's way.
    public var closing: () -> Void
    /// The user dragged it, or sized a card: where it stands now, as `Screen` counts.
    public var moved: (CGRect) -> Void
    public init(message: @escaping ([String: Any], @escaping (Any?, String?) -> Void) -> Void, loaded: @escaping () -> Void, ended: @escaping () -> Void,
                closing: @escaping () -> Void, moved: @escaping (CGRect) -> Void) {
        self.message = message; self.loaded = loaded; self.ended = ended; self.closing = closing; self.moved = moved
    }
}

public protocol PageWindows: AnyObject {
    var screens: any Screens { get }
    /// The screen the user works on: the one of the window with the keyboard.
    var working: Screen? { get }
    /// Another program's window came in front, or another desktop: what was in front of everything may not be any more. Until what
    /// it answers is let go of.
    func onFront(_ changed: @escaping () -> Void) -> Any
    /// The user asked the system for less motion.
    var reduceMotion: Bool { get }
    /// Where the pointer is, as `Screen` counts; nil when the system does not say.
    var pointer: CGPoint? { get }
    /// A window for that page (`wheel.html`), clear where the page paints nothing; the pointer goes through it. Not shown, and
    /// empty until `load`. A page whose process ends is loaded again. `loaded`: each time a page has loaded
    /// and says `{type: 'ready'}`, its functions being there: a system's own “finished” may come before its script has run.
    /// `shadow`: the system's own around what the page paints, where it can give a clear window one (macOS).
    /// `pressed`: the whole window takes clicks, and says where, in points of the page from its top left; the keyboard and the
    /// program in front stay as they are, and the page itself sees nothing of it. nil: the pointer goes through.
    func overlay(_ page: String, size: CGSize, shadow: Bool, pressed: ((CGPoint) -> Void)?, loaded: @escaping () -> Void) -> any PageWindow
    /// Nothing is loaded until `load`. `page` draws, `part` is what each window opens (`pick.html`, `pick-part.html`).
    func group(_ page: String, part: String, _ events: PageGroupEvents) -> any PageGroup
    /// Not shown, and empty until `load`.
    func panel(_ spec: PagePanelSpec, _ events: PagePanelEvents) -> any PagePanel
}
