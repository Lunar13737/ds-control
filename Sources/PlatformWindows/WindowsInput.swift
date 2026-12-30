// The Windows half of PAL's InputInjector (XP-205): what the runtime wants done
// with the pointer and the keyboard, as SendInput events.
//
// The facts it is built on were measured in prototype E:
//  - Relative moves are changed by the pointer speed, "enhance pointer precision" and the screen's scale. So the pointer
//    is always sent to a place.
//  - SendInput reports success when a window of a higher privilege is in front and nothing happens. So whether the
//    target can be reached is asked before.
//  - The lock screen is on the ordinary desktop and takes input. So the session is asked, not only the desktop.
//  - Text sent without pauses comes out scrambled in Windows 11's Notepad. So each UTF-16 unit is a call of its own and
//    there is a pause between two; keys sent meanwhile wait their turn.
//
// On macOS an event says which modifiers are held; here they have to be held. A key that asks for one nobody holds gets
// it pressed just before and let go just after.
//
// Everything here runs on the engine.
import DSBase
import Foundation
import PAL
import WinSDK

/// One event for the system, in a form that can be compared.
enum RawInput: Equatable, Sendable {
    /// `scan` as the key table has it: 0xE0xx for an extended key.
    case key(scan: UInt16, down: Bool)
    case unit(UInt16, down: Bool)
    /// To a place on the whole desktop, 0 to 65535 each way.
    case move(x: Int32, y: Int32)
    case button(MouseButton, down: Bool)
    case wheel(Int32, horizontal: Bool)
}

/// Why nothing sent now would arrive. The names are for logs and for whoever words it for the user.
public enum InputBarrier: String, Sendable {
    case locked, secureDesktop, elevatedWindow
}

/// The system calls, so that tests can stand in for them.
struct InputSystem {
    /// All of them in one call, nothing of anybody else's between. False when the system took fewer.
    var send: ([RawInput]) -> Bool
    /// The pixel the pointer is on.
    var cursor: () -> CGPoint?
    var barrier: () -> InputBarrier?
    /// Told before something goes down, and after it came up: who lets go of it when this program is gone.
    var hold: (RawInput) -> Void = { _ in }
    var settle: (RawInput) -> Void = { _ in }
    /// The scan code that gives this letter under the keyboard layout of the window in front (Ctrl+A is Ctrl and the
    /// key that types "a", which is not where QWERTY has it on AZERTY); nil when the layout has no such key.
    var layoutScan: (Character) -> UInt16? = { _ in nil }
}

public final class WindowsInjector: InputInjector {
    /// In `dwExtraInfo` of everything sent: whoever watches the person's input leaves these out.
    public static let mark: UInt = 0x4453_4354                       // "DSCT"
    /// Between two units of text, in seconds.
    static let textPause = 0.010
    /// How often a release that could not have arrived is sent again.
    static let owedEvery = 0.25
    /// One notch of a wheel, and what it scrolls: 100 logical points in a browser (measured).
    private static let notch = 120.0, notchPoints = 100.0

    private let engine: any EngineLoop, screens: any Screens, system: InputSystem

    /// What went down through this injector and has not come up, in that order, by scan code.
    private var held: [UInt16] = []
    /// Modifiers pressed only for the key that is down now.
    private var borrowed: [UInt16] = []
    private var heldButtons: [MouseButton] = []
    /// Keys and text behind a text that is still going out.
    private var waiting: [InputIntent] = []
    private var units: [UInt16] = [], typing: Cancellation?
    /// Releases sent while a window of a higher privilege was in front: the system said yes and did nothing.
    private var owed: [RawInput] = [], owing: Cancellation?
    /// Where the pointer was last sent, with its fraction: a slow move is less than a pixel at a time.
    private var sent: CGPoint?
    private var wheelRest = Vector.zero
    /// Which way the scrolling goes: above 0 up and down, below 0 sideways, as far as `leanMost` units of the wheel either way.
    private var lean = 0.0, sideways = false
    private static let leanMost = 12.0

    public convenience init(engine: any EngineLoop, screens: any Screens, session: any SessionEvents, watch: WindowsKeyWatch?) {
        var system = InputSystem.live(locked: { !session.isActive })
        if let watch {
            system.hold = { InputSystem.held($0).map(watch.hold) }
            system.settle = { InputSystem.held($0).map(watch.settle) }
        }
        self.init(engine: engine, screens: screens, system: system)
    }
    init(engine: any EngineLoop, screens: any Screens, system: InputSystem) {
        self.engine = engine; self.screens = screens; self.system = system
    }

    /// Why nothing sent now would arrive; nil when it would.
    public var barrier: InputBarrier? { system.barrier() }

    public var pointerLocation: CGPoint {
        guard let pixel = system.cursor() else { return sent ?? .zero }
        if let sent, Self.pixel(sent) == pixel { return sent }
        return pixel
    }
    private static func pixel(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x.rounded(.down), y: point.y.rounded(.down)) }

    public func submit(_ intents: [InputIntent]) throws {
        for intent in intents {
            let barrier = system.barrier()
            if barrier == nil { try payOwed() }
            else if !intent.isRelease { throw InjectionRefusal.unreachable(barrier!.rawValue) }
            switch intent {
            case .key, .text:
                if typing != nil { waiting.append(intent) } else { try take(intent, barrier) }
            default: try take(intent, barrier)
            }
        }
    }

    private func take(_ intent: InputIntent, _ barrier: InputBarrier?) throws {
        switch intent {
        case .pointerMove(let to, _, _), .warp(let to):
            try post([move(to)])
            sent = to
        case .button(let button, let down, _, let at):
            // The event happens where the pointer is; it goes there first when somebody moved it since.
            var events: [RawInput] = []
            if barrier == nil, let pixel = system.cursor(), pixel != Self.pixel(at) { events.append(move(at)); sent = at }
            events.append(.button(button, down: down))
            try post(events)
            heldButtons.removeAll { $0 == button }
            if down { heldButtons.append(button) } else { owe(.button(button, down: false), barrier) }
        case .scroll(let amount, _, _, let at, let mode):
            scroll(amount, at: at, mode)
            let steps = Vector(dx: wheelRest.dx.rounded(.towardZero), dy: wheelRest.dy.rounded(.towardZero))
            var events: [RawInput] = []
            if steps.dy != 0 { events.append(.wheel(Int32(steps.dy), horizontal: false)) }
            // To the right is less than nothing on macOS, whose signs the runtime uses, and more on Windows.
            if steps.dx != 0 { events.append(.wheel(-Int32(steps.dx), horizontal: true)) }
            wheelRest = Vector(dx: wheelRest.dx - steps.dx, dy: wheelRest.dy - steps.dy)
            if !events.isEmpty { try post(events) }
        case .key(let key, let down, let modifiers, _):
            try self.key(letter(key).flatMap(system.layoutScan) ?? key.code, down: down, modifiers: modifiers, barrier)
        case .text(let text, let down):
            guard down else { return }                                // each unit is let go as it is sent
            units = Array(text.utf16)
            try type()
        }
    }

    private func post(_ events: [RawInput]) throws {
        // A text unit goes down and up in one call: nobody has to remember it.
        let pressed = events.filter { InputSystem.pressed($0) == true }
        for event in pressed { system.hold(event) }
        guard system.send(events) else {
            for event in pressed where !isHeld(event) { system.settle(event) }
            throw InjectionRefusal.failed("SendInput")
        }
        for event in events where InputSystem.pressed(event) == false { system.settle(event) }
    }
    private func isHeld(_ event: RawInput) -> Bool {
        switch event {
        case .key(let scan, _): held.contains(scan) || borrowed.contains(scan)
        case .button(let button, _): heldButtons.contains(button)
        default: false
        }
    }

    // MARK: Pointer

    /// Rounded up within the pixel, so that the system's own division comes back to it (measured on every column).
    private func move(_ point: CGPoint) -> RawInput {
        let desk = screens.all.reduce(CGRect.null) { $0.union($1.frame) }
        guard !desk.isNull, desk.width > 0, desk.height > 0 else { return .move(x: 0, y: 0) }
        func scaled(_ value: Double, _ size: Double) -> Int32 {
            let size = Int64(size), pixel = min(max(Int64(value.rounded(.down)), 0), size - 1)
            return Int32((pixel * 65536 + size - 1) / size)
        }
        return .move(x: scaled(Double(point.x - desk.minX), Double(desk.width)), y: scaled(Double(point.y - desk.minY), Double(desk.height)))
    }

    private func scroll(_ amount: Vector, at: CGPoint, _ mode: ScrollMode) {
        let perUnit = mode == .line ? Self.notch : Self.notch / (Self.notchPoints * (screens.screen(at: at)?.unitsPerPoint ?? 1))
        // One way at a time, the one the stick mostly goes: a stick pushed down is never quite straight, and a page of
        // Windows' own Settings does not move at all when the wheel turns sideways between its steps (measured 2026-12-23).
        var amount = amount
        lean = min(Self.leanMost, max(-Self.leanMost, lean + (abs(amount.dy) - abs(amount.dx)) * perUnit))
        if lean != 0 { sideways = lean < 0 }
        if sideways { amount.dy = 0; wheelRest.dy = 0 } else { amount.dx = 0; wheelRest.dx = 0 }
        // What is left of the last scroll does not hold back one the other way.
        func added(_ rest: Double, _ more: Double) -> Double { rest * more < 0 ? more : rest + more }
        wheelRest = Vector(dx: added(wheelRest.dx, amount.dx * perUnit), dy: added(wheelRest.dy, amount.dy * perUnit))
    }

    // MARK: Keys

    private static func scans(_ modifiers: InputModifiers) -> [UInt16] {
        var scans: [UInt16] = []
        if !modifiers.isDisjoint(with: [.primary, .control]) { scans.append(0x1D) }
        if modifiers.contains(.alt) { scans.append(0x38) }
        if modifiers.contains(.shift) { scans.append(0x2A) }
        if modifiers.contains(.system) { scans.append(0xE05B) }
        return scans
    }
    /// The left key of a modifier stands for both; nil for a key that is none.
    private static func modifier(_ scan: UInt16) -> UInt16? {
        switch scan {
        case 0x1D, 0xE01D: 0x1D
        case 0x38, 0xE038: 0x38
        case 0x2A, 0x36: 0x2A
        case 0xE05B, 0xE05C: 0xE05B
        default: nil
        }
    }

    /// The letter a letter key ("KeyA") stands for.
    private func letter(_ key: InputKey) -> Character? {
        guard key.name.count == 4, key.name.hasPrefix("Key"), let last = key.name.last, last.isASCII, last.isLetter else { return nil }
        return Character(last.lowercased())
    }

    private func key(_ scan: UInt16, down: Bool, modifiers: InputModifiers, _ barrier: InputBarrier?) throws {
        if down {
            var missing: [UInt16] = []
            if Self.modifier(scan) == nil {
                let there = Set((held + borrowed).compactMap(Self.modifier))
                missing = Self.scans(modifiers).filter { !there.contains($0) }
            }
            try post(missing.map { .key(scan: $0, down: true) } + [.key(scan: scan, down: true)])
            borrowed += missing
            held.removeAll { $0 == scan }
            held.append(scan)
        } else {
            let back = Self.modifier(scan) == nil ? borrowed : []
            let events = [RawInput.key(scan: scan, down: false)] + back.reversed().map { .key(scan: $0, down: false) }
            try post(events)
            held.removeAll { $0 == scan }
            if !back.isEmpty { borrowed = [] }
            for event in events { owe(event, barrier) }
        }
    }

    // MARK: Text

    /// The next unit now, the one after it when the pause is over, and then whatever waited behind the text.
    private func type() throws {
        guard !units.isEmpty else { return }
        let unit = units.removeFirst()
        do { try post([.unit(unit, down: true), .unit(unit, down: false)]) } catch { units = []; throw error }
        typing = engine.schedule(after: Self.textPause) { [weak self] in self?.typed() }
    }

    private func typed() {
        typing = nil
        let barrier = system.barrier()
        // Nothing arrives any more: the rest of the text is dropped, and of what waited only the releases are left.
        if barrier != nil { units = []; waiting.removeAll { !$0.isRelease } }
        if !units.isEmpty { try? type() }
        while typing == nil, !waiting.isEmpty { try? take(waiting.removeFirst(), barrier) }
    }

    // MARK: Letting go

    private func owe(_ event: RawInput, _ barrier: InputBarrier?) {
        guard barrier == .elevatedWindow else { return }
        owed.append(event)
        if owing == nil {
            owing = engine.schedule(after: Self.owedEvery, repeating: Self.owedEvery) { [weak self] in
                guard let self, self.system.barrier() == nil else { return }
                try? self.payOwed()
            }
        }
    }
    private func payOwed() throws {
        guard !owed.isEmpty else { return }
        // Not what has gone down again since.
        let events = owed.filter { event in
            switch event {
            case .key(let scan, _): !held.contains(scan) && !borrowed.contains(scan)
            case .button(let button, _): !heldButtons.contains(button)
            default: false
            }
        }
        if !events.isEmpty { try post(events) }
        owed = []
        owing?.cancel(); owing = nil
    }

    /// Text that is still going out ends here. What the system does not take stays on the books for the next call.
    public func releaseAll() {
        typing?.cancel(); typing = nil
        units = []; waiting = []
        let barrier = system.barrier()
        for scan in (held + borrowed).reversed() {
            guard (try? post([.key(scan: scan, down: false)])) != nil else { continue }
            held.removeAll { $0 == scan }; borrowed.removeAll { $0 == scan }
            owe(.key(scan: scan, down: false), barrier)
        }
        for button in heldButtons {
            guard (try? post([.button(button, down: false)])) != nil else { continue }
            heldButtons.removeAll { $0 == button }
            owe(.button(button, down: false), barrier)
        }
    }
}

// MARK: The system

extension InputSystem {
    static func live(locked: @escaping () -> Bool) -> InputSystem {
        let own = integrity(GetCurrentProcess()) ?? 0x2000
        // The window in front hardly ever changes between two moves: its answer is kept.
        var last: (window: HWND?, process: DWORD, above: Bool) = (nil, 0, false)
        // XP-314: an administrator's window in front is reached through the helper, when it is there.
        let helper = ElevatedLink()
        return InputSystem(send: { last.above && helper.ready ? helper.send($0) : send($0) }, cursor: {
            var point = POINT()
            return GetCursorPos(&point) ? CGPoint(x: Double(point.x), y: Double(point.y)) : nil
        }, barrier: {
            if locked() { return .locked }
            guard let desktop = OpenInputDesktop(0, false, 0x0100) else { return .secureDesktop }        // DESKTOP_SWITCHDESKTOP
            CloseDesktop(desktop)
            guard let window = GetForegroundWindow() else { return nil }
            var process: DWORD = 0
            GetWindowThreadProcessId(window, &process)
            if last.window != window || last.process != process { last = (window, process, above(process, own)) }
            return last.above && !helper.ready ? .elevatedWindow : nil
        }, layoutScan: { letter in
            var process: DWORD = 0
            let layout = GetKeyboardLayout(GetForegroundWindow().map { GetWindowThreadProcessId($0, &process) } ?? 0)
            guard let unit = letter.utf16.first else { return nil }
            let found = VkKeyScanExW(WCHAR(unit), layout)
            // Low byte the virtual key, high byte the shift state it needs: a letter that needs more than Shift is not a key.
            guard found != -1, (UInt16(bitPattern: found) >> 8) & 0x6 == 0 else { return nil }
            let scan = MapVirtualKeyExW(UINT(UInt16(bitPattern: found) & 0xFF), UINT(MAPVK_VK_TO_VSC), layout)
            return scan == 0 ? nil : UInt16(scan)
        })
    }

    /// Whether a key or a button goes down or comes up; nil for everything else.
    static func pressed(_ event: RawInput) -> Bool? {
        switch event {
        case .key(_, let down), .button(_, let down): down
        default: nil
        }
    }
    /// As the watchdog's memory has it (CWinKeys.h).
    static func held(_ event: RawInput) -> UInt32? {
        switch event {
        case .key(let scan, _): 0x10000 | UInt32(scan)
        case .button(.middle, _): 0x20002
        // By what the system calls them, for a mouse whose buttons are swapped.
        case .button(let button, _): (button == .left) != (GetSystemMetrics(SM_SWAPBUTTON) != 0) ? 0x20000 : 0x20001
        default: nil
        }
    }

    private static func above(_ process: DWORD, _ own: DWORD) -> Bool {
        guard let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, process) else { return false }
        defer { CloseHandle(handle) }
        return (integrity(handle) ?? 0) > own
    }

    /// The level Windows compares when one program sends input to another: 0x2000 an ordinary program, 0x3000 an elevated one.
    static func integrity(_ process: HANDLE?) -> DWORD? {
        var token: HANDLE?
        guard OpenProcessToken(process, DWORD(TOKEN_QUERY), &token) else { return nil }
        defer { CloseHandle(token) }
        var size: DWORD = 0
        GetTokenInformation(token, TokenIntegrityLevel, nil, 0, &size)
        guard size > 0 else { return nil }
        let label = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<TOKEN_MANDATORY_LABEL>.alignment)
        defer { label.deallocate() }
        guard GetTokenInformation(token, TokenIntegrityLevel, label, size, &size) else { return nil }
        let sid = label.load(as: TOKEN_MANDATORY_LABEL.self).Label.Sid
        guard let count = GetSidSubAuthorityCount(sid), count.pointee > 0 else { return nil }
        return GetSidSubAuthority(sid, DWORD(count.pointee) - 1)?.pointee
    }

    private static func send(_ events: [RawInput]) -> Bool {
        // The person may have swapped the buttons: "left" is the one that clicks.
        let swapped = GetSystemMetrics(SM_SWAPBUTTON) != 0
        var inputs = events.map { event -> INPUT in
            var input = INPUT()
            func mouse(_ flags: Int32, x: Int32 = 0, y: Int32 = 0, data: Int32 = 0) {
                input.type = DWORD(INPUT_MOUSE)
                input.mi = MOUSEINPUT(dx: x, dy: y, mouseData: DWORD(bitPattern: data), dwFlags: DWORD(flags), time: 0, dwExtraInfo: ULONG_PTR(WindowsInjector.mark))
            }
            func key(_ scan: UInt16, _ flags: Int32, _ down: Bool) {
                input.type = DWORD(INPUT_KEYBOARD)
                input.ki = KEYBDINPUT(wVk: 0, wScan: scan, dwFlags: DWORD(flags | (down ? 0 : KEYEVENTF_KEYUP)), time: 0, dwExtraInfo: ULONG_PTR(WindowsInjector.mark))
            }
            switch event {
            case .key(let scan, let down): key(scan & 0xFF, KEYEVENTF_SCANCODE | (scan >> 8 == 0xE0 ? KEYEVENTF_EXTENDEDKEY : 0), down)
            case .unit(let unit, let down): key(unit, KEYEVENTF_UNICODE, down)
            case .move(let x, let y): mouse(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK, x: x, y: y)
            case .wheel(let amount, let horizontal): mouse(horizontal ? MOUSEEVENTF_HWHEEL : MOUSEEVENTF_WHEEL, data: amount)
            case .button(.middle, let down): mouse(down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP)
            case .button(let button, let down):
                if (button == .left) != swapped { mouse(down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP) }
                else { mouse(down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP) }
            }
            return input
        }
        return SendInput(UINT(inputs.count), &inputs, Int32(MemoryLayout<INPUT>.size)) == UINT(inputs.count)
    }
}
