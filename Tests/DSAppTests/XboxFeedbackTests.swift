import DSConfig
import PAL
import PALTesting
import XCTest
@testable import DSApp
@testable import DSRuntime
@testable import DSTesting

/// Real PadSession and playback wiring with a virtual clock, recording injector and
/// fake motor. This exercises neither macOS permissions nor a physical vibration.
final class XboxFeedbackTests: XCTestCase {
    private func connect(_ rig: PadRig, accept: @escaping (Double, Double, Double) -> Bool) {
        let runtime = rig.pad.connection
        runtime.xboxPulse = accept
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        rig.clock.advance(by: 0.05)
        XCTAssertTrue(runtime.accepting)
        XCTAssertTrue(runtime.device?.isXbox == true)
        XCTAssertFalse(runtime.xboxIsPaused)
    }

    func testXboxReceivesPresetsAndWorkshopCuesWithoutSonyHIDOrUSBAudio() {
        let rig = PadRig(arguments: ["--test-feedback"]); defer { rig.close() }
        var pulses = 0, stops = 0
        let runtime = rig.pad.connection
        runtime.xboxStopPulse = { stops += 1 }
        connect(rig) { _, _, _ in pulses += 1; return true }
        XCTAssertFalse(rig.feedback.testing)
        XCTAssertFalse(rig.output.ready, "there is no Sony HID endpoint")
        XCTAssertTrue(HapticEvents.shared.emit("self-test"))
        XCTAssertGreaterThan(pulses, 0)
        let before = pulses
        XCTAssertTrue(VoiceCoilHaptics.shared.summon())
        rig.clock.advance(by: 0.1)
        XCTAssertGreaterThan(pulses, before)
        rig.feedback.show()
        rig.feedback.voiceCaptureStarted()
        XCTAssertFalse(rig.metering)
        XCTAssertTrue(rig.pads.writes.isEmpty)

        let beforeStop = stops
        runtime.xboxPaused(true)
        let paused = pulses
        rig.clock.advance(by: 1)
        XCTAssertEqual(pulses, paused)
        XCTAssertGreaterThan(stops, beforeStop)
        XCTAssertFalse(VoiceCoilHaptics.shared.summon())
        XCTAssertTrue(rig.pads.writes.isEmpty)
        runtime.xboxConnected(false)
        rig.plugIn()
        rig.clock.advance(by: 0.1)
        XCTAssertTrue(rig.output.ready)
        XCTAssertGreaterThan(rig.light, 0)
        XCTAssertEqual(pulses, paused)
    }

    func testRejectedMotorNeverReportsAWorkshopPreviewOrArmsReturn() {
        let rig = PadRig(); defer { rig.close() }
        var warnings = 0
        connect(rig) { _, _, duration in
            if duration == 0.16 { warnings += 1 }
            return false
        }
        XCTAssertFalse(HapticEvents.shared.emit("self-test"))
        XCTAssertFalse(VoiceCoilHaptics.shared.summon())
        attemptReturn(rig, preview: true)
        XCTAssertEqual(warnings, 1)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertTrue(rig.pads.writes.isEmpty)
    }

    func testRumbleWarningStillRequiresPreviewAndFullTravelToSendReturn() {
        let rig = PadRig(); defer { rig.close() }
        var warnings = 0
        connect(rig) { _, _, duration in
            if duration == 0.16 { warnings += 1 }
            return true
        }
        attemptReturn(rig, preview: false)
        XCTAssertEqual(warnings, 1)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        attemptReturn(rig, preview: true)
        XCTAssertEqual(warnings, 2)
        let keyDowns = rig.injector.sent.compactMap { intent -> String? in
            if case .key(let key, true, _, _) = intent { return key.name }
            return nil
        }
        XCTAssertEqual(keyDowns.count, 1)
        XCTAssertEqual(rig.injector.sent.count, 2)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertTrue(rig.pads.writes.isEmpty)
    }

    private func attemptReturn(_ rig: PadRig, preview: Bool) {
        let runtime = rig.pad.connection
        runtime.xboxInput(.init(buttons: ["lb"]))
        runtime.xboxInput(.init(buttons: ["lb", "down"]))
        rig.clock.advance(by: 0.2)
        if preview {
            runtime.xboxInput(.init(buttons: ["lb", "down"], rt: 0.6))
            rig.clock.advance(by: 0.05)
        }
        runtime.xboxInput(.init(buttons: ["lb", "down"], rt: 0.98))
        runtime.xboxInput(.init())
        rig.clock.advance(by: 0.1)
    }
}
