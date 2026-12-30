import XboxCore
import XCTest
import PAL
import PlatformXboxMac

final class BoundaryTests: XCTestCase {
    func testUnavailableBackendCannotArm() {
        let backend = UnavailableControllerBackend()
        var states = [String]()
        backend.onStatus = { _, state, _ in states.append(state) }
        backend.onSample = { _ in XCTFail("Unsupported host emitted input") }
        backend.start()
        backend.stop()
        XCTAssertEqual(states, ["unavailable"])
    }
}

extension BoundaryTests {
    func testPreheldEmergencyStopsButDoesNotQualifyForSelfTest() {
        var stop = StopCheck()
        let chord = ControllerSample(buttons: ["view","menu"])
        XCTAssertTrue(stop.observe(chord))
        XCTAssertFalse(stop.observe(chord))
        XCTAssertEqual(stop.evidence, .unknown)
        XCTAssertFalse(stop.observe(.init(lt: 0.4)))
        XCTAssertFalse(stop.observe(.init()))
        XCTAssertFalse(stop.observe(.init(buttons: ["menu"])))
        XCTAssertTrue(stop.observe(chord))
        XCTAssertEqual(stop.evidence, .localStopVerified)
    }

    func testOnlySameSessionMayResumeDesktopOnce() {
        var state = DesktopResume()
        state.leave(73, enabled: true)
        XCTAssertFalse(state.consume(74))
        XCTAssertFalse(state.consume(73))
        state.leave(nil, enabled: true)
        XCTAssertFalse(state.consume(nil))
        state.leave(73, enabled: true)
        XCTAssertTrue(state.consume(73))
        XCTAssertFalse(state.consume(73))
    }
}

extension BoundaryTests {
    func testT4ContradictoryCaptureInvalidatesButDoesNotInventAnEdge() {
        var check = DeliveryCheck()
        let held = ControllerSample(buttons: ["a"])
        check.received(held)
        XCTAssertTrue(check.consistent(with: held))
        XCTAssertTrue(check.consistent(with: .init()))
        XCTAssertFalse(check.consistent(with: .init()))
        check.received(.init())
        XCTAssertTrue(check.consistent(with: .init()))
        XCTAssertFalse(check.consistent(with: nil))
    }
}

extension BoundaryTests {
    func testStopInvalidatesQueuedEnableEvenIfThePanelIsReopened() {
        var ticket = EnableTicket()
        XCTAssertFalse(ticket.consume(""))
        ticket.update(eligible: true) { "before" }
        ticket.revoke()
        ticket.update(eligible: true) { "after" }
        XCTAssertFalse(ticket.consume("before"))
        XCTAssertTrue(ticket.consume("after"))
        XCTAssertFalse(ticket.consume("after"))
        ticket.update(eligible: true) { "oldFocus" }
        ticket.update(eligible: false) { "unreachable" }
        XCTAssertFalse(ticket.consume("oldFocus"))
    }
}

extension BoundaryTests {
    func testSkippingOnlyChangesThePageAndCannotArmTheController() {
        var pages = XboxSettings()
        var stop = StopCheck()
        XCTAssertTrue(pages.navigate(to: 1, skip: false, tested: false))
        XCTAssertFalse(pages.navigate(to: 4, skip: true, tested: false))
        XCTAssertFalse(pages.navigate(to: 2, skip: false, tested: false))
        XCTAssertTrue(pages.navigate(to: 2, skip: true, tested: false))
        XCTAssertFalse(pages.navigate(to: 3, skip: true, tested: false))
        XCTAssertTrue(pages.navigate(to: 3, skip: false, tested: false))
        XCTAssertTrue(pages.navigate(to: 4, skip: false, tested: false))
        XCTAssertEqual(stop.evidence, .unknown)
        XCTAssertFalse(stop.ready)
        XCTAssertFalse(stop.observe(.init()))
        XCTAssertTrue(stop.ready)
        XCTAssertFalse(stop.observe(.init(buttons: ["view"])))
        XCTAssertTrue(stop.ready)
        XCTAssertTrue(stop.observe(.init(buttons: ["view","menu"])))
        XCTAssertFalse(stop.ready)
        XCTAssertEqual(stop.evidence, .localStopVerified)
        XCTAssertFalse(stop.observe(.init()))
        XCTAssertTrue(stop.ready)
    }
}
