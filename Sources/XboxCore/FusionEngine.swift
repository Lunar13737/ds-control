import Foundation
import PAL

/// Fusion C. Call on every physical edge AND on display ticks. Time is supplied by the host.
/// Only the winning recognizer sees an edge. No synthetic replay of a losing tap.
package final class FusionEngine {
    package private(set) var layer = "base"
    package private(set) var mode = "desktop"
    package private(set) var sticksLocked = false

    private var previous = ControllerSample()
    private var time: Double?
    private var focus: Int?
    private var heldSince = [String: Double]()
    private var consumed = Set<String>()
    private var needsNeutral = false
    private var wheelReady = true
    private var stopHeld = false
    private var dragging: String?
    private var switching = false
    private var nextRepeat = 0.0
    private var leftCentered = false
    private var bothSticks: Double?
    private var zoomAt = 0.0
    private var selectorDirection = 0
    private var modeDirection = ""
    private var shift = false
    private var guardState: ReturnGuard?
    private var downCandidate = false
    private var media: Media?
    private var wheel = WheelState()
    private var view = DoubleTap()
    private var rb = DoubleTap()
    private var talking: Voice?
    private var discardAt: Double?
    private var prompt = false

    private enum Voice { case held, continuous }
    private enum Media {
        case waiting(Double)
        case ready(Double)
    }
    private struct DoubleTap {
        var lastUp: Double?
        var second = false
        mutating func begin(_ now: Double) {
            second = lastUp.map { now <= $0 + 0.25 + 1e-9 } ?? false
            lastUp = nil
        }
        mutating func end(_ now: Double) -> Bool {
            defer { second = false }
            lastUp = second ? nil : now
            return second
        }
    }

    package init() {}

    /// Interrupt the current owner before switching contexts. A pad lock survives interruptions.
    package func reset() -> [Intent] {
        var result = [Intent]()
        if dragging != nil { result.append(.up("mouseLeft")) }
        if switching { result += [.tap("escape"), .up("cmd")] }
        if talking != nil { result.append(.action("dictationStop")) }
        if guardState != nil { result.append(.hud("returnClear")) }
        if media != nil { result.append(.hud("mediaClear")) }
        if mode == "wheel" || mode == "reach" || mode == "keyboard" {
            result.append(.action(mode + "Close"))
        }
        if mode == "aida" { result.append(.action("aidaHide")) }
        if mode != "locked" { mode = "desktop" }
        layer = "base"
        clearPending()
        dragging = nil
        switching = false
        shift = false
        talking = nil
        guardState = nil
        media = nil
        prompt = false
        previous = ControllerSample()
        time = nil
        focus = nil
        heldSince.removeAll()
        consumed.removeAll()
        needsNeutral = true
        wheelReady = false
        return result
    }

    private func clearPending() {
        downCandidate = false
        view = DoubleTap()
        rb = DoubleTap()
        discardAt = nil
        bothSticks = nil
        leftCentered = false
        selectorDirection = 0
        modeDirection = ""
        nextRepeat = .infinity
        zoomAt = 0
    }

    private func enter(_ destination: String, neutral: Bool = true) {
        mode = destination
        layer = "base"
        clearPending()
        consumed.formUnion(heldSince.keys)
        needsNeutral = neutral
        wheelReady = false
    }

    package func step(_ s: ControllerSample, now: Double, context c: FusionContext) -> [Intent] {
        let f = Frame(s, previous, now, time)
        if s.buttons.isSuperset(of: ["view", "menu"]) {
            guard !stopHeld else { return [] }
            stopHeld = true
            return [.stop] + reset()
        }
        if f.neutral { stopHeld = false }
        if let focus, focus != c.generation { return reset() }
        if let time, time > now { return reset() }
        focus = c.generation
        defer {
            time = now
            previous = s
            for key in f.up {
                heldSince[key] = nil
                consumed.remove(key)
            }
        }
        for key in f.down { heldSince[key] = now }
        if s.lt < 0.2 && s.rt < 0.2 { wheelReady = true }
        if c.prompt != prompt {
            let inPanel = mode == "aida"
            if inPanel { mode = "desktop" }
            let cleanup = reset()
            if inPanel { mode = "aida" }
            prompt = c.prompt
            needsNeutral = !f.neutral
            return cleanup
        }
        if needsNeutral {
            if f.neutral { needsNeutral = false }
            return []
        }
        if mode == "locked" { return locks(f) ?? [] }
        if prompt {
            // An arrow selection can never approve the selection in the same sample.
            if f.down.contains("b") { return [.action("deny")] }
            if let direction = navigate(f) {
                return [.action(["Left", "Up"].contains(direction) ? "guidePrev" : "guideNext")]
            }
            if f.down == ["a"] && s.buttons == ["a"] { return [.action("approve")] }
            return []
        }
        if c.memo || c.review {
            if mode != "memo" {
                enter("memo", neutral: false)
                consumed.formUnion(previous.buttons)
                consumed.subtract(f.down)
            }
            return memo(f, c)
        } else if mode == "memo" {
            enter("desktop", neutral: !f.neutral)
            return []
        }

        // Release paired output before any other consumer can claim this frame.
        var result = [Intent]()
        if let owner = dragging, !s.buttons.contains(owner) {
            dragging = nil
            result.append(.up("mouseLeft"))
            if !s.buttons.isEmpty {
                needsNeutral = true
                layer = "base"
                return result
            }
        }
        if switching {
            if !s.buttons.contains("rb") || f.down.contains("b") {
                switching = false
                if f.down.contains("b") { result.append(.tap("escape")) }
                result.append(.up("cmd"))
                consumed.insert("rb")
                return result
            }
            return result + switchSelection(f)
        }
        if var pending = guardState {
            let stage = pending.advance(f, c)
            switch stage {
            case .waiting: guardState = pending
            case .preview:
                guardState = pending
                result.append(.hud("returnConfirm"))
            case .commit, .cancel:
                if stage == .commit { result.append(.tap("return")) }
                guardState = nil
                wheelReady = false
                result.append(.hud("returnClear"))
                needsNeutral = !f.neutral
            }
            return result
        }
        if let media { return result + mediaSequence(f, media) }
        if mode == "wheel" { return result + loadout(f, c) }
        if mode == "keyboard" { return result + keyboard(f) }

        if mode != "reach", dragging == nil, let voice = voice(f, c) {
            return result + voice
        }
        if s.buttons.isSuperset(of: ["lb", "rb"]) {
            guard f.down.contains("lb") || f.down.contains("rb") else { return result }
            let timely = max(age("lb", now), age("rb", now)) <= 0.1 + 2e-9
            let allowed = timely && consumed.isDisjoint(with: ["lb", "rb"]) && dragging == nil
            consumed.formUnion(["lb", "rb"])
            rb = DoubleTap()
            guard allowed, s.buttons.count == 2 else {
                // An out-of-window overlap must not resurrect either modifier.
                if dragging == nil {
                    needsNeutral = true
                    layer = "base"
                }
                return result
            }
            if mode == "reach" {
                enter("desktop")
                return result + [.action("reachClose")]
            }
            if mode == "aida" {
                enter("desktop")
                return result + [.action("aidaHide")]
            }
            enter("aida")
            return result + [.action("aidaToggle")]
        }
        if mode == "reach" { return result + reach(f) }
        if mode == "aida" { return result + aida(f, c) }
        if dragging != nil {
            consumed.formUnion(f.down)
            return result + motion(f, allowScroll: false)
        }
        if let lock = locks(f) { return result + lock }
        if c.wheelEnabled && wheelReady && s.buttons.isEmpty && s.lt >= 0.92 && s.rt >= 0.92 {
            enter("wheel", neutral: false)
            wheel = WheelState(now: now)
            return result + [.action("wheelOpen")] + loadout(f, c)
        }
        return result + desktop(f, c)
    }

    private func age(_ key: String, _ now: Double) -> Double {
        // Compare millisecond boundaries consistently even on long-running host clocks.
        now - (heldSince[key] ?? -.infinity) + 1e-9
    }

    private func locks(_ f: Frame) -> [Intent]? {
        let s = f.s
        if s.buttons.isSuperset(of: ["l3", "r3"]) && mode != "locked" {
            if bothSticks == nil { bothSticks = f.now }
            consumed.formUnion(["l3", "r3"])
            if let start = bothSticks, f.now + 1e-9 >= start + 0.4 {
                enter("keyboard")
                return [.action("keyboardOpen")]
            }
            return []
        }
        bothSticks = nil
        if f.down.contains("r3") && s.rt >= 0.2 { consumed.insert("r3") }
        if f.down.contains("l3") && s.lt >= 0.2 { consumed.insert("l3") }
        if s.buttons == ["r3"], !consumed.contains("r3"), s.rt >= 0.92 {
            let unlock = mode == "locked"
            enter(unlock ? "desktop" : "locked")
            return [.hud(unlock ? "unlocked" : "locked")]
        }
        if mode != "locked", s.buttons == ["l3"], !consumed.contains("l3"), s.lt >= 0.92 {
            sticksLocked.toggle()
            enter("desktop")
            return [.hud(sticksLocked ? "sticksLocked" : "sticksUnlocked")]
        }
        return nil
    }
}

private struct Frame {
    let s, old: ControllerSample
    let now, dt: Double
    let down, up: Set<String>
    var left: Double { hypot(s.lx, s.ly) }
    var right: Double { hypot(s.rx, s.ry) }
    var still: Bool { left <= 0.10 && right <= 0.12 }
    var neutral: Bool { still && s.buttons.isEmpty && s.lt < 0.2 && s.rt < 0.2 }

    init(_ s: ControllerSample, _ old: ControllerSample, _ now: Double, _ previous: Double?) {
        self.s = s
        self.old = old
        self.now = now
        dt = max(0, min(0.05, now - (previous ?? now)))
        down = s.buttons.subtracting(old.buttons)
        up = old.buttons.subtracting(s.buttons)
    }
}

extension FusionEngine {
    fileprivate func desktop(_ f: Frame, _ c: FusionContext) -> [Intent] {
        let s = f.s
        let now = f.now
        layer = s.buttons.contains("lb") ? "lb" : s.buttons.contains("rb") ? "rb" : "base"
        if f.down.contains("rb") {
            if let pending = rb.lastUp, now > pending + 0.25 + 1e-9 {
                rb = DoubleTap()
                needsNeutral = true
                layer = "base"
                return [.tap("cmd+tab")]
            }
            rb.begin(now)
        }
        if f.down.contains("lb") {
            leftCentered = f.left <= 0.10
            consumed.formUnion(s.buttons.subtracting(["lb"]))
        }
        if !f.down.subtracting(["rb"]).isEmpty { rb = DoubleTap() }
        if downCandidate {
            if !s.buttons.isSubset(of: ["lb", "down"]) || !s.buttons.contains("lb") || !f.still || s.lt >= 0.2
                || s.rt >= 0.2 || age("down", now) >= 0.25
            {
                downCandidate = false
            } else if f.up.contains("down") {
                downCandidate = false
                guardState = ReturnGuard(start: now)
                return [.hud("returnReady")]
            }
        }
        if layer == "lb" {
            if s.lt > 0.50 && f.old.lt <= 0.50 && f.old.buttons.contains("lb") && s.buttons.count == 1
                && !consumed.contains("lb") && s.rt < 0.2
            {
                consumed.insert("lb")
                media = .waiting(now + 2)
                return []
            }
            if f.left <= 0.10 { leftCentered = true }
            let chord = f.down.subtracting(["lb"])
            if !chord.isEmpty {
                consumed.formUnion(chord)
                consumed.insert("lb")
                switch chord {
                case ["down"]:
                    downCandidate = f.still && s.rt < 0.2 && s.lt < 0.2
                case ["up"]:
                    enter("reach")
                    return [.action("reachOpen")]
                case ["l3"] where leftCentered && f.left <= 0.10:
                    dragging = "lb"
                    return [.down("mouseLeft")]
                case ["left"] where c.browser: return [.tap("cmd+[")]
                case ["right"] where c.browser: return [.tap("cmd+]")]
                case ["x"] where c.browser: return [.tap("ctrl+shift+tab")]
                case ["y"] where c.browser: return [.tap("ctrl+tab")]
                case ["a"]: return [.tap("cmd+grave")]
                case ["b"] where c.browser: return [.tap("cmd+w")]
                case ["menu"]: return [.tap("shift+tab")]
                case ["r3"]: return [.tap("cmd+0")]
                default: break
                }
                return []
            }
            if f.right > 0.12 && !sticksLocked {
                consumed.insert("lb")
                if abs(s.ry) >= 0.35 && now >= zoomAt {
                    zoomAt = now + 0.2
                    return [.tap(s.ry > 0 ? "cmd+=" : "cmd+-")]
                }
            } else {
                zoomAt = 0
            }
            if f.left > 0.10 && leftCentered && !sticksLocked {
                consumed.insert("lb")
                let (x, y) = vector(s.lx, s.ly, dead: 0.10, scale: 1400 * f.dt)
                return [.scroll(x, y)]
            }
            return []
        }
        if layer == "rb" {
            let chord = f.down.subtracting(["rb"])
            if !chord.isEmpty {
                consumed.formUnion(chord)
                consumed.insert("rb")
                switch chord {
                case ["a"]: return [.tap("cmd+v")]
                case ["b"]: return [.tap("cmd+x")]
                case ["x"]: return [.tap("cmd+c")]
                case ["y"]: return [.tap("cmd+a")]
                case ["left"]: return [.tap("cmd+z")]
                case ["right"]: return [.tap("cmd+shift+z")]
                case ["up"]: return [.tap("ctrl+c")]
                case ["menu"]: return [.tap("cmd+s")]
                case ["r3"]: return [.tap("/")]
                default: return []
                }
            }
            if s.rt >= 0.5 && f.old.rt < 0.5 {
                consumed.insert("rb")
                return [.tap("shift+2")]
            }
            if !consumed.contains("rb"), age("rb", now) >= 0.25, abs(s.lx) >= 0.50 && !sticksLocked {
                switching = true
                selectorDirection = 0
                consumed.insert("rb")
                return [.down("cmd")] + switchSelection(f)
            }
            return []
        }

        var result = [Intent]()
        if f.up.contains("rb") && !consumed.contains("rb") && age("rb", now) < 0.25 {
            if rb.end(now) { return [.action("memoToggle")] }
        }
        if let pending = rb.lastUp, now > pending + 0.25 + 1e-9 {
            rb = DoubleTap()
            return [.tap("cmd+tab")]
        }
        if f.up.contains("lb") && !consumed.contains("lb") && age("lb", now) < 0.25 {
            result.append(.tap("mouseLeft"))
        }
        if f.up.contains("l3") && !consumed.contains("l3") && age("l3", now) < 0.25 {
            result.append(.tap("mouseMiddle"))
        }
        if s.buttons.contains("menu") && !consumed.contains("menu") {
            if f.down.contains("y") && age("menu", now) < 0.40 {
                consumed.formUnion(["menu", "y"])
                return [.action("home")]
            }
            if age("menu", now) >= 0.40 {
                consumed.insert("menu")
                result.append(.tap("escape"))
            }
            return result
        }
        if f.up.contains("menu") && !consumed.contains("menu") {
            result.append(.tap(age("menu", now) >= 0.40 ? "escape" : "tab"))
        }
        if f.down.contains("a") {
            dragging = "a"
            result.append(.down("mouseLeft"))
        }
        if f.down.contains("b") { result.append(.tap("mouseRight")) }
        if f.down.contains("x") { result.append(.tap("shift+return")) }
        if f.down.contains("y") || (s.buttons.contains("y") && !consumed.contains("y") && now + 1e-9 >= nextRepeat)
        {
            result.append(.tap("backspace"))
            nextRepeat = now + (f.down.contains("y") ? 0.4 : 0.05)
        }
        for key in ["left", "right", "up", "down"] where f.down.contains(key) {
            result.append(.tap(key))
        }
        return result + motion(f, allowScroll: dragging == nil)
    }

    fileprivate func vector(_ x: Double, _ y: Double, dead: Double, scale: Double) -> (Double, Double) {
        let r = hypot(x, y)
        guard r > dead else { return (0, 0) }
        let adjusted = (min(1, r) - dead) / (1 - dead)
        let k = scale * adjusted * adjusted / r
        return (x * k, -y * k)
    }

    fileprivate func motion(_ f: Frame, allowScroll: Bool) -> [Intent] {
        guard !sticksLocked && f.dt > 0 else { return [] }
        let s = f.s
        let gain = (1 - 0.8 * s.lt) * (1 + 1.5 * s.rt)
        var output = [Intent]()
        if f.left > 0.10 {
            let (x, y) = vector(s.lx, s.ly, dead: 0.10, scale: 1600 * f.dt * gain)
            output.append(.move(x, y))
        }
        if allowScroll && f.right > 0.12 {
            let (x, y) = vector(s.rx, s.ry, dead: 0.12, scale: 1400 * f.dt)
            output.append(.scroll(x, y))
        }
        return output
    }

    fileprivate func switchSelection(_ f: Frame) -> [Intent] {
        if abs(f.s.lx) < 0.25 { selectorDirection = 0 }
        guard abs(f.s.lx) >= 0.50 else { return [] }
        let direction = f.s.lx > 0 ? 1 : -1
        guard direction != selectorDirection else { return [] }
        selectorDirection = direction
        return [.tap(direction > 0 ? "tab" : "shift+tab")]
    }

    fileprivate func memo(_ f: Frame, _ c: FusionContext) -> [Intent] {
        if c.review {
            if f.down.contains("b") {
                if let until = discardAt, f.now <= until {
                    discardAt = nil
                    return [.action("memoDiscard")]
                }
                discardAt = f.now + 3
                return [.hud("memoDiscard")]
            }
            if !f.down.isEmpty { discardAt = nil }
            if f.down == ["y"] { return [.action("memoSave")] }
            if f.down == ["a"] { return [.action("memoPlay")] }
        } else {
            if f.down.contains("rb") { rb.begin(f.now) }
            if f.up.contains("rb") && !consumed.contains("rb") && age("rb", f.now) < 0.25 && rb.end(f.now) {
                return [.action("memoToggle")]
            }
        }
        return []
    }

    /// View owns its entire down/up sequence. In particular, stopping a latch cannot also start a hold.
    fileprivate func voice(_ f: Frame, _ c: FusionContext) -> [Intent]? {
        if talking == .held && f.up.contains("view")
            || (talking == .continuous || c.voice) && f.down.contains("view")
        {
            consumed.formUnion(f.s.buttons)
            talking = nil
            view = DoubleTap()
            return [.action("dictationStop")]
        }
        if talking != nil && !c.voice {
            // The service refused to start or was interrupted. Do not replay
            // voice or later key presses captured while waiting for it.
            talking = nil
            consumed.formUnion(f.s.buttons)
            needsNeutral = !f.neutral
            return []
        }
        if talking != nil || c.voice {
            consumed.formUnion(f.s.buttons)
            return []
        }
        if !f.down.subtracting(["view"]).isEmpty {
            view = DoubleTap()
            if f.s.buttons.contains("view") { consumed.formUnion(f.s.buttons) }
        }
        if f.down.contains("view") {
            rb = DoubleTap()
            if f.s.buttons != ["view"] || !f.still || f.s.lt >= 0.2 || f.s.rt >= 0.2 {
                consumed.formUnion(f.s.buttons)
                view = DoubleTap()
            } else {
                view.begin(f.now)
            }
        }
        if f.s.buttons.contains("view") {
            if !f.still || f.s.lt >= 0.2 || f.s.rt >= 0.2 {
                consumed.insert("view")
                view = DoubleTap()
            }
            if !consumed.contains("view") && age("view", f.now) >= 0.35 {
                talking = .held
                view = DoubleTap()
                return [.action("dictationStart")]
            }
            return []
        }
        if f.up.contains("view") {
            if !consumed.contains("view") && age("view", f.now) < 0.25 && view.end(f.now) {
                talking = .continuous
                return [.action("dictationStart")]
            }
            return []
        }
        return nil
    }

    private func mediaSequence(_ f: Frame, _ stage: Media) -> [Intent] {
        let s = f.s
        switch stage {
        case .waiting(let until):
            if f.now <= until && f.down.isEmpty && s.buttons.isSubset(of: ["lb"]) && s.rt < 0.2 && f.still {
                if f.neutral {
                    media = .ready(f.now + 2)
                    layer = "media"
                    return [.hud("media")]
                }
                return []
            }
        case .ready(let until):
            if f.now <= until && f.still && s.lt < 0.2 && s.rt < 0.2 {
                if s.buttons.isEmpty { return [] }
                let map: [String: Intent] = [
                    "up": .action("volumeUp"), "down": .action("volumeDown"),
                    "left": .action("mediaPrev"), "right": .action("mediaNext"),
                    "a": .action("mediaPlay"), "b": .action("mediaMute"),
                    "x": .tap("cmd+shift+4"), "y": .tap("cmd+shift+3"),
                ]
                if s.buttons.count == 1, let key = f.down.first, let intent = map[key] {
                    media = nil
                    enter("desktop")
                    return [.hud("mediaClear"), intent]
                }
            }
        }
        media = nil
        enter("desktop", neutral: !f.neutral)
        return [.hud("mediaClear")]
    }
}

extension FusionEngine {
    fileprivate func navigate(_ f: Frame) -> String? {
        for direction in ["up", "down", "left", "right"] where f.down.contains(direction) {
            return direction.capitalized
        }
        if f.left <= 0.20 { modeDirection = "" }
        guard f.left >= 0.35 else { return nil }
        let direction =
            abs(f.s.lx) > abs(f.s.ly)
            ? (f.s.lx > 0 ? "Right" : "Left")
            : (f.s.ly > 0 ? "Up" : "Down")
        guard direction != modeDirection else { return nil }
        modeDirection = direction
        return direction
    }

    fileprivate func reach(_ f: Frame) -> [Intent] {
        if f.down.contains("b") || f.s.lt >= 0.50 {
            enter("desktop")
            return [.action("reachClose")]
        }
        if f.down.contains("a") || f.down.contains("l3") || f.down.contains("x") || f.down.contains("y") {
            enter("desktop")
            let action =
                f.down.contains("y") ? "reachBack" : f.down.contains("x") ? "reachAlternate" : "reachActivate"
            return [.action(action)]
        }
        for key in ["lb", "rb"] where f.up.contains(key) && !consumed.contains(key) {
            return [.action(key == "lb" ? "reachPrevTab" : "reachNextTab")]
        }
        if let direction = navigate(f) { return [.action("reach" + direction)] }
        return []
    }

    fileprivate func aida(_ f: Frame, _ c: FusionContext) -> [Intent] {
        if f.down.contains("b") {
            if c.busy { return [.action("aidaStop")] }
            enter("desktop")
            return [.action("aidaHide")]
        }
        if !c.busy {
            if f.down == ["a"] { return [.action("aidaSend")] }
            if f.down == ["x"] { return [.action("aidaConfirm")] }
            if f.down == ["y"] { return [.action("aidaGuide")] }
        }
        if f.right > 0.12 {
            let (x, y) = vector(f.s.rx, f.s.ry, dead: 0.12, scale: 1000 * f.dt)
            return [f.s.lt >= 0.50 ? .move(x, y) : .scroll(x, y)]
        }
        return []
    }

    fileprivate func keyboard(_ f: Frame) -> [Intent] {
        if f.down.contains("b") {
            shift = false
            enter("desktop")
            return [.action("keyboardClose")]
        }
        var result = [Intent]()
        if shift != (f.s.lt >= 0.50) {
            shift.toggle()
            result.append(.action(shift ? "keyboardShiftOn" : "keyboardShiftOff"))
        }
        if let direction = navigate(f) { result.append(.action("keyboard" + direction)) }
        if f.down.contains("a") { result.append(.action("keyboardType")) }
        if f.down.contains("x") { result.append(.tap("space")) }
        if f.down.contains("y") { result.append(.tap("backspace")) }
        if f.s.buttons.contains("y"), !consumed.contains("y"), age("y", f.now) >= 1.2 {
            consumed.insert("y")
            result.append(.tap("option+backspace"))
        }
        if f.down.contains("lb") { result.append(.tap("left")) }
        if f.down.contains("rb") { result.append(.tap("right")) }
        if f.up.contains("menu") && !consumed.contains("menu") { result.append(.action("keyboardLanguage")) }
        if f.s.rt >= 0.5 && f.old.rt < 0.5 { result.append(.tap("return")) }
        if f.right > 0.12 {
            let (x, y) = vector(f.s.rx, f.s.ry, dead: 0.12, scale: 800 * f.dt)
            result.append(shift ? .scroll(x, y) : .move(x, y))
        }
        return result
    }

    fileprivate func loadout(_ f: Frame, _ c: FusionContext) -> [Intent] {
        let operation = wheel.advance(f, c)
        if operation.contains(.action("wheelClose")) || operation.contains(.action("wheelExecute")) {
            enter("desktop", neutral: !f.neutral)
            wheelReady = f.neutral
        }
        return operation
    }
}

/// No hardware feedback or resistance receipt participates in this permission.
private struct ReturnGuard {
    enum Result { case waiting, preview, commit, cancel }
    let start: Double
    var hold: Double?
    var preview = false
    var peak = 0.0

    mutating func advance(_ f: Frame, _ c: FusionContext) -> Result {
        let trigger = f.s.rt
        guard
            c.visible && f.s.buttons == ["lb"] && f.s.lt < 0.2 && f.still && f.now < start + 5
                && trigger + 0.05 >= peak
        else { return .cancel }
        if trigger >= 0.5 { peak = max(trigger, peak) }
        if !preview {
            guard trigger <= 0.85 else { return .cancel }
            if trigger < 0.5 {
                hold = nil
            } else if let since = hold {
                if f.now + 1e-9 >= since + 0.180 {
                    hold = nil
                    preview = true
                    return .preview
                }
            } else {
                hold = f.now
            }
        } else if trigger >= 0.92 {
            if let since = hold {
                if f.now + 1e-9 >= since + 0.1 {
                    return .commit
                }
            } else {
                hold = f.now
            }
        } else {
            hold = nil
        }
        return .waiting
    }
}

private struct WheelState {
    var now: Double = 0
    var slot: Int?
    var selectedAt = 0.0
    var folder = false
    // A deflection used for cursor motion must not select a slot when the
    // wheel opens. The opening sample itself may establish neutral.
    var waitForCenter = true
    var centeredAt: Double?

    mutating func advance(_ f: Frame, _ c: FusionContext) -> [Intent] {
        if f.down.contains("b") || !c.wheelEnabled || (c.wheelClick && f.now >= now + 10) {
            return [.action("wheelClose")]
        }
        let previousSlot = slot
        var result = [Intent]()
        if f.left <= 0.30 {
            if slot != nil { result.append(.action("wheelClear")) }
            slot = nil
            waitForCenter = false
            if folder {
                if let start = centeredAt {
                    if f.now + 1e-9 >= start + 0.20 {
                        result.append(.action("wheelBack"))
                        folder = false
                    }
                } else {
                    centeredAt = f.now
                }
            }
        } else if !waitForCenter {
            centeredAt = nil
            if f.left >= 0.5 {
                let unit = Double.pi / 4
                let best = (Int((atan2(f.s.lx, f.s.ly) / unit).rounded()) + 8) % 8
                func score(_ index: Int) -> Double {
                    let angle = Double(index) * unit
                    return sin(angle) * f.s.lx + cos(angle) * f.s.ly
                }
                if slot.map({ score(best) >= score($0) + 0.15 }) ?? true {
                    selectedAt = f.now
                    slot = best
                    result.append(.action("wheel" + String(best)))
                }
            }
        }
        let activate = c.wheelClick ? f.down.contains("a") : min(f.s.lt, f.s.rt) < 0.5
        // A trigger release can arrive in the very same packet as a direction
        // change. Never execute a slot that was not the previous selection.
        if activate && slot != previousSlot { return [.action("wheelClose")] }
        if let slot, c.wheelFolders.contains(slot) {
            if f.now + 1e-9 >= selectedAt + 0.3 || (activate && c.wheelClick) {
                folder = true
                waitForCenter = true
                self.slot = nil
                result.append(.action("wheelEnter"))
                if c.wheelClick { return result }
            }
            if activate { result.append(.action("wheelClose")) }
        } else if activate {
            result.append(.action(slot == nil ? "wheelClose" : "wheelExecute"))
        }
        return result
    }
}
