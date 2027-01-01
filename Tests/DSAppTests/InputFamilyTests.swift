// The real ConnectionRuntime, driven by a fake HID endpoint and explicit
// GameController samples. All desktop events stay in the recording injector.
import PAL
import PALTesting
import XCTest
@testable import DSApp
@testable import DSRuntime
@testable import DSTesting

final class InputFamilyTests: XCTestCase {
    func testXboxOnlyReleasesSonyAndNeverFallsBackUntilAutoIsSelected() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = rig.pad.connection
        XCTAssertEqual(runtime.inputFamily, .auto)
        rig.plugIn()
        rig.controller.buttonA.setValue(1)
        XCTAssertEqual(rig.injector.heldButtons, .left)
        runtime.selectInputFamily(.xbox)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertFalse(rig.pads.isSeized(1))
        XCTAssertFalse(runtime.accepting)
        XCTAssertNil(runtime.frame)
        XCTAssertEqual(runtime.hidCount, 0)
        XCTAssertEqual(runtime.connectionState, "notDetected")
        rig.injector.clear()
        rig.controller.buttonA.setValue(0); rig.controller.buttonB.setValue(1)
        runtime.xboxConnected(true, transport: .usb)
        runtime.xboxInput(.init(buttons: ["a"], lx: 1))
        rig.clock.advance(by: 0.1)
        XCTAssertTrue(runtime.xboxAwaitingNeutral)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
        runtime.xboxConnected(false)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertNil(runtime.device)
        XCTAssertFalse(rig.pads.isSeized(1))
        runtime.selectInputFamily(.auto)
        XCTAssertEqual(runtime.deviceName, "DualSense")
        rig.report()
        XCTAssertTrue(rig.injector.nothingHeld)
        rig.controller.buttonB.setValue(0); rig.controller.buttonB.setValue(1)
        XCTAssertEqual(rig.injector.heldButtons, .right)
    }

    func testSonyOnlyDropsXboxAndIgnoresLateReattachmentsEvenWhenOffline() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = rig.pad.connection
        runtime.xboxConnected(true); runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
        runtime.selectInputFamily(.dualsense)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertEqual(runtime.connectionState, "notDetected")
        XCTAssertTrue(runtime.xboxSessionID.isEmpty)
        rig.injector.clear()
        runtime.xboxConnected(true, transport: .usb)
        runtime.xboxInput(.init()); runtime.xboxInput(.init(buttons: ["a"], lx: 1))
        rig.clock.advance(by: 0.2)
        XCTAssertFalse(runtime.xboxActive)
        XCTAssertNil(runtime.frame)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        rig.plugIn()
        rig.controller.buttonB.setValue(1)
        runtime.xboxConnected(true)
        runtime.xboxInput(.init()); runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(runtime.deviceName, "DualSense")
        XCTAssertEqual(rig.injector.heldButtons, .right)
        runtime.selectInputFamily(.auto)
        runtime.xboxConnected(true)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertEqual(runtime.deviceName, "Xbox")
    }

    func testManualSonyHandoffNeedsOneFullyReleasedReportIncludingTouchAndSticks() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = rig.pad.connection
        runtime.xboxConnected(true); runtime.xboxInput(.init())
        rig.plugIn()
        rig.controller.leftThumbstick.setValueForXAxis(1, yAxis: 0)
        rig.controller.touch([(1, 10, 10)])
        runtime.selectInputFamily(.dualsense)
        XCTAssertEqual(runtime.deviceName, "DualSense")
        rig.report()
        rig.controller.buttonA.setValue(1)
        rig.clock.advance(by: 0.15)
        rig.controller.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        rig.controller.buttonA.setValue(0)
        rig.controller.buttonB.setValue(1)
        rig.controller.touch([])
        rig.clock.advance(by: 0.15)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        rig.controller.buttonB.setValue(0)
        rig.controller.buttonA.setValue(1)
        XCTAssertEqual(rig.injector.heldButtons, .left)
    }

    func testPreferenceDuringReconfigurationDefersDiscoveryAndPreservesAmbiguity() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = rig.pad.connection
        XCTAssertTrue(runtime.pauseConfiguration())
        runtime.discardDiscovery()
        runtime.selectInputFamily(.xbox)
        rig.pads.attach(id: 1); rig.pads.attach(id: 2)
        runtime.resumeConfiguration()
        XCTAssertFalse(rig.pads.started)
        XCTAssertTrue(rig.pads.writes.isEmpty)
        XCTAssertEqual(runtime.connectionState, "notDetected")
        runtime.selectInputFamily(.dualsense)
        XCTAssertTrue(rig.pads.started)
        XCTAssertEqual(runtime.connectionState, "ambiguous")
        XCTAssertFalse(runtime.accepting)
        XCTAssertTrue(rig.pads.writes.isEmpty)
        rig.pads.detach(2); rig.report()
        XCTAssertEqual(runtime.connectionState, "connected")
        XCTAssertEqual(runtime.deviceName, "DualSense")
    }

    func testChangingSelectionOrReconnectingNeverClearsAnXboxStop() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = rig.pad.connection
        runtime.xboxConnected(true); runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["view", "menu"]))
        runtime.xboxConnected(false)
        runtime.selectInputFamily(.dualsense)
        runtime.selectInputFamily(.xbox)
        runtime.xboxConnected(true)
        runtime.selectInputFamily(.auto)
        runtime.xboxInput(.init()); runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertTrue(runtime.xboxIsPaused)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        runtime.xboxInput(.init()); runtime.xboxPaused(false)
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
    }

    func testReleaseFailureBlocksTheReplacementUntilOldInputsAreUp() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = rig.pad.connection
        rig.plugIn()
        rig.controller.buttonA.setValue(1)
        rig.injector.fails = { $0.isRelease }
        runtime.selectInputFamily(.xbox)
        runtime.xboxConnected(true)
        runtime.xboxInput(.init()); runtime.xboxInput(.init(buttons: ["b"]))
        rig.clock.advance(by: 1.25)
        XCTAssertTrue(runtime.cleanupPending)
        XCTAssertFalse(runtime.accepting)
        XCTAssertEqual(rig.injector.heldButtons, .left)
        rig.injector.fails = { _ in false }
        rig.clock.advance(by: 1)
        XCTAssertFalse(runtime.cleanupPending)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertTrue(runtime.xboxAwaitingNeutral)
        runtime.xboxInput(.init()); runtime.xboxInput(.init(buttons: ["b"]))
        XCTAssertEqual(rig.injector.heldButtons, .right)
    }
}
