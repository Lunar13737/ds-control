// The input coordinator with nothing of a system behind it: a frame from the controller goes in, and what the injector
// is asked to send comes out. The coordinator's own behaviour is tested in ds-padTests (macOS); these run on every
// system and hold the seam (`InputHost`, `InputSurroundings`).

import DSConfig
import PAL
import PALTesting
import XCTest
@testable import DSRuntime

final class InputCoordinatorTests: XCTestCase {
    private final class Feel: InteractionFeel {
        var approaching: [Bool] = []
        func setInteraction(_ demand: PressureInteraction.Demand) -> Bool { true }
        func clearInteraction(_ token: PressureInteraction.Token) {}
        func ownsInteraction(_ token: PressureInteraction.Token) -> Bool { true }
        func returnArmed() {}
        func wheelApproach(_ on: Bool) { approaching.append(on) }
    }
    private final class Log: KeyLogging {
        var enabled = false
        func record(_ text: String) {}
    }
    private final class Rig {
        let injector = FakeInjector(), clock = VirtualLoop(), apps = FakeDesktopApps(), session = FakeSession(), feel = Feel()
        var front: InputCoordinator.Target? = .init(pid: 1, launch: 1)
        var touchClaimed = false, handedOver = 0
        private(set) var exits: (() -> Void)?
        private(set) var coordinator: InputCoordinator!
        init(_ configuration: Configuration = .builtIn) {
            let clock = clock, pointer = PointerOutput(injector: injector, clock: clock, bounds: { CGRect(x: 0, y: 0, width: 1920, height: 1080) })
            let keys = KeyOutput(injector: injector), desk = DeskOutput(keys: keys, pointer: pointer, configuration: { configuration })
            let feel = feel
            let host = InputHost(pointer: { pointer }, execute: { desk.execute($0) }, feel: { feel }, keyLog: Log(), cue: { _ in },
                                 open: { _ in false }, media: { _ in }, handoff: { [unowned self] in handedOver += 1 }, lockScreen: { _ in },
                                 touchClaimed: { [unowned self] in touchClaimed })
            coordinator = InputCoordinator(
                configuration: configuration, keyboard: keys, host: host,
                surroundings: .init(foreground: apps, session: session, appExited: { [unowned self] in exits = $0; return Cancellation {} }),
                target: { [unowned self] in front }, sessionAvailable: { [session] in session.isActive })
            coordinator.begin(.init(), at: 0)
        }
        func frame(_ buttons: Set<DesktopInput.Button>, at now: Double) { coordinator.receive(.init(buttons: buttons), cause: .input, at: now) }
    }

    func testDictationWaitsForFocusAndStopsWithoutRequestingItAgain() {
        let rig = Rig()
        var resume: (() -> Void)?, sent: [Bool] = []
        rig.coordinator.prepareDictation = { resume = $0 }
        rig.coordinator.postDictation = { sent.append($0) }
        rig.coordinator.toggleDictation()
        XCTAssertTrue(sent.isEmpty)
        XCTAssertFalse(rig.coordinator.stage.toggled)
        resume?()
        XCTAssertEqual(sent, [true, false])
        XCTAssertTrue(rig.coordinator.stage.toggled)
        resume = nil
        rig.coordinator.toggleDictation()
        XCTAssertNil(resume)
        XCTAssertFalse(rig.coordinator.stage.toggled)
        XCTAssertEqual(sent, [true, false, true, false])
    }

    func testBlockedVoiceCannotStartAfterWaitingForFocus() {
        let rig = Rig()
        var resume: (() -> Void)?
        rig.coordinator.prepareDictation = { resume = $0 }
        rig.coordinator.postDictation = { _ in XCTFail("Unexpected dictation key") }
        rig.coordinator.toggleDictation()
        XCTAssertNotNil(resume)
        rig.coordinator.session.voiceBlocked = true
        resume?()
        XCTAssertFalse(rig.coordinator.stage.toggled)
    }

    func testCrossIsTheLeftButtonWhileItIsHeld() {
        let rig = Rig()
        rig.frame([.cross], at: 0.1)
        XCTAssertEqual(rig.injector.heldButtons, .left)
        rig.frame([], at: 0.2)
        XCTAssertEqual(rig.injector.heldButtons, [])
        XCTAssertEqual(rig.injector.sent.count, 2)
    }

    func testAKeyGoesDownAndUp() {
        let rig = Rig()
        rig.frame([.square], at: 0.1); rig.frame([], at: 0.2)
        XCTAssertFalse(rig.injector.sent.isEmpty)
        XCTAssertTrue(rig.injector.heldKeys.isEmpty)
    }

    func testLockingTheSessionStopsWhatNeedsATargetAndUnlockingBringsItBack() {
        let rig = Rig(), c = rig.coordinator!
        XCTAssertNotNil(c.touchpadTarget(physical: .init(), desktop: true))
        rig.session.send(.locked)
        XCTAssertFalse(c.available); XCTAssertNil(c.touchpadTarget(physical: .init(), desktop: true))
        rig.session.send(.unlocked)
        XCTAssertTrue(c.available); XCTAssertNotNil(c.touchpadTarget(physical: .init(), desktop: true))
        rig.session.send(.screensChanged)
        XCTAssertTrue(c.available)
    }

    func testAnotherAppInFrontOrQuittingIsNoticed() {
        let rig = Rig()
        var seen = 0
        rig.coordinator.onTouchpadContext = { _, _ in seen += 1 }
        rig.apps.bring(rig.apps.start("b")); XCTAssertEqual(seen, 1)
        rig.exits?(); XCTAssertEqual(seen, 2)
    }

    func testAFingerMovesThePointerUnlessAPageHasTheTouchpad() {
        for claimed in [false, true] {
            let rig = Rig(); rig.touchClaimed = claimed
            rig.frame([], at: 0.05)   // the touchpad counts from the first frame on
            rig.coordinator.receiveTouch(.contacts([.init(id: 1, x: 100, y: 100)]), at: 0.10)
            rig.coordinator.receiveTouch(.contacts([.init(id: 1, x: 200, y: 100)]), at: 0.11)
            XCTAssertEqual(rig.injector.sent.isEmpty, claimed)
        }
    }

    func testTheObserversEndWithTheCoordinator() {
        let session = FakeSession(), apps = FakeDesktopApps()
        let pointer = PointerOutput(injector: FakeInjector(), clock: VirtualLoop(), bounds: { .zero }), feel = Feel()
        var c: InputCoordinator? = InputCoordinator(
            configuration: .builtIn, keyboard: KeyOutput(injector: FakeInjector()),
            host: InputHost(pointer: { pointer }, execute: { _ in }, feel: { feel }, keyLog: Log(), cue: { _ in }, open: { _ in false },
                            media: { _ in }, handoff: {}, lockScreen: { _ in }),
            surroundings: .init(foreground: apps, session: session, appExited: { _ in Cancellation {} }), target: { nil }, sessionAvailable: { true })
        XCTAssertEqual(session.listeners, 1)
        _ = c; c = nil
        XCTAssertEqual(session.listeners, 0)
    }

    /// AIDA over DS Control's own window: opening or closing it moves the keyboard, so the interface mode ends or begins while
    /// L1 + R1 are still held. The chord is spent: neither key types `/` or anything else, and it does not fire twice.
    func testAChordThatMovesTheInterfaceModeIsSpentUntilLetGo() {
        for opens in [true, false] {
            let rig = Rig(.shipped), c = rig.coordinator!
            var window = opens, toggles = 0
            c.padSurface = { window ? .window : nil }
            c.toggleAida = { toggles += 1; window = !window; c.padChanged(at: c.lastNow) }
            var now = 1.0
            for (buttons, time) in [([], 0.1), ([.l1], 0.05), ([.l1, .r1], 0.5), ([.r1], 0.05), ([], 0.6)] as [(Set<DesktopInput.Button>, Double)] {
                let end = now + time
                while now < end { rig.frame(buttons, at: now); now += 0.01 }
            }
            XCTAssertEqual(toggles, 1); XCTAssertEqual(c.pad, opens ? nil : .window)
            XCTAssertTrue(rig.injector.sent.isEmpty, "\(rig.injector.sent)")
        }
    }
}
