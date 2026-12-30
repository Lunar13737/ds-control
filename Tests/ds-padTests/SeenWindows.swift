import AppKit
@testable import ds_pad

/// The Mac's windows, and the panel they made.
final class SeenWindows: PageWindows {
    let windows: MacPageWindows
    private(set) var panel: MacPagePanel?
    init(_ windows: MacPageWindows) { self.windows = windows }
    var screens: any Screens { windows.screens }
    var pointer: CGPoint? { windows.pointer }
    var working: Screen? { windows.working }
    func onFront(_ changed: @escaping () -> Void) -> Any { windows.onFront(changed) }
    var reduceMotion: Bool { windows.reduceMotion }
    func overlay(_ page: String, size: CGSize, shadow: Bool, pressed: ((CGPoint) -> Void)?, loaded: @escaping () -> Void) -> any PageWindow { windows.overlay(page, size: size, shadow: shadow, pressed: pressed, loaded: loaded) }
    func group(_ page: String, part: String, _ events: PageGroupEvents) -> any PageGroup { windows.group(page, part: part, events) }
    func panel(_ spec: PagePanelSpec, _ events: PagePanelEvents) -> any PagePanel { let made = windows.panel(spec, events); panel = made as? MacPagePanel; return made }
}
