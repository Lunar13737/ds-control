import DSBase
import Foundation
import PALTesting
import XCTest
@testable import DSConfig
@testable import DSRuntime

/// The main window and its page getting to know each other, with a window that keeps what it is asked.
final class AppWindowPageTests: XCTestCase {
    private final class Frame: AppWindowFrame {
        weak var page: AppWindowPage?
        var scripts: [[String]] = [], listening: [Bool] = [], failed: [String] = [], inFront = true, takesInput = true, savesPower = false, lowered = false
        var runs: [(text: String, done: (Data?) -> Void)] = []
        func show() { page?.opened(true) }
        func minimize() { page?.opened(false) }
        func load(_ scripts: [String]) { self.scripts.append(scripts) }
        func listen(_ on: Bool) { listening.append(on) }
        func run(_ expression: String, _ values: [(name: String, json: Data)], _ done: @escaping (Data?) -> Void) {
            runs.append((AppWindowPage.text(expression, values), done))
        }
        var power: [() -> Void] = []
        func followPower(_ changed: @escaping () -> Void) { power.append(changed) }
        func fail(text: String, button: String) { failed = [text, button] }
        var sight: WindowSight { .init(front: inFront, seen: true) }
        /// The number the page that is there now was given.
        var number: String { scripts.last.flatMap { $0.first?.components(separatedBy: "'") }.map { $0[3] } ?? "" }
    }
    private let index = URL(string: AppWindowPage.address)!
    private var frame: Frame!, page: AppWindowPage!, clock: VirtualLoop!
    private var heard: [String] = [], visible: [Bool] = [], said: [String] = []

    override func setUp() {
        frame = Frame(); clock = VirtualLoop(); heard = []; visible = []; said = []
        page = AppWindowPage(frame, name: "DS \"Control\"", callbacks: .init(
            message: { [unowned self] data, main, _ in heard.append(String(decoding: data, as: UTF8.self) + (main ? "" : " in a frame")) },
            visibility: { [unowned self] in visible.append($0) }, failed: { [unowned self] in said.append("failed") }, terminated: { [unowned self] in said.append("terminated") },
            retry: { [unowned self] in said.append("retry"); page.load() }, stale: { [unowned self] in said.append("stale") }), scheduler: .on(clock, clock: clock))
        page.load()
    }
    override func tearDown() { page = nil; frame = nil }

    private func ready(_ number: String? = nil, main: Bool = true) {
        page.message("dsControlLifecycle", ["type": "ready", "pageID": number ?? frame.number], mainFrame: main, url: index)
    }
    private func ask(_ id: String, main: Bool = true, from url: String = AppWindowPage.address) {
        page.message("dsControl", ["id": id], mainFrame: main, url: URL(string: url)!)
    }
    private func ack(_ generation: Int, _ active: Bool, _ number: String? = nil, applied: Bool = true) -> Data {
        Data(#"{"pageID":"\#(number ?? frame.number)","generation":\#(generation),"active":\#(active),"applied":\#(applied)}"#.utf8)
    }

    func testThePageIsHeardOnceItSaidReadyWithItsOwnNumberAndIsWanted() {
        page.messaging(true); ask("early")
        ready("another"); ready(main: false); ask("not ready")
        page.message("dsControlLifecycle", ["type": "ready", "pageID": frame.number, "more": 1], mainFrame: true, url: index); ask("not ready")
        XCTAssertEqual(heard, []); XCTAssertFalse(frame.listening.contains(true)); XCTAssertFalse(page.focused)
        ready(); ask("a"); ask("b", main: false)
        XCTAssertEqual(heard, [#"{"id":"a"}"#, #"{"id":"b"}"# + " in a frame"]); XCTAssertEqual(frame.listening.last, true); XCTAssertTrue(page.focused)
        ask("c", from: "https://app/index.html"); page.message("other", ["id": "c"], mainFrame: true, url: index); page.message("dsControl", "text", mainFrame: true, url: index)
        page.messaging(false); ask("d")
        XCTAssertEqual(heard.count, 2); XCTAssertEqual(frame.listening.last, false); XCTAssertFalse(page.focused)
        // A new page has another number and starts from nothing; the old one's `ready` is not its.
        let old = frame.number
        page.messaging(true); page.load(); XCTAssertNotEqual(frame.number, old); XCTAssertEqual(frame.listening.last, false)
        page.messaging(true); ready(old); ask("e"); XCTAssertEqual(heard.count, 2)
        ready(); ask("f"); XCTAssertEqual(heard.count, 3)
        frame.takesInput = false; XCTAssertFalse(page.focused)
    }

    func testBeingShownIsToldToAReadyPageAndCountsWhenItSaysItBack() {
        var done: [String] = []
        page.activity(true, generation: 1) { done.append("1 \($0)") }
        XCTAssertEqual(frame.runs.count, 0)
        ready()
        XCTAssertEqual(frame.runs.map(\.text), [#"((active, generation, pageID) => window.__dsControl.activity(active, generation, pageID))(true, 1, "\#(frame.number)")"#])
        for wrong in [ack(2, true), ack(1, false), ack(1, true, "another"), ack(1, true, applied: false), Data("null".utf8), Data()] { frame.runs[0].done(wrong) }
        XCTAssertEqual(done, [])
        frame.runs[0].done(ack(1, true)); frame.runs[0].done(ack(1, true))
        XCTAssertEqual(done, ["1 true"])
        // Only the last one counts; one that could not run is a failure.
        page.activity(false, generation: 2) { done.append("2 \($0)") }; page.activity(true, generation: 3) { done.append("3 \($0)") }
        frame.runs[1].done(nil); frame.runs[1].done(ack(2, false)); XCTAssertEqual(done, ["1 true"])
        frame.runs[2].done(nil); XCTAssertEqual(done, ["1 true", "3 false"])
        // The answer of a page that is gone.
        page.activity(true, generation: 4) { done.append("4 \($0)") }
        let old = frame.number
        page.load(); page.activity(true, generation: 4) { done.append("new \($0)") }
        frame.runs[3].done(ack(4, true, old)); frame.runs[3].done(nil); XCTAssertEqual(done.count, 2)
        ready(); frame.runs[4].done(ack(4, true)); XCTAssertEqual(done.last, "new true")
    }

    func testAPageThatFailedIsClearedAndSaysSoInItsPlace() {
        var done = 0
        page.messaging(true); ready(); page.activity(true, generation: 1) { _ in done += 1 }
        page.failed(); page.terminated(); page.fail()
        XCTAssertEqual(said, ["failed", "terminated"]); XCTAssertEqual(frame.failed, [L10n.t("app.appWindow.crashed.status"), L10n.t("app.appWindow.reload.action")])
        frame.lowered = true; page.fail(); XCTAssertEqual(frame.failed.first, L10n.t("app.appWindow.lowered.error"))
        frame.runs[0].done(ack(1, true)); page.messaging(true); ask("a"); page.activity(false, generation: 2) { _ in done += 1 }
        XCTAssertEqual(done, 0); XCTAssertEqual(heard, []); XCTAssertEqual(frame.runs.count, 1); XCTAssertEqual(frame.listening.last, false); XCTAssertFalse(page.focused)
        page.retry(); XCTAssertEqual(said.last, "retry"); XCTAssertEqual(frame.scripts.count, 2)
    }

    func testWhatIsSentArrivesAsItIsAndAnAnsweredPageMayGoOutOfView() {
        page.show(); page.messaging(true); ready(); ask("a")
        XCTAssertEqual(visible, [true])
        frame.inFront = false
        var taken = 0
        page.send(Data(#"{"n":1}"#.utf8)) { taken += 1 }; page.send(Data(#"{"id":"a"}"#.utf8)) { taken += 1 }
        XCTAssertEqual(frame.runs.map(\.text), [#"((message) => window.__dsControl?.receive(message))({"n":1})"#, #"((message) => window.__dsControl?.receive(message))({"id":"a"})"#])
        frame.runs[0].done(nil); frame.runs[1].done(Data("null".utf8)); XCTAssertEqual(taken, 2)
        page.minimize(); page.activated(); XCTAssertEqual(visible, [true, false]); XCTAssertEqual(said, ["stale"])
    }

    func testThePageFollowsThePowerAsItChanges() {
        XCTAssertEqual(frame.power.count, 1); ready()
        for saves in [true, false] {
            frame.savesPower = saves; frame.power[0]()
            XCTAssertEqual(frame.runs.last?.text, "((low) => window.__dsControlPower?.set?.(low))(\(saves))")
        }
        XCTAssertEqual(frame.runs.count, 2)
        // A new page of the same window is told at its start and followed by the same one; none after the page's owner is gone.
        frame.savesPower = true; page.load(); XCTAssertEqual(frame.scripts.last?[1], "window.__dsControlPower = {low: true};")
        XCTAssertEqual(frame.power.count, 1)
        page = nil; frame.power[0](); XCTAssertEqual(frame.runs.count, 2)
    }

    func testWhereThePageMayGo() {
        func start(_ text: String, reload: Bool = false) -> AppWindowPage.Start { AppWindowPage.start(URL(string: text)!, reload: reload) }
        XCTAssertEqual(start("dscontrol://app/index.html"), .go)
        XCTAssertEqual(start("dscontrol://app/index.html", reload: true), .again)
        for refused in ["https://app/index.html", "dscontrol://app/index.html?x=1", "dscontrol://app/index.html?language=fr"] {
            XCTAssertEqual(start(refused), .refused); XCTAssertEqual(start(refused, reload: true), .refused)
        }
        XCTAssertEqual(start("dscontrol://app/index.html?language=en&at=settings/general"), .language("en", at: "settings/general"))
        page.instead(.go); page.instead(.refused); XCTAssertEqual(frame.scripts.count, 1)
        page.instead(.again); XCTAssertEqual(frame.scripts.count, 2)
        // The language stays with every page after it, the place is handed over once.
        page.instead(.language("en", at: "settings/general"))
        XCTAssertEqual(frame.scripts[2][2], AppWindowLanguage.script(asked: "en", locked: L10n.locked(), at: "settings/general"))
        page.retry()
        XCTAssertEqual(frame.scripts[3][2], AppWindowLanguage.script(asked: "en", locked: L10n.locked()))
        XCTAssertEqual(said, ["retry", "retry", "retry"])
    }

    func testAPageIsToldItsNumberThePowerTheLanguageAndTheNameFirst() {
        frame.savesPower = true; page.load()
        XCTAssertEqual(frame.scripts.map(\.count), [4, 4])
        XCTAssertEqual(frame.scripts[1][0], "Object.defineProperty(window, '__dsControlPageID', {value: '\(frame.number)', writable: false, configurable: false});")
        XCTAssertNotNil(UUID(uuidString: frame.number))
        XCTAssertEqual(frame.scripts.map { $0[1] }, ["window.__dsControlPower = {low: false};", "window.__dsControlPower = {low: true};"])
        XCTAssertEqual(frame.scripts[1][2], AppWindowLanguage.script(asked: nil, locked: L10n.locked()))
        XCTAssertEqual(frame.scripts[1][3], #"window.__dsControlName = ["DS \"Control\""][0];"#)
    }

    // TASTE-703 (fix-language-loop): the page's web storage is new on every load, so the window carries the language
    // lock across the page's restart, and tells the page what it asked for so it asks at most once.
    func testTheLanguageRequestIsOnlyTheIndexWithOneKnownLanguage() {
        XCTAssertEqual(AppWindowLanguage.request(URL(string:"dscontrol://app/index.html?language=zh-Hans")!),"zh-Hans")
        XCTAssertEqual(AppWindowLanguage.request(URL(string:"dscontrol://app/index.html?language=en")!),"en")
        XCTAssertEqual(AppWindowLanguage.request(URL(string:"dscontrol://app/index.html?language=system")!),"system")
        for refused in ["dscontrol://app/index.html?language=fr","dscontrol://app/index.html?language=en&x=1","dscontrol://app/wheel.html?language=en",
                        "dscontrol://memo/index.html?language=en","https://app/index.html?language=en","dscontrol://app/index.html?language=en#a","dscontrol://app/index.html"] {
            XCTAssertNil(AppWindowLanguage.request(URL(string:refused)!),refused)
        }
    }
    // REFIT (语言原地换): the place the page was at rides along and is handed to the next page.
    func testTheLanguageRequestMayCarryAPlainPlace() {
        let url=URL(string:"dscontrol://app/index.html?language=en&at=settings/general/appearance.language")!
        XCTAssertEqual(AppWindowLanguage.request(url),"en")
        XCTAssertEqual(AppWindowLanguage.place(url),"settings/general/appearance.language")
        XCTAssertNil(AppWindowLanguage.place(URL(string:"dscontrol://app/index.html?language=en")!))
        for refused in ["dscontrol://app/index.html?language=en&at=a/b/c/d","dscontrol://app/index.html?language=en&at=%3Cscript%3E","dscontrol://app/index.html?language=en&at=","dscontrol://app/index.html?at=settings&language=en"] {
            XCTAssertNil(AppWindowLanguage.request(URL(string:refused)!),refused)
        }
        XCTAssertTrue(AppWindowLanguage.script(asked:"en",locked:nil,at:"settings/general/appearance.language").contains("\"at\":\"settings\\/general\\/appearance.language\""))
    }
    func testTheLanguageScriptHandsTheAskedLockFirstThenTheFilesThenSystem() throws {
        func handed(_ asked:String?,_ locked:String?) throws -> [String:Any] {
            let script=AppWindowLanguage.script(asked:asked,locked:locked)
            let start=try XCTUnwrap(script.range(of:"Object.freeze(")),end=try XCTUnwrap(script.range(of:"), writable"))
            let json=String(script[start.upperBound..<end.lowerBound])
            return try XCTUnwrap(JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any])
        }
        XCTAssertEqual(try handed("zh-Hans","en")["lock"] as? String,"zh-Hans")
        XCTAssertEqual(try handed("zh-Hans","en")["asked"] as? String,"zh-Hans")
        XCTAssertEqual(try handed(nil,"en")["lock"] as? String,"en")
        XCTAssertTrue(try handed(nil,"en")["asked"] is NSNull)
        XCTAssertEqual(try handed(nil,nil)["lock"] as? String,"system")
    }
}
