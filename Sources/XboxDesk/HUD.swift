import AppKit

enum Copy {
    static let language = Locale.preferredLanguages.first ?? "en"
    static let values: [String:[String]] = {
        guard let url = Bundle.main.url(forResource: "HUD", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([String:[String]].self, from: data)
        else { return [:] }
        return items.filter { $0.value.count == 2 }
    }()
    static subscript(_ key: String) -> String { values[key]?[language.hasPrefix("zh") ? 0 : 1] ?? key }
}

final class HUD {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 444, height: 48),
                                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    private let label = NSTextField(labelWithString: "")
    private var until = 0.0
    private(set) var key = ""
    var confirms: Bool {
        key.hasPrefix("return") && panel.isVisible && panel.occlusionState.contains(.visible)
    }

    init() {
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
        key = code
        let persistent = code.hasPrefix("return") || ["voice","capture","memoReview","fault"].contains(code)
        until = persistent ? .infinity : ProcessInfo.processInfo.systemUptime + 2.4
        label.stringValue = (target.isEmpty ? "" : String(target.prefix(14)) + "  ·  ") + Copy[code]
        let color: NSColor = ["voice","capture","fault","stop"].contains(code)
            ? .init(srgbRed: 0.66, green: 0.09, blue: 0.18, alpha: 0.98)
            : .init(srgbRed: 0.07, green: 0.19, blue: 0.53, alpha: 0.98)
        panel.contentView?.layer?.backgroundColor = color.cgColor
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 222, y: screen.visibleFrame.maxY - 72))
        }
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        if sound { NSSound(named: "Tink")?.play() }
    }

    func tick(_ now: Double) { if !key.isEmpty && now >= until { clear() } }
    func clear() { key = ""; panel.orderOut(nil) }
}
