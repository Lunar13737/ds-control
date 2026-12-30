import XCTest
@testable import DSConfig

/// Describer: what `dsctl agent` / `dsctl pick …` say back, in text and as `--json` data.
final class PickDescriberTests: XCTestCase {
    // MARK: `dsctl agent`

    func testAgentStatusShowsTiersInForce() {
        var cfg = Configuration.shipped
        cfg.agent = Configuration.Agent(tier: .direct, apps: ["com.anthropic.claudefordesktop": .direct], domains: ["github.com": .guide], speech: true)
        let host = PickLabHost(cfg)
        // Confirmed baseline is still default `confirm`, so looser `direct` rules show as unconfirmed.
        let status = host.run("agent")
        XCTAssertEqual(status.code, "OK", status.text)
        XCTAssertTrue(status.text.contains("Global tier: confirm (configured direct"), status.text)
        XCTAssertTrue(status.text.contains("Guide speech: on"), status.text)
        XCTAssertTrue(status.text.contains("github.com"), status.text)
        XCTAssertEqual(status.data["unconfirmedCount"] as? Int, 2)
    }

    func testOfflineAgentReportsConfiguredTiersUnverified() {
        final class OfflineHost: CLIHost {
            var current: Configuration = {
                var c = Configuration.shipped
                c.agent = Configuration.Agent(tier: .direct)
                return c
            }()
            let history: ConfigHistory? = nil
            var callFolder: URL? { nil }
            var canWrite = true
            var runtime = CLIRuntime(running: false, controller: nil, frontApp: nil, uiLanguage: "en", appVersion: "test")
            func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) {
                completion(ConfigCommitResult(before: current.version, version: current.version))
            }
            func skillStatus() -> [String: Any] { [:] }
        }
        var reply: CLIReply?
        CLIEngine(host: OfflineHost()).run(CLIRequest(words: ["agent", "--json"], agent: "Claude Code")) { reply = $0 }
        XCTAssertEqual(reply?.code, "OK")
        XCTAssertEqual(reply?.data["confirmedKnown"] as? Bool, false)
        XCTAssertNil(reply?.data["effective"])
        XCTAssertNil(reply?.data["unconfirmedCount"])
    }

    // MARK: Help

    func testHelpListsPickAsActAndExpandsDocs() {
        let host = PickLabHost()
        let commands = host.run("help --json").data["commands"] as? [[String: Any]] ?? []
        XCTAssertEqual(commands.first { ($0["usage"] as? String)?.hasPrefix("dsctl pick [") == true }?["kind"] as? String, "act")
        XCTAssertTrue(host.run("help").text.contains("Interact"))
        let pickHelp = host.run("help pick").text
        XCTAssertTrue(pickHelp.contains("dsctl pick list"))
        XCTAssertTrue(pickHelp.contains("dsctl pick scroll [down|up|left|right] [1-\(PickRegistry.maxScrollPages)]"), pickHelp)
        XCTAssertTrue(host.run("actions reach").text.contains("Reach"))
    }

    // MARK: Lists

    func testListShowsElementsBadgesAndNextStep() {
        let host = PickLabHost()
        let all = host.run("pick")
        XCTAssertTrue(all.text.contains("1:0") && all.text.contains("New Chat") && all.text.contains("[focused]"), all.text)
        XCTAssertNil(all.version, "pick omits 64-char config hash")
    }

    func testListPagesKeepQueryAndKindAndEmptyResultsHaveNoActHint() {
        let host = PickLabHost()
        var many: [CLIPickElement] = (0..<25).map { i in
            CLIPickElement(id: "1:\(i)", kind: "button", label: i == 0 ? "Cancel " + String(repeating: "x", count: 55) : "Cancel item \(i)",
                           position: "center", rect: [10, 10, 100, 30], actions: ["press", "menu"])
        }
        many.append(CLIPickElement(id: "1:25", kind: "link", label: "Docs", position: "top", rect: [10, 10, 80, 24], actions: ["press"]))
        host.snapshot = .success(PickLabHost.snap(many))
        let page1 = host.run("pick list cancel --kind button")
        XCTAssertEqual(page1.code, "OK")
        XCTAssertTrue(page1.text.contains("…"), "long label truncated with ellipsis")
        XCTAssertTrue(page1.text.contains("dsctl pick list cancel --kind button --page 2"), page1.text)
        XCTAssertFalse(page1.text.contains("new-tab"), "native app footer omits new-tab")

        let pastEnd = host.run("pick list cancel --kind button --page 9")
        XCTAssertEqual(pastEnd.code, "OK")
        XCTAssertTrue(pastEnd.text.contains("past the end"), pastEnd.text)
        XCTAssertFalse(pastEnd.text.contains("Act:"), "out-of-range page does not print Act hint")
        XCTAssertFalse(host.run("pick list nonexistent").text.contains("Act:"), "empty results do not print Act hint")
    }

    func testListStateBadgesTruncatedValuesAndShowFullValue() {
        let host = PickLabHost()
        let longBypass = "*.local, 169.254/16, *.zhihu.com, *.zhimg.com, *.jd.com, *.aliyun.com, *.mxhichina.com"
        let elements = [
            CLIPickElement(id: "64:1", kind: "other", label: "Wi-Fi", position: "left", rect: [20, 80, 180, 32], actions: ["press"], state: "selected"),
            CLIPickElement(id: "64:2", kind: "input", label: "Bypass proxy settings", position: "center", rect: [240, 260, 360, 28],
                           actions: ["focus", "press", "fill", "insert"], focused: true,
                           valuePreview: PickMasking.preview(longBypass, secure: false), fullValue: PickMasking.full(longBypass, secure: false)),
            CLIPickElement(id: "64:3", kind: "toggle", label: "Web Proxy (HTTP)", position: "center", rect: [240, 140, 40, 24], actions: ["press"], state: "unchecked"),
        ]
        host.snapshot = .success(PickLabHost.snap(elements, bundle: "com.apple.systempreferences", app: "System Settings", title: "Wi-Fi", generation: 64))
        let listed = host.run("pick")
        XCTAssertTrue(listed.text.contains("[selected]") && listed.text.contains("[unchecked]"), listed.text)
        let bypassJSON = (listed.data["elements"] as? [[String: Any]] ?? []).first { ($0["id"] as? String) == "64:2" }
        XCTAssertEqual(bypassJSON?["valueTruncated"] as? Bool, true)

        let shown = host.run("pick show 64:2")
        XCTAssertEqual(shown.code, "OK", shown.text)
        XCTAssertTrue(shown.text.contains(longBypass), shown.text)
        XCTAssertEqual((shown.data["element"] as? [String: Any])?["fullValue"] as? String, longBypass)

        // A stale id names the id but not internal generation numbers.
        let stale = host.run("pick show 53:2")
        XCTAssertEqual(stale.code, "STALE_ELEMENT", stale.text)
        XCTAssertFalse(stale.text.contains("gen "), stale.text)
        XCTAssertTrue(stale.text.contains("53:2"), stale.text)
    }

    func testContentPendingAndSettingsValuesAndSiblingTruncation() {
        let host = PickLabHost()
        host.snapshot = .success(PickLabHost.snap([
            CLIPickElement(id: "1:0", kind: "button", label: "", position: "top-left", rect: [12, 10, 14, 14], actions: ["press"]),
            CLIPickElement(id: "1:1", kind: "button", label: "this button also has an action to zoom the window", position: "top-left", rect: [32, 10, 14, 14], actions: ["press"]),
        ], bundle: "com.openai.chat", app: "ChatGPT", title: "ChatGPT", contentPending: true))
        let pending = host.run("pick --refresh --app ChatGPT")
        XCTAssertEqual(pending.data["contentPending"] as? Bool, true)
        XCTAssertFalse(pending.text.contains("Showing 1-2 of 2"), "must not disguise titlebar buttons as complete window:\n\(pending.text)")
        XCTAssertTrue(pending.text.contains("only window buttons") && pending.text.contains("dsctl pick --refresh"), pending.text)

        host.snapshot = .success(PickLabHost.snap([
            CLIPickElement(id: "1:94", kind: "select", label: "Web URL and link open destination", position: "right", rect: [600, 220, 160, 32], actions: ["press"], valuePreview: "Default browser"),
            CLIPickElement(id: "1:95", kind: "select", label: "Local file and path open destination", position: "right", rect: [600, 276, 160, 32], actions: ["press"], valuePreview: "ChatGPT"),
        ], bundle: "com.openai.chat", app: "ChatGPT", title: "Settings", generation: 2))
        let byTitle = host.run("pick list destination --app ChatGPT")
        XCTAssertTrue(byTitle.text.contains("1:94") && byTitle.text.contains("Web URL and link open destination = Default browser"), byTitle.text)
        XCTAssertTrue(byTitle.text.contains("1:95") && byTitle.text.contains("Local file and path open destination = ChatGPT"), byTitle.text)
        let byValue = host.run(#"pick list "Default browser" --app ChatGPT"#)
        XCTAssertTrue(byValue.text.contains("1:94") && !byValue.text.contains("1:95"), byValue.text)

        // Sibling overlong items sharing a boilerplate prefix fold the middle so both trailing slot names stay visible.
        let item1 = "A required checkout field still needs an answer before ordering: street_address (missing value)"
        let item2 = "A required checkout field still needs an answer before ordering: delivery_method (invalid value)"
        host.snapshot = .success(PickLabHost.snap([
            CLIPickElement(id: "1:20", kind: "button", label: String(item1.prefix(79)) + "…", position: "top-right", rect: [600, 120, 320, 32], actions: ["press"], fullValue: item1),
            CLIPickElement(id: "1:21", kind: "button", label: String(item2.prefix(79)) + "…", position: "top-right", rect: [600, 160, 320, 32], actions: ["press"], fullValue: item2),
        ], source: "web", bundle: "com.google.Chrome", app: "Google Chrome", domain: "localhost", title: "Tasks"))
        let checklist = host.run("pick")
        XCTAssertTrue(checklist.text.contains("street_address") && checklist.text.contains("delivery_method"), checklist.text)
    }

    func testScrollPositionAndReadLines() {
        let host = PickLabHost()
        host.snapshot = .success(PickLabHost.snap([], source: "web", scroll: CLIPickScrollHint(scrollY: 320, viewportHeight: 800, contentHeight: 2200, moreAbove: true, moreBelow: true)))
        let listed = host.run("pick")
        XCTAssertTrue(listed.text.contains("320/2200px"), listed.text)
        XCTAssertNotNil(listed.data["scroll"] as? [String: Any])

        let readAll = host.run("pick read")
        XCTAssertTrue(readAll.text.contains("[pinned]"), readAll.text)
        XCTAssertTrue(readAll.text.contains("[panel] # 购物清单 (19)"), readAll.text)
        XCTAssertTrue(readAll.text.contains("[panel] - 1. 买牛奶和面包 未完成"), readAll.text)
        XCTAssertEqual(readAll.data["panelLines"] as? Int, 3)
        let filtered = host.run("pick read 未完成")
        XCTAssertTrue(filtered.text.contains("1. 买牛奶和面包 未完成") && !filtered.text.contains("2. 订生日蛋糕 已完成"), filtered.text)

        host.readResult = .success(CLIPickReadResult(
            source: "web", appBundle: "com.google.Chrome", appName: "Google Chrome", domain: "example.com", pageTitle: "Profile",
            pageURL: "https://example.com/u", lines: [CLIPickTextLine(kind: "alert", text: "Rate limit exceeded")],
            scroll: CLIPickScrollHint(scrollY: 0, viewportHeight: 800, contentHeight: 1600, moreAbove: false, moreBelow: true)
        ))
        let alert = host.run("pick read")
        XCTAssertTrue(alert.text.contains("! Rate limit exceeded") && alert.text.contains("0/1600px"), alert.text)
    }

    func testTargetNamesWebBridge() {
        let pinned = PickLabHost().run("pick target chrome")
        XCTAssertTrue(pinned.text.contains("Google Chrome") && pinned.text.contains("[web]"), pinned.text)
    }

    /// Binding a target says what it did to the app's accessibility tree (prepare, once, at binding).
    func testTargetBindingReportsTheAccessibilitySwitch() {
        let app = CLIPickAppRef(pid: 42, name: "Slack", bundle: "com.tinyspeck.slackmacgap", isWebBridge: false)
        for language in ["zh-Hans", "en"] {
            var lines: [String] = []
            for prepared in [CLIPickPrepared.notNeeded, .alreadyDone, .switched, .refused] {
                let info = CLIPickTargetInfo(pinned: app, frontmost: nil, previous: nil, prepared: prepared)
                let reply = L10n.using(language) { PickDescriber.target(info, action: "pinned") }
                XCTAssertEqual(reply.data["prepared"] as? String, prepared.rawValue)
                let line = L10n.using(language) { PickDescriber.preparedLine(prepared) }
                XCTAssertTrue(reply.lines.contains(line), "\(language): \(reply.lines)")
                XCTAssertFalse(line.hasPrefix("cli."), line)
                lines.append(line)
            }
            XCTAssertEqual(Set(lines).count, 4, language)
        }
        let unbound = PickDescriber.target(CLIPickTargetInfo(pinned: app, frontmost: nil, previous: nil), action: "pinned")
        XCTAssertNil(unbound.data["prepared"] as? String)
    }

    /// The title line is written once: list, read, show and a page change all say the same.
    func testTargetTitleLineIsOneFact() {
        let title = String(repeating: "T", count: 80)
        let line = PickFacts.target(app: "Chrome", bundle: nil, domain: "example.com", title: title)
        XCTAssertTrue(line.hasPrefix("Chrome · example.com — \""), line)
        XCTAssertTrue(line.contains("…") && CLIText.width(line) < 90, line)
        let snap = PickLabHost.snap([CLIPickElement(id: "1:0", kind: "button", label: "", position: "top", rect: [0, 0, 1, 1], actions: ["press"])],
                                    app: "Chrome", domain: "example.com", title: title)
        let en = L10n.using("en") { () -> [String] in
            let delta = CLIPickDelta(generation: 2, pageChanged: true, appName: "Chrome", domain: "example.com", pageTitle: title, snapshot: snap)
            return [PickDescriber.list(snap, query: nil, kinds: nil, page: 1).text,
                    PickDescriber.show(snap.elements[0], in: snap).text,
                    PickDescriber.outcome(.acted(tier: .direct, element: snap.elements[0], action: "press", fallback: false, focused: false, delta: delta), requestedIds: ["1:0"]).text]
        }
        for text in en { XCTAssertTrue(text.contains(line), text) }
        XCTAssertTrue(en[1].contains(L10n.using("en") { L10n.t("cli.pick.unnamed.label") }), en[1])
    }

    // MARK: After acting

    func testActedLinesForPressFillAndScroll() throws {
        let host = PickLabHost()
        let acted = host.run("pick 1:0")
        XCTAssertTrue(acted.text.contains("Clicked: 1:0 button \"New Chat\""), acted.text)
        XCTAssertFalse(acted.text.contains("Confirmed and acted"), acted.text)

        let input = CLIPickElement(id: "1:1", kind: "input", label: "Repository name", position: "center", rect: [100, 200, 300, 36], actions: ["focus", "press", "fill", "insert"], focused: true)
        host.nextOutcome = .acted(tier: .confirm, element: input, action: "fill", text: "shiny-spoon", fallback: false, focused: true)
        let filled = host.run(#"pick 1:1 fill "shiny-spoon""#)
        XCTAssertTrue(filled.text.contains("Entered 11 character(s) in 1:1 input \"Repository name\"."), filled.text)
        XCTAssertEqual(filled.data["enteredLength"] as? Int, 11)
        host.nextOutcome = .acted(tier: .confirm, element: input, action: "insert", text: ", *feishu.cn, *feishucdn.com", fallback: false, focused: true)
        XCTAssertTrue(host.run(#"pick insert ", *feishu.cn, *feishucdn.com""#).text.contains("Entered 28 character(s) in 1:1 input \"Repository name\"."))

        host.nextOutcome = .scrolled(tier: .confirm, direction: "down", pages: 2, dx: 0, dy: 1200, atEdge: false, snapshot: try host.snapshot.get())
        let scrolled = host.run("pick scroll down 2")
        XCTAssertTrue(scrolled.text.contains("Scrolled down (2 page(s))."), scrolled.text)
        XCTAssertTrue(scrolled.text.contains("New Chat"), scrolled.text)
    }

    /// F1 / F2: a scroll stopped part way, not read back, or not measured says each, never "No action taken".
    func testInterruptedScrollSaysWhatReallyHappened() {
        let host = PickLabHost()
        host.nextOutcome = .scrolledInterrupted(CLIPickScrollReport(
            tier: .direct, direction: "down", pagesAsked: 3, pagesDone: 1, dx: 0, dy: 540,
            stoppedBy: "taken over", stopCode: "TAKEOVER"))
        let stopped = host.run("pick scroll down 3")
        XCTAssertTrue(stopped.text.contains("Scrolled down: 1 of 3 page(s)."), stopped.text)
        XCTAssertTrue(stopped.text.contains("Stopped part way: taken over"), stopped.text)
        XCTAssertFalse(stopped.text.contains("No action taken"), stopped.text)
        XCTAssertFalse(stopped.text.contains("not measured"), stopped.text)
        XCTAssertEqual(stopped.code, "TAKEOVER")
        XCTAssertEqual(stopped.data["pages"] as? Int, 1)
        XCTAssertEqual(stopped.data["measured"] as? Bool, true)

        host.nextOutcome = .scrolledInterrupted(CLIPickScrollReport(
            tier: .direct, direction: "down", pagesAsked: 2, pagesDone: 2, dx: nil, dy: nil, readBackFailure: "window unreadable"))
        let unread = host.run("pick scroll down 2")
        XCTAssertTrue(unread.text.contains("Distance moved was not measured."), unread.text)
        XCTAssertTrue(unread.text.contains("Not read back after scrolling: window unreadable. Edge not judged."), unread.text)
        XCTAssertFalse(unread.text.contains("scroll edge"), unread.text)
        XCTAssertEqual(unread.data["atEdge"] as? Bool, false)
        XCTAssertEqual(unread.data["measured"] as? Bool, false)
        XCTAssertNil(unread.data["dy"])

        for key in ["cli.pick.scrolled.partial.status", "cli.pick.scrolled.stopped.status",
                    "cli.pick.scrolled.unmeasured.status", "cli.pick.scrolled.notReadBack.status"] {
            for language in ["zh-Hans", "en"] {
                XCTAssertNotEqual(L10n.using(language) { L10n.t(key) }, key, "\(language) \(key)")
            }
        }
    }

    func testFillReadbackTransformedAndUnchanged() {
        let host = PickLabHost()
        let transformed = CLIPickElement(id: "11:1", kind: "input", label: "Phone", position: "center", rect: [200, 200, 200, 28],
                                         actions: ["focus", "press", "fill", "insert"], focused: true, valuePreview: "555-1234", fillStatus: "transformed")
        host.nextOutcome = .acted(tier: .direct, element: transformed, action: "fill", text: "5551234", fallback: false, focused: true)
        let transformedReply = host.run("pick 11:1 fill 5551234 --no-refresh")
        XCTAssertEqual(transformedReply.data["fillStatus"] as? String, "transformed")
        XCTAssertTrue(transformedReply.text.contains("555-1234"), transformedReply.text)

        var unchanged = transformed
        unchanged.valuePreview = "old"
        unchanged.fillStatus = "unchanged"
        host.nextOutcome = .acted(tier: .direct, element: unchanged, action: "fill", text: "new", fallback: true, fallbackReason: "direct value write left field unchanged", focused: true)
        let unchangedReply = host.run("pick 11:1 fill new --no-refresh")
        XCTAssertEqual(unchangedReply.data["fillStatus"] as? String, "unchanged")
        XCTAssertTrue(unchangedReply.text.contains("did not change") && unchangedReply.text.contains("old"), unchangedReply.text)
        XCTAssertFalse(unchangedReply.text.contains("Filled "), "unchanged input must not claim text was filled:\n\(unchangedReply.text)")
    }

    /// No silent fallback (B8): the reply says a fallback was used and why; the data carries both.
    func testFallbackIsReported() {
        let host = PickLabHost()
        let row = CLIPickElement(id: "64:1", kind: "other", label: "Wi-Fi", position: "left", rect: [20, 80, 180, 32], actions: ["press"], state: "selected")
        host.nextOutcome = .acted(tier: .confirm, element: row, action: "press", fallback: true, fallbackReason: "sent a real click instead", focused: false)
        let reply = host.run("pick 64:1")
        XCTAssertTrue(reply.text.contains("Fallback used: sent a real click instead"), reply.text)
        XCTAssertEqual(reply.data["fallback"] as? Bool, true)
        XCTAssertEqual(reply.data["fallbackReason"] as? String, "sent a real click instead")

        host.nextOutcome = .acted(tier: .confirm, element: row, action: "press", fallback: true, focused: false)
        XCTAssertTrue(host.run("pick 64:1").text.contains("Fallback used: "), "a fallback without a reason is still reported")

        host.nextOutcome = .acted(tier: .confirm, element: row, action: "press", fallback: false, focused: false)
        let plain = host.run("pick 64:1")
        XCTAssertFalse(plain.text.contains("Fallback used"), plain.text)
        XCTAssertEqual(plain.data["fallback"] as? Bool, false)
    }

    /// F17: the extension sends fallback codes (`code` or `code:value`); the reply says them in the reply's language.
    func testPageFallbackCodesAreSaidInWordsInBothLanguages() {
        let host = PickLabHost()
        let field = CLIPickElement(id: "9:1", kind: "input", label: "Name", position: "center", rect: [0, 0, 100, 20],
                                   actions: ["fill"], focused: true, valuePreview: "abc", fillStatus: "exact")
        host.nextOutcome = .acted(tier: .direct, element: field, action: "fill", text: "abc", fallback: true,
                                  fallbackReason: "no-native-setter", focused: true)
        let reply = host.run("pick 9:1 fill abc --no-refresh")
        XCTAssertFalse(reply.text.contains("no-native-setter"), reply.text)
        XCTAssertTrue(reply.text.contains(L10n.using("en") { L10n.t("cli.pick.pageFallback.noNativeSetter.status") }), reply.text)
        XCTAssertEqual(reply.data["fallbackReason"] as? String, "no-native-setter", "the data keeps the code")

        for language in ["zh-Hans", "en"] {
            L10n.using(language) {
                for (code, key) in PickFacts.pageCodes {
                    let said = PickFacts.pageReason(code + ":div")
                    XCTAssertNotEqual(L10n.t(key), key, "\(language) \(key)")
                    XCTAssertFalse(said.contains(code), "\(language): \(said)")
                }
                let both = PickFacts.pageReason("scroll-box-stuck:div; reverted")
                XCTAssertTrue(both.contains("div"), both)
                XCTAssertTrue(both.contains(L10n.t("cli.pick.pageFallback.reverted.status")), both)
            }
        }
        XCTAssertEqual(PickFacts.pageReason("sent a real click instead"), "sent a real click instead", "an App diagnostic stays as it is")
    }

    /// F9 / F12: the two page refusals each lead to their own next step.
    func testNoSuchOptionAndValueNotSetHaveNextSteps() {
        for (code, key) in [("NO_SUCH_OPTION", "cli.pick.noSuchOption.hint"), ("VALUE_NOT_SET", "cli.pick.valueNotSet.hint")] {
            XCTAssertEqual(PickRegistry.refusalHints[code], key)
            let reply = PickDescriber.outcome(.refused(code: code, reason: "r", otherElement: nil), requestedIds: ["7:0"])
            XCTAssertEqual(reply.code, code)
            XCTAssertTrue(reply.text.contains(L10n.t(key)), reply.text)
            for language in ["zh-Hans", "en"] { XCTAssertNotEqual(L10n.using(language) { L10n.t(key) }, key) }
        }
    }

    func testDeltaLinesUseWordsNotFieldNames() {
        let host = PickLabHost()
        let save = CLIPickElement(id: "2:0", kind: "button", label: "Save", position: "top-right", rect: [10, 10, 80, 28], actions: ["press"])
        let appeared = CLIPickDelta(generation: 2, pageChanged: false,
                                    added: [CLIPickElement(id: "2:5", kind: "button", label: "Saved!", position: "center", rect: [10, 10, 80, 28], actions: ["press"])],
                                    addedTotal: 1)
        host.nextOutcome = .acted(tier: .confirm, element: save, action: "press", fallback: false, focused: false, delta: appeared)
        let act = host.run("pick 1:0")
        XCTAssertTrue(act.text.contains("On screen — 1 appeared:") && act.text.contains("2:5"), act.text)
        XCTAssertFalse(act.text.contains("gen "), act.text)

        func change(_ field: CLIPickElementChange.Field, _ before: String?, _ after: String?, direct: Bool = true) -> CLIPickElementChange {
            CLIPickElementChange(id: "3:1", kind: "toggle", label: "Proxy", field: field, before: before, after: after, directTarget: direct)
        }
        let delta = CLIPickDelta(generation: 3, pageChanged: false, changed: [
            change(.state, "unchecked", "checked"), change(.state, "selected", nil), change(.label, "Follow", "Following"),
            change(.value, nil, "abc"), change(.value, "周末采购", "WeekdayList", direct: false),
        ], notices: ["You are now following @alice"])
        host.nextOutcome = .acted(tier: .direct, element: save, action: "press", fallback: false, focused: false, delta: delta)
        let text = host.run("pick 2:0").text
        XCTAssertTrue(text.contains("! You are now following @alice"), text)
        XCTAssertTrue(text.contains("3:1 toggle \"Proxy\": unchecked → checked"), text)
        XCTAssertTrue(text.contains("selected → not marked"), text)
        XCTAssertTrue(text.contains("renamed: \"Follow\" → \"Following\""), text)
        XCTAssertTrue(text.contains("empty → abc"), text)
        XCTAssertTrue(text.contains("now shows WeekdayList (was 周末采购)"), text)
        for word in ["state:", "value:", "label:", "none", "(empty)"] { XCTAssertFalse(text.contains(word), "\(word) in:\n\(text)") }
    }

    func testDeltaAlreadySelectedAndRemovedNames() {
        let host = PickLabHost()
        let row = CLIPickElement(id: "64:1", kind: "other", label: "Wi-Fi", position: "left", rect: [20, 80, 180, 32], actions: ["press"], state: "selected")
        host.nextOutcome = .acted(tier: .confirm, element: row, action: "press", fallback: false, focused: false,
                                  delta: CLIPickDelta(generation: 65, pageChanged: false, targetAlreadySelected: true))
        XCTAssertTrue(host.run("pick 64:1").text.contains("already selected"))

        let removed = CLIPickDelta(generation: 65, pageChanged: false, removed: [
            CLIPickElement(id: "64:2", kind: "input", label: "Bypass proxy settings", position: "center", rect: [0, 0, 1, 1], actions: []),
        ], removedCount: 3)
        host.nextOutcome = .acted(tier: .confirm, element: row, action: "press", fallback: false, focused: false, delta: removed)
        XCTAssertTrue(host.run("pick 64:1").text.contains("Removed 3: \"Bypass proxy settings\", +2"))
    }

    // MARK: Refusals

    func testChoseOtherNamesTheChosenElement() {
        let host = PickLabHost()
        let other = CLIPickElement(id: "1:2", kind: "link", label: "Docs", position: "top-right", rect: [720, 120, 90, 28], actions: ["press"])
        host.nextOutcome = .refused(code: "CHOSE_OTHER", reason: "User moved to another element and activated it instead.", otherElement: other)
        let reply = host.run("pick 1:0 1:1 focus")
        XCTAssertEqual(reply.code, "CHOSE_OTHER")
        XCTAssertFalse(reply.text.hasPrefix("Not changed:"), "pick is not a config write: \(reply.text)")
        XCTAssertTrue(reply.text.contains("User chose instead: 1:2 link \"Docs\" (top-right)"), reply.text)
        XCTAssertEqual((reply.data["chosenElement"] as? [String: Any])?["id"] as? String, "1:2")
    }

    func testRefusalsSayNoActionTakenAndTheNextStep() {
        let host = PickLabHost()
        host.nextOutcome = .refused(code: "ACTIVATE_FAILED", reason: "Could not activate Google Chrome.", otherElement: nil)
        let activate = host.run("pick 1:20 --app \"Google Chrome\"")
        XCTAssertEqual(activate.code, "ACTIVATE_FAILED")
        XCTAssertTrue(activate.lines[0].hasPrefix("No action taken: "), activate.text)
        XCTAssertTrue(activate.text.contains("open -a 'Google Chrome'"), activate.text)

        host.nextOutcome = .refused(code: "MENU_NOT_OPENED", reason: "1:11 select \"Open profile menu\" has no separate menu; no menu was opened. Use press instead.", otherElement: nil)
        let menu = host.run("pick 1:11 menu --app ChatGPT")
        XCTAssertTrue(menu.lines[0].hasPrefix("No action taken: ") && menu.text.contains("dsctl pick 1:11 press"), menu.text)

        host.snapshot = .failure(CLIPickListError(code: "EXTENSION_OUTDATED", reason: "Extension script is outdated."))
        let outdated = host.run("pick --app \"Google Chrome\"")
        XCTAssertEqual(outdated.code, "EXTENSION_OUTDATED")
        XCTAssertTrue(outdated.text.contains("chrome://extensions"), outdated.text)

        let unsupported = L10n.using("en") {
            CLIPick.formatOutcome(.refused(code: "UNSUPPORTED_ACTION", reason: "Element 1:101 (select) does not offer fill. Run: dsctl pick 1:101 press", otherElement: nil), requestedIds: ["1:101"])
        }
        XCTAssertEqual(unsupported.lines.count, 1, "must not append generic 8-action list after element-specific command:\n\(unsupported.text)")
        XCTAssertTrue(unsupported.text.contains("dsctl pick 1:101 press"), unsupported.text)
    }

    func testEveryRefusalHintIsInBothLanguages() {
        for language in ["en", "zh-Hans"] {
            L10n.using(language) {
                for (code, key) in PickRegistry.refusalHints {
                    XCTAssertEqual(PickDescriber.nextStep(for: code), L10n.t(key), code)
                    XCTAssertNotEqual(L10n.t(key), key, "\(language): \(key)")
                }
            }
        }
    }

    func testServiceWithoutReadOrRunSaysSoInWords() {
        final class Minimal: CLIPickService {
            func agentStatusSnapshot(_ done: @escaping (CLIAgentStatusSnapshot) -> Void) {}
            func pickList(refresh: Bool, app: String?, _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void) {}
            func pickAct(_ request: CLIPickActRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {}
            func pickScroll(_ request: CLIPickScrollRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {}
            func pickCancel() -> Bool { false }
        }
        var outcome: CLIPickOutcome?
        L10n.using("en") { Minimal().pickRun(CLIPickRunRequest(steps: []), onProgress: nil) { outcome = $0 } }
        guard case let .refused(code, reason, _, _) = outcome else { return XCTFail("expected a refusal") }
        XCTAssertEqual(code, "UNSUPPORTED_ACTION")
        XCTAssertTrue(reason.contains("dsctl pick run"), reason)
    }

    func testRunReportStoppedAndCompleted() {
        let el = CLIPickElement(id: "2:0", kind: "button", label: "Save", position: "top-right", rect: [10, 10, 80, 28], actions: ["press"])
        let delta = CLIPickDelta(generation: 2, pageChanged: false, added: [el], addedTotal: 1)
        let host = PickLabHost()
        host.nextOutcome = .ran(CLIPickRunReport(totalSteps: 2, completed: [
            CLIPickRunStepResult(step: 1, raw: "find input Ask", tier: .direct, action: "focus", element: el),
            CLIPickRunStepResult(step: 2, raw: "fill \"hi\"", tier: .direct, action: "fill", element: el),
        ], delta: delta))
        let ran = host.run("pick run -", lines: ["find input Ask focus", "fill hi"])
        XCTAssertTrue(ran.text.contains("Script completed (2 steps)") && ran.text.contains("On screen — 1 appeared:"), ran.text)

        // Stopped line leads with human prose (no internal SCREAMING_SNAKE_CASE code).
        let failed = CLIPickRunReport(totalSteps: 2, completed: [], failure: CLIPickRunFailure(
            step: 1, raw: #"find button "very long" press"#, code: "AMBIGUOUS_TARGET",
            reason: #"Matched 2 visible button elements for "very long". Try e.g.: find button "Alpha" --position top-left press"#
        ), remaining: ["1:9 press"])
        let stopped = L10n.using("en") { CLIPick.formatOutcome(.ran(failed), requestedIds: ["run"]) }
        XCTAssertEqual(stopped.code, "AMBIGUOUS_TARGET")
        XCTAssertFalse(stopped.text.contains("AMBIGUOUS_TARGET"), stopped.text)
        XCTAssertTrue(stopped.lines[0].hasPrefix("Stopped at step 1/2: "), stopped.lines[0])
        XCTAssertTrue(stopped.text.contains("  1:9 press"), stopped.text)
    }
}
