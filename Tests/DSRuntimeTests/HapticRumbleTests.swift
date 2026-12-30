import DSConfig
import Foundation
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class HapticRumbleTests: XCTestCase {
    private let span = 2_880 // 60 ms of 48 kHz PCM

    func testColdStartDoesNotTruncateTheFirstPulseOrTheLastShortTail() {
        let clock = ConnectionClock(), samples = [Float](repeating: 0.4, count: 2 * span + 1)
        var starts = [Double]()
        let motor = HapticRumble(scheduler: clock.scheduler, allowed: { true },
            pulse: { _, _, _ in
                if starts.isEmpty { clock.advance(0.11) }
                starts.append(clock.now)
                return true
            }, stop: {})
        XCTAssertTrue(motor.play(samples, samples, preset: true))
        XCTAssertEqual(motor.playbackMS, 145, accuracy: 0.01)
        clock.advance(0.059)
        XCTAssertEqual(starts.count, 1)
        clock.advance(0.062)
        guard starts.count == 3 else { return XCTFail("expected three pulses") }
        XCTAssertEqual(starts[1] - starts[0], 0.06, accuracy: 0.0001)
        XCTAssertEqual(starts[2] - starts[1], 0.06, accuracy: 0.0001)
    }

    func testColdStartProtectsTheEntireReturnWarningAfterAcceptance() {
        let clock = ConnectionClock()
        let motor = HapticRumble(scheduler: clock.scheduler, allowed: { true },
            pulse: { _, _, duration in if duration == 0.16 { clock.advance(0.2) }; return true }, stop: {})
        XCTAssertTrue(motor.warning())
        clock.advance(0.15)
        XCTAssertFalse(motor.testGrips(gain: 1))
        XCTAssertFalse(motor.play([1], [1]))
        clock.advance(0.02)
        XCTAssertTrue(motor.play([1], [1]))
        XCTAssertEqual(motor.playbackMS, 25, accuracy: 0.01)
    }

    func testGripCheckSurvivesButtonFeedbackButNotStopOrGuardedReturn() {
        let clock = ConnectionClock()
        var lengths = [Double]()
        let motor = HapticRumble(scheduler: clock.scheduler, allowed: { true },
            pulse: { _, _, length in lengths.append(length); return true }, stop: {})
        XCTAssertTrue(motor.testGrips(gain: 1))
        clock.advance(0.23)
        XCTAssertFalse(motor.play([1], [1]))
        XCTAssertFalse(motor.testGrips(gain: 1))
        clock.advance(0.02)
        XCTAssertTrue(motor.play([1], [1]))
        XCTAssertTrue(motor.testGrips(gain: 1))
        XCTAssertTrue(motor.warning())
        motor.stop()
        XCTAssertTrue(motor.play([1], [1]))
        XCTAssertEqual(lengths, [0.24, 0.025, 0.24, 0.16, 0.025])
    }

    func testManualGripCheckHonorsGainAndStopWithoutClaimingDelivery() {
        var allowed = true, accepted = false, calls = 0, stops = 0
        let motor = HapticRumble(allowed: { allowed }, pulse: { strength, _, duration in
            calls += 1
            XCTAssertEqual(strength, 0.45)
            XCTAssertEqual(duration, 0.24)
            return accepted
        }, stop: { stops += 1 })
        XCTAssertFalse(motor.testGrips(gain: 0))
        XCTAssertFalse(motor.testGrips(gain: .nan))
        XCTAssertFalse(motor.testGrips(gain: 0.5))
        accepted = true
        XCTAssertTrue(motor.testGrips(gain: 0.5))
        motor.stopPreset()
        XCTAssertEqual(stops, 1)
        motor.stop()
        allowed = false
        XCTAssertFalse(motor.testGrips(gain: 0.5))
        XCTAssertEqual(stops, 2)
        XCTAssertEqual(calls, 2)
    }

    func testEnvelopeUsesBothChannelsAndPreservesGapsAndDynamics() {
        let quiet = [Float](repeating: 0, count: span)
        let soft = [Float](repeating: 0.1, count: span)
        let loud = [Float](repeating: -0.7, count: span)
        let steps = HapticRumble.envelope(soft + quiet + quiet, quiet + quiet + loud)
        XCTAssertEqual(steps.map(\.start), [0, 0.12])
        XCTAssertEqual(steps.map(\.duration), [0.06, 0.06])
        XCTAssertLessThan(steps[0].intensity, steps[1].intensity)
        XCTAssertTrue(steps.allSatisfy { (0...1).contains($0.intensity) && (0...1).contains($0.sharpness) })
        XCTAssertEqual(HapticRumble.envelope([0], [1]).first?.duration, 0.025)
        XCTAssertTrue(HapticRumble.envelope(quiet, quiet).isEmpty)
        XCTAssertTrue(HapticRumble.envelope([1], []).isEmpty)
        XCTAssertTrue(HapticRumble.envelope([1], [.nan]).isEmpty)
        XCTAssertTrue(HapticRumble.envelope([.infinity], [1]).isEmpty)
    }

    func testStopReplacementAndPermissionLossDiscardPendingPulses() {
        let clock = ConnectionClock(), samples = [Float](repeating: 0.4, count: 4 * span)
        var allowed = true, starts = 0, stops = 0
        let motor = HapticRumble(scheduler: clock.scheduler, allowed: { allowed },
            pulse: { _, _, _ in starts += 1; return true }, stop: { stops += 1 })
        XCTAssertTrue(motor.play(samples, samples))
        XCTAssertEqual(starts, 1)
        clock.advance(0.065)
        XCTAssertEqual(starts, 2)
        let stale = clock.jobs.map(\.action)
        XCTAssertTrue(motor.play(samples, samples))
        stale.forEach { $0() }
        XCTAssertEqual(starts, 3)
        XCTAssertEqual(stops, 1)
        allowed = false
        clock.advance(0.07)
        XCTAssertEqual(stops, 2)
        allowed = true
        clock.advance(1)
        XCTAssertEqual(starts, 3)
        XCTAssertTrue(motor.play(samples, samples))
        motor.stop()
        clock.advance(1)
        XCTAssertEqual(starts, 4)
        XCTAssertEqual(stops, 3)
        XCTAssertEqual(clock.active, 0)
    }

    func testMotorRefusalNeverFallsThroughToSonyAndNeverClaimsAPlay() throws {
        let clock = ConnectionClock()
        var starts = 0
        let motor = HapticRumble(scheduler: clock.scheduler, allowed: { true },
            pulse: { _, _, _ in starts += 1; return false }, stop: {})
        let coils = VoiceCoilHaptics(output: .init(start: { XCTFail("unexpected USB output") }, running: { false }))
        coils.rumble = { motor }
        XCTAssertFalse(coils.summon())
        let playback = HapticPlayback(scheduler: clock.scheduler, motorPlayer: coils.player(gain: 1), write: { _ in
            XCTFail("unexpected HID report"); return false
        })
        playback.resumeRumble(motor, enabled: true)
        XCTAssertFalse(try playback.play(named: "click"))
        XCTAssertFalse(try playback.play(named: "recording-pulse"))
        let token = PressureInteraction.Token(connection: UUID(), generation: 1, arm: 1)
        XCTAssertFalse(playback.setInteraction(.init(token: token)))
        XCTAssertFalse(playback.ownsInteraction(token))
        XCTAssertEqual(starts, 3)
        clock.advance(1)
        XCTAssertEqual(starts, 3)
        XCTAssertEqual(clock.active, 0)
    }

    func testPresetCompletionDoesNotCutOffANewerPreviewOrWarning() throws {
        let clock = ConnectionClock()
        var durations: [Double] = []
        let motor = HapticRumble(scheduler: clock.scheduler, allowed: { true },
            pulse: { _, _, duration in durations.append(duration); return true }, stop: {})
        let coils = VoiceCoilHaptics()
        coils.rumble = { motor }
        let playback = HapticPlayback(scheduler: clock.scheduler, motorPlayer: coils.player(gain: 1), write: { _ in
            XCTFail("unexpected HID report"); return false
        })
        playback.resumeRumble(motor, enabled: true)
        XCTAssertTrue(try playback.play(named: "click"))
        let samples = [Float](repeating: 0.5, count: 10 * span)
        XCTAssertTrue(coils.playOnController(left: samples, right: samples))
        clock.advance(0.59)
        XCTAssertEqual(durations.count, 11)
        let token = PressureInteraction.Token(connection: UUID(), generation: 1, arm: 1)
        XCTAssertTrue(playback.setInteraction(.init(token: token)))
        XCTAssertTrue(playback.ownsInteraction(token))
        XCTAssertEqual(durations.last, 0.16)
        playback.returnArmed()
        XCTAssertFalse(coils.summon())
        XCTAssertEqual(durations.count, 12)
        playback.setHapticsEnabled(false)
        XCTAssertFalse(playback.ownsInteraction(token))
        XCTAssertFalse(playback.setInteraction(.init(token: token)))
        XCTAssertFalse(try playback.play(named: "click"))
    }

    func testDisconnectWhileAcknowledgingAWarningCannotGrantTheGuard() {
        let clock = ConnectionClock()
        let playback = HapticPlayback(scheduler: clock.scheduler, write: { _ in XCTFail("unexpected HID report"); return false })
        let motor = HapticRumble(scheduler: clock.scheduler, allowed: { true },
            pulse: { [weak playback] _, _, _ in playback?.suspend(); return true }, stop: {})
        playback.resumeRumble(motor, enabled: true)
        let token = PressureInteraction.Token(connection: UUID(), generation: 1, arm: 1)
        XCTAssertFalse(playback.setInteraction(.init(token: token)))
        XCTAssertFalse(playback.ownsInteraction(token))
    }
}
