import DSConfig
import XCTest
@testable import DSTesting
@testable import ds_pad

/// The first-run guide, without its page: when it opens, what it says, and what the page may ask.
final class GuideTests: XCTestCase {
    private final class Window: GuideSurface {
        var shown = false, keyboard = true, focused = 0, relocked = 0, state: [String: Any] = [:], calls = 0, pad: [String] = [], held: [String] = []
        func show() { shown = true }
        func hide() { shown = false }
        func focus() { focused += 1 }
        func relock() { relocked += 1 }
        func call(_ function: String, _ argument: Any?) {
            if function.contains("__dsControl") { pad.append((argument as? [String: Any])?["type"] as? String ?? ""); return }
            if function.contains("held") { held = argument as? [String] ?? []; return }
            calls += 1; state = argument as? [String: Any] ?? [:]
        }
    }
    private let window = Window(), local = LocalStore()
    private var facts = GuideFlow.Facts(), found = GuideFlow.Found(), places: [GuideFlow.Place] = [], links: [URL] = [], cues: [String] = []

    private func flow(_ more: (inout GuideFlow.Port) -> Void = { _ in }) -> GuideFlow {
        var port = GuideFlow.Port(facts: { [unowned self] in facts }, look: { [found] in found }, open: { [unowned self] in places.append($0) }, link: { [unowned self] in links.append($0) })
        port.cue = { [unowned self] in cues.append($0) }; port.shell = { "#ffffff" }; port.document = "/x/agent-setup.md"
        more(&port)
        return GuideFlow(port: port, surface: window, local: local)
    }
    private func ask(_ flow: GuideFlow, _ type: String, _ text: String = "") -> String? {
        var answer: String?
        flow.receive(["type": type, "text": text]) { _, error in answer = error }
        return answer
    }
    private func wait(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(done())
    }

    func testItOpensByItselfOnceAndGoesOnFromWhereItWasLeft() {
        XCTAssertFalse(flow().launch(fresh: false)); XCTAssertFalse(window.shown)
        let first = flow()
        XCTAssertTrue(first.launch(fresh: true)); XCTAssertTrue(window.shown)
        XCTAssertNil(ask(first, "step", "pair+"))
        // The app was closed in the middle (a permission, the driver's restart): it goes on.
        let second = flow()
        XCTAssertTrue(second.launch(fresh: false)); XCTAssertNil(ask(second, "ready")); XCTAssertEqual(window.state["step"] as? String, "pair+")
        // Put away: not by itself any more, and from the same step when it is asked for.
        XCTAssertNil(ask(second, "close")); XCTAssertFalse(window.shown); XCTAssertEqual(cues.last, "aida-close")
        XCTAssertFalse(flow().launch(fresh: true))
        second.open(); XCTAssertEqual(window.state["step"] as? String, "pair+")
        // Finished: from the beginning.
        XCTAssertNil(ask(second, "done")); XCTAssertEqual(cues.last, "page-tutorial-clear")
        XCTAssertFalse(flow().launch(fresh: true))
        second.open(); XCTAssertEqual(window.state["step"] as? String, "")
        second.close()
    }

    /// A newer version waits until somebody is there and has let go of the keys, comes by itself, and leaves the guide where it was.
    func testANewerVersionIsAskedAboutOnce() {
        var held: [String] = [], said: [String] = []
        let guide = flow { $0.held = { held }; $0.update = { [unowned self] in said.append($0); if $0 != "install" { facts.update = .init() }; return true } }
        func pass() { RunLoop.main.run(until: Date().addingTimeInterval(0.6)) }
        facts.update = .init(phase: .offer, version: "9.0.0")
        guide.offerUpdate(); pass(); XCTAssertFalse(window.shown, "nobody has touched the controller")
        held = ["cross"]; pass(); XCTAssertFalse(window.shown, "a key is down")
        held = []; facts.recording = true; pass(); XCTAssertFalse(window.shown)
        facts.recording = false; wait { window.shown }
        XCTAssertNil(ask(guide, "ready")); XCTAssertEqual(window.state["step"] as? String, "update"); XCTAssertEqual(window.state["alone"] as? Bool, true)
        XCTAssertEqual((window.state["update"] as? [String: Any])?["version"] as? String, "9.0.0")
        XCTAssertEqual(ask(guide, "update", "x"), "bad message"); XCTAssertNil(ask(guide, "update", "install")); XCTAssertTrue(window.shown)
        guide.close(); XCTAssertFalse(window.shown); XCTAssertEqual(said, ["install", "closed"]); XCTAssertNil(local.value(GuideFlow.section, "state"))
        XCTAssertEqual(ask(guide, "update", "install"), "bad message", "only in its own step")
    }

    /// The language comes before everything on a computer new to DS Control, once, and never where it was chosen before.
    func testItAsksForTheLanguageOnlyWhereItWasNeverChosen() {
        var chosen = "", saves = false, over = 0
        func asking(_ more: (inout GuideFlow.Port) -> Void = { _ in }) -> GuideFlow {
            flow { $0.languageChosen = { !chosen.isEmpty }; $0.choose = { if saves { chosen = $0 }; $1(saves) }; $0.asked = { over += 1 }; more(&$0) }
        }
        let first = asking()
        XCTAssertTrue(first.launch(fresh: true)); _ = ask(first, "ready"); XCTAssertEqual(window.state["asks"] as? Bool, true)
        _ = ask(first, "step", "language")
        // Closed over the question: asked again, though the computer is not new any more.
        let second = asking()
        XCTAssertTrue(second.launch(fresh: false)); _ = ask(second, "ready"); XCTAssertEqual(window.state["asks"] as? Bool, true)
        XCTAssertEqual(ask(second, "language", "fr"), "bad message")
        XCTAssertEqual(ask(second, "language", "en"), "cannot"); XCTAssertEqual(window.relocked, 0); XCTAssertEqual(over, 0)
        saves = true
        XCTAssertNil(ask(second, "language", "en")); XCTAssertEqual(chosen, "en"); XCTAssertEqual(window.relocked, 1); XCTAssertEqual(over, 1)
        XCTAssertEqual(window.state["asks"] as? Bool, false); XCTAssertEqual(window.state["step"] as? String, "")
        XCTAssertEqual(ask(second, "language", "en"), "bad message")
        second.close()
        // Chosen in the installer; and someone who updates and opens the guide from the settings.
        local.set(GuideFlow.section, "state", nil)
        let third = asking(); XCTAssertTrue(third.launch(fresh: true)); _ = ask(third, "ready"); XCTAssertEqual(window.state["asks"] as? Bool, false); third.close()
        chosen = ""; local.set(GuideFlow.section, "state", nil)
        let fourth = asking(); XCTAssertFalse(fourth.launch(fresh: false)); fourth.open(); _ = ask(fourth, "ready"); XCTAssertEqual(window.state["asks"] as? Bool, false); fourth.close()
    }

    func testThePageHearsWhatChangesAndOnlyThat() {
        let guide = flow()
        guide.open(); XCTAssertEqual(window.calls, 0)   // nothing before the page is there
        XCTAssertNil(ask(guide, "ready")); XCTAssertEqual(window.state["pad"] as? Bool, false); XCTAssertEqual(window.state["document"] as? String, "/x/agent-setup.md")
        facts.pad = true; wait { window.state["pad"] as? Bool == true }
        let calls = window.calls
        RunLoop.main.run(until: Date().addingTimeInterval(0.6)); XCTAssertEqual(window.calls, calls)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(window.state))
        guide.close()
    }

    func testInItsStepL1AndR1PutItAwayAndCallItBack() {
        let guide = flow()
        XCTAssertFalse(guide.toggle())
        guide.open(); _ = ask(guide, "ready"); _ = ask(guide, "step", "memo")
        XCTAssertFalse(guide.toggle())   // AIDA's own
        _ = ask(guide, "step", "call")
        XCTAssertTrue(guide.toggle()); XCTAssertFalse(window.shown); XCTAssertEqual(window.state["open"] as? Bool, false)
        XCTAssertTrue(guide.toggle()); XCTAssertTrue(window.shown); XCTAssertEqual(window.state["open"] as? Bool, true)
        XCTAssertEqual(cues, ["aida-close", "aida-open"])
        guide.close(); XCTAssertFalse(guide.toggle())
    }

    /// Its choices are made with the controller; in the step that teaches the pointer the controller stays the mouse.
    func testThePageHasTheControllerExceptWhileThePointerIsTaught() {
        var down: [String] = []
        let guide = flow { $0.held = { down } }
        func ready() -> String? { var why: String?; guide.receive(["type": "padReady", "payload": ["ready": true]]) { why = $1 }; return why }
        guide.open(); _ = ask(guide, "ready"); XCTAssertEqual(guide.reach, .away)
        XCTAssertNil(ready()); XCTAssertEqual(guide.reach, .page)
        _ = ask(guide, "step", "parts"); XCTAssertEqual(guide.reach, .all)
        for step in ["move+", "right"] { _ = ask(guide, "step", step); XCTAssertEqual(guide.reach, .away) }
        _ = ask(guide, "step", "home"); XCTAssertEqual(guide.reach, .page)
        guide.pad(.key(.init(key: .down, repeats: false))); XCTAssertEqual(window.pad, ["pad"])
        down = ["cross"]; wait { window.held == ["cross"] }
        window.keyboard = false; XCTAssertEqual(guide.reach, .away); wait { window.state["front"] as? Bool == false }
        XCTAssertNil(ask(guide, "focus")); XCTAssertEqual(window.focused, 1); window.keyboard = true
        guide.close(); XCTAssertEqual(guide.reach, .away)
    }

    func testThePageOpensOnlyWhatIsListedAndChoosesOnlyAnAgentThatIsThere() {
        found = .init(doubao: true, agents: ["codex"])
        let guide = flow()
        guide.open(); _ = ask(guide, "ready"); wait { window.state["doubao"] as? Bool == true }
        XCTAssertNil(ask(guide, "open", "bluetooth")); XCTAssertNil(ask(guide, "open", "doubao"))
        XCTAssertEqual(places, [.bluetooth]); XCTAssertEqual(links.map(\.host), ["shurufa.doubao.com"])
        for (type, text) in [("open", "https://example.com"), ("driver", "remove"), ("cue", "aida-open"), ("agent", "claude"), ("step", "../x"), ("step", ""), ("what", "")] {
            XCTAssertEqual(ask(guide, type, text), "bad message", "\(type) \(text)")
        }
        XCTAssertEqual(ask(guide, "relaunch"), "cannot")
        XCTAssertNil(ask(guide, "agent", "codex")); XCTAssertEqual(AidaSettings(local: local).agent, "codex")
        for link in GuideFlow.links.values { XCTAssertEqual(URL(string: link)?.scheme, "https") }
        guide.close()
    }

    /// Reach without its extension: that one step comes up by itself, once, and the guide stays where it was.
    func testReachWithoutTheExtensionBringsUpItsStepAlone() {
        found = .init(browser: "Google Chrome", folder: "/x/DSV")
        var installs = 0
        let guide = flow { $0.installExtension = { installs += 1; return installs > 1 } }
        guide.linkTime = 0.05
        guide.open(); _ = ask(guide, "ready"); _ = ask(guide, "step", "memo")
        guide.missingExtension(); guide.close()   // in view already: nothing more
        guide.missingExtension(); wait { window.shown }
        XCTAssertEqual(window.state["step"] as? String, "chrome"); XCTAssertEqual(window.state["alone"] as? Bool, true)
        wait { window.state["browser"] as? String == "Google Chrome" }; XCTAssertEqual(window.state["folder"] as? String, "/x/DSV")
        XCTAssertEqual(ask(guide, "extension", "install"), "cannot"); XCTAssertNil(ask(guide, "extension", "install")); XCTAssertEqual(ask(guide, "extension", "x"), "bad message")
        _ = ask(guide, "step", "chrome"); XCTAssertNil(ask(guide, "extension", "no")); XCTAssertFalse(window.shown)
        XCTAssertEqual(local.value(GuideFlow.section, "step") as? String, "memo"); XCTAssertEqual(local.value(GuideFlow.section, "state") as? String, "away")
        // Said once in a run; and not in the next one either, as the user wants to hear no more of it.
        for again in [guide, flow()] { again.linkTime = 0.05; again.missingExtension(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)); XCTAssertFalse(window.shown) }
        guide.open(); XCTAssertEqual(window.state["step"] as? String, "memo"); XCTAssertEqual(window.state["alone"] as? Bool, false)
        guide.close()
    }
    /// A browser that has only just started: its extension says so a moment later.
    func testAnExtensionThatConnectsAMomentLaterIsNotMissing() {
        let guide = flow()
        guide.linkTime = 0.05
        guide.missingExtension(); facts.linked = true
        RunLoop.main.run(until: Date().addingTimeInterval(guide.linkTime + 0.3)); XCTAssertFalse(window.shown)
        facts.linked = false; guide.missingExtension(); wait { window.shown }
        guide.close()
    }

    /// After an update a browser still runs the old extension: said once for that version, and not over what is open.
    func testAnOlderExtensionBringsUpTheStepOnceForAVersion() {
        var updates = 0
        let guide = flow { $0.updateExtension = { updates += 1; return true } }
        func quiet(_ flow: GuideFlow) { flow.outdatedExtension(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)); XCTAssertFalse(window.shown) }
        guide.linkTime = 0.03
        facts.linked = true; quiet(guide)   // as new as the folder's
        (facts.outdated, facts.offered) = ("Microsoft Edge", "2"); facts.recording = true; quiet(guide)
        facts.recording = false; wait { window.shown }
        _ = ask(guide, "ready"); XCTAssertEqual(window.state["step"] as? String, "chrome"); XCTAssertEqual(window.state["outdated"] as? String, "Microsoft Edge")
        XCTAssertEqual(window.state["alone"] as? Bool, true); XCTAssertNil(ask(guide, "extension", "update")); XCTAssertEqual(updates, 1)
        guide.close(); quiet(guide)
        // Said no to: not for this version in the next run either, but for the one after it, and a missing one is still said.
        let next = flow(); next.linkTime = 0.03; next.outdatedExtension(); wait { window.shown }; XCTAssertNil(ask(next, "extension", "no"))
        let last = flow(); last.linkTime = 0.03; quiet(last)
        facts.offered = "3"; last.outdatedExtension(); wait { window.shown }; last.close()
        facts.linked = false; facts.outdated = ""; last.missingExtension(); wait { window.shown }; last.close()
    }

    /// GITHUB-START: known when the guide opens, and looked at again only in its own step.
    func testGitHubIsWaitedForInItsOwnStep() {
        var signedIn = false, asked = 0
        let guide = flow { $0.github = { done in asked += 1; done(signedIn ? .ready : .missing) } }
        guide.open(); _ = ask(guide, "ready")
        XCTAssertEqual(window.state["github"] as? String, "missing")
        _ = ask(guide, "step", "memo"); XCTAssertEqual(asked, 1)
        signedIn = true
        _ = ask(guide, "step", "github"); XCTAssertEqual(window.state["github"] as? String, "ready")
        _ = ask(guide, "step", "github"); XCTAssertEqual(asked, 2)
        guide.close()
    }

    func testDoubaoIsFoundByItsBundle() throws {
        let folder = try ConfigFixture.directory()
        XCTAssertFalse(VoiceInputMethods.doubao(folders: [folder.path, folder.path + "/none"]))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("DoubaoIme.app"), withIntermediateDirectories: true)
        XCTAssertTrue(VoiceInputMethods.doubao(folders: [folder.path]))
    }
}
