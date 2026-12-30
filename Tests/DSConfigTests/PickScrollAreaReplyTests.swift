import XCTest
@testable import DSConfig

/// Scroll areas in `dsctl pick` replies, and `--in` in the grammar (work.md §12).
final class PickScrollAreaReplyTests: XCTestCase {
    static let panel = CLIPickScrollArea(id: "1:400", label: "Order.Address-form 的属性", rect: [720, 600, 280, 200], pagesBelow: 2)

    func webSnap(_ elements: [CLIPickElement] = [], scroll: CLIPickScrollHint? = nil) -> CLIPickSnapshot {
        var snap = PickLabHost.snap(elements, source: "web", scroll: scroll)
        snap.scrollAreas = [Self.panel, CLIPickScrollArea(id: "1:401", label: "", rect: [0, 0, 700, 800], pagesAbove: 0.4, pagesRight: 1.6)]
        return snap
    }

    // MARK: Grammar

    func testScrollInParsesOnTheCommandLineAndInAScript() throws {
        let host = PickLabHost()
        let ok = host.run("pick scroll down 2 --in 1:400")
        XCTAssertEqual(ok.code, "OK", ok.text)
        XCTAssertEqual(host.lastScroll, CLIPickScrollRequest(direction: "down", pages: 2, agent: "Claude Code", within: "1:400"))
        _ = host.run("pick scroll")
        XCTAssertNil(host.lastScroll?.within, "without --in: the page, as before")
        XCTAssertEqual(host.run("pick scroll --in panel").code, "USAGE")
        XCTAssertEqual(host.run("pick scroll --in 0:1").code, "USAGE")
        XCTAssertEqual(host.run("pick 1:0 --in 1:400").code, "USAGE", "acting on an element takes no --in")

        let steps = try CLIPick.parseScriptLines(["scroll down --in 1:400", "scroll up 2"])
        XCTAssertEqual(steps.map(\.kind), [.scroll(direction: "down", pages: 1, within: "1:400"), .scroll(direction: "up", pages: 2)])
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["1:0 press --in 1:400"]))
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["scroll down --in"]))
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["scroll down --in nope"]))
        XCTAssertTrue(host.run("help pick scroll").text.contains("--in ID"), host.run("help pick scroll").text)
    }

    // MARK: Replies

    func testTheListShowsTheScrollAreasInBothLanguages() {
        let zh = L10n.using("zh-Hans") { PickDescriber.list(webSnap(), query: nil, kinds: nil, page: 1) }
        XCTAssertTrue(zh.lines.contains(L10n.using("zh-Hans") { L10n.t("cli.pick.scrollAreas.title") }), zh.text)
        XCTAssertTrue(zh.text.contains("1:400 Order.Address-form 的属性（下方还有约 2 页）"), zh.text)
        XCTAssertTrue(zh.text.contains("1:401 \(L10n.using("zh-Hans") { L10n.t("cli.pick.unnamed.label") })（上方还有约 1 页，右侧还有约 2 页）"), zh.text)
        XCTAssertTrue(zh.text.contains("--in <id>"), zh.text)
        XCTAssertTrue(zh.lines.contains(L10n.using("zh-Hans") { L10n.t("cli.pick.scroll.pageStill.status", ["option": "--in"]) }),
                      "the page itself does not scroll: the Scroll line points at the areas")
        let areas = zh.data["scrollAreas"] as? [[String: Any]]
        XCTAssertEqual(areas?.first?["id"] as? String, "1:400")
        XCTAssertEqual(areas?.first?["moreBelow"] as? Bool, true)

        let en = L10n.using("en") { PickDescriber.list(webSnap(), query: nil, kinds: nil, page: 1) }
        XCTAssertTrue(en.text.contains("Scroll areas:"), en.text)
        XCTAssertTrue(en.text.contains("1:400 Order.Address-form 的属性 (about 2 page(s) below)"), en.text)
        XCTAssertTrue(en.text.contains("the page itself does not scroll"), en.text)

        // The page scrolls too: its own Scroll line, still the areas.
        let both = L10n.using("en") {
            PickDescriber.list(webSnap(scroll: CLIPickScrollHint(scrollY: 0, viewportHeight: 800, contentHeight: 2000, moreBelow: true)),
                               query: nil, kinds: nil, page: 1)
        }
        XCTAssertFalse(both.text.contains("the page itself does not scroll"), both.text)
        XCTAssertTrue(both.text.contains("Scroll areas:"), both.text)

        // No areas: no section.
        let none = PickDescriber.list(PickLabHost.snap([], source: "web"), query: nil, kinds: nil, page: 1)
        XCTAssertFalse(none.text.contains(L10n.t("cli.pick.scrollAreas.title")))
        XCTAssertNil(none.data["scrollAreas"])
    }

    func testAnEmptySearchSaysWhichAreaHidesTheWord() {
        let host = PickLabHost()
        host.snapshot = .success(webSnap())
        host.readResult = .success(CLIPickReadResult(
            source: "web", appBundle: "com.google.Chrome", appName: "Google Chrome", domain: nil, pageTitle: "Tasks", pageURL: nil,
            lines: [CLIPickTextLine(kind: "field", text: "收货地区 = east_region", area: "1:400", areaDirection: "down")]))
        let reply = host.run("pick 收货地区")
        XCTAssertTrue(reply.text.contains("dsctl pick scroll down --in 1:400"), reply.text)
        XCTAssertTrue(reply.text.contains("Order.Address-form 的属性"), reply.text)

        // A word that is nowhere: the areas are still listed, no claim where it is.
        let nowhere = host.run("pick 不存在的词")
        XCTAssertFalse(nowhere.text.contains("dsctl pick scroll down --in 1:400"), nowhere.text)
        XCTAssertTrue(nowhere.text.contains("1:400 Order.Address-form"), nowhere.text)
    }

    func testReadMarksLinesInAnAreasHiddenPart() {
        var read = CLIPickReadResult(source: "web", appBundle: nil, appName: "Chrome", domain: nil, pageTitle: nil, pageURL: nil,
                                     lines: [CLIPickTextLine(kind: "text", text: "address · 必填", area: "1:400", areaDirection: "down"),
                                             CLIPickTextLine(kind: "text", text: "Run")])
        read.scrollAreas = [Self.panel]
        let reply = L10n.using("en") { PickDescriber.read(read, query: nil, page: 1) }
        XCTAssertTrue(reply.text.contains("address · 必填 [hidden in 1:400: scroll down --in 1:400]"), reply.text)
        XCTAssertTrue(reply.text.contains("Scroll areas:"), reply.text)
        let lines = reply.data["lines"] as? [[String: Any]]
        XCTAssertEqual(lines?.first?["area"] as? String, "1:400")
        XCTAssertNil(lines?.last?["area"])
    }

    func testTheNewRefusalsHaveHints() {
        for code in ["UNKNOWN_SCROLL_AREA", "NOT_SCROLLABLE"] {
            XCTAssertNotNil(PickRegistry.refusalHints[code], code)
        }
    }
}
