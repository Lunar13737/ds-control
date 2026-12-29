import XCTest
@testable import DSConfig

/// Entry: how `dsctl agent` / `dsctl pick …` and `pick run` lines are read into requests, and what is refused.
final class PickEntryTests: XCTestCase {
    func testAgentWordsAreHumanOnly() {
        let host = PickLabHost()
        for attempt in ["agent direct", "agent level open", "agent set tier direct"] {
            let refused = host.run(attempt)
            XCTAssertEqual(refused.code, "HUMAN_ONLY", attempt)
            XCTAssertEqual(refused.subject, "agent-permissions")
        }
        let agentHelp = host.run("agent help")
        XCTAssertEqual(agentHelp.code, "OK")
        XCTAssertTrue(agentHelp.text.contains("dsctl agent"))
    }

    func testListOptionsAndRefresh() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("pick").code, "OK")
        XCTAssertFalse(host.lastRefresh)
        let linksOnly = host.run("pick --kind link --refresh")
        XCTAssertEqual(linksOnly.code, "OK", linksOnly.text)
        XCTAssertTrue(host.lastRefresh)
        XCTAssertEqual((linksOnly.data["elements"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(host.run("pick --kind bogus").code, "BAD_VALUE")
        XCTAssertEqual(host.run("pick one two").code, "USAGE")
        XCTAssertEqual(host.run(#"pick --why "x""#).code, "USAGE")
        XCTAssertEqual(host.run("pick 1:0 --refresh").code, "USAGE")
        XCTAssertEqual(host.run("pick 1:0 --page 2").code, "USAGE")
    }

    func testActParsesIdsActionWhyAndApp() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("pick 1:0").code, "OK")
        XCTAssertEqual(host.lastAct, CLIPickActRequest(ids: ["1:0"], action: "press", why: nil, agent: "Claude Code"))

        _ = host.run(#"pick 1:0 1:1 focus --why "输入问题或新建会话""#)
        XCTAssertEqual(host.lastAct, CLIPickActRequest(ids: ["1:0", "1:1"], action: "focus", why: "输入问题或新建会话", agent: "Claude Code"))

        // B3: --why before <id> must not swallow <id>
        let ok = host.run(#"pick --why "submit form" 1:0"#)
        XCTAssertEqual(ok.code, "OK", ok.text)
        XCTAssertEqual(host.lastAct?.ids, ["1:0"])
        XCTAssertEqual(host.lastAct?.why, "submit form")

        _ = host.run("pick 1:0 --no-refresh")
        XCTAssertEqual(host.lastAct?.noRefresh, true)

        _ = host.run("pick --app \"Google Chrome\"")
        XCTAssertEqual(host.lastApp, "Google Chrome")
        _ = host.run("pick 1:0 --app Chrome")
        XCTAssertEqual(host.lastAct?.app, "Chrome")
    }

    func testFillInsertAndScrollRequests() {
        let host = PickLabHost()
        _ = host.run(#"pick 1:1 fill "shiny-spoon" --why "填写仓库名称""#)
        XCTAssertEqual(host.lastAct, CLIPickActRequest(ids: ["1:1"], action: "fill", text: "shiny-spoon", useFocusedInput: false, why: "填写仓库名称", agent: "Claude Code"))
        _ = host.run(#"pick insert ", *feishu.cn, *feishucdn.com" --why "追加飞书绕过域名""#)
        XCTAssertEqual(host.lastAct, CLIPickActRequest(ids: [], action: "insert", text: ", *feishu.cn, *feishucdn.com", useFocusedInput: true, why: "追加飞书绕过域名", agent: "Claude Code"))
        XCTAssertEqual(host.run("pick 1:1 fill").code, "USAGE")
        XCTAssertEqual(host.run("pick insert").code, "USAGE")

        // `--` passes text that starts with `--`
        let dashFill = host.run(#"pick fill -- "--verbose""#)
        XCTAssertEqual(dashFill.code, "OK", dashFill.text)
        XCTAssertEqual(host.lastAct?.text, "--verbose")

        _ = host.run(#"pick scroll down 2 --why "向下翻两页找提交按钮""#)
        XCTAssertEqual(host.lastScroll, CLIPickScrollRequest(direction: "down", pages: 2, why: "向下翻两页找提交按钮", agent: "Claude Code"))
        _ = host.run("pick scroll")
        XCTAssertEqual(host.lastScroll?.direction, "down")
        XCTAssertEqual(host.lastScroll?.pages, 1)
        XCTAssertEqual(host.run("pick scroll diagonal").code, "BAD_VALUE")
        XCTAssertEqual(host.run("pick scroll down 9").code, "BAD_VALUE")
    }

    func testMalformedIdsAreRefusedNotSearched() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("pick 0:0").code, "USAGE")
        XCTAssertEqual(host.run("pick 01:0").code, "USAGE")
        XCTAssertEqual(host.run("pick show 0:1").code, "USAGE")
        XCTAssertTrue(PickVocabulary.isElementID("12:34"))
        XCTAssertFalse(PickVocabulary.isElementID("0:1"))
        XCTAssertTrue(PickVocabulary.isMalformedElementID("01:0"))
        XCTAssertFalse(PickVocabulary.isMalformedElementID("a:b"))
    }

    func testCancel() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("pick cancel").code, "OK")
        host.cancelResult = false
        XCTAssertEqual(host.run("pick cancel").code, "UNCHANGED")
    }

    func testTargetPinAndClear() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("pick target chrome").code, "OK")
        XCTAssertEqual(host.lastTargetQuery, "chrome")
        XCTAssertFalse(host.lastTargetClear)
        XCTAssertEqual(host.run("pick target clear").code, "OK")
        XCTAssertTrue(host.lastTargetClear)
        XCTAssertNil(host.lastTargetQuery)
        _ = host.run("pick read --app Chrome")
        XCTAssertEqual(host.lastApp, "Chrome")
    }

    func testClientTimeoutWidensForActInputAndScrollCalls() {
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "1:0"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "--why", "submit", "1:0"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "1:0", "fill", "hello"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "fill", "hello", "--why", "填写"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "insert", ", *feishu.cn"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "scroll", "down", "2"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "1:0", "1:1", "--why", "试试这个", "--json"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "target", "chrome"]), ToolWire.pickClientTimeout)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick"]), 15)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "Search", "--kind", "button"]), 15)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["pick", "cancel"]), 15)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["agent"]), 15)
        XCTAssertEqual(ToolWire.clientTimeout(for: ["keys"]), 15)
    }

    func testStepDelayBoundsAndAgentStaysHumanOnly() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("set pick-step-delay 0.1").code, "BAD_VALUE")
        XCTAssertFalse(host.run("set pick-step-delay 0.1").ok)
        XCTAssertEqual(host.run("set pick-step-delay 0").code, "BAD_VALUE")
        XCTAssertEqual(host.run("set pick-step-delay 0.6").code, "OK")
        XCTAssertEqual(host.run("agent direct").code, "HUMAN_ONLY")
    }

    // MARK: `pick run`

    func testRunPreflightRefusesBeforeAnyStep() {
        let host = PickLabHost()
        XCTAssertEqual(host.run("pick run - --step-delay 0.05", lines: ["find button Save"]).code, "BAD_VALUE")
        XCTAssertEqual(host.run("pick run -", lines: ["find button Save", "bogus action"]).code, "USAGE")
        XCTAssertEqual(host.run("pick run -", lines: Array(repeating: "find button Save", count: 13)).code, "TOO_LONG")
        XCTAssertEqual(host.run("pick run -", lines: ["# only a comment", ""]).code, "USAGE")
        XCTAssertEqual(host.run("pick run -", lines: [#"find button "unclosed"#]).code, "USAGE")
        XCTAssertNil(host.lastRun)
    }

    func testRunParsesStepsWhyAndStepDelay() {
        let host = PickLabHost()
        host.nextOutcome = .ran(CLIPickRunReport(totalSteps: 2, completed: []))
        let ran = host.run("pick run - --step-delay 0.5s --why \"whole script\"", lines: [
            "# comment line",
            "find input \"Ask\" focus --why \"focus input\"",
            "fill \"hi\"",
        ])
        XCTAssertEqual(ran.code, "OK", ran.text)
        XCTAssertEqual(host.lastRun?.stepDelay, 0.5)
        XCTAssertEqual(host.lastRun?.steps.map(\.why), ["focus input", "whole script"])
        XCTAssertEqual(host.lastRun?.steps.map(\.kind), [
            .find(kind: "input", label: "Ask", action: "focus", text: nil),
            .focusedInput(action: "fill", text: "hi"),
        ])
    }

    func testRunFindAndWaitFilters() throws {
        let steps = try CLIPick.parseScriptLines([
            "find button Delete --position bottom-right press",
            "find toggle Subscribe --state unchecked",
            "wait button Submit --position bottom --state focused --timeout 4s",
            "wait link Docs",
            "1:0 1:1 insert two words",
            "scroll up 2",
        ])
        XCTAssertEqual(steps.map(\.kind), [
            .find(kind: "button", label: "Delete", action: "press", text: nil, position: "bottom-right", state: nil),
            .find(kind: "toggle", label: "Subscribe", action: "press", text: nil, position: nil, state: "unchecked"),
            .wait(kind: "button", label: "Submit", timeout: 4.0, position: "bottom", state: "focused"),
            .wait(kind: "link", label: "Docs", timeout: PickRegistry.defaultWaitTimeout),
            .act(ids: ["1:0", "1:1"], action: "insert", text: "two words"),
            .scroll(direction: "up", pages: 2),
        ])
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["find button Delete --position nowhere"]))
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["wait toggle Agree --state invalid"]))
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["wait button Save --timeout 30"]))
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["wait button Save press"]))
        XCTAssertThrowsError(try CLIPick.parseScriptLines(["find button"]))
    }

    /// One grammar: every step reads the same as a script line and as `dsctl pick …`.
    func testScriptAndCommandLineAcceptAndRefuseTheSameSteps() {
        let longWhy = String(repeating: "x", count: PickRegistry.maxWhyChars + 1)
        let cases: [(step: String, code: String)] = [
            ("scroll 2 3", "USAGE"), ("scroll down 2", "OK"), ("scroll 2", "OK"), ("scroll", "OK"),
            ("scroll diagonal", "BAD_VALUE"), ("scroll down 9", "BAD_VALUE"), ("scroll up x", "BAD_VALUE"), ("scroll 0", "BAD_VALUE"),
            ("scroll down 2 extra", "USAGE"),
            ("1:0", "OK"), ("1:0 1:1 focus", "OK"), ("1:0 bogus", "BAD_ACTION"), ("1:0 press extra", "USAGE"),
            ("1:0 fill", "USAGE"), ("1:0 fill hello world", "OK"), ("1:0 0:1", "USAGE"), ("01:0", "USAGE"),
            ("fill hello", "OK"), ("insert", "USAGE"), ("1:0 --why \(longWhy)", "TOO_LONG"),
        ]
        for (step, code) in cases {
            let host = PickLabHost()
            host.nextOutcome = .ran(CLIPickRunReport(totalSteps: 1, completed: []))
            let script = host.run("pick run -", lines: [step])
            let commandLine = PickLabHost().run("pick " + step)
            XCTAssertEqual(commandLine.code, code, "dsctl pick \(step): \(commandLine.text)")
            XCTAssertEqual(script.code, code, "pick run line `\(step)`: \(script.text)")
        }
    }
}
