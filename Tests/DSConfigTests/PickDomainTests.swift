import XCTest
@testable import DSConfig

/// Domain: the pure computations behind `pick` (masking, position, paging, delta, tiers in force).
final class PickDomainTests: XCTestCase {
    func testMaskingNeverShowsSecureTextAndStripsZeroWidth() {
        XCTAssertEqual(CLIPickElement.maskedValuePreview("supersecret", secure: true), "••••")
        XCTAssertNil(CLIPickElement.maskedValuePreview("", secure: true))
        XCTAssertEqual(CLIPickElement.maskedValuePreview("hello world", secure: false), "hello world")
        XCTAssertEqual(PickMasking.preview("a\u{200B}b   c", secure: false), "ab c")
        XCTAssertEqual(PickMasking.preview(String(repeating: "x", count: 40), secure: false)?.count, PickMasking.maxPreviewChars)
        XCTAssertEqual(PickMasking.full("secret", secure: true), "••••")
        XCTAssertEqual(CLIPickElement.stripZeroWidth("\u{FEFF}x\u{200D}"), "x")
    }

    func testNineGridPosition() {
        func at(_ x: Double, _ y: Double) -> String {
            CLIPickElement.position(midX: x, midY: y, windowX: 0, windowY: 0, windowWidth: 300, windowHeight: 300)
        }
        XCTAssertEqual([at(10, 10), at(150, 10), at(290, 10), at(10, 150), at(150, 150), at(290, 150), at(10, 290), at(150, 290), at(290, 290)],
                       PickRegistry.positions)
        XCTAssertEqual(CLIPickElement.position(midX: 1, midY: 1, windowX: 0, windowY: 0, windowWidth: 0, windowHeight: 10), "center")
    }

    func testPaging() {
        let page = PickPage(Array(0..<45), page: 3, size: 20)
        XCTAssertEqual(page.items, Array(40..<45))
        XCTAssertEqual(page.pages, 3)
        XCTAssertFalse(page.hasNext)
        XCTAssertTrue(PickPage(Array(0..<5), page: 2, size: 20).outOfRange)
        XCTAssertFalse(PickPage([Int](), page: 4, size: 20).outOfRange)
        XCTAssertEqual(PickPage(Array(0..<5), page: 0, size: 20).page, 1)
    }

    func testSecondsWord() {
        XCTAssertEqual(PickVocabulary.seconds("4s"), 4)
        XCTAssertEqual(PickVocabulary.seconds(" 0.5 "), 0.5)
        XCTAssertNil(PickVocabulary.seconds("inf"))
        XCTAssertNil(PickVocabulary.seconds("soon"))
    }

    // MARK: Delta

    private func snap(_ elements: [CLIPickElement], generation: Int = 1, notices: [String] = []) -> CLIPickSnapshot {
        PickLabHost.snap(elements, source: "web", bundle: "com.google.Chrome", app: "Google Chrome", domain: "localhost", title: "Tasks",
                         url: "http://localhost:3000", generation: generation, tier: .direct, notices: notices)
    }

    func testDeltaAlreadySelectedStateChangesAndRemovals() {
        let wifi = CLIPickElement(id: "64:1", kind: "other", label: "Wi-Fi", position: "left", rect: [20, 80, 180, 32], actions: ["press"], state: "selected")
        let bypass = CLIPickElement(id: "64:2", kind: "input", label: "Bypass proxy settings", position: "center", rect: [240, 260, 360, 28], actions: ["fill"])
        let off = CLIPickElement(id: "64:3", kind: "toggle", label: "Web Proxy (HTTP)", position: "center", rect: [240, 140, 40, 24], actions: ["press"], state: "unchecked")
        let before = snap([wifi, bypass, off], generation: 64)
        XCTAssertTrue(CLIPickDelta.compute(before: before, after: snap([wifi, bypass, off], generation: 65), actedElement: wifi).targetAlreadySelected)

        var on = off
        on.id = "65:3"
        on.state = "checked"
        let delta = CLIPickDelta.compute(before: before, after: snap([wifi, on], generation: 65), actedElement: off)
        XCTAssertEqual(delta.changed.count, 1)
        XCTAssertEqual(delta.changed[0].field, .state)
        XCTAssertEqual(delta.changed[0].before, "unchecked")
        XCTAssertEqual(delta.changed[0].after, "checked")
        XCTAssertEqual(delta.removed.map(\.label), ["Bypass proxy settings"])
        XCTAssertFalse(delta.targetAlreadySelected)
    }

    func testDeltaPairsByNodeIdentityAndKeepsRawValues() {
        let follow = CLIPickElement(id: "10:0", kind: "button", label: "Follow", position: "top-right", rect: [800, 80, 90, 28], actions: ["press"], nodeIdentity: 501)
        var following = follow
        following.id = "11:0"
        following.label = "Following"
        let delta = CLIPickDelta.compute(before: snap([follow], generation: 10), after: snap([following], generation: 11, notices: ["You are now following @alice"]), actedElement: follow)
        XCTAssertTrue(delta.added.isEmpty)
        XCTAssertEqual(delta.removedCount, 0)
        XCTAssertEqual(delta.changed.map(\.field), [.label])
        XCTAssertEqual(delta.changed[0].before, "Follow")
        XCTAssertEqual(delta.changed[0].after, "Following")
        XCTAssertTrue(delta.changed[0].directTarget)
        XCTAssertEqual(delta.notices, ["You are now following @alice"])

        // No placeholder words in the domain: a value that appears goes from nil.
        var empty = CLIPickElement(id: "1:1", kind: "input", label: "", position: "center", rect: [0, 0, 1, 1], actions: ["fill"], nodeIdentity: 7)
        let before = snap([empty])
        empty.valuePreview = "abc"
        let filled = CLIPickDelta.compute(before: before, after: snap([empty]), actedElement: nil)
        XCTAssertEqual(filled.changed.first?.before, nil)
        XCTAssertEqual(filled.changed.first?.after, "abc")
        XCTAssertEqual(filled.changed.first?.field, .value)
    }

    func testDeltaNeverPairsDistinctNodes() {
        let fix = CLIPickElement(id: "1:5", kind: "button", label: "待办 (4)", position: "top-right", rect: [800, 40, 90, 28], actions: ["press"], nodeIdentity: 50)
        let old = CLIPickElement(id: "1:8", kind: "input", label: "名称", position: "right", rect: [900, 180, 220, 28], actions: ["fill"], valuePreview: "周末采购", nodeIdentity: 101)
        var replaced = old
        replaced.id = "1:12"
        replaced.valuePreview = "WeekdayList"
        replaced.nodeIdentity = 202
        let distinct = CLIPickDelta.compute(before: snap([fix, old]), after: snap([fix, replaced]), actedElement: fix)
        XCTAssertTrue(distinct.changed.isEmpty, "distinct nodeIdentity elements must never cross-match as changed")
        XCTAssertEqual(distinct.removedCount, 1)
        XCTAssertEqual(distinct.added.map(\.id), ["1:12"])

        var reused = old
        reused.valuePreview = "WeekdayList"
        let reusedDelta = CLIPickDelta.compute(before: snap([fix, old]), after: snap([fix, reused]), actedElement: fix)
        XCTAssertEqual(reusedDelta.changed.count, 1)
        XCTAssertFalse(reusedDelta.changed[0].directTarget)

        let host = PickLabHost()
        host.nextOutcome = .acted(tier: .direct, element: fix, action: "press", fallback: false, focused: false, delta: reusedDelta)
        let reply = host.run("pick 1:5")
        XCTAssertTrue(reply.text.contains("now shows WeekdayList (was 周末采购)"), reply.text)
        XCTAssertFalse(reply.text.contains("周末采购 → WeekdayList"), reply.text)
    }

    func testPageChangeCarriesTheNewSnapshot() {
        let a = CLIPickElement(id: "1:0", kind: "link", label: "Next", position: "bottom", rect: [0, 0, 1, 1], actions: ["press"])
        var after = snap([a], generation: 2)
        after.pageURL = "http://localhost:3000/next"
        let delta = CLIPickDelta.compute(before: snap([a]), after: after, actedElement: a)
        XCTAssertTrue(delta.pageChanged)
        XCTAssertEqual(delta.snapshot, after)
        XCTAssertTrue(delta.changed.isEmpty)
    }

    // MARK: Tiers in force

    func testStillnessGuardReusesTheConfigurationRule() {
        var configured = Configuration.Agent(tier: .direct)
        configured.stillnessGuard = false
        var confirmed = Configuration.Agent(tier: .direct)
        func status(_ known: Bool) -> CLIAgentStatusSnapshot {
            CLIAgentStatusSnapshot(configured: configured, confirmed: confirmed, looser: [], frontBundle: nil, frontName: nil, frontDomain: nil,
                                   frontEffective: .direct, frontSource: .global, confirmedKnown: known)
        }
        XCTAssertEqual(PickEffectiveTier.stillness(status(true)), .pending)
        XCTAssertTrue(PickEffectiveTier.stillnessGuard(status(true)))
        confirmed.stillnessGuard = false
        XCTAssertEqual(PickEffectiveTier.stillness(status(true)), .off)
        XCTAssertEqual(PickEffectiveTier.stillnessGuard(status(true)), configured.effectiveStillnessGuard(confirmed: confirmed))
        XCTAssertEqual(PickEffectiveTier.stillness(status(false)), .pending)
        XCTAssertFalse(PickEffectiveTier.stillnessGuard(status(false)))
        XCTAssertNil(PickEffectiveTier.global(status(false)))
        configured.stillnessGuard = true
        XCTAssertEqual(PickEffectiveTier.stillness(status(true)), .on)
    }
}
