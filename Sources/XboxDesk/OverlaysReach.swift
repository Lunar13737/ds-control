import AppKit
import ApplicationServices

/// AX coordinates use top-left screen origins. Discovery is deliberately bounded and
/// runs off the input loop. Recheck window and element identity on the actual press.
final class ReachSelection {
    private struct Target {
        let element: AXUIElement
        let role: String
        let frame: CGRect
        let title: String
        let actions: [String]
    }
    private static let scanner = DispatchQueue(label: "xbox.reach.scan", qos: .userInitiated)
    private var generation = 0
    private var scan: DispatchWorkItem?
    private var targets = [Target]()
    private var selected = 0
    private var screen = CGRect.zero
    private var owner: pid_t?
    private var window: AXUIElement?
    private var scanning = false
    var active: Bool { owner != nil }

    func cancel() {
        generation &+= 1
        scan?.cancel()
        scan = nil
        owner = nil
        window = nil
        targets.removeAll()
        selected = 0
        scanning = false
    }

    func start(pid: pid_t, screen display: CGRect, pointer: CGPoint, delay: Double = 0, redraw: @escaping () -> Void) {
        cancel()
        owner = pid
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first else { return }
        let screenRect = CGRect(x: display.minX, y: primary.frame.maxY - display.maxY,
                                width: display.width, height: display.height)
        screen = screenRect
        scanning = true
        let origin = CGPoint(x: pointer.x, y: primary.frame.maxY - pointer.y)
        let token = generation
        let work = DispatchWorkItem { [weak self] in
            let top = Self.focusedWindow(pid)
            let results = top.map { Self.search($0, in: screenRect) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.scanning = false
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                    self.cancel()
                    return
                }
                self.window = top
                self.targets = results
                self.selected = results.indices.min { a, b in
                    let r = results[a].frame, s = results[b].frame
                    return hypot(r.midX - origin.x, r.midY - origin.y) < hypot(s.midX - origin.x, s.midY - origin.y)
                } ?? 0
                redraw()
            }
        }
        scan = work
        Self.scanner.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.035)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static let roles: Set<String> = [
        "AXLink", "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXDisclosureTriangle", "AXSwitch", "AXTab", "AXMenuItem"
    ]

    private static func inspect(_ element: AXUIElement, children: inout [AXUIElement], scan: Bool) -> Target? {
        AXUIElementSetMessagingTimeout(element, 0.025)
        var bytes: CFArray?
        var names = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute,
                     kAXTitleAttribute, kAXDescriptionAttribute]
        if scan { names.append(kAXChildrenAttribute) }
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &bytes) == .success,
              let values = bytes as? [AnyObject], values.count == names.count else { return nil }
        if scan, let elements = values.last as? [AXUIElement] {
            children.append(contentsOf: elements.prefix(max(0, 1200 - children.count)))
        }
        guard let role = values[0] as? String, roles.contains(role), (values[3] as? Bool) != false,
              CFGetTypeID(values[1]) == AXValueGetTypeID(), CFGetTypeID(values[2]) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(values[1] as! AXValue, .cgPoint, &position),
              AXValueGetValue(values[2] as! AXValue, .cgSize, &size), size.width > 3, size.height > 3 else { return nil }
        var raw: CFArray?
        guard AXUIElementCopyActionNames(element, &raw) == .success,
              let actions = raw as? [String], actions.contains(kAXPressAction) else { return nil }
        let title = (values[4] as? String) ?? (values[5] as? String) ?? ""
        return Target(element: element, role: role, frame: CGRect(origin: position, size: size), title: title, actions: actions)
    }

    private static func search(_ root: AXUIElement, in screen: CGRect) -> [Target] {
        let deadline = ProcessInfo.processInfo.systemUptime + 1.25
        var nodes = [root], result = [Target](), index = 0
        while index < nodes.count, result.count < 150, ProcessInfo.processInfo.systemUptime < deadline {
            let node = nodes[index]
            index += 1
            guard let target = inspect(node, children: &nodes, scan: true),
                  screen.contains(CGPoint(x: target.frame.midX, y: target.frame.midY)) else { continue }
            result.append(target)
        }
        return result
    }

    func navigate(_ token: String) {
        guard targets.indices.contains(selected) else { return }
        let base = targets[selected].frame
        let horizontal = token == "reachLeft" || token == "reachRight"
        let sign: CGFloat = token == "reachLeft" || token == "reachUp" ? -1 : 1
        let initial = selected
        var best = CGFloat.infinity, fallback = CGFloat.infinity, wrap = selected
        for (i, node) in targets.enumerated() where i != initial {
            let x = node.frame.midX - base.midX, y = node.frame.midY - base.midY
            let forward = sign * (horizontal ? x : y), sideways = abs(horizontal ? y : x)
            if forward > 2 {
                let cost = hypot(forward, sideways) + 2 * sideways
                if cost < best { best = cost; selected = i }
            } else if forward + 2 * sideways < fallback {
                fallback = forward + 2 * sideways
                wrap = i
            }
        }
        if best.isInfinite { selected = wrap }
    }

    func activate(alternate: Bool, move: (CGPoint) -> Bool, tap: (String) -> Void) {
        var unused = [AXUIElement]()
        guard let owner, NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
              let window, let now = Self.focusedWindow(owner), CFEqual(now, window),
              targets.indices.contains(selected) else { return }
        let old = targets[selected]
        guard let current = Self.inspect(old.element, children: &unused, scan: false),
              current.frame == old.frame, current.title == old.title, current.role == old.role else { return }
        let point = CGPoint(x: current.frame.midX, y: current.frame.midY)
        var hit: AXUIElement?
        let app = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(app, 0.025)
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              let hit, Self.contains(hit, in: current.element),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == owner else { return }
        if !alternate {
            AXUIElementPerformAction(current.element, kAXPressAction as CFString)
        } else if current.role == "AXLink", move(point),
                  Self.pointerMatches(point, element: current.element, owner: owner) {
            tap("cmd+mouseLeft")
        } else if current.actions.contains(kAXShowMenuAction),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == owner {
            AXUIElementPerformAction(current.element, kAXShowMenuAction as CFString)
        }
    }

    /// Posting a movement to Quartz doesn't guarantee it has reached the cursor.
    /// Recheck the actual hit after hover changes, then require the pointer at
    /// the verified destination before allowing a command-click. Never replay later.
    private static func pointerMatches(_ point: CGPoint, element: AXUIElement, owner: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(app, 0.025)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              let hit, contains(hit, in: element),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
              let pointer = CGEvent(source: nil)?.location else { return false }
        return hypot(pointer.x - point.x, pointer.y - point.y) <= 1
    }

    private static func contains(_ hit: AXUIElement, in element: AXUIElement) -> Bool {
        var child = hit
        for _ in 0..<4 {
            if CFEqual(child, element) { return true }
            AXUIElementSetMessagingTimeout(child, 0.015)
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            child = parent as! AXUIElement
        }
        return false
    }

    func draw(_ frame: CGRect, _ overlayText: (String) -> String) {
        var top: CGFloat = 12
        var summary = overlayText(scanning ? "scanning" : "empty")
        if targets.indices.contains(selected) {
            for (i, candidate) in targets.enumerated() where i != selected {
                let point = CGPoint(x: candidate.frame.midX - screen.minX, y: candidate.frame.midY - screen.minY)
                NSColor.white.setFill()
                NSBezierPath(ovalIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)).fill()
                OverlayInk.blue.setFill()
                NSBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)).fill()
            }
            let target = targets[selected]
            let box = target.frame.offsetBy(dx: -screen.minX, dy: -screen.minY).insetBy(dx: -4, dy: -4)
            let focus = NSBezierPath(rect: box)
            OverlayInk.ink.setStroke()
            focus.lineWidth = 7
            focus.stroke()
            OverlayInk.focus.setStroke()
            focus.lineWidth = 4
            focus.stroke()
            if box.minY < 100 { top = frame.height - 92 }
            let title = target.title.isEmpty ? overlayText("target") : target.title
            summary = "\(selected + 1) / \(targets.count)     " + title
        }
        let width = min(530, frame.width - 20)
        let banner = CGRect(x: frame.midX - width / 2, y: top, width: width, height: 76)
        OverlayInk.card(banner, OverlayInk.ink)
        OverlayInk.card(CGRect(x: banner.minX, y: top, width: 104, height: 76), OverlayInk.blue)
        OverlayInk.label(overlayText("reach"), CGRect(x: banner.minX, y: top, width: 104, height: 76), 17, .white)
        let label = CGRect(x: banner.minX + 108, y: top + 4, width: width - 126, height: 36)
        OverlayInk.label(summary, label, 17, .white)
        OverlayInk.label(overlayText("reachHint"), label.offsetBy(dx: 0, dy: 32), 15, .white)
    }
}
