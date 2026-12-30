import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

final class LabTests: XCTestCase {
    private func lab() -> (Lab, () -> [[UInt8]?]) {
        let lab = Lab()
        var triggers: [[UInt8]?] = []
        lab.setTrigger = { triggers.append($0) }
        lab.transport = { "usb" }
        return (lab, { triggers })
    }
    private func state(_ timestamp: UInt32, r2: Double = 0) -> InputState {
        var state = InputState(); state.timestamp = timestamp; state.r2 = r2
        state.gyro = [90, 0, 0]; state.accel = [0, 1, 0]; state.leftY = 0.5
        return state
    }

    func testEffectsAreValidSlopes() {
        for name in Lab.effects.keys { XCTAssertEqual(Lab.effectBytes(name)?.first, 0x21, name) }
        XCTAssertNil(Lab.effectBytes("nope"))
    }
    func testXboxCapturesSticksAndTriggersWithoutSensorOrAdaptiveTriggerClaims() throws {
        let (lab, triggers) = lab()
        XCTAssertTrue(lab.start(effect: "firm", touch: true, xbox: true))
        XCTAssertFalse(lab.touchClaimed)
        XCTAssertEqual(lab.effect, "off")
        let physical = ControllerSample(lx: -0.25, ly: 0.5, rx: 0.8, ry: -0.7, lt: 0.35, rt: 0.9)
        for time in [3.0, 3.01] { lab.frame(.xbox(physical, voiceButton: "touchpad", at: time)) }
        let rows = try XCTUnwrap(lab.read()["samples"] as? [[Double]])
        XCTAssertEqual(rows.count, 2)
        let first = try XCTUnwrap(rows.first)
        XCTAssertEqual(Array(first[1...6]), [0, 0, 0, 0, 0, 0])
        XCTAssertEqual(Array(first[7...15]), [0.9, -0.25, 0.5, 0.8, -0.7, 0, 0, 0, 0.35])
        XCTAssertEqual(try XCTUnwrap(rows.last?.first), 0.01, accuracy: 1e-6)
        lab.frame(.init(sample: .init(), touch: .ignored, pressed: false, state: state(500)))
        XCTAssertFalse(lab.capturing)
        XCTAssertTrue(triggers().isEmpty)
        XCTAssertTrue(lab.start(effect: "soft"))
        XCTAssertEqual(triggers().last!, Lab.effectBytes("soft"))
    }
    func testRecordsOnlyWhileCapturingInThePageFrame() {
        let (lab, triggers) = lab()
        lab.record(state(0))
        XCTAssertTrue(lab.start(effect: "bow"))
        XCTAssertEqual(triggers().last!, Lab.effectBytes("bow"))
        lab.record(state(4_294_967_000, r2: 0.5))
        lab.record(state(4_294_967_000))          // the same report again
        lab.record(state(2_704, r2: 1))           // wrapped: 3000 ticks = 1 ms later
        let rows = lab.read()["samples"] as! [[Double]]
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1][0], 0.001, accuracy: 1e-9)
        XCTAssertEqual(rows[0][1], .pi / 2, accuracy: 1e-9)   // gyro x, rad/s
        XCTAssertEqual(rows[0][6], 1, accuracy: 1e-9)         // accel z (out of the face) = y of the report
        XCTAssertEqual(rows[0][9], 0.5, accuracy: 1e-9)       // left stick y
        XCTAssertEqual(rows[1][7], 1)
        XCTAssertFalse(lab.start(effect: "nope"))
    }
    /// LAB-DICE: the first finger on the touchpad rides along in each sample, and the page can have the pad to itself.
    func testTouchRidesInTheSamplesAndIsClaimedOnlyWhileAsked() {
        let (lab, _) = lab()
        XCTAssertTrue(lab.start(effect: "off")); XCTAssertFalse(lab.touchClaimed)
        XCTAssertTrue(lab.start(effect: "off", touch: true)); XCTAssertTrue(lab.touchClaimed)
        var down = state(3_000, r2: 0.8); down.l2 = 0.7; down.touch[0] = TouchPoint(active: true, id: 1, x: 1919, y: 0)      // top right corner
        var lifted = state(6_000); lifted.touch[0] = TouchPoint(active: false, id: 1, x: 0, y: 0)
        lab.record(down); lab.record(lifted)
        let rows = lab.read()["samples"] as! [[Double]]
        XCTAssertEqual(rows[0].count, 16)
        XCTAssertEqual(Array(rows[0][12...14]), [1, 1, 1])
        XCTAssertEqual(Array(rows[1][12...14]), [1, 1, 0])       // lifted: where it last was
        XCTAssertEqual(rows[0][7], 0.8)
        XCTAssertEqual(rows[0][15], 0.7)
        XCTAssertEqual(rows[1][15], 0)
        lab.stop(); XCTAssertFalse(lab.touchClaimed)
    }
    func testAPageThatStopsReadingEndsTheCaptureAndLetsR2Go() {
        let (lab, triggers) = lab()
        var now = 0.0; lab.now = { now }
        XCTAssertTrue(lab.start(effect: "soft"))
        now = Lab.idleTimeout + 0.1
        lab.record(state(1))
        XCTAssertFalse(lab.capturing)
        XCTAssertNil(triggers().last!)
    }
    func testDropsTheOldestBeyondCapacity() {
        let (lab, _) = lab()
        XCTAssertTrue(lab.start(effect: "off"))
        for i in 0..<(Lab.capacity + 5) { lab.record(state(UInt32(i + 1) * 3000)) }
        let read = lab.read()
        XCTAssertEqual((read["samples"] as! [[Double]]).count, Lab.capacity)
        XCTAssertEqual(read["dropped"] as? Int, 5)
    }
    func testLabLayerSitsAboveTheInterfaceStepAndBelowTheRecordingPulse() {
        var frames: [HapticFrame] = []
        let playback = HapticPlayback(scheduler: ConnectionClock().scheduler, write: { frames.append($0); return true })
        playback.resume(enabled: true)
        playback.padSections(true)
        let step = frames.last!.right, bow = Lab.effectBytes("bow")!
        playback.labTrigger(bow); XCTAssertEqual(frames.last!.right, bow)
        playback.labTrigger(nil); XCTAssertEqual(frames.last!.right, step)
        playback.labTrigger(bow)
        _ = playback.beginSpeech(immediate: true)
        XCTAssertNotEqual(frames.last!.right, bow)
        playback.suspend()
    }
    func testEveryCueIsAnEvent() throws {
        for cue in LabCue.allCases { XCTAssertEqual(Names.table.events[cue.event]?.cue, cue.event) }
        let rig = try PageRig(); defer { rig.close() }
        XCTAssertNotNil(rig.host().commands["labRead"])
    }
}
