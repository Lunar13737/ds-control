// The interactive guide on a fake surface. No WebKit, physical input,
// permission checks, desktop events or persistent settings are involved.
import DSAudio
import DSBase
import DSRuntime
import PAL
import PALTesting
import XCTest

final class XboxGuideTests: XCTestCase {
    private final class Page: GuideSurface {
        let local = LocalStore()
        var keyboard = true
        var asked = 0, github = 0
        var facts = GuideFlow.Facts(), keys = [String]()
        var changes = [Bool](), edges = [[String]](), cues = [String]()
        var state = [String: Any]()
        func show() {}
        func hide() {}
        func focus() { keyboard = true }
        func relock() {}
        func call(_ function: String, _ argument: Any?) {
            if function.hasSuffix(".held"), let keys = argument as? [String] { edges.append(keys) }
            if function.hasSuffix(".update"), let value = argument as? [String: Any] { state = value }
        }
    }

    private func withGuide(_ check: (GuideFlow, Page, VirtualLoop) -> Void) {
        let clock = VirtualLoop(), saved = (AppEngine.clock, AppEngine.loop)
        AppEngine.clock = clock; AppEngine.loop = clock
        defer { (AppEngine.clock, AppEngine.loop) = saved }
        let page = Page()
        page.facts.pad = true
        page.facts.xbox = true
        var port = GuideFlow.Port(facts: { page.facts }, look: { .init() },
                                  open: { _ in XCTFail() }, link: { _ in XCTFail() })
        port.held = { page.keys }
        port.languageChosen = { false }
        port.asked = { page.asked += 1 }
        port.github = { page.github += 1; $0(.failed) }
        port.shell = { "" }
        port.cue = { page.cues.append($0) }
        let guide = GuideFlow(port: port, surface: page, local: page.local)
        guide.onPointerChanged = { [weak guide] in page.changes.append(guide?.practisingPointer == true) }
        check(guide, page, clock)
        guide.close()
    }

    private func say(_ guide: GuideFlow, _ type: String, _ text: String = "",
                     file: StaticString = #filePath, line: UInt = #line) {
        var message: [String: Any] = ["type": type, "text": text]
        if type == "padReady" { message["payload"] = ["ready": true] }
        guide.receive(message) { _, error in XCTAssertNil(error, file: file, line: line) }
    }

    func testMouseLessonsHandBackOnlyAfterTargetSuccessOrLeavingTheStep() {
        withGuide { guide, page, _ in
            guide.open()
            say(guide, "ready"); say(guide, "padReady")
            say(guide, "step", "parts")
            XCTAssertEqual(guide.reach, .all)
            for (step, key) in [("move+", "cross"), ("right", "circle")] {
                say(guide, "step", step)
                XCTAssertTrue(guide.practisingPointer)
                XCTAssertEqual(guide.reach, .away)
                page.keys = ["leftStickRight"]; guide.observeInput()
                page.keys = [key]; guide.observeInput()
                page.keys = []; guide.observeInput()
                say(guide, "cue", "tutorial-fail")
                XCTAssertTrue(guide.practisingPointer, "The physical press alone does not prove a hit")
                say(guide, "cue", "tutorial-success")
                XCTAssertFalse(guide.practisingPointer)
                XCTAssertEqual(guide.reach, .page)
                say(guide, "ready")
                XCTAssertFalse(guide.practisingPointer)
            }
            say(guide, "step", "move")
            say(guide, "step", "edit")
            XCTAssertEqual(guide.reach, .page)
            XCTAssertEqual(page.changes, [true, false, true, false, true, false])
        }
    }

    func testReloadAndCloseReleasePointerAndRestoreOnlyAReadyLesson() {
        withGuide { guide, page, _ in
            guide.open()
            say(guide, "step", "right+")
            XCTAssertFalse(guide.practisingPointer)
            say(guide, "ready")
            XCTAssertTrue(guide.practisingPointer)
            guide.reloaded()
            XCTAssertFalse(guide.practisingPointer)
            say(guide, "ready")
            XCTAssertTrue(guide.practisingPointer)
            guide.close()
            XCTAssertFalse(guide.practisingPointer)
            guide.open()
            XCTAssertTrue(guide.practisingPointer)
            say(guide, "done")
            XCTAssertFalse(guide.practisingPointer)
            guide.open()
            XCTAssertFalse(guide.practisingPointer)
            XCTAssertEqual(page.changes, [true, false, true, false, true, false])
        }
    }

    func testQueuedPressAndReleaseAreBothSeenBeforeThePollAndAreNotReplayed() {
        withGuide { guide, page, clock in
            guide.open()
            page.keys = ["cross"]; guide.observeInput()
            XCTAssertTrue(page.edges.isEmpty)
            page.keys = []
            say(guide, "ready"); say(guide, "step", "parts")
            for keys in [["cross"], [], ["circle"], [], ["l1", "rightStickUp"], []] {
                page.keys = keys
                guide.observeInput()
                guide.observeInput()
            }
            XCTAssertEqual(page.edges, [["cross"], [], ["circle"], [], ["l1", "rightStickUp"], []])
            clock.advance(by: 0.06)
            XCTAssertEqual(page.edges.count, 6)
            page.keys = ["r2"]; guide.observeInput()
            page.keys = [] // Device removed without sending a release.
            clock.advance(by: 0.04)
            XCTAssertEqual(Array(page.edges.suffix(2)), [["r2"], []])
            page.keys = ["cross"]; guide.observeInput()
            guide.close()
            page.keys = ["circle"]; guide.observeInput()
            clock.advance(by: 0.3)
            XCTAssertEqual(Array(page.edges.suffix(2)), [["cross"], []])
        }
    }

    func testHotplugRefreshesFamilyAndOnlyOmitsSonySpecificPermissions() {
        withGuide { guide, page, clock in
            let permissions = ["accessibility": "denied", "microphone": "authorized",
                               "inputMonitoring": "denied", "bluetoothAudio": "needsRestart"]
            page.facts.permissions = permissions
            guide.open()
            say(guide, "ready")
            XCTAssertNil(page.state["pointerBlock"])
            XCTAssertEqual(page.state["xbox"] as? Bool, true)
            XCTAssertEqual(page.state["permissions"] as? [String: String],
                           ["accessibility": "denied", "microphone": "authorized"])
            page.facts.pointerBlock = "paused"
            clock.advance(by: 0.26)
            XCTAssertEqual(page.state["pointerBlock"] as? String, "paused")
            page.facts.pointerBlock = ""
            page.facts.xbox = false
            clock.advance(by: 0.26)
            XCTAssertNil(page.state["pointerBlock"])
            XCTAssertEqual(page.state["xbox"] as? Bool, false)
            XCTAssertEqual(page.state["permissions"] as? [String: String], permissions)
            page.facts.pad = false
            clock.advance(by: 0.26)
            XCTAssertEqual(page.state["pad"] as? Bool, false)
        }
    }

    func testPracticeOnlyOpensExercisesAndNeverAcknowledgesTheFirstRun() {
        withGuide { guide, page, _ in
            for step in ["", "move+", "language", "chrome", "github", "agent", "update", "../right"] {
                XCTAssertFalse(guide.practise(step))
                XCTAssertFalse(guide.visible)
            }
            say(guide, "ready")
            let lessons = ["parts", "move", "right", "speak", "send", "edit", "apps", "zoom", "memo", "keyboard", "reach", "call"]
            for (index, step) in lessons.enumerated() {
                XCTAssertTrue(guide.practise(step))
                XCTAssertEqual(page.state["practice"] as? String, step)
                XCTAssertEqual(page.state["step"] as? String, step)
                XCTAssertEqual(page.state["practiceEpoch"] as? Int, index + 1)
                XCTAssertEqual(page.state["alone"] as? Bool, false)
                XCTAssertEqual(page.state["asks"] as? Bool, false)
                XCTAssertTrue(JSONSerialization.isValidJSONObject(page.state))
            }
            for (type, text) in [("step", "chrome"), ("step", "github+"), ("extension", "no"), ("open", "githubTool"), ("language", "en")] {
                guide.receive(["type": type, "text": text]) { _, error in XCTAssertEqual(error, "bad message") }
            }
            XCTAssertTrue(guide.toggle())
            XCTAssertFalse(guide.visible)
            XCTAssertTrue(guide.toggle())
            XCTAssertEqual(page.state["practiceEpoch"] as? Int, lessons.count)
            say(guide, "done")
            XCTAssertFalse(guide.visible)
            XCTAssertEqual(page.asked, 0)
            XCTAssertEqual(page.github, 0)
            XCTAssertNil(page.local.sections["guide"])
            XCTAssertTrue(guide.launch(fresh: true))
            XCTAssertEqual(page.state["asks"] as? Bool, true)
            XCTAssertNil(page.state["practice"])
            XCTAssertNil(page.state["practiceEpoch"])
        }
    }

    func testPracticeRetriesReacquireThePointerAndChaptersRestoresOriginalProgress() {
        withGuide { guide, page, _ in
            guide.open()
            say(guide, "ready"); say(guide, "step", "edit+")
            let original = page.local.sections["guide"] as? [String: String]
            XCTAssertEqual(original, ["state": "on", "step": "edit+"])
            XCTAssertTrue(guide.practise("move"))
            say(guide, "cue", "tutorial-success")
            XCTAssertFalse(guide.practisingPointer)
            say(guide, "step", "move")
            XCTAssertTrue(guide.practisingPointer)
            say(guide, "cue", "tutorial-success")
            XCTAssertTrue(guide.practise("move"))
            XCTAssertTrue(guide.practisingPointer)
            XCTAssertEqual(page.state["practiceEpoch"] as? Int, 2)
            say(guide, "step", "right")
            page.keyboard = false
            guide.focus()
            XCTAssertTrue(page.keyboard)
            guide.reloaded(); say(guide, "ready")
            XCTAssertEqual(page.state["step"] as? String, "right")
            XCTAssertEqual(page.state["practice"] as? String, "move")
            XCTAssertEqual(page.state["practiceEpoch"] as? Int, 2)
            var visits = 0
            guide.onChapters = { [weak guide] in
                visits += 1
                XCTAssertFalse(guide?.visible == true)
                XCTAssertFalse(guide?.practisingPointer == true)
                XCTAssertEqual(page.state["open"] as? Bool, false)
            }
            say(guide, "chapters")
            XCTAssertEqual(visits, 1)
            guide.receive(["type": "step", "text": "move"]) { _, error in XCTAssertNotNil(error) }
            guide.open()
            XCTAssertEqual(page.state["step"] as? String, "edit+")
            XCTAssertNil(page.state["practice"])
            say(guide, "chapters")
            XCTAssertEqual(visits, 2)
            XCTAssertEqual(page.asked, 0)
            XCTAssertEqual(page.local.sections["guide"] as? [String: String], original)
        }
    }

    func testClosingOrFinishingPracticePreservesCompletedAndDeferredGuides() {
        withGuide { guide, page, _ in
            for progress in ["away", "done"] {
                page.local.set("guide", "state", progress)
                page.local.set("guide", "step", "memo+")
                for end in ["done", "close", "cancel"] {
                    XCTAssertTrue(guide.practise("right"))
                    say(guide, "ready"); say(guide, "step", "speak")
                    say(guide, end)
                    XCTAssertFalse(guide.visible)
                    XCTAssertEqual(page.local.value("guide", "state") as? String, progress)
                    XCTAssertEqual(page.local.value("guide", "step") as? String, "memo+")
                    XCTAssertEqual(page.asked, 0)
                }
            }
        }
    }
}
