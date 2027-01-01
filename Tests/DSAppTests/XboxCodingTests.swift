// Xbox coding workflow, using the application's dispatcher with a virtual clock.
// No microphone, desktop application, haptic device or real injector is opened.
import DSConfig
import PAL
import PALTesting
import XCTest
@testable import DSApp
@testable import DSRuntime
@testable import DSTesting

final class XboxCodingTests: XCTestCase {
    private func attach(_ rig: PadRig) -> ConnectionRuntime {
        let runtime = rig.pad.connection
        // PadRig seeds its coordinator with the bare factory table. Publish
        // the profile the Mac loads at startup, including saved user macros.
        let publish = runtime.configurationPublication(Configuration.live)
        XCTAssertTrue(runtime.pauseConfiguration())
        publish()
        runtime.resumeConfiguration()
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        return runtime
    }

    func testViewUsesOneHoldAndReleasesWithoutAutomaticReturn() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        XCTAssertFalse(runtime.autoSend)
        let threshold = Configuration.shipped.parameters.touchpadHoldThreshold
        runtime.xboxInput(.init(buttons: ["view"]))
        rig.clock.advance(by: threshold - 0.02)
        XCTAssertTrue(rig.held.isEmpty)
        rig.clock.advance(by: 0.5)
        XCTAssertEqual(rig.held, [true])
        runtime.xboxInput(.init())
        rig.clock.advance(by: 1.2)
        XCTAssertEqual(rig.held, [true, false])
        XCTAssertTrue(rig.toggled.isEmpty)
        XCTAssertTrue(rig.injector.sent.isEmpty)
        XCTAssertFalse(rig.pad.voice.busy)
    }

    func testViewHeldAcrossResumeCannotStartSpeechUntilReleased() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        runtime.xboxPaused(true)
        runtime.xboxInput(.init(buttons: ["view"]))
        runtime.xboxPaused(false)
        rig.clock.advance(by: 1)
        XCTAssertTrue(runtime.xboxAwaitingNeutral)
        XCTAssertTrue(rig.held.isEmpty)
        runtime.xboxInput(.init())
        XCTAssertFalse(runtime.xboxAwaitingNeutral)
        runtime.xboxInput(.init(buttons: ["view"]))
        rig.clock.advance(by: 0.5)
        runtime.xboxRevoke()
        rig.clock.advance(by: 1)
        XCTAssertEqual(rig.held, [true, false])
        XCTAssertTrue(rig.injector.sent.isEmpty)
    }

    func testShoulderChordOpensAidaOnceWithoutSwitchingWindows() {
        for first in ["lb", "rb"] {
            let rig = PadRig(); defer { rig.close() }
            let runtime = attach(rig)
            var toggles = 0
            rig.desk.coordinator.toggleAida = { toggles += 1 }
            runtime.xboxInput(.init(buttons: [first]))
            rig.clock.advance(by: 0.04)
            runtime.xboxInput(.init(buttons: ["lb", "rb"]))
            rig.clock.advance(by: 0.7)
            runtime.xboxInput(.init())
            rig.clock.advance(by: 0.5)
            XCTAssertEqual(toggles, 1, first)
            XCTAssertFalse(rig.desk.session.switching)
            XCTAssertTrue(rig.injector.sent.isEmpty)
        }
    }

    func testAidaKeepsNavigationAndHoldToTalkWithoutExtraTyping() {
        let rig = PadRig(); defer { rig.close() }
        let runtime = attach(rig)
        let coordinator = rig.desk.coordinator
        var navigation: [PadMessage] = []
        coordinator.aidaOpen = { true }
        coordinator.aidaReach = { .page }
        coordinator.onPad = { event, surface in
            if surface == .aida { navigation.append(event) }
        }
        rig.clock.advance(by: 0.05)
        runtime.xboxInput(.init(buttons: ["down"]))
        runtime.xboxInput(.init())
        XCTAssertTrue(navigation.contains(.key(.init(key: .down, repeats: false))))
        runtime.xboxInput(.init(buttons: ["view"]))
        rig.clock.advance(by: 0.5)
        runtime.xboxInput(.init())
        rig.clock.advance(by: 1.2)
        XCTAssertEqual(rig.held, [true, false])
        XCTAssertTrue(rig.injector.sent.isEmpty)
    }

    func testRightShoulderYRoutesToSavedOpenMacroAlongsideAidaAndMemo() throws {
        var config = Configuration.shipped
        let chord = Bindings.Trigger(.chord, ["r1", "triangle"])
        config.triggers[chord] = .user("editor")
        config.sequences["user:editor"] = [.open("org.example.editor")]
        let saved = try Configuration.validated(config.encoded(differencesOnly: true))
        XCTAssertEqual(saved.sequences["user:editor"], [.open("org.example.editor")])
        let rig = PadRig(configuration: saved); defer { rig.close() }
        let runtime = attach(rig)
        let coordinator = rig.desk.coordinator
        var invoked: [String] = []
        // Record the requested macro at the last gate before its first step.
        // Returning false prevents even the fake host from opening anything.
        coordinator.macros.allowed = { [weak coordinator] in
            if let name = coordinator?.macros.running { invoked.append(name) }
            return false
        }
        coordinator.toggleAida = { XCTFail("Unexpected AIDA") }
        coordinator.toggleMemo = { XCTFail("Unexpected memo") }
        runtime.xboxInput(.init(buttons: ["rb"]))
        rig.clock.advance(by: 0.04)
        runtime.xboxInput(.init(buttons: ["rb", "y"]))
        rig.clock.advance(by: 0.15)
        runtime.xboxInput(.init())
        rig.clock.advance(by: 0.6)
        XCTAssertEqual(invoked, ["user:editor"])
        XCTAssertTrue(rig.injector.sent.isEmpty)
    }

    func testGuardedReturnRequiresAcceptedWarningAndIntermediateTriggerTravel() {
        for (accept, travel) in [(true, [0.6, 1.0]), (false, [0.6, 1.0]), (true, [1.0])] {
            let rig = PadRig(); defer { rig.close() }
            let runtime = attach(rig)
            var warned = false
            runtime.xboxPulse = { _, _, _ in warned = true; return accept }
            runtime.xboxInput(.init(buttons: ["lb"]))
            rig.clock.advance(by: 0.3)
            runtime.xboxInput(.init(buttons: ["lb", "down"]))
            XCTAssertTrue(warned)
            XCTAssertEqual(rig.desk.session.interacting, accept)
            XCTAssertTrue(rig.injector.sent.isEmpty)
            for depth in travel {
                runtime.xboxInput(.init(buttons: ["lb", "down"], rt: depth))
                rig.clock.advance(by: 0.03)
            }
            runtime.xboxInput(.init())
            let keys = rig.injector.sent.compactMap { event -> String? in
                if case .key(let key, true, _, _) = event { return key.name }
                return nil
            }
            XCTAssertEqual(keys, accept && travel.count == 2 ? [Key.enter.name] : [])
            XCTAssertTrue(rig.injector.nothingHeld)
        }
    }
}
