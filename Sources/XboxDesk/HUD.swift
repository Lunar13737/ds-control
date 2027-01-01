import AppKit

enum Copy {
    static var language = "zh-Hans"
    static let values: [String:[String]] = {
        guard let url = Bundle.main.url(forResource: "HUD", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([String:[String]].self, from: data)
        else { return [:] }
        return items.filter { $0.value.count == 2 }
    }()
    static subscript(_ key: String) -> String { values[key]?[language.hasPrefix("zh") ? 0 : 1] ?? key }
}

package final class HUD {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 444, height: 48),
                                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    private let label = NSTextField(labelWithString: "")
    private var until = 0.0
    private(set) var key = ""
    private var recheckAt = 0.0
    private var clearAtLastCheck = false

    // An AppKit window counts as visible if even one pixel is exposed.
    // Probe partial obstruction only during the two Return stages, at 20 Hz.
    var confirms: Bool {
        guard presented else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= recheckAt {
            clearAtLastCheck = unobscured
            recheckAt = now + 0.05
        }
        return clearAtLastCheck
    }

    // The final decision never uses the cached window list.
    var canCommitReturn: Bool {
        key == "returnConfirm" && presented && unobscured
    }

    private var presented: Bool {
        guard key == "returnReady" || key == "returnConfirm",
              Copy.values[key] != nil, panel.isVisible, !NSApp.isHidden,
              panel.occlusionState.contains(.visible), !label.isHidden,
              panel.windowNumber > 0, let screen = panel.screen else { return false }
        return screen.visibleFrame.contains(panel.frame)
    }

    private var unobscured: Bool {
        guard let main = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let text = panel.convertToScreen(label.convert(label.bounds, to: nil))
        let message = CGRect(x: text.minX, y: main.frame.maxY - text.maxY,
                             width: text.width, height: text.height)
        // Quartz returns front-to-back. Require positive evidence that our
        // own panel is on screen and no preceding window covers the label.
        for window in windows {
            guard let number = window[kCGWindowNumber as String] as? Int,
                  let alpha = window[kCGWindowAlpha as String] as? Double else { return false }
            if number == panel.windowNumber { return alpha > 0 }
            if alpha <= 0 { continue }
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            if rect.intersects(message) { return false }
        }
        return false
    }

    package init() {
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 14
        label.frame = NSRect(x: 10, y: 12, width: 424, height: 24)
        label.font = .systemFont(ofSize: 16, weight: .semibold)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = .white
        panel.contentView?.addSubview(label)
    }

    func show(_ code: String, target: String = "", sound: Bool = false) {
        if code.hasSuffix("Clear") { clear(); return }
        show(code, text: Copy[code], target: target, sound: sound)
    }

    package func showStatus(_ text: String, warning: Bool) {
        show(warning ? "stop" : "ready", text: text, target: "", sound: false)
    }

    private func show(_ code: String, text: String, target: String, sound: Bool) {
        key = code
        recheckAt = 0
        clearAtLastCheck = false
        let persistent = code.hasPrefix("return") || ["voice","capture","memoReview","fault"].contains(code)
        until = persistent ? .infinity : ProcessInfo.processInfo.systemUptime + 2.4
        label.stringValue = (target.isEmpty ? "" : String(target.prefix(14)) + "  ·  ") + text
        let color: NSColor = ["voice","capture","fault","stop"].contains(code)
            ? .init(srgbRed: 0.66, green: 0.09, blue: 0.18, alpha: 0.98)
            : .init(srgbRed: 0.07, green: 0.19, blue: 0.53, alpha: 0.98)
        panel.contentView?.layer?.backgroundColor = color.cgColor
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            // Do not truncate either the destination or the confirmation text.
            let width = max(444, ceil(label.intrinsicContentSize.width) + 24)
            label.frame.size.width = width - 20
            panel.setFrame(NSRect(x: screen.visibleFrame.midX - width / 2,
                                  y: screen.visibleFrame.maxY - 72,
                                  width: width, height: 48), display: true)
        }
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        if sound { NSSound(named: "Tink")?.play() }
    }

    package func tick(_ now: Double) { if !key.isEmpty && now >= until { clear() } }
    package func clear() { key = ""; panel.orderOut(nil) }
}
