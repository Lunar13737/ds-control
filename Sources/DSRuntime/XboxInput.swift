// One physical sample, two views. The live view always shows the real buttons. The desktop
// view reserves View + Menu ahead of recording, chords and all global gestures.
import DSConfig
import Foundation
import PAL
import VoiceCoil

extension PadFrame {
    private static let xboxButtons: [String: Buttons] = [
        "a": .cross, "b": .circle, "x": .square, "y": .triangle,
        "lb": .l1, "rb": .r1, "l3": .l3, "r3": .r3,
        "up": .dpadUp, "down": .dpadDown, "left": .dpadLeft, "right": .dpadRight,
        "view": .create, "menu": .options, "guide": .ps, "share": .touchpad
    ]

    static func xbox(_ input: ControllerSample, voiceButton: String, at now: Double) -> Self {
        var state = InputState()
        state.leftX = input.lx; state.leftY = -input.ly
        state.rightX = input.rx; state.rightY = -input.ry
        state.l2 = input.lt; state.r2 = input.rt
        state.accel = .zero
        // Lab uses ticks at 3 MHz. These timestamps come from the scheduler, not an IMU.
        state.timestamp = UInt32(truncatingIfNeeded: UInt64(max(0, now) * InputReport.timestampHz))
        for name in input.buttons {
            if let button = xboxButtons[name] { state.buttons.insert(button) }
        }
        if input.lt >= 0.5 { state.buttons.insert(.l2) }
        if input.rt >= 0.5 { state.buttons.insert(.r2) }
        return make(state, touch: .ignored, voiceButton: voiceButton, isXbox: true)
    }
}

extension ControllerSample {
    var xboxValid: Bool {
        [lx, ly, rx, ry].allSatisfy { (-1...1).contains($0) } &&
            (0...1).contains(lt) && (0...1).contains(rt)
    }

    var xboxStop: Bool { buttons.contains("view") && buttons.contains("menu") }
}

/// A controller may settle just outside the configured motion dead zone. Match
/// the physical rest test used by Snapshot.controlsReleased. Do not feed that
/// residual motion to the desktop, even with a zero cursor dead zone. Only the
/// affected stick is filtered until it reaches its configured center again.
struct XboxCentering {
    private var leftDrift = false, rightDrift = false
    private static let rest = 0.15

    static func waiting(_ sample: ControllerSample) -> ConnectionRuntime.XboxWait? {
        if !sample.buttons.isEmpty { return .buttons }
        if sample.lt >= 0.1 || sample.rt >= 0.1 { return .triggers }
        if hypot(sample.lx, sample.ly) >= rest { return .leftStick }
        if hypot(sample.rx, sample.ry) >= rest { return .rightStick }
        return nil
    }

    mutating func filtered(_ sample: ControllerSample, first: Bool, parameters: Configuration.Parameters) -> ControllerSample {
        var result = sample
        let left = hypot(sample.lx, sample.ly), right = hypot(sample.rx, sample.ry)
        if first {
            leftDrift = left > Double(parameters.cursorDeadzone)
            rightDrift = right > Double(parameters.scrollDeadzone)
        }
        if left <= Double(parameters.cursorDeadzone) { leftDrift = false }
        if right <= Double(parameters.scrollDeadzone) { rightDrift = false }
        if leftDrift && left < Self.rest { result.lx = 0; result.ly = 0 }
        if rightDrift && right < Self.rest { result.rx = 0; result.ry = 0 }
        return result
    }
}

/// GameController reports changes rather than a stream of like reports. Keep all stick and
/// trigger changes flowing while a possible stop chord is pending, including mouse releases.
/// A quick single press is delivered on release. The second stop edge is never delayed.
struct XboxChord {
    static let grace = 0.075
    private struct Pending {
        let name: String, start: Double
        var deadline: Double, target: InputCoordinator.Target?, last: ControllerSample
    }
    private var pending: Pending?
    private var held: String?
    private(set) var voiceTarget: InputCoordinator.Target?

    mutating func input(_ sample: ControllerSample, at now: Double,
                        viewTarget: InputCoordinator.Target?, hold: Double) -> [ControllerSample] {
        guard !sample.xboxStop else { self = .init(); return [] }
        var result = [ControllerSample]()
        if let old = pending, !sample.buttons.contains(old.name) {
            // Preserve an existing drag, and never add the tap to a new button down.
            result.append(old.last)
            pending = nil
        }
        let key = sample.buttons.contains("view") ? "view" : (sample.buttons.contains("menu") ? "menu" : nil)
        if let key, held != key {
            let target = key == "view" ? viewTarget : nil
            pending = Pending(name: key, start: now, deadline: now + (target == nil ? Self.grace : hold),
                              target: target, last: sample)
        }
        held = key
        var current = sample
        if var old = pending {
            if sample.buttons.count > 1 || sample.lt >= 0.2 || sample.rt >= 0.2 {
                // Another held control rules out hold-to-talk, not the stop chord.
                old.target = nil
                old.deadline = old.start + Self.grace
            }
            if now >= old.deadline {
                voiceTarget = old.target
                pending = nil
            } else {
                old.last = sample
                pending = old
                current.buttons.remove(old.name)
            }
        }
        if key != "view" { voiceTarget = nil }
        if voiceTarget != nil { current.buttons.remove("view") }
        result.append(current)
        return result
    }

    func due(at now: Double) -> Bool { pending.map { now >= $0.deadline } ?? false }
}
