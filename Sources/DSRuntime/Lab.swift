// Lab.swift — LAB-AIRDRAW: experiments that are not part of the office mapping. The first one draws in 3D space with
// the controller's six-axis sensor. The page asks for raw samples at the full report rate (USB up to 1000 Hz, Bluetooth
// 125–250 Hz), integrates and filters them itself so every parameter can be tuned live, and draws with three.js.
// Nothing here changes a mapping, a configuration or a safety wall; it only records while the Lab page asks for it.

import DSConfig
import DSProtocol
import Foundation
import VoiceCoil

package final class Lab {
    package static let shared = Lab()
    package init() {}

    /// One decoded report: sensor seconds since capture began, gyro rad/s and accelerometer g in the page's frame
    /// (x right, y out of the top edge, z out of the face: (x, -z, y) of the report axes, whose y reads +1 g lying flat
    /// and whose z points at the player), R2 travel 0…1, and both sticks (-1…1, up +) for the page's camera.
    package struct Sample: Equatable {
        package var t: Double, gyro: SIMD3<Double>, accel: SIMD3<Double>, r2: Double
        package var sticks: SIMD4<Double> = .zero
        /// LAB-DICE: the first finger on the touchpad: x right and y away from the player, each −1…1 across the pad,
        /// and 1 while it is down (0: no finger; x and y are then where it last was).
        package var touch: SIMD3<Double> = .zero
        package var l2: Double = 0
        package var flat: [Double] { [t, gyro.x, gyro.y, gyro.z, accel.x, accel.y, accel.z, r2, sticks.x, sticks.y, sticks.z, sticks.w, touch.x, touch.y, touch.z, l2] }
    }

    /// A page that stops asking (window hidden, page left, reload) ends the capture and its trigger effect on its own.
    package static let idleTimeout = 1.5
    /// At most this many samples wait for the page (4 s at 1000 Hz); older ones are dropped and counted.
    package static let capacity = 4000

    /// R2's feel while drawing. All are `slope` effects: resistance grows with the pull, like drawing a bow.
    package static let effects: [String: [String: Int]] = [
        "bow": ["start": 1, "end": 9, "startStrength": 1, "endStrength": 8],
        "soft": ["start": 1, "end": 9, "startStrength": 1, "endStrength": 4],
        "firm": ["start": 0, "end": 6, "startStrength": 2, "endStrength": 8],
    ]
    package static func effectBytes(_ name: String) -> [UInt8]? {
        guard let fields = effects[name] else { return nil }
        var object: [String: Any] = fields; object["kind"] = "slope"
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let trigger = try? JSONDecoder().decode(HapticTrigger.self, from: data) else { return nil }
        return trigger.bytes()
    }

    package private(set) var capturing = false
    /// LAB-DICE: the page has the touchpad (a finger in the box): it moves no pointer while this holds
    /// (`DesktopSession.receiveTouch`). Pressing the pad is still the pad's button.
    package private(set) var touchClaimed = false
    private var xbox = false
    private var finger: SIMD2<Double> = .zero
    package private(set) var effect = "off"
    private var samples: [Sample] = []
    private var dropped = 0
    private var origin: UInt32?, last: UInt32?, seconds = 0.0
    private var lastRead = 0.0
    package var now: () -> Double = { AppEngine.clock.now }
    /// The app gives `shared` these two.
    /// R2's lab layer in the trigger stack (`HapticPlayback.labTrigger`).
    package var setTrigger: ([UInt8]?) -> Void = { _ in }
    package var transport: () -> String? = { nil }

    /// Every decoded frame (`ConnectionLifecycle.onFrame`). Cheap when the Lab is not capturing.
    package func frame(_ frame: PadFrame) {
        guard capturing else { return }
        // A new family has a different clock and no shared sensor history. Let the open page
        // start a fresh capture on its next poll, as it does after a hidden window.
        guard frame.isXbox == xbox else { stop(); return }
        var state = frame.state
        // The Xbox experiments use the same positive-up axes as the live model. Preserve the
        // original HID rows consumed by the motion-based experiments.
        if xbox { state.leftY = -state.leftY; state.rightY = -state.rightY }
        record(state)
    }

    package func record(_ state: InputState) {
        guard capturing else { return }
        if now() - lastRead > Self.idleTimeout { stop(); return }
        // The sensor's own 3 MHz clock, unwrapped; a repeated timestamp is the same sample sent again.
        if let last {
            let step = state.timestamp &- last
            guard step != 0 else { return }
            seconds += Double(step) / InputReport.timestampHz
        }
        last = state.timestamp
        let gyro = SIMD3(state.gyro.x, -state.gyro.z, state.gyro.y) * (.pi / 180)
        let accel = SIMD3(state.accel.x, -state.accel.z, state.accel.y)
        guard (gyro + accel).x.isFinite, (gyro + accel).y.isFinite, (gyro + accel).z.isFinite else { return }
        if samples.count >= Self.capacity { let extra = samples.count - Self.capacity + 1; samples.removeFirst(extra); dropped += extra }
        let down = state.touch.first(where: \.active)
        if let down { finger = [Double(down.x) / 1919 * 2 - 1, 1 - Double(down.y) / 1079 * 2] }
        samples.append(.init(t: seconds, gyro: gyro, accel: accel, r2: state.r2, sticks: [state.leftX, state.leftY, state.rightX, state.rightY],
                             touch: [finger.x, finger.y, down == nil ? 0 : 1], l2: state.l2))
    }

    /// Starts (or keeps) capturing with R2's feel `effect` ("off" for none); `touch` also gives the page the touchpad.
    package func start(effect: String, touch: Bool = false, xbox: Bool = false) -> Bool {
        guard effect == "off" || Self.effects[effect] != nil else { return false }
        if xbox != self.xbox { stop() }
        if !capturing { samples.removeAll(); dropped = 0; last = nil; seconds = 0; finger = .zero }
        self.xbox = xbox
        capturing = true; lastRead = now(); self.effect = xbox ? "off" : effect; touchClaimed = !xbox && touch
        if !xbox { setTrigger(effect == "off" ? nil : Self.effectBytes(effect)) }
        return true
    }
    package func stop() {
        guard capturing else { return }
        capturing = false; touchClaimed = false; effect = "off"; samples.removeAll(); last = nil
        if !xbox { setTrigger(nil) }
    }
    /// What arrived since the last read, oldest first, as flat rows of 16 numbers (`Sample.flat`).
    package func read() -> [String: Any] {
        lastRead = now()
        let rows = samples.map(\.flat); samples.removeAll()
        let lost = dropped; dropped = 0
        return ["capturing": capturing, "samples": rows, "dropped": lost, "transport": transport() ?? NSNull()]
    }
}
