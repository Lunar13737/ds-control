import AppKit

/// PF-03: where DS Control's own floating windows sit: the loadout, the floating keyboard, the pick island and its edge
/// glow, Snap Memo, AIDA and the guide. The only place that says so on a Mac, so none of them hides under another app's
/// full-screen window again.
///
/// A full-screen app is on its own Space; `behavior` lets the panel go there, so showing it never switches Spaces.
/// Not `.stationary`: once a full-screen Space such a panel was shown on is gone, the system keeps the panel on the
/// desktop alone (measured on macOS 27.2.1), and over every other full-screen app it is felt and not seen.
/// The level decides whether it is seen there: a native full-screen window sits at the normal level, but a slide show or a game that captures the display covers it with a shield
/// window at `CGShieldingWindowLevel()`, above the menu bar, pop-up menus (`.popUpMenu`, where the loadout and the
/// keyboard used to be) and `.screenSaver` (where the edge glow was). One above the shield is the lowest level that
/// is drawn over a captured display. The panels never take the keyboard (`.nonactivatingPanel`), and a click only where they
/// are made for one (`pressed`: the microphone notice, there for a few seconds), so sitting that high costs nothing.
enum OverlayLevel {
    static let top = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
    static let behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    /// What every floating window of DS Control is, once it is made: on every Space, out of the window cycle, there while another
    /// app is in front. `worked`: the user works in it (Snap Memo, AIDA, the guide); the others let the pointer through,
    /// unless they are `pressed`.
    static func wear(_ panel: NSPanel, worked: Bool, pressed: Bool = false) {
        panel.collectionBehavior = behavior
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = !worked && !pressed
        panel.level = worked ? NSWindow.Level.floating : top
    }
    /// In front of everything there now, the keyboard left where it is: the one way there for all of them. When: `PageFront` (DSApp).
    static func lift(_ panel: NSPanel, worked: Bool) {
        let level = worked ? Self.panel(on: panel.screen) : top
        if panel.level != level { panel.level = level }
        panel.orderFrontRegardless()
    }
    /// One the user works in is on the level it needs with what is in front now.
    static func stands(_ panel: NSPanel) -> Bool { panel.level == Self.panel(on: panel.screen) }
    /// One the user worked in is on its way out: in front of the Dock as well.
    static func leave(_ panel: NSPanel) { panel.level = max(NSWindow.Level.statusBar, Self.panel(on: panel.screen)) }

    /// A window on the screen, as the window server tells it.
    struct Seen { var level: Int, frame: CGRect, owner: pid_t, alpha: Double }

    /// Where a panel the user works in sits (AIDA, Snap Memo, the guide): `.floating`, under the system's menus, input
    /// method and permission windows. Only where the app in front fills the screen from a higher level, one above that,
    /// never above `top`. `screen` and the frames count from the top left.
    static func panel(over windows: [Seen], front: pid_t?, screen: CGRect) -> NSWindow.Level {
        let covers = windows.filter { window in
            let shared = window.frame.intersection(screen)   // a game may leave the strip beside the notch free
            return window.owner == front && window.alpha > 0.5 && !shared.isNull && shared.width * shared.height >= 0.9 * screen.width * screen.height
        }
        guard let highest = covers.map(\.level).max(), highest >= NSWindow.Level.floating.rawValue else { return .floating }
        return NSWindow.Level(rawValue: min(highest, top.rawValue - 1) + 1)
    }
    /// The same for the screen as it is now.
    static func panel(on screen: NSScreen?) -> NSWindow.Level {
        guard let frame = screen?.frame, let height = NSScreen.screens.first?.frame.maxY else { return .floating }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let seen = list.compactMap { window -> Seen? in
            guard let level = window[kCGWindowLayer as String] as? Int, let owner = window[kCGWindowOwnerPID as String] as? pid_t, let alpha = window[kCGWindowAlpha as String] as? Double,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let at = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Seen(level: level, frame: at, owner: owner, alpha: alpha)
        }
        return panel(over: seen, front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                     screen: CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height))
    }
}
