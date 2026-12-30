import AppKit
import ApplicationServices
import XboxCore

struct InputTarget: Equatable {
    let pid: pid_t
    let bundle: String
    let game: Bool
    let browser: Bool
}

/// A main-thread CGEvent sink. An accepted post means we submitted it to
/// Quartz. Delivery to a particular app cannot be inferred from CGEvent.post.
final class InputOutput {
    private var held = Set<String>()
    private var pointerRemainder = CGPoint.zero
    private var scrollRemainder = CGPoint.zero
    private var clickTime = -Double.infinity
    private var clickPoint = CGPoint.zero
    private var clicks: Int64 = 0
    private let source = CGEventSource(stateID: .hidSystemState)

    private static let browsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
        "com.google.chrome.beta", "org.chromium.chromium", "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition", "com.microsoft.edgemac", "com.brave.browser",
        "company.thebrowser.browser", "company.thebrowser.dia", "com.operasoftware.opera",
        "com.vivaldi.vivaldi", "app.zen-browser.zen", "com.kagi.kagimacOS".lowercased()
    ]

    static func foreground() -> InputTarget {
        guard let running = NSWorkspace.shared.frontmostApplication else {
            // Inhibit desktop injection while the system is between targets.
            return .init(pid: -1, bundle: "", game: true, browser: false)
        }
        let bundle = running.bundleIdentifier ?? ""
        let path = running.executableURL?.path.lowercased() ?? ""
        let category = running.bundleURL.flatMap(Bundle.init(url:))?
            .object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        let isGame = bundle.lowercased() == "com.valvesoftware.steam"
            || path.contains("/steamapps/") || path.contains("/steam.app/")
            || (category?.lowercased().hasSuffix("games") == true)
        return .init(pid: running.processIdentifier, bundle: bundle,
                     game: isGame, browser: browsers.contains(bundle.lowercased()))
    }

    private static let codes: [String: CGKeyCode] = [
        "a":0, "s":1, "d":2, "f":3, "h":4, "g":5, "z":6, "x":7, "c":8, "v":9, "b":11,
        "q":12, "w":13, "e":14, "r":15, "y":16, "t":17, "1":18, "2":19, "3":20, "4":21,
        "6":22, "5":23, "=":24, "9":25, "7":26, "-":27, "8":28, "0":29, "]":30, "o":31,
        "u":32, "[":33, "i":34, "p":35, "return":36, "l":37, "j":38, "'":39, "k":40,
        ";":41, "\\":42, ",":43, "/":44, "n":45, "m":46, ".":47, "tab":48, "space":49,
        "grave":50, "backspace":51, "escape":53, "cmd":55, "shift":56, "option":58, "ctrl":59,
        "rightoption":61, "home":115, "pageup":116, "delete":117, "end":119, "pagedown":121,
        "left":123, "right":124, "down":125, "up":126
    ]
    private static let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "ctrl": .maskControl, "shift": .maskShift,
        "option": .maskAlternate, "rightoption": .maskAlternate
    ]
    private static let media: [String: Int] = [
        "volumeUp":0, "volumeDown":1, "mediaMute":7, "mediaPlay":16, "mediaNext":17, "mediaPrev":18
    ]

    private func flags(for keys: Set<String>) -> CGEventFlags {
        keys.reduce(into: CGEventFlags()) { result, key in
            if let flag = Self.modifiers[key] { result.insert(flag) }
        }
    }

    func resetMotion() {
        pointerRemainder = .zero
        scrollRemainder = .zero
        clickTime = -.infinity
    }

    @discardableResult
    func send(_ intent: Intent) -> Bool {
        switch intent {
        case .up(let key): return edge(key, down: false)
        case .down(let key): return edge(key, down: true)
        case .move(let dx, let dy):
            guard let from = CGEvent(source: nil)?.location,
                  let delta = Self.whole(dx, dy, remainder: &pointerRemainder) else { return false }
            guard delta != .zero else { return true }
            return move(from: from, to: CGPoint(x: from.x + delta.x, y: from.y + delta.y))
        case .scroll(let dx, let dy):
            guard let delta = Self.whole(dx, dy, remainder: &scrollRemainder) else { return false }
            guard delta != .zero else { return true }
            // Intent uses screen coordinates. Quartz wheel units move content.
            guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                      wheel1: -Int32(delta.y), wheel2: -Int32(delta.x), wheel3: 0)
            else { return false }
            event.flags = flags(for: held)
            guard CGPreflightPostEventAccess() else { return false }
            event.post(tap: .cghidEventTap)
            return true
        case .action(let name):
            guard let code = Self.media[name] else { return false }
            let events = [0xA, 0xB].compactMap { state in
                NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                   modifierFlags: .init(rawValue: UInt(state << 8)),
                                   timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                   data1: code << 16 | state << 8, data2: -1)?.cgEvent
            }
            guard events.count == 2, CGPreflightPostEventAccess() else { return false }
            events.forEach { $0.post(tap: .cghidEventTap) }
            return true
        default:
            // Chords must first pass through the ledger as individual edges.
            return false
        }
    }

    /// Carry fractional motion between ticks. Discarding it would make the
    /// precision mode stick at low speeds on a fast display.
    private static func whole(_ dx: Double, _ dy: Double, remainder: inout CGPoint) -> CGPoint? {
        guard abs(dx) < 1_000_000, abs(dy) < 1_000_000 else { return nil }
        let x = remainder.x + dx, y = remainder.y + dy
        // An exact half-pixel residual must stay still on an idle axis.
        // Away-from-zero rounding would alternate -1/+1 on subsequent ticks.
        let delta = CGPoint(x: x.rounded(.toNearestOrEven), y: y.rounded(.toNearestOrEven))
        remainder = CGPoint(x: x - delta.x, y: y - delta.y)
        return delta
    }

    @discardableResult
    func move(to point: CGPoint) -> Bool {
        guard let from = CGEvent(source: nil)?.location else { return false }
        pointerRemainder = .zero
        return move(from: from, to: point)
    }

    private func move(from: CGPoint, to point: CGPoint) -> Bool {
        let delta = CGPoint(x: point.x - from.x, y: point.y - from.y)
        guard abs(delta.x) < 1_000_000, abs(delta.y) < 1_000_000 else { return false }
        let type: CGEventType = held.contains("mouseLeft") ? .leftMouseDragged : .mouseMoved
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: .left) else { return false }
        event.flags = flags(for: held)
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x.rounded()))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y.rounded()))
        guard CGPreflightPostEventAccess() else { return false }
        event.post(tap: .cghidEventTap)
        return true
    }

    private func edge(_ key: String, down: Bool) -> Bool {
        guard down != held.contains(key) else { return true }
        var after = held
        if down { after.insert(key) } else { after.remove(key) }
        let event: CGEvent
        if let code = Self.codes[key] {
            guard let stroke = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            else { return false }
            if Self.modifiers[key] != nil { stroke.type = .flagsChanged }
            else if !down { Self.clearText(stroke) }
            event = stroke
        } else {
            let button: CGMouseButton
            let type: CGEventType
            switch key {
            case "mouseLeft": button = .left; type = down ? .leftMouseDown : .leftMouseUp
            case "mouseRight": button = .right; type = down ? .rightMouseDown : .rightMouseUp
            case "mouseMiddle": button = .center; type = down ? .otherMouseDown : .otherMouseUp
            default: return false
            }
            guard let point = CGEvent(source: nil)?.location,
                  let mouse = CGEvent(mouseEventSource: source, mouseType: type,
                                      mouseCursorPosition: point, mouseButton: button) else { return false }
            if button == .left && down {
                let now = ProcessInfo.processInfo.systemUptime
                let near = hypot(point.x - clickPoint.x, point.y - clickPoint.y) < 8
                clicks = near && now - clickTime <= NSEvent.doubleClickInterval ? clicks + 1 : 1
                clickTime = now
                clickPoint = point
            }
            mouse.setIntegerValueField(.mouseEventClickState, value: button == .left ? clicks : 1)
            event = mouse
        }
        event.flags = flags(for: after)
        // A denied up must remain in both ledgers so drain can retry it.
        // This checks permission without prompting. Quartz has no delivery receipt.
        guard CGPreflightPostEventAccess() else { return false }
        event.post(tap: .cghidEventTap)
        held = after
        return true
    }

    private static func clearText(_ event: CGEvent) {
        var empty: UniChar = 0
        event.keyboardSetUnicodeString(stringLength: 0, unicodeString: &empty)
    }

    /// Avoid clipboard writes. Construct both edges before submitting a
    /// chunk, preserve grapheme boundaries and stop on foreground loss.
    @discardableResult
    func text(_ text: String) -> Bool {
        guard held.isEmpty, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return false }
        func emit(_ units: [UniChar]) -> Bool {
            guard !units.isEmpty else { return true }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let press = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let lift = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else { return false }
            press.flags = []
            lift.flags = []
            press.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            Self.clearText(lift)
            guard CGPreflightPostEventAccess() else { return false }
            press.post(tap: .cghidEventTap)
            lift.post(tap: .cghidEventTap)
            return true
        }
        var buffer = [UniChar]()
        for character in text {
            let units = String(character).utf16
            guard units.count <= 20 else { return false }
            if buffer.count + units.count > 20 {
                guard emit(buffer) else { return false }
                buffer.removeAll(keepingCapacity: true)
            }
            buffer.append(contentsOf: units)
        }
        return emit(buffer)
    }
}
