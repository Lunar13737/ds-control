// End-to-end through PadSession and the upstream dispatcher, with a virtual clock,
// a recording injector and no controller, permissions or physical input events.
import DSConfig
import PAL
import PALTesting
import VoiceCoil
import XCTest
@testable import DSApp
@testable import DSRuntime
@testable import DSTesting

final class XboxRuntimeTests: XCTestCase {
    private func attach(_ rig: PadRig, neutral: Bool = true) -> ConnectionRuntime {
        let runtime = rig.pad.connection
        runtime.xboxConnected(true)
        if neutral { runtime.xboxInput(.init()) }
        XCTAssertEqual(runtime.deviceName, "Xbox")
        XCTAssertTrue(runtime.accepting)
        return runtime
    }

    private func publish(_ config: Configuration, to runtime: ConnectionRuntime) {
        let publish = runtime.configurationPublication(config)
        XCTAssertTrue(runtime.pauseConfiguration())
        publish()
        runtime.resumeConfiguration()
    }

    private func presses(_ rig: PadRig) -> [String] {
        rig.injector.sent.compactMap {
            if case .key(let key, true, _, _) = $0 { return key.name }
            return nil
        }
    }

    func testAllPhysicalSlotsAndPositiveUpArePreservedWithoutMotionOrContacts() {
        let buttons: [String: Buttons] = [
            "a": .cross, "b": .circle, "x": .square, "y": .triangle,
            "lb": .l1, "rb": .r1, "l3": .l3, "r3": .r3,
            "up": .dpadUp, "down": .dpadDown, "left": .dpadLeft, "right": .dpadRight,
            "view": .create, "menu": .options, "guide": .ps, "share": .touchpad
        ]
        for (name, physical) in buttons {
            let frame = PadFrame.xbox(.init(buttons: [name]), voiceButton: "touchpad", at: 1)
            XCTAssertEqual(frame.state.buttons, physical)
            XCTAssertEqual(frame.pressed, name == "share")
            XCTAssertEqual(frame.sample.actualR3, name == "r3")
            XCTAssertEqual(frame.touch, .ignored)
            XCTAssertEqual(frame.state.accel, .zero)
            XCTAssertNil(PageStatus.liveInput(frame)?["motion"])
        }
        let axes = ControllerSample(lx: -1, ly: 0.75, rx: 0.5, ry: -0.25, lt: 0.5, rt: 1)
        let frame = PadFrame.xbox(axes, voiceButton: "touchpad", at: 12345)
        XCTAssertEqual(frame.sample.leftX, -1); XCTAssertEqual(frame.sample.leftY, 0.75)
        XCTAssertEqual(frame.sample.rightX, 0.5); XCTAssertEqual(frame.sample.rightY, -0.25)
        XCTAssertEqual(frame.sample.l2, 0.5); XCTAssertEqual(frame.sample.r2, 1)
        XCTAssertEqual(frame.state.buttons, [.l2, .r2])
    }

    func testConnectHeldShowsLiveInputButRequiresNeutralBeforeDesktop() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig, neutral: false)
        runtime.xboxInput(.init(buttons: ["a", "b", "share"], lx: 1, lt: 1))
        rig.clock.advance(by: 1)
        XCTAssertEqual(runtime.frame?.state.buttons, [.cross, .circle, .touchpad, .l2])
        runtime.xboxInput(.init(rx: 0.8))
        rig.clock.advance(by: 0.5)
        XCTAssertTrue(rig.injector.offered.isEmpty)
        XCTAssertTrue(rig.held.isEmpty)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["b"]))
        XCTAssertEqual(rig.injector.heldButtons, .right)
        runtime.xboxConnected(false)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertNil(runtime.frame)
    }

    func testResumeFiltersRestingDriftOnlyOnTheDesktopAndAllowsTheNextClick() {
        for deadZone in [0.0, 0.1] {
            var config = Configuration.shipped
            config.parameters.numbers["cursorDeadzone"] = deadZone
            config.parameters.numbers["scrollDeadzone"] = deadZone
            let rig = PadRig(configuration: config); defer { rig.close() }
            let runtime = attach(rig)
            runtime.xboxInput(.init(buttons: ["view", "menu"]))
            let still = ControllerSample(lx: 0.12, ry: -0.14)
            runtime.xboxInput(still)
            runtime.xboxPaused(false)
            XCTAssertFalse(runtime.xboxAwaitingNeutral)
            XCTAssertEqual(runtime.frame?.sample.leftX, 0.12)
            XCTAssertEqual(runtime.frame?.sample.rightY, -0.14)
            for _ in 0..<12 {
                runtime.xboxInput(still)
                rig.clock.advance(by: 0.1)
            }
            XCTAssertTrue(rig.injector.sent.isEmpty)
            var click = still
            click.buttons = ["a"]
            runtime.xboxInput(click)
            XCTAssertEqual(rig.injector.heldButtons, .left)
            runtime.xboxInput(still)
            XCTAssertTrue(rig.injector.nothingHeld)
            runtime.xboxInput(.init(lx: 0.8, ry: -0.7))
            rig.clock.advance(by: 0.2)
            XCTAssertGreaterThan(rig.injector.pointerLocation.x, 0)
            XCTAssertTrue(rig.injector.sent.contains { if case .scroll = $0 { return true }; return false })
        }
    }

    func testResumeIdentifiesHeldControlsWithoutSynthesizingARelease() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        runtime.xboxInput(.init(buttons: ["view", "menu"]))
        runtime.xboxInput(.init(buttons: ["view"]))
        runtime.xboxPaused(false)
        XCTAssertEqual(runtime.xboxWait, .buttons)
        runtime.xboxInput(.init(rt: 0.1))
        XCTAssertEqual(runtime.xboxWait, .triggers)
        runtime.xboxInput(.init(lx: 0.15))
        XCTAssertEqual(runtime.xboxWait, .leftStick)
        runtime.xboxInput(.init(rx: 0.12, ry: 0.12))
        XCTAssertEqual(runtime.xboxWait, .rightStick)
        rig.clock.advance(by: 0.5)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        runtime.xboxInput(.init())
        XCTAssertNil(runtime.xboxWait)
        XCTAssertFalse(runtime.xboxAwaitingNeutral)
    }

    func testConstantStickTravelContinuesMovingAndScrollingAcrossHIDSilenceLimit() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        runtime.xboxInput(.init(lx: 0.75, ry: 0.9))
        rig.clock.advance(by: 0.4)
        let x = rig.injector.pointerLocation.x
        XCTAssertGreaterThan(x, 0)
        rig.injector.clear()
        rig.clock.advance(by: 0.15)
        XCTAssertGreaterThan(rig.injector.pointerLocation.x, x)
        XCTAssertTrue(rig.injector.sent.contains { if case .scroll = $0 { return true }; return false })
        runtime.xboxConnected(false)
        rig.injector.clear()
        rig.clock.advance(by: 1)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        XCTAssertTrue(rig.pads.writes.isEmpty)
    }

    func testStopPreemptsEitherOrderAndRemainsLatchedThroughReconnect() {
        for first in ["view", "menu"] {
            let rig = PadRig(); defer { rig.close() }
            let runtime = attach(rig)
            var stopped = 0, agentStops = 0
            runtime.onXboxStop = { stopped += 1 }
            rig.desk.coordinator.onAgentPick = { input, _, _ in
                if InputCoordinator.takeoverChord.isSubset(of: input.actualButtons) { agentStops += 1 }
            }
            runtime.xboxInput(.init(buttons: [first]))
            rig.clock.advance(by: 0.05)
            runtime.xboxInput(.init(buttons: ["view", "menu"]))
            runtime.xboxInput(.init(buttons: ["view", "menu", "x"]))
            runtime.xboxPaused(false)
            XCTAssertTrue(runtime.xboxIsPaused)
            XCTAssertEqual(stopped, 1); XCTAssertEqual(agentStops, 1)
            XCTAssertTrue(rig.injector.sent.isEmpty)
            runtime.xboxInput(.init())
            runtime.xboxConnected(false)
            runtime.xboxConnected(true)
            runtime.xboxInput(.init())
            runtime.xboxInput(.init(buttons: ["a"]))
            XCTAssertTrue(rig.injector.sent.isEmpty)
            runtime.xboxPaused(false)
            rig.clock.advance(by: 0.25)
            XCTAssertTrue(rig.injector.sent.isEmpty)
            runtime.xboxInput(.init())
            runtime.xboxInput(.init(buttons: ["a"]))
            XCTAssertEqual(rig.injector.heldButtons, .left)
            runtime.xboxInput(.init(buttons: ["a", "view", "menu"]))
            XCTAssertTrue(rig.injector.nothingHeld)
            XCTAssertEqual(stopped, 2)
        }
    }

    func testRevocationDuringDragReleasesAndRestoredAccessRequiresNeutral() {
        let rig = PadRig(); defer { rig.close() }
        var authorized = true
        rig.pad.connection.xboxOutputAllowed = { authorized }
        let runtime = attach(rig)
        runtime.xboxInput(.init(buttons: ["a"], lx: 0.5))
        XCTAssertEqual(rig.injector.heldButtons, .left)
        authorized = false
        rig.clock.advance(by: 0.010)
        XCTAssertTrue(runtime.xboxIsPaused)
        XCTAssertTrue(rig.injector.nothingHeld)
        rig.injector.clear()
        authorized = true
        rig.clock.advance(by: 0.3)
        XCTAssertFalse(runtime.xboxIsPaused)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
    }

    func testStopDuringDragReleasesWithoutTabOrAnExtraClick() {
        for first in ["view", "menu"] {
            let rig = PadRig(); defer { rig.close() }
            let runtime = attach(rig)
            runtime.xboxInput(.init(buttons: ["a"]))
            runtime.xboxInput(.init(buttons: ["a", first]))
            rig.clock.advance(by: 0.025)
            runtime.xboxInput(.init(buttons: ["a", "view", "menu"]))
            XCTAssertTrue(presses(rig).isEmpty)
            XCTAssertEqual(rig.injector.sent.count, 2)
            XCTAssertTrue(rig.injector.nothingHeld)
        }
    }

    func testPausedUIReceivesPadEventsAndCanRecordWithoutPostingAnyInput() {
        let rig = PadRig(); defer { rig.close() }
        var page: [PadMessage] = []
        let coordinator = rig.desk.coordinator
        coordinator.padSurface = { .window }
        coordinator.onPad = { message, _ in page.append(message) }
        rig.pad.connection.xboxOutputAllowed = { false }
        let runtime = attach(rig)
        runtime.xboxInput(.init(buttons: ["a"]))
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(ly: -1))
        runtime.xboxInput(.init())
        XCTAssertTrue(page.contains(.key(.init(key: .confirm, repeats: false))))
        XCTAssertTrue(page.contains(.key(.init(key: .down, repeats: false))))
        XCTAssertTrue(coordinator.startRecording(at: rig.clock.now, kind: .chord))
        runtime.xboxInput(.init(buttons: ["a", "b"]))
        runtime.xboxInput(.init())
        rig.clock.advance(by: 1.1)
        XCTAssertEqual(coordinator.recording.outcome, .trigger(Bindings.Trigger(.chord, ["cross", "circle"]).key))
        coordinator.padSurface = { nil }
        runtime.xboxInput(.init(buttons: ["x", "y", "share"], lx: 1, ry: 1, lt: 1, rt: 1))
        rig.clock.advance(by: 1)
        XCTAssertTrue(rig.injector.offered.isEmpty)
        XCTAssertTrue(rig.held.isEmpty)
    }

    func testXboxTakesOwnershipFromSonyAndReturnsItOnDetach() {
        let rig = PadRig(); defer { rig.close() }
        rig.plugIn()
        rig.controller.buttonA.setValue(1)
        XCTAssertEqual(rig.injector.heldButtons, .left)
        let runtime = attach(rig)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertFalse(rig.pads.isSeized(1))
        rig.controller.buttonA.setValue(0)
        rig.controller.buttonB.setValue(1)
        XCTAssertTrue(rig.injector.nothingHeld)
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
        runtime.xboxConnected(false)
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertEqual(runtime.deviceName, "DualSense")
        rig.report()
        XCTAssertTrue(rig.injector.nothingHeld)
        rig.controller.buttonB.setValue(0)
        rig.controller.buttonB.setValue(1)
        XCTAssertEqual(rig.injector.heldButtons, .right)
    }

    func testGameEntryDropsHeldInputAndReturnCannotReplayGamePresses() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        runtime.frontAppDetails = { .init(bundleID: "game", category: "public.app-category.games", executable: nil) }
        runtime.xboxInput(.init(buttons: ["a"]))
        runtime.frontAppChanged("game")
        XCTAssertEqual(runtime.connectionState, "handedBack")
        XCTAssertTrue(rig.injector.nothingHeld)
        rig.injector.clear()
        runtime.xboxInput(.init(buttons: ["b"], lx: 1))
        runtime.frontAppDetails = { nil }
        runtime.frontAppChanged("editor")
        rig.clock.advance(by: 0.3)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
    }

    func testShareAndStockViewCanBothDictateAndStopDoesNotAutoSend() {
        for button in ["share", "view"] {
            let rig = PadRig(); defer { rig.close() }
            let runtime = attach(rig)
            runtime.autoSend = true
            runtime.xboxInput(.init(buttons: [button]))
            rig.clock.advance(by: 0.7)
            XCTAssertEqual(rig.held, [true])
            runtime.xboxInput(.init(buttons: ["view", "menu"]))
            rig.clock.advance(by: 1)
            XCTAssertEqual(rig.held, [true, false])
            XCTAssertTrue(rig.injector.sent.isEmpty)
        }
    }

    func testCustomViewBindingTakesPriorityOverVoiceAndRoundTrips() throws {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        var config = Configuration.builtIn
        config.base["create"] = .mouse_left
        let restored = try Configuration.validated(config.encoded(differencesOnly: true))
        publish(restored, to: runtime)
        runtime.xboxInput(.init(buttons: ["view"]))
        rig.clock.advance(by: 0.8)
        XCTAssertTrue(rig.held.isEmpty)
        // The shared engine sends a click from this slot. Only A and B support dragging.
        let left = rig.injector.sent.compactMap { event -> Bool? in
            if case .button(.left, let down, _, _) = event { return down }
            return nil
        }
        XCTAssertEqual(left, [true, false])
        runtime.xboxInput(.init())
        XCTAssertTrue(rig.injector.nothingHeld)
    }

    func testCustomChordAndMacroDelayStopAtTheSameEmergencyBoundary() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        var config = Configuration.builtIn
        config.triggers[Bindings.Trigger(.chord, ["cross", "circle"])] = .user("test")
        config.sequences["user:test"] = [.text("first"), .delay(500), .text("last")]
        publish(config, to: runtime)
        runtime.xboxInput(.init(buttons: ["a", "b"]))
        runtime.xboxInput(.init())
        XCTAssertEqual(rig.desk.coordinator.macros.running, "user:test")
        XCTAssertTrue(rig.injector.nothingHeld)
        rig.desk.coordinator.testMacro([.delay(500), .text("also cancelled")]) { _ in }
        runtime.xboxInput(.init(buttons: ["view", "menu"]))
        rig.injector.clear()
        rig.clock.advance(by: 1)
        XCTAssertNil(rig.desk.coordinator.macros.running)
        XCTAssertNil(rig.desk.coordinator.tester.running)
        XCTAssertTrue(rig.injector.sent.isEmpty)
    }

    func testWheelAndVirtualKeyboardUseTheSharedOwnersAndAreCancelledOnRemoval() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        var config = Configuration.builtIn
        config.wheels = .init(main: [.up: .init(symbol: "clipboard", name: "Copy", content: .action(.copy))])
        publish(config, to: runtime)
        runtime.xboxInput(.init(lt: 1, rt: 1))
        XCTAssertEqual(rig.desk.coordinator.owner, .wheel)
        runtime.xboxInput(.init(ry: 1, lt: 1, rt: 1))
        runtime.xboxInput(.init())
        XCTAssertFalse(presses(rig).isEmpty)
        XCTAssertEqual(rig.desk.coordinator.owner, .desktop)
        runtime.xboxInput(.init(buttons: ["l3", "r3"]))
        rig.clock.advance(by: 0.7)
        XCTAssertEqual(rig.desk.coordinator.owner, .keyboard)
        runtime.xboxConnected(false)
        XCTAssertFalse(rig.desk.coordinator.padKeyboard.isOpen)
        XCTAssertTrue(rig.injector.nothingHeld)
    }

    func testApplicationProfileAndMacroLayerAreAppliedToXbox() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        var config = Configuration.builtIn
        var editor = Configuration.shippedGlobal
        editor.base["cross"] = .mouse_right
        config.apps["editor"] = editor
        publish(config, to: runtime)
        runtime.frontAppChanged("editor")
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.injector.heldButtons, .right)
        runtime.xboxInput(.init())
        runtime.frontAppChanged(nil)
        runtime.xboxInput(.init(buttons: ["lb"]))
        rig.clock.advance(by: 0.4)
        XCTAssertEqual(rig.desk.session.state.layer, .macro)
        runtime.xboxInput(.init(buttons: ["lb", "x"]))
        runtime.xboxInput(.init())
        XCTAssertFalse(presses(rig).isEmpty)
        XCTAssertTrue(rig.injector.nothingHeld)
    }

    func testPendingReleaseBlocksNewControllerUntilTheRetrySucceeds() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        runtime.xboxInput(.init(buttons: ["a"]))
        rig.injector.fails = { $0.isRelease }
        runtime.xboxConnected(false)
        XCTAssertTrue(runtime.cleanupPending)
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["b"]))
        XCTAssertEqual(rig.injector.heldButtons, .left)
        rig.injector.fails = { _ in false }
        rig.clock.advance(by: 0.1)
        XCTAssertFalse(runtime.cleanupPending)
        XCTAssertTrue(rig.injector.nothingHeld)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["b"]))
        XCTAssertEqual(rig.injector.heldButtons, .right)
    }

    func testStopReleasesAnApplicationSwitchAndRejectsLateInputAfterShutdown() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        runtime.xboxInput(.init(buttons: ["rb"]))
        rig.clock.advance(by: 0.8)
        XCTAssertTrue(rig.desk.session.switching)
        runtime.xboxInput(.init(buttons: ["view", "menu"]))
        XCTAssertTrue(rig.injector.nothingHeld)
        XCTAssertFalse(rig.desk.session.switching)
        runtime.stop()
        rig.injector.clear()
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        runtime.xboxInput(.init(buttons: ["a"]))
        rig.clock.advance(by: 1)
        XCTAssertTrue(rig.injector.sent.isEmpty)
    }
}
