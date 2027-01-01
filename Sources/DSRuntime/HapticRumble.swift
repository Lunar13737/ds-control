import Foundation

/// A rumble-only controller receives the envelope of the same cue the editor,
/// binding or reminder rendered for the voice coils. Never address a HID device
/// or open an audio output when this controller owns the session.
package final class HapticRumble {
    private let tasks: ConnectionTasks
    private let allowed: () -> Bool
    private let pulse: (Double, Double, Double) -> Bool
    private let stopPulse: () -> Void
    private var generation = 0
    private var playing = false
    private var protectedUntil = -Double.infinity
    private var preset = false
    private(set) var playbackMS = 0.0

    package init(scheduler: ConnectionScheduler = .live, allowed: @escaping () -> Bool,
                 pulse: @escaping (Double, Double, Double) -> Bool, stop: @escaping () -> Void) {
        tasks = ConnectionTasks(scheduler)
        self.allowed = allowed
        self.pulse = pulse
        stopPulse = stop
    }

    struct Step {
        let start, intensity, sharpness, duration: Double
    }

    /// A short impact still registers. Longer cues retain their rhythm, gaps,
    /// relative strength and brightness. There is no stereo or force feedback.
    static func envelope(_ left: [Float], _ right: [Float]) -> [Step] {
        guard left.count == right.count, !left.isEmpty else { return [] }
        let count = min(left.count, HapticCueRenderer.maxSamples)
        let rate = HapticCueRenderer.rate, span = Int(rate * 0.06)
        var result: [Step] = []
        for start in stride(from: 0, to: count, by: span) {
            let end = min(count, start + span)
            var peak = 0.0, energy = 0.0, variation = 0.0, previous = 0.0
            for index in start..<end {
                let l = left[index], r = right[index]
                guard l.isFinite, r.isFinite else { return [] }
                let x = Double(abs(l) > abs(r) ? l : r)
                peak = max(peak, abs(x))
                energy += x * x
                if index != start { variation += abs(x - previous) }
                previous = x
            }
            guard peak > 0.005 else { continue }
            let rms = sqrt(energy / Double(end - start))
            let intensity = min(1, 0.55 * peak + 0.75 * rms)
            let sharpness = min(1, variation / (Double(end - start) * max(0.0001, rms)) * 30)
            result.append(Step(start: Double(start) / rate, intensity: intensity, sharpness: sharpness,
                               duration: max(0.025, Double(end - start) / rate)))
        }
        return result
    }

    /// A preview, release or replacement invalidates even a callback already on
    /// its way. The first pulse must be accepted before reporting success.
    package func play(_ left: [Float], _ right: [Float], preset: Bool = false) -> Bool {
        guard allowed(), tasks.scheduler.now() >= protectedUntil else { return false }
        let steps = Self.envelope(left, right)
        guard let first = steps.first, let last = steps.last else { return false }
        stop()
        self.preset = preset
        let token = generation
        guard deliver(first, generation: token) else { return false }
        // The first delivery can synchronously start a sleeping engine. Start
        // the timeline at acceptance so the next segment can't cut it short.
        let origin = tasks.scheduler.now() - first.start
        playbackMS = 1_000 * (last.start - first.start + last.duration)
        for step in steps.dropFirst() {
            let due = origin + step.start
            tasks.add(max(0, due - tasks.scheduler.now())) { [weak self] in
                guard let self, generation == token, tasks.scheduler.now() < due + step.duration else { return }
                _ = deliver(step, generation: token)
            }
        }
        return true
    }

    private func deliver(_ step: Step, generation token: Int) -> Bool {
        guard generation == token else { return false }
        playing = true
        guard allowed(), pulse(step.intensity, step.sharpness, step.duration) else {
            if generation == token { stop() }
            return false
        }
        return generation == token
    }

    /// A user-requested, finite grip check. It supersedes other previews but
    /// cannot interrupt the guarded Return warning or claim its receipt.
    package func testGrips(gain: Double) -> Bool {
        guard gain.isFinite, gain > 0, allowed(), tasks.scheduler.now() >= protectedUntil else { return false }
        stop()
        // Ignore the release/hover cue from the same button. A stop or a
        // guarded Return can still interrupt the test immediately.
        protectedUntil = .infinity
        guard deliver(.init(start: 0, intensity: min(1, 0.9 * gain), sharpness: 0.45, duration: 0.24),
                      generation: generation) else { return false }
        protectedUntil = tasks.scheduler.now() + 0.24
        return true
    }

    /// Required acknowledgement for the guarded Return on a controller with
    /// no trigger wall. An unsupported or rejected pulse cannot arm the guard.
    func warning() -> Bool {
        guard allowed() else { return false }
        stop()
        protectedUntil = .infinity
        guard deliver(.init(start: 0, intensity: 0.7, sharpness: 0.65, duration: 0.16), generation: generation) else { return false }
        protectedUntil = tasks.scheduler.now() + 0.16
        return true
    }

    /// A preset's delayed completion must not stop a later UI cue or warning.
    func stopPreset() { if preset { stop() } }

    package func stop() {
        generation &+= 1
        tasks.cancel()
        protectedUntil = -Double.infinity
        playbackMS = 0
        preset = false
        guard playing else { return }
        playing = false
        stopPulse()
    }
}
