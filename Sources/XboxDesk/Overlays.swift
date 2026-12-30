// Panels never take keyboard focus. FusionEngine owns the gestures and their cancellation.
import AppKit

final class Overlays {
    var language = Locale.preferredLanguages.first ?? "en"
    var onTap: (String) -> Void = { _ in }
    var onText: (String) -> Void = { _ in }
    var onHome: () -> Void = {}
    var onMove: (CGPoint) -> Bool = { _ in false }

    private var panel: NSPanel?
    private var layout = KeyboardLayout()
    private var wheel = Loadout()
    private var reach = ReachSelection()
    private var keyboardScale: CGFloat = 1
    private var target: pid_t?
    private var screen = CGRect.zero
    private var localize: (String) -> String {
        let index = language.hasPrefix("zh") ? 0 : 1
        return { Self.strings[$0]?[index] ?? $0 }
    }
    private static let strings: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "Overlays", withExtension: "json"),
              let bytes = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: [String]].self, from: bytes)
        else { return [:] }
        return values.filter { $0.value.count == 2 }
    }()
    var folders: Set<Int> { wheel.folders }

    func close() {
        reach.cancel()
        panel?.orderOut(nil)
        panel = nil
        target = nil
        wheel = Loadout()
        layout = KeyboardLayout()
    }

    private func open(_ mode: String) {
        close()
        guard let owner = NSWorkspace.shared.frontmostApplication,
              let display = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        target = owner.processIdentifier
        screen = display.visibleFrame
        var frame = screen
        if mode == "keyboardOpen" {
            frame = keyboardFrame(center: CGPoint(x: screen.midX, y: screen.minY + keyboardScale * 160 + 24))
        } else if mode == "wheelOpen" {
            let size = min(screen.width, screen.height, 488)
            frame = CGRect(x: screen.midX - size / 2, y: screen.midY - size / 2, width: size, height: size)
        }
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.level = .floating
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = OverlaySurface(frame: CGRect(origin: .zero, size: frame.size))
        panel = window
        layout.active = mode == "keyboardOpen"
        if mode == "reachOpen" {
            reach.start(pid: owner.processIdentifier, screen: screen, pointer: NSEvent.mouseLocation) { [weak self] in
                self?.redraw()
            }
        }
        redraw()
        window.orderFrontRegardless()
    }

    private func redraw() {
        guard let surface = panel?.contentView as? OverlaySurface else { return }
        let overlayText = localize
        if reach.active {
            surface.paint = { [weak self] frame in self?.reach.draw(frame, overlayText) }
        } else if layout.active {
            surface.paint = { [layout] frame in layout.draw(frame, overlayText) }
        } else {
            surface.paint = { [wheel] frame in wheel.draw(frame, overlayText) }
        }
        surface.needsDisplay = true
    }

    private func keyboardFrame(center: CGPoint) -> CGRect {
        let scale = min(keyboardScale, screen.width / 640, screen.height / 320)
        let w = 640 * scale, h = 320 * scale
        return CGRect(x: min(max(center.x - w / 2, screen.minX), screen.maxX - w),
                      y: min(max(center.y - h / 2, screen.minY), screen.maxY - h),
                      width: w, height: h)
    }

    func move(_ x: Double, _ y: Double) {
        guard layout.active, let panel else { return }
        let origin = CGPoint(x: panel.frame.midX + x, y: panel.frame.midY - y)
        panel.setFrame(keyboardFrame(center: origin), display: true)
    }

    func resize(_ x: Double, _ y: Double) {
        guard layout.active, let panel else { return }
        keyboardScale = min(1.8, max(0.8, keyboardScale + (abs(x) > abs(y) ? x : -y) / 640))
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        panel.setFrame(keyboardFrame(center: center), display: true)
        redraw()
    }

    @discardableResult
    func action(_ token: String) -> Bool {
        switch token {
        case "keyboardOpen", "wheelOpen", "reachOpen":
            open(token)
            return true
        case "keyboardClose", "wheelClose", "reachClose":
            close()
            return true
        default: break
        }
        guard let target, target == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            close()
            return false
        }
        if token.hasPrefix("keyboard"), layout.active {
            // Dispatch after leaving the mutating access. A failed injection can
            // synchronously invalidate ownership and reset this very layout.
            var stroke: String?, text: String?
            layout.handle(token, tap: { stroke = $0 }, text: { text = $0 })
            if let stroke { onTap(stroke) }
            if let text { onText(text) }
        } else if token.hasPrefix("wheel"), !layout.active, !reach.active {
            let output = wheel.handle(token)
            if token == "wheelExecute" { close() }
            if let output {
                if output == "home" { onHome() } else { onTap(output) }
            }
        } else if token.hasPrefix("reach"), reach.active {
            switch token {
            case "reachActivate", "reachAlternate":
                reach.activate(alternate: token == "reachAlternate", move: onMove, tap: onTap)
                close()
            case "reachPrevTab", "reachNextTab":
                onTap(token == "reachPrevTab" ? "cmd+shift+[" : "cmd+shift+]")
                // Never use the old tab's AX elements while waiting for the new tab.
                guard self.target == target else { return true }
                reach.start(pid: target, screen: screen, pointer: NSEvent.mouseLocation, delay: 0.18) { [weak self] in
                    self?.redraw()
                }
            case "reachBack":
                close()
                onTap("cmd+[")
            default: reach.navigate(token)
            }
        } else { return false }
        redraw()
        return true
    }
}

private final class OverlaySurface: NSView {
    override var isFlipped: Bool { true }
    var paint: ((CGRect) -> Void)?
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        paint?(bounds)
    }
}

// Shared flat-paper vocabulary from docs/design.md, sections 3.2 and 3.17.
enum OverlayInk {
    static let ink = NSColor(srgbRed: 0.055, green: 0.101, blue: 0.195, alpha: 1)
    static let blue = NSColor(srgbRed: 0.015, green: 0.30, blue: 0.985, alpha: 1)
    static let focus = NSColor(srgbRed: 0.79, green: 1, blue: 0.13, alpha: 1)

    static func card(_ rect: CGRect, _ color: NSColor, slant: CGFloat = 8) {
        color.setFill()
        let path = NSBezierPath()
        path.move(to: CGPoint(x: rect.minX + slant, y: rect.minY))
        path.line(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.line(to: CGPoint(x: rect.maxX - slant, y: rect.maxY))
        path.line(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.close()
        path.fill()
    }

    static func label(_ value: String, _ rect: CGRect, _ size: CGFloat, _ color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        let line = ceil(font.ascender - font.descender + font.leading)
        let box = CGRect(x: rect.minX, y: rect.midY - line / 2, width: rect.width, height: line + 2)
        (value as NSString).draw(in: box, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    static func scaled(_ frame: CGRect, width: CGFloat, body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.scale(by: frame.width / width)
        transform.concat()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }
}

private struct KeyboardLayout {
    var active = false
    private var selection = 24
    private var shift = false
    private var emoji = false
    private static let normal = Array("1234567890qwertyuiopasdfghjkl;zxcvbnm,./-=[]'").map(String.init) + ["grave", "😀", "space", "left", "right"]
    private static let shifted = Array("!@#$%^&*()QWERTYUIOPASDFGHJKL:ZXCVBNM<>?_+{}\"").map(String.init) + ["~", "😀", "space", "left", "right"]
    private static let symbols = Array("😀😄😁😂🤣🥹😊🙂😉😍🥰😘😎🤓😅😇🤩🙃🤗🤔😶🥺😢😭😤😴😮😳🫠🥳👍👎👏🙏👌✌️🤝💪🤞👀❤️💙✨🎉🔥🌙").map(String.init) + ["ABC", "space", "left", "right"]

    mutating func handle(_ token: String, tap: (String) -> Void, text: (String) -> Void) {
        switch token {
        case "keyboardUp": selection = (selection + 40) % 50
        case "keyboardDown": selection = (selection + 10) % 50
        case "keyboardLeft": selection = (selection + 49) % 50
        case "keyboardRight": selection = (selection + 1) % 50
        case "keyboardShiftOn": shift = true
        case "keyboardShiftOff": shift = false
        case "keyboardLanguage": tap("ctrl+space")
        case "keyboardType":
            if selection == 46 { emoji.toggle(); return }
            if emoji && selection < 46 { text(Self.symbols[selection]); return }
            let key = Self.normal[selection]
            tap((shift && selection < 46 ? "shift+" : "") + key)
        default: break
        }
    }

    func draw(_ frame: CGRect, _ overlayText: (String) -> String) {
        let palette = emoji ? Self.symbols : shift ? Self.shifted : Self.normal
        OverlayInk.scaled(frame, width: 640) {
            OverlayInk.card(CGRect(x: 0, y: 0, width: 640, height: 320), OverlayInk.ink, slant: 0)
            OverlayInk.card(CGRect(x: 0, y: 0, width: 212, height: 40), OverlayInk.blue)
            OverlayInk.label(overlayText(emoji ? "emoji" : "keyboard"), CGRect(x: 8, y: 0, width: 196, height: 40), 17, .white)
            OverlayInk.label(overlayText("keys"), CGRect(x: 212, y: 0, width: 420, height: 40), 15, .white)
            for (index, key) in palette.enumerated() {
                let box = CGRect(x: 12 + CGFloat(index % 10) * 62, y: 44 + CGFloat(index / 10) * 48, width: 58, height: 44)
                let selected = index == selection
                let glyph = ["space":"␣","left":"←","right":"→","grave":"`"][key] ?? key
                OverlayInk.card(box, selected ? OverlayInk.focus : .white, slant: selected ? 8 : 0)
                OverlayInk.label(glyph, box, 21, OverlayInk.ink)
            }
            OverlayInk.label(overlayText("keyMove"), CGRect(x: 0, y: 282, width: 640, height: 36), 15, .white)
        }
    }
}

private struct Loadout {
    struct Item {
        let title: String
        let shortcut: String
        init(_ title: String, _ shortcut: String = "") { self.title = title; self.shortcut = shortcut }
    }
    private static let main = [
        Item("home", "home"), Item("edit"), Item("copy", "cmd+c"), Item("capture"),
        Item("paste", "cmd+v"), Item("nav"), Item("undo", "cmd+z"), Item("find", "cmd+f")
    ]
    private static let pages = [
        1: [Item("all","cmd+a"), Item("bold","cmd+b"), Item("copy","cmd+c"), Item("italic","cmd+i"),
            Item("paste","cmd+v"), Item("save","cmd+s"), Item("undo","cmd+z"), Item("redo","cmd+shift+z")],
        3: [Item("region","cmd+shift+4"), Item("window","cmd+shift+5"), Item("full","cmd+shift+3"),
            Item("regionClip","ctrl+cmd+shift+4"), Item("fullClip","ctrl+cmd+shift+3"),
            Item("zoomOut","cmd+-"), Item("zoom","cmd+="), Item("reset","cmd+0")],
        5: [Item("tab","cmd+t"), Item("next","cmd+shift+]"), Item("forward","cmd+]"), Item("address","cmd+l"),
            Item("find","cmd+f"), Item("previous","cmd+shift+["), Item("back","cmd+["), Item("new","cmd+n")]
    ]
    private var folder: Int?
    private var selected: Int?
    var folders: Set<Int> { folder == nil ? Set(Self.pages.keys) : [] }
    private var items: [Item] { folder.flatMap { Self.pages[$0] } ?? Self.main }

    mutating func handle(_ action: String) -> String? {
        switch action {
        case "wheelClear": selected = nil
        case "wheelEnter":
            if let selected, folders.contains(selected) { folder = selected; self.selected = nil }
        case "wheelBack": folder = nil; selected = nil
        case "wheelExecute":
            guard let selected, !folders.contains(selected) else { return nil }
            self.selected = nil
            return items[selected].shortcut
        default:
            if let index = Int(action.dropFirst(5)), items.indices.contains(index) { selected = index }
        }
        return nil
    }

    func draw(_ frame: CGRect, _ overlayText: (String) -> String) {
        OverlayInk.scaled(frame, width: 488) {
            OverlayInk.ink.setFill()
            NSBezierPath(ovalIn: CGRect(x: 24, y: 24, width: 440, height: 440)).fill()
            OverlayInk.blue.setFill()
            NSBezierPath(ovalIn: CGRect(x: 116, y: 116, width: 256, height: 256)).fill()
            let title = folder.map { Self.main[$0].title } ?? "wheel"
            OverlayInk.label(overlayText(title), CGRect(x: 146, y: 182, width: 196, height: 56), 24, .white)
            OverlayInk.label(overlayText(folder == nil ? "wheelHint" : "wheelReturn"),
                             CGRect(x: 132, y: 234, width: 224, height: 32), 15, .white)
            OverlayInk.label(overlayText("wheelCancel"), CGRect(x: 146, y: 266, width: 196, height: 32), 15, .white)
            for (i, item) in items.enumerated() {
                let angle = CGFloat(i) * .pi / 4
                let box = CGRect(x: 184 + sin(angle) * 181, y: 220 - cos(angle) * 181, width: 120, height: 48)
                let active = selected == i
                let name = overlayText(item.title) + (folders.contains(i) ? " ›" : "")
                OverlayInk.card(box, active ? OverlayInk.focus : .white)
                OverlayInk.label(name, box.insetBy(dx: 6, dy: 0), 15, OverlayInk.ink)
            }
        }
    }
}
