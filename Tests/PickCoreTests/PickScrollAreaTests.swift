import DSBase
import DSProtocol
import Foundation
import PAL
import PALTesting
import VoiceCoil
import WebWire
import XCTest
@testable import DSAudio
@testable import DSConfig
@testable import DSRuntime
@testable import PickCore
@testable import DSTesting

/// `dsctl pick scroll --in <id>` (work.md §12): a scroll area (or an element's nearest scrolling box) is scrolled on
/// the single execution path: the area is highlighted and announced, the step waits while the person works, the page
/// scrolls that box only, and the list is read back.
final class PickScrollAreaTests: XCTestCase {
    typealias Harness = AgentPickHarness

    static let panel: [String: Any] = [
        "id": "1:400", "label": "Order.Address-form 的属性",
        "rect": ["left": 720.0, "top": 600.0, "width": 280.0, "height": 200.0], "moreBelow": true, "pagesBelow": 2.0,
    ]

    func web(_ h: Harness, lead: Double = 0) {
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = lead
        h.service.timing.directLinger = 0
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0
        h.web.scrollAreas = [Self.panel]
        h.service.pickList(refresh: false) { _ in }
    }

    func testTheListCarriesTheScrollAreas() throws {
        let h = try Harness()
        web(h)
        var snap: CLIPickSnapshot?
        h.service.pickList(refresh: false) { snap = try? $0.get() }
        XCTAssertEqual(snap?.scrollAreas, [CLIPickScrollArea(id: "1:400", label: "Order.Address-form 的属性", rect: [720, 600, 280, 200], pagesBelow: 2)])
        h.web.readLines = [["kind": "field", "text": "收货地区 = east_region", "inPanel": false, "area": "1:400", "areaDirection": "down"]]
        var read: CLIPickReadResult?
        h.service.pickRead(app: nil) { read = try? $0.get() }
        XCTAssertEqual(read?.lines.first?.area, "1:400")
        XCTAssertEqual(read?.lines.first?.areaDirection, "down")
        XCTAssertEqual(read?.scrollAreas.first?.id, "1:400")
    }

    func testScrollInAnAreaIsAnnouncedOnTheAreaAndScrollsOnlyThatBox() throws {
        let h = try Harness()
        web(h)
        h.web.items = [["id": "1:0", "kind": "select", "label": "收货地区", "rect": ["left": 730.0, "top": 640.0, "width": 200.0, "height": 28.0]]]
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1, why: "露出槽位下拉框", within: "1:400")) { out = $0 }
        h.runTimers()

        let open = h.web.sentCommands.first { $0.0 == "hints.open" }?.1
        XCTAssertEqual(open?["onlyIds"] as? [String], ["1:400"], "the area is what is highlighted, not the screen")
        XCTAssertEqual(open?["selectedId"] as? String, "1:400")
        XCTAssertEqual(h.announcements.last?.kind, .scroll)
        XCTAssertEqual(h.announcements.last?.target, PickRect(left: 720, top: 600, width: 280, height: 200))
        XCTAssertEqual(h.cues.first?.0, .act, "announced with its cue before anything moves")

        let steps = h.web.sentCommands.filter { $0.0 == "page.scroll" }.map(\.1)
        XCTAssertEqual(steps.count, h.service.timing.scrollStepsPerPage)
        XCTAssertTrue(steps.allSatisfy { $0["in"] as? String == "1:400" }, "every step names the area")
        let total = steps.compactMap { ($0["dy"] as? NSNumber)?.doubleValue }.reduce(0, +)
        XCTAssertEqual(total, 200 * h.service.timing.scrollPageFraction, accuracy: 3, "a page is the area's own height")

        guard case let .scrolled(_, direction, _, _, _, atEdge, snap) = out else { return XCTFail("expected scrolled, got \(String(describing: out))") }
        XCTAssertEqual(direction, "down")
        XCTAssertFalse(atEdge)
        XCTAssertEqual(snap?.elements.first?.label, "收货地区", "read back: the newly visible control is listed")
    }

    func testScrollInWaitsForThePersonAndChecksTheAreaAgain() throws {
        let h = try Harness()
        web(h, lead: 0.12)
        h.service.pickScroll(.init(direction: "down", pages: 1, within: "1:400")) { _ in }
        h.service.personInput()
        h.runTimers(maxDelay: 0.15)
        XCTAssertFalse(h.web.sentCommands.contains { $0.0 == "page.scroll" }, "held while the person works")
        XCTAssertTrue(h.cues.map(\.0).contains(.hold))

        // Released: the area is resolved live once, where it was, then scrolled.
        h.web.commandReplies["element.resolve"] = ["item": ["id": "1:400", "kind": "other", "label": "Order.Address-form 的属性",
                                                             "rect": ["left": 720.0, "top": 600.0, "width": 280.0, "height": 200.0]]]
        h.clock.addTimeInterval(PickRegistry.personQuietSeconds)
        h.runTimers(maxDelay: PickRegistry.personQuietSeconds + 0.5)
        h.runTimers()
        XCTAssertTrue(h.web.sentCommands.contains { $0.0 == "element.resolve" && $0.1["id"] as? String == "1:400" })
        XCTAssertTrue(h.web.sentCommands.contains { $0.0 == "page.scroll" && $0.1["in"] as? String == "1:400" })
    }

    func testAnUnknownIdIsRefusedBeforeAnythingIsAnnounced() throws {
        let h = try Harness()
        web(h)
        var out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1, within: "1:999")) { out = $0 }
        h.runTimers()
        guard case let .refused(code, reason, _, _) = out else { return XCTFail("expected refusal, got \(String(describing: out))") }
        XCTAssertEqual(code, "UNKNOWN_SCROLL_AREA")
        XCTAssertTrue(reason.contains("1:999"), reason)
        XCTAssertTrue(h.announcements.isEmpty)
        XCTAssertFalse(h.web.sentCommands.contains { $0.0 == "page.scroll" || $0.0 == "hints.open" })
    }

    func testThePageRefusingTheBoxIsSaidByCode() {
        let notScrollable = AgentPickService.webScrollRefusal(WebLink.Failure.remote("not-scrollable"), within: "1:3", appName: "Chrome")
        XCTAssertEqual(notScrollable.code, "NOT_SCROLLABLE")
        XCTAssertTrue(notScrollable.reason.contains("1:3"), notScrollable.reason)
        let gone = AgentPickService.webScrollRefusal(WebLink.Failure.remote("stale-id"), within: "1:400", appName: "Chrome")
        XCTAssertEqual(gone.code, "STALE_ELEMENT")
        XCTAssertTrue(gone.reason.contains("1:400"), gone.reason)
        XCTAssertEqual(AgentPickService.webScrollRefusal(WebLink.Failure.remote("tab-changed"), within: nil, appName: nil).code, "STALE_ELEMENT")
    }

    /// Native: the wheel goes over the element, so the system scrolls the AXScrollArea around it.
    func testAppScrollInPutsTheWheelOverTheElement() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0
        var snap: CLIPickSnapshot?
        h.service.pickList(refresh: false) { snap = try? $0.get() }
        guard let settings = snap?.elements.first(where: { $0.label == "Settings" }) else { return XCTFail("no Settings element") }
        h.service.pickScroll(.init(direction: "down", pages: 1, within: settings.id)) { _ in }
        h.runTimers()
        XCTAssertFalse(h.nativeScrolls.isEmpty)
        XCTAssertTrue(h.nativeScrolls.allSatisfy { $0.point == CGPoint(x: 750, y: 556) }, "\(h.nativeScrolls.map(\.point))")
        XCTAssertEqual(h.announcements.last?.target, PickRect(left: 680, top: 540, width: 140, height: 32))
    }
}
