// XP-110: the devices and codec of DSAudio's tests on every system — no microphone, speaker, Opus or Core Audio.
import DSRuntime
import Foundation
import PAL
@testable import DSAudio

/// A clock the tests move by hand (the same as ds-padTests' ConnectionClock).
final class TestClock {
    final class Job {
        var deadline: Double; let interval: Double?; let action: () -> Void
        var cancelled = false
        init(_ deadline: Double, _ interval: Double?, _ action: @escaping () -> Void) {
            self.deadline = deadline; self.interval = interval; self.action = action
        }
    }
    var now = 0.0
    var jobs: [Job] = []
    var scheduler: ConnectionScheduler {
        .init(now: { self.now }, schedule: { delay, interval, action in
            let job = Job(self.now + delay, interval, action); self.jobs.append(job)
            return { job.cancelled = true }
        })
    }
    var active: Int { jobs.filter { !$0.cancelled }.count }
    func advance(_ seconds: Double) {
        let end = now + seconds
        while let job = jobs.filter({ !$0.cancelled && $0.deadline <= end }).min(by: { $0.deadline < $1.deadline }) {
            now = job.deadline
            if let interval = job.interval { job.deadline += interval } else { job.cancelled = true }
            job.action()
        }
        now = end
    }
}

/// Every report with a payload decodes to one 480-frame block; an empty report is a lost frame, concealed.
final class FakeMicDecoder: MicFrameDecoder {
    var resets = 0
    func reset() { resets += 1 }
    func push(_ report: [UInt8], _ sink: (UnsafePointer<Float>, UInt32) -> Void) -> (received: Int, concealed: Int) {
        let block = [Float](repeating: report.isEmpty ? 0 : 0.25, count: 480)
        block.withUnsafeBufferPointer { sink($0.baseAddress!, 480) }
        return report.isEmpty ? (0, 1) : (1, 0)
    }
}

/// Encodes a report as 62 bytes: the first PCM sample scaled to a byte, then zeros. The priming rule is upstream's
/// (`ds5_speaker_tick_decide`, Drivers/BluetoothAudio/shared/ds5_protocol.c), restated.
final class FakeSpeakerEncoder: SpeakerFrameEncoder {
    var resets = 0, encoded: [Float] = []
    let framesPerReport = 1024
    func reset() { resets += 1 }
    func encode(_ pcm: UnsafePointer<Float>) -> [UInt8] {
        encoded.append(pcm[0])
        var bytes = [UInt8](repeating: 0, count: 62)
        bytes[0] = UInt8(max(0, min(255, (pcm[0] * 100).rounded())))
        return bytes
    }
    func decide(primed: Bool, available: UInt32) -> (read: UInt32, play: Bool, primed: Bool) {
        if !primed && available < 2048 { return (0, false, false) }
        if available >= 1024 { return (1024, true, true) }
        return (available, true, false)
    }
}

/// The system's default input, in memory.
final class FakeInputPin: DefaultInputPin {
    var devices: [AudioInputDevice] = [], current: UInt32?, refuse: Int32 = 0, sets: [UInt32] = []
    private var watchers: [(DispatchQueue, () -> Void)] = []
    func inputDevices() -> [AudioInputDevice] { devices }
    func defaultInput() -> UInt32? { current }
    func setDefaultInput(_ id: UInt32) -> Int32 {
        sets.append(id)
        if refuse == 0 { current = id }
        return refuse
    }
    var uses: [AudioInputUse] = []
    func inputUses() -> [AudioInputUse] { uses }
    func watch(on queue: DispatchQueue, _ changed: @escaping () -> Void) { watchers.append((queue, changed)) }
    /// Something else took the default input.
    func take(_ id: UInt32) { current = id; for (queue, changed) in watchers { queue.async(execute: changed) } }
}
