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

final class AgentPickTests: XCTestCase {
    typealias Harness = AgentPickHarness

    func testDirectTierFlashesRingLogsAndYieldsIfStickMovesDuringLeadWindow() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))

        var listed: CLIPickSnapshot?
        h.service.pickList(refresh: false) { if case .success(let s) = $0 { listed = s } }
        XCTAssertEqual(listed?.effectiveTier, .direct)
        XCTAssertEqual(listed?.elements.map(\.position), ["top-left", "top", "bottom-right"])

        // 1. Normal direct execution
        var outcome: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { outcome = $0 }
        XCTAssertTrue(h.service.overlay?.visible == true, "ring shown immediately during lead window")
        XCTAssertEqual(h.cues.map(\.0), [.act])
        XCTAssertTrue(h.ax.activated.isEmpty, "not clicked until lead window passes")

        h.runTimers(maxDelay: 0.15)
        XCTAssertEqual(h.ax.activated, [1])
        if case let .acted(tier, el, action, _, _, _, _, _) = outcome {
            XCTAssertEqual(tier, .direct)
            XCTAssertEqual(el.label, "Session A")
            XCTAssertEqual(action, "press")
        } else {
            XCTFail("expected acted, got \(String(describing: outcome))")
        }
        XCTAssertEqual(h.logs.count, 1)
        h.runTimers(maxDelay: 0.3)
        XCTAssertEqual(h.service.overlay?.visible, false, "ring hidden after linger")

        // 2. Ordinary stick movement does NOT false-trigger takeover; holding Create + Options (`[.options, .menu]`) aborts!
        outcome = nil
        h.service.pickAct(.init(ids: ["1:1"], action: "press")) { outcome = $0 }
        let stickPass = h.feed(DesktopInput.Snapshot(leftX: 0.6))
        XCTAssertEqual(stickPass.leftX, 0.6, "stick movement passes through without false takeover")
        XCTAssertNil(outcome)

        let afterChord = h.feed(DesktopInput.Snapshot(buttons: [.create, .options]))
        XCTAssertTrue(afterChord.buttons.isEmpty, "Create + Options chord swallowed")
        XCTAssertEqual(h.takeoverCancels, 1)
        XCTAssertEqual(outcome, .refused(code: "TAKEOVER", reason: "User pressed Create + Options; Agent yielded control immediately.", otherElement: nil))
        _ = h.feed(DesktopInput.Snapshot())
        h.runTimers(maxDelay: 1.0)
        XCTAssertEqual(h.ax.activated, [1], "second click never fired after takeover")
        XCTAssertEqual(h.cues.last?.0, .takeover)
    }

    func testConfirmTierApproveDeclineAndCreatePlusOptionsTakeover() throws {
        let h = try Harness() // default is `confirm`
        h.service.pickList(refresh: false) { _ in }

        // 1. Moving cursor stick or scrolling while confirm prompt is open does NOT cancel it!
        var out1: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:1"], action: "press")) { out1 = $0 }
        XCTAssertEqual(h.cues.map(\.0), [.ask])
        let moved = h.feed(DesktopInput.Snapshot(buttons: [.right], leftX: 0.8, rightY: -0.7))
        XCTAssertEqual(moved.leftX, 0.8)
        XCTAssertTrue(moved.buttons.contains(.right))
        XCTAssertNil(out1, "confirm waits while user moves cursor or scrolls")
        _ = h.feed(DesktopInput.Snapshot())

        // Approve with Cross (✕), swallowing Cross from reaching the desktop
        let afterCross = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        XCTAssertFalse(afterCross.buttons.contains(.cross), "Cross press swallowed by confirm bar")
        _ = h.feed(DesktopInput.Snapshot()) // release
        XCTAssertEqual(h.ax.activated, [2])
        if case let .acted(tier, el, _, _, _, _, _, _) = out1 {
            XCTAssertEqual(tier, .confirm)
            XCTAssertEqual(el.label, "Session B")
        } else {
            XCTFail("expected confirm acted")
        }

        // 2. Decline with Circle (○)
        var out2: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out2 = $0 }
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertEqual(out2, .refused(code: "DECLINED", reason: "User declined the Agent's request on the controller.", otherElement: nil))
        XCTAssertEqual(h.cues.last?.0, .deny)

        // 3. Emergency takeover with Create + Options (`[.options, .menu]`)
        var out3: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out3 = $0 }
        let afterTakeover = h.feed(DesktopInput.Snapshot(buttons: [.create, .options]))
        XCTAssertTrue(afterTakeover.buttons.isEmpty)
        _ = h.feed(DesktopInput.Snapshot())
        if case let .refused(code, _, _, _) = out3 {
            XCTAssertEqual(code, "TAKEOVER")
        } else {
            XCTFail("expected TAKEOVER")
        }
        XCTAssertEqual(h.cues.last?.0, .takeover)
    }

    func testGuideTierBubbleSpeechStopsOnEveryExitAndReportsChoseOtherWithoutBlockingUser() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .guide))
        h.speechSwitch = true
        h.service.pickList(refresh: false) { _ in }

        // Missing `--why` in guide tier is refused as NEEDS_WHY (runtime tier policy, exit 1)
        var missingWhy: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: nil)) { missingWhy = $0 }
        if case let .refused(code, _, _, _) = missingWhy { XCTAssertEqual(code, "NEEDS_WHY") } else { XCTFail() }

        // 1. User moves right to a non-recommended element (`1:1` Session B) and presses Cross:
        //    Action still executes for the user, speech stops, and Agent receives `CHOSE_OTHER` with `Session B`!
        var outOther: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "切回第一条会话")) { outOther = $0 }
        XCTAssertEqual(h.speech.spoken.last?.text, "切回第一条会话")
        XCTAssertTrue(h.speech.isSpeaking)
        XCTAssertEqual(h.canvas.bubbles.last??.text, "切回第一条会话")

        _ = h.feed(DesktopInput.Snapshot(buttons: [.right]))
        _ = h.feed(DesktopInput.Snapshot())
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        _ = h.feed(DesktopInput.Snapshot())

        XCTAssertFalse(h.speech.isSpeaking, "speech stopped immediately when user chose")
        XCTAssertEqual(h.ax.activated, [2], "user's own choice executed without locking them in")
        if case let .refused(code, _, other, _) = outOther {
            XCTAssertEqual(code, "CHOSE_OTHER")
            XCTAssertEqual(other?.label, "Session B")
        } else {
            XCTFail("expected CHOSE_OTHER, got \(String(describing: outOther))")
        }

        // 2. User cancels with Circle -> speech also stops immediately
        var outCancel: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0", "1:1"], action: "press", why: "从前两条里选一个")) { outCancel = $0 }
        XCTAssertTrue(h.speech.isSpeaking)
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertFalse(h.speech.isSpeaking)
        if case let .refused(code, _, _, _) = outCancel { XCTAssertEqual(code, "DECLINED") } else { XCTFail() }
    }

    func testWebChannelDomainRuleSubdomainAndURLDriftStaleProtection() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        // Chrome app rule is `guide`, but `github.com` domain rule is `direct` -> `gist.github.com` inherits `direct`!
        h.setConfirmed(Configuration.Agent(
            tier: .confirm,
            apps: ["com.google.Chrome": .guide],
            domains: ["github.com": .direct]
        ))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0

        var snap: CLIPickSnapshot?
        h.service.pickList(refresh: false) { if case .success(let s) = $0 { snap = s } }
        XCTAssertEqual(snap?.source, "web")
        XCTAssertEqual(snap?.domain, "gist.github.com")
        XCTAssertEqual(snap?.effectiveTier, .direct)
        XCTAssertEqual(snap?.ruleSource, .domain("github.com"))

        // Direct web activation succeeds
        var webOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { webOut = $0 }
        if case let .acted(tier, el, _, _, _, _, _, _) = webOut {
            XCTAssertEqual(tier, .direct)
            XCTAssertEqual(el.label, "Edit")
        } else {
            XCTFail("expected web direct acted, got \(String(describing: webOut))")
        }

        // Page navigates to another URL -> acting on old snapshot is refused as `STALE_ELEMENT`!
        h.web.url = "https://gist.github.com/other"
        var staleOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { staleOut = $0 }
        if case let .refused(code, _, _, _) = staleOut {
            XCTAssertEqual(code, "STALE_ELEMENT")
        } else {
            XCTFail("expected STALE_ELEMENT on URL drift")
        }
    }

    /// D1: the page checks, the App clicks `realClick` for real; a page refusal is said with what covers the element,
    /// never retried; a failed read-back is said instead of an empty delta; unreadable items are counted, not invented.
    func testWebD1RealClickRefusalsAndReadBack() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.web.items.append(["kind": "button", "label": "No rect"])
        var snap: CLIPickSnapshot?
        h.service.pickList(refresh: false) { if case .success(let s) = $0 { snap = s } }
        XCTAssertEqual(snap?.elements.count, 2)
        XCTAssertEqual(snap?.readNotes.count, 1, "the item without a rect is counted, not drawn at a guessed size")
        h.web.items.removeLast()

        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        guard case .acted = out else { return XCTFail("expected acted, got \(String(describing: out))") }
        XCTAssertEqual(h.realClicks, [CGPoint(x: 250, y: 214)])

        h.web.remoteFailures["hints.activate"] = .remote("obscured", by: "div#cookie-banner")
        let commandsBefore = h.web.sentCommands.filter { $0.0 == "hints.activate" }.count
        var refused: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["\(h.web.generation):0"], action: "press")) { refused = $0 }
        guard case let .refused(code, reason, _, _) = refused else { return XCTFail("expected refusal, got \(String(describing: refused))") }
        XCTAssertEqual(code, "OBSCURED")
        XCTAssertTrue(reason.contains("div#cookie-banner"), reason)
        XCTAssertEqual(h.web.sentCommands.filter { $0.0 == "hints.activate" }.count, commandsBefore + 1, "never retried")
        XCTAssertEqual(h.realClicks.count, 1, "nothing clicked")
        h.web.remoteFailures = [:]

        h.web.remoteFailures["elements.list"] = .remote("no-content-script")
        var after: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["\(h.web.generation):0"], action: "press")) { after = $0 }
        guard case let .acted(_, _, _, _, _, _, _, delta) = after else { return XCTFail("expected acted, got \(String(describing: after))") }
        XCTAssertNotNil(delta?.readBackFailure, "a failed read-back is said, not shown as no change")
    }

    /// Single path: nothing is performed before it is shown. No overlay or a failed page highlight refuses with the
    /// reason; direct scroll is shown too; a cue the voice coil refuses is recorded; the phase-3 hook sees each one.
    func testNothingIsPerformedWithoutAnnouncement() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.pickList(refresh: false) { _ in }

        let overlay = h.service.overlay
        h.service.overlay = nil
        var noOverlay: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { noOverlay = $0 }
        guard case let .refused(code, _, _, _) = noOverlay else { return XCTFail("expected refusal, got \(String(describing: noOverlay))") }
        XCTAssertEqual(code, "NOT_PICKABLE")
        XCTAssertTrue(h.ax.activated.isEmpty, "nothing pressed without a highlight")
        h.service.overlay = overlay

        h.cueWorks = false
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0
        var scrolled: CLIPickOutcome?
        let scrollsBefore = h.nativeScrolls.count
        h.service.pickScroll(.init(direction: "down", pages: 1, why: "看下面")) { scrolled = $0 }
        h.runTimers()
        // F7: a cue the controller did not play is no announcement: nothing moves, and the reply says why.
        guard case let .refused(cueCode, _, _, _) = scrolled else { return XCTFail("expected refusal, got \(String(describing: scrolled))") }
        XCTAssertEqual(cueCode, "NOT_PICKABLE")
        XCTAssertEqual(h.nativeScrolls.count, scrollsBefore, "nothing scrolls on a cue no one felt")
        XCTAssertEqual(h.announcements.last?.kind, .scroll, "direct scroll is announced before it moves")
        XCTAssertTrue(h.logs.contains { $0.contains("agent-pick-") }, "a refused cue is recorded")
        h.cueWorks = true

        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.service.pickList(refresh: true) { _ in }
        h.web.failCommands = ["hints.open"]
        var webOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["\(h.web.generation):0"], action: "press")) { webOut = $0 }
        guard case let .refused(webCode, _, _, _) = webOut else { return XCTFail("expected refusal, got \(String(describing: webOut))") }
        XCTAssertEqual(webCode, "NOT_PICKABLE")
        XCTAssertFalse(h.web.sentCommands.contains { $0.0 == "hints.activate" }, "no page highlight, no click")
        XCTAssertTrue(h.realClicks.isEmpty)
    }

    /// A pick run step on an app element gets the same live probe as a single act (it no longer trusts the run's copy).
    func testAppRunStepProbesTheElement() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickRun(.init(steps: [
            CLIPickRunStep(index: 1, raw: "find button Session B", kind: .find(kind: "button", label: "Session B", action: "press", text: nil)),
        ])) { out = $0 }
        h.runTimers(maxDelay: 1.0)
        guard case let .ran(report) = out else { return XCTFail("expected a run report, got \(String(describing: out))") }
        XCTAssertNil(report.failure)
        XCTAssertFalse(h.ax.probed.isEmpty, "the step probed its element before acting")
    }

    /// The live probe's reason reaches the reply: a disabled or gone element is refused before anything is announced.
    func testTheProbeReasonIsTheRefusal() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.pickList(refresh: false) { _ in }
        for (verdict, code) in [(PickProbe.disabled, "DISABLED"), (.gone, "STALE_ELEMENT"), (.outOfSight, "OFFSCREEN")] {
            h.ax.probeVerdict = verdict
            var out: CLIPickOutcome?
            h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "test")) { out = $0 }
            h.runTimers(maxDelay: 1.0)
            guard case let .refused(got, _, _, _) = out else { return XCTFail("expected a refusal, got \(String(describing: out))") }
            XCTAssertEqual(got, code)
            XCTAssertTrue(h.ax.activated.isEmpty)
            XCTAssertTrue(h.announcements.isEmpty, "nothing announced for an element that cannot be used")
        }
        XCTAssertEqual(h.service.callLog.map(\.result), ["DISABLED", "STALE_ELEMENT", "OFFSCREEN"], "refusals are recorded")
        XCTAssertEqual(h.service.callLog.first?.call, .act)
        XCTAssertEqual(h.service.callLog.first?.asked, "press 1:0")
        XCTAssertNotNil(h.service.callLog.first?.reason)
    }

    /// B1: `Create + Options` stops the Agent even while the controller layer is disabled.
    func testTakeoverWorksWhileTheLayerIsDisabled() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .confirm))
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "测试")) { out = $0 }
        XCTAssertNil(out)
        var frame = DesktopInput.Snapshot(buttons: [.create, .options])
        h.service.receive(&frame, at: 1.0, enabled: false)
        guard case let .refused(code, _, _, _) = out else { return XCTFail("expected TAKEOVER, got \(String(describing: out))") }
        XCTAssertEqual(code, "TAKEOVER")
        XCTAssertTrue(frame.buttons.isEmpty, "the chord is swallowed")
    }

    /// B6: a call always answers, even when nothing else holds the service while the page is slow.
    func testACallAnswersAfterTheServiceIsReleased() throws {
        let h = try Harness()
        h.web.holdNextStatus = true
        var service: AgentPickService? = AgentPickService()
        service?.webBridge = h.web
        service?.permissions = h.permissions
        service?.frontmost = { (88, "com.google.Chrome", "Google Chrome") }
        service?.ownPid = 999
        service?.isBrowser = { $0 == "com.google.Chrome" }
        service?.onMain = { $0() }
        service?.log = { _ in }
        weak var released = service
        var answered: Result<CLIPickSnapshot, CLIPickListError>?
        service?.pickList(refresh: true) { answered = $0 }
        service = nil
        XCTAssertNotNil(released, "the pending call keeps the service until it answers")
        h.web.heldCallbacks.forEach { $0() }
        XCTAssertNotNil(answered, "the caller is answered")
    }

    /// The person using the computer never stops the Agent: a direct act and a run step wait for the person to be
    /// still, then are performed (the old "user wins" refusal is gone).
    func testThePersonActingNeverStopsTheAgentItWaits() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLinger = 0
        h.service.pickList(refresh: false) { _ in }
        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { out = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 1.0)
        XCTAssertNil(out, "held, not refused")
        XCTAssertTrue(h.ax.activated.isEmpty)
        h.clock.addTimeInterval(PickRegistry.personQuietSeconds)
        h.runTimers(maxDelay: 2.0)
        guard case .acted = out else { return XCTFail("expected acted after the person stopped, got \(String(describing: out))") }
        XCTAssertEqual(h.ax.activated, [1])

        var ran: CLIPickOutcome?
        h.service.pickRun(.init(steps: [
            CLIPickRunStep(index: 1, raw: "find button Session B", kind: .find(kind: "button", label: "Session B", action: "press", text: nil)),
        ])) { ran = $0 }
        h.service.personInput()
        h.runTimers(maxDelay: 1.0)
        h.clock.addTimeInterval(PickRegistry.personQuietSeconds)
        h.runTimers(maxDelay: 2.0)
        guard case let .ran(report) = ran else { return XCTFail("expected a run report, got \(String(describing: ran))") }
        XCTAssertNil(report.failure)
        XCTAssertEqual(h.ax.activated, [1, 2])
    }

    func testWebErrorClassifierCodes() {
        let el = CLIPickElement(id: "1:0", kind: "button", label: "OK", position: "top", rect: [0, 0, 1, 1], actions: ["press"])
        let cases: [(String, String)] = [
            ("obscured", "OBSCURED"), ("hidden", "HIDDEN"), ("disabled", "DISABLED"), ("inert", "DISABLED"),
            ("offscreen", "OFFSCREEN"), ("stale-id", "STALE_ELEMENT"), ("tab-changed", "STALE_ELEMENT"),
            ("not-editable", "UNSUPPORTED_ACTION"), ("option-not-found:a, b", "NO_SUCH_OPTION"),
            ("no-content-script", "TAB_NEEDS_REFRESH"), ("restricted-url", "RESTRICTED_PAGE"), ("unknown-command", "EXTENSION_OUTDATED"),
        ]
        for (raw, code) in cases {
            let err = PickWebError.element(WebLink.Failure.remote(raw), element: el, appName: "Chrome", fallbackKey: "cli.pick.err.webActFailed.error")
            XCTAssertEqual(err.code, code, raw)
            XCTAssertFalse(err.reason.contains("{"), err.reason)
        }
        XCTAssertEqual(PickWebError.classify(WebLink.Failure.timeout, appName: nil, fallbackKey: "cli.pick.err.webActFailed.error").code, "NOT_PICKABLE")
        XCTAssertEqual(PickWebError.classify(nil, appName: nil, fallbackKey: "x").code, "EXTENSION_DISCONNECTED")
    }

    func testNonPreemptiveQueueShowsBannerWhileUserLayerIsOpenAndResumesWhenClosed() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.pickList(refresh: false) { _ in }

        // User opens their own selection layer (double-L1)
        h.userLayerOpen = true
        var queuedOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { queuedOut = $0 }

        XCTAssertNil(queuedOut, "request waits in queue while user is picking")
        XCTAssertEqual(h.cues.last?.0, .queued)
        XCTAssertNotNil(h.canvas.banners.last ?? nil, "shows 'Agent 想要介入' banner")
        XCTAssertTrue(h.ax.activated.isEmpty)

        // Second concurrent request while queued is rejected as BUSY
        var busyOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:1"], action: "press")) { busyOut = $0 }
        if case let .refused(code, _, _, _) = busyOut { XCTAssertEqual(code, "BUSY") } else { XCTFail() }

        // User closes their selection layer -> queued request re-validates snapshot and runs!
        h.userLayerOpen = false
        h.ax.openAnswer = pickSnapshot([
            CGRect(x: 80, y: 120, width: 140, height: 32),
            CGRect(x: 320, y: 120, width: 140, height: 32),
        ], labels: ["Session A", "Session B"], generation: 2)
        h.service.userLayerDidClose()

        XCTAssertEqual(h.ax.activated, [1])
        if case let .acted(_, el, _, _, _, _, _, _) = queuedOut {
            XCTAssertEqual(el.label, "Session A")
        } else {
            XCTFail("expected queued request to complete after user closed layer, got \(String(describing: queuedOut))")
        }

        // DS Control itself in front is refused as NOT_PICKABLE
        h.front = (999, Configuration.selfApp, "DS Control")
        var ownAppResult: Result<CLIPickSnapshot, CLIPickListError>?
        h.service.pickList(refresh: true) { ownAppResult = $0 }
        if case .failure(let err)? = ownAppResult {
            XCTAssertEqual(err.code, "NOT_PICKABLE")
        } else {
            XCTFail("DS Control itself must not be pickable")
        }
    }

    func testWebConfirmAndQueueDrawInsideExtensionDOMWithoutTouchingNativeOverlay() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.service.pickList(refresh: false) { _ in }

        // 1. Queued while web selection layer is open -> sends `hints.banner` to extension, not native canvas
        h.userLayerOpen = true
        var queuedOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "打开编辑")) { queuedOut = $0 }
        XCTAssertEqual(h.web.sentCommands.last?.0, "hints.banner")
        XCTAssertTrue(h.canvas.banners.isEmpty, "web banner stays inside extension Shadow DOM")

        // User closes web layer -> generation bumped (1 -> 2), so S3 conservatively refuses stale 1:0 instead of fuzzy 80px matching
        h.userLayerOpen = false
        h.service.userLayerDidClose()
        if case let .refused(code, _, _, _) = queuedOut {
            XCTAssertEqual(code, "STALE_ELEMENT")
        } else {
            XCTFail("expected STALE_ELEMENT after web generation change, got \(String(describing: queuedOut))")
        }

        // 2. Acting on fresh element 2:0 enters `confirm` mode inside extension Shadow DOM
        var confirmOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["2:0"], action: "press", why: "打开编辑")) { confirmOut = $0 }
        XCTAssertNil(confirmOut, "now waiting in confirm mode")
        XCTAssertEqual(h.web.sentCommands.last?.0, "hints.open")
        let openArgs = h.web.sentCommands.last?.1 ?? [:]
        XCTAssertEqual(openArgs["onlyIds"] as? [String], ["2:0"])
        XCTAssertEqual(openArgs["selectedId"] as? String, "2:0")
        XCTAssertNotNil(openArgs["bar"] as? [String: Any])
        XCTAssertEqual((openArgs["bubble"] as? [String: Any])?["text"] as? String, "打开编辑")
        XCTAssertTrue(h.canvas.rings.isEmpty, "web confirm never draws misaligned native rings")
        XCTAssertTrue(h.canvas.bubbles.isEmpty, "web confirm never draws native bubbles")

        // Decline with Circle -> sends `hints.close` to extension
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertEqual(h.web.sentCommands.last?.0, "hints.close")
        if case let .refused(code, _, _, _) = confirmOut { XCTAssertEqual(code, "DECLINED") } else { XCTFail() }
    }

    func testNativeAXTwoPhaseWindowMoveAndLiveOnRefreshKeepRingAlignedOrRejectStaleWindow() throws {
        let h = try Harness()
        // Phase 1: `dsctl pick` reads window at origin (0, 0), button 1 at (80, 120)
        h.service.pickList(refresh: false) { _ in }

        // Before `dsctl pick 1:0`, window moves by (+29, +29) — identity 1 is still the same AXUIElement at (109, 149)
        h.ax.refreshAnswer = pickSnapshot([
            CGRect(x: 109, y: 149, width: 140, height: 32),
            CGRect(x: 349, y: 149, width: 140, height: 32),
        ], identities: [1, 2], window: CGRect(x: 29, y: 29, width: 1000, height: 800), labels: ["Session A", "Session B"], generation: 2)

        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "测试移动对齐")) { out = $0 }
        XCTAssertEqual(h.canvas.rings.last ?? nil, CGRect(x: 109, y: 149, width: 140, height: 32), "ring drawn at fresh moved coordinates")
        XCTAssertEqual(h.canvas.bubbles.last??.target?.cgRect, CGRect(x: 109, y: 149, width: 140, height: 32))

        // While waiting for user confirmation, user drags the window further to (200, 240) -> `onRefresh` moves ring & bubble live!
        let dragged = pickSnapshot([
            CGRect(x: 200, y: 240, width: 140, height: 32),
            CGRect(x: 440, y: 240, width: 140, height: 32),
        ], identities: [1, 2], window: CGRect(x: 120, y: 120, width: 1000, height: 800), labels: ["Session A", "Session B"], generation: 3)
        h.ax.onRefresh(dragged)
        XCTAssertEqual(h.canvas.rings.last ?? nil, CGRect(x: 200, y: 240, width: 140, height: 32), "ring follows live window drag")
        XCTAssertEqual(h.canvas.bubbles.last??.target?.cgRect, CGRect(x: 200, y: 240, width: 140, height: 32))

        // Approve -> activates identity 1 cleanly!
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertEqual(h.ax.activated, [1])
        if case let .acted(tier, _, _, _, _, _, _, _) = out { XCTAssertEqual(tier, .confirm) } else { XCTFail() }

        // If another cascaded Finder window became focused (identities [91, 92]), `pickAct` refuses with STALE_ELEMENT before drawing!
        let ringsBefore = h.canvas.rings.count
        h.ax.refreshAnswer = pickSnapshot([
            CGRect(x: 520, y: 289, width: 140, height: 32),
        ], identities: [91], window: CGRect(x: 520, y: 289, width: 920, height: 464), labels: ["Other Window Search"], generation: 4)
        var staleOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { staleOut = $0 }
        XCTAssertEqual(h.canvas.rings.count, ringsBefore, "never draws misaligned ring on wrong window")
        if case let .refused(code, _, _, _) = staleOut { XCTAssertEqual(code, "STALE_ELEMENT") } else { XCTFail() }
    }

    func testRepeatingTripleKnockAttentionLoopStopsImmediatelyOnDecision() throws {
        let h = try Harness()
        h.service.timing.askRepeatInterval = 1.5
        h.service.pickList(refresh: false) { _ in }

        var out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "需要你拍板")) { out = $0 }
        XCTAssertEqual(h.cues.map(\.0), [.ask], "first triple-knock emitted immediately")

        // Advance two reminder cycles -> two more triple-knock cues emitted while pending!
        h.runTimers(maxDelay: 2.0)
        XCTAssertEqual(h.cues.map(\.0), [.ask, .ask])
        h.runTimers(maxDelay: 2.0)
        XCTAssertEqual(h.cues.map(\.0), [.ask, .ask, .ask])

        // User approves with Cross -> loop stops immediately and never fires again!
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertNotNil(out)
        XCTAssertEqual(h.cues.map(\.0), [.ask, .ask, .ask, .approve])

        h.runTimers(maxDelay: 5.0)
        XCTAssertEqual(h.cues.map(\.0), [.ask, .ask, .ask, .approve], "no stray ask cues after decision")
    }

    func testFillAndFocusedInsertShowFullPayloadInBubbleAndRequireApprovalInConfirmTier() throws {
        let h = try Harness()
        let field = PickElement(id: "1:0", kind: .input, label: "Bypass proxy settings", rect: PickRect(left: 120, top: 300, width: 420, height: 28), actions: [.focus, .press, .menu])
        let snap = PickSnapshot(pid: 42, bundle: "com.apple.systempreferences", generation: 1, window: CGRect(x: 0, y: 0, width: 1000, height: 800), elements: [field], identities: [7], focused: 0, stats: .init())
        h.ax.openAnswer = snap
        h.ax.refreshAnswer = snap

        // 1. Focused-input `insert` without specifying `<id>` locates the live focused input and displays the full text payload!
        let domains = ", *feishu.cn, *feishucdn.com, *larksuite.com"
        var insertOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: [], action: "insert", text: domains, useFocusedInput: true, why: "追加飞书绕过代理域名")) { insertOut = $0 }

        XCTAssertTrue(h.ax.enteredTexts.isEmpty, "text must NOT be typed before human confirms")
        let bubble = try XCTUnwrap(h.canvas.bubbles.last ?? nil)
        XCTAssertEqual(bubble.text, "追加飞书绕过代理域名")
        XCTAssertEqual(bubble.payload, domains, "full text to insert shown untruncated in bubble")
        XCTAssertNotNil(bubble.payloadLabel)

        // Approve on controller -> executes `.insert` on identity 7!
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertEqual(h.ax.enteredTexts.count, 1)
        XCTAssertEqual(h.ax.enteredTexts.first?.identity, 7)
        XCTAssertEqual(h.ax.enteredTexts.first?.mode, .insert)
        XCTAssertEqual(h.ax.enteredTexts.first?.text, domains)
        if case let .acted(tier, _, action, text, _, _, focused, _) = insertOut {
            XCTAssertEqual(tier, .confirm)
            XCTAssertEqual(action, "insert")
            XCTAssertEqual(text, domains)
            XCTAssertTrue(focused)
        } else {
            XCTFail("expected confirm insert acted")
        }

        // 2. When no input field is focused, `useFocusedInput` refuses cleanly with `NO_FOCUSED_INPUT`
        let unfocusedSnap = PickSnapshot(pid: 42, bundle: "com.apple.systempreferences", generation: 2, window: CGRect(x: 0, y: 0, width: 1000, height: 800), elements: [field], identities: [7], focused: nil, stats: .init())
        h.ax.openAnswer = unfocusedSnap
        h.ax.refreshAnswer = unfocusedSnap
        var noFocusOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: [], action: "fill", text: "abc", useFocusedInput: true)) { noFocusOut = $0 }
        if case let .refused(code, _, _, _) = noFocusOut {
            XCTAssertEqual(code, "NO_FOCUSED_INPUT")
        } else {
            XCTFail("expected NO_FOCUSED_INPUT")
        }
    }

    func testPageScrollEmitsRatchetHapticsStepsSmoothlyAndRefreshesElements() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0

        // 1. A scroll changes nothing, so even the confirm tier never asks: announced, then 5 steps with the `.scroll` ratchet cue.
        h.service.timing.directLead = 0
        var scrollOut: CLIPickOutcome?
        // The newly revealed bottom button after the scroll.
        h.web.items = [
            ["id": "2:0", "kind": "button", "label": "Create repository", "rect": ["left": 680.0, "top": 640.0, "width": 160.0, "height": 36.0]],
        ]
        h.service.pickScroll(.init(direction: "down", pages: 1, why: "向下翻页露出 Create repository")) { scrollOut = $0 }
        h.runTimers()
        XCTAssertEqual(h.cues.first?.0, .act, "announced, not asked")
        XCTAssertFalse(h.cues.map(\.0).contains(.ask))

        XCTAssertTrue(h.cues.map(\.0).contains(.scroll), "emits tactile ratchet scroll cue ('咯噔噔噔')")
        let scrollCommands = h.web.sentCommands.filter { $0.0 == "page.scroll" }
        XCTAssertEqual(scrollCommands.count, 5, "1 page stepped smoothly across 5 ratchet detents")
        if case let .scrolled(tier, dir, pages, _, dy, atEdge, snap) = scrollOut {
            XCTAssertEqual(tier, .direct)
            XCTAssertEqual(dir, "down")
            XCTAssertEqual(pages, 1)
            XCTAssertEqual(dy, 600)
            XCTAssertFalse(atEdge)
            XCTAssertEqual(snap?.elements.first?.label, "Create repository")
        } else {
            XCTFail("expected scrolled outcome, got \(String(describing: scrollOut))")
        }

        // 2. Hitting the bottom edge (`scrollMoves = false`) emits `.edge` web cue and reports `atEdge = true`
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.web.scrollMoves = false
        var edgeOut: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { edgeOut = $0 }
        h.runTimers()
        XCTAssertEqual(h.webCues.last?.0, .edge)
        if case let .scrolled(_, _, _, _, _, atEdge, _) = edgeOut {
            XCTAssertTrue(atEdge)
        } else {
            XCTFail("expected scrolled with atEdge = true")
        }
    }

    func testWave1SafetyTabChangeScrollErrorHintsOpenFailureAndAsyncPreparingLock() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0
        h.service.pickList(refresh: false) { _ in }

        // B2: tab-changed event during confirm immediately aborts with STALE_ELEMENT
        var b2Out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "确认")) { b2Out = $0 }
        XCTAssertNil(b2Out)
        h.service.webDidEmitEvent(peer: 7, event: "hints.closed", data: ["reason": "tab-changed"])
        if case let .refused(code, _, _, _) = b2Out { XCTAssertEqual(code, "STALE_ELEMENT") } else { XCTFail("expected STALE_ELEMENT") }

        // S8: hints.open failure immediately aborts active session instead of dangling 60s
        h.web.failCommands = ["hints.open"]
        var s8Out: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "测试失败")) { s8Out = $0 }
        if case let .refused(code, _, _, _) = s8Out { XCTAssertEqual(code, "NOT_PICKABLE") } else { XCTFail("expected NOT_PICKABLE, got \(String(describing: s8Out))") }
        h.web.failCommands = []

        // B6: page.scroll error is surfaced as NOT_PICKABLE instead of swallowed
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.web.failCommands = ["page.scroll"]
        var b6Out: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { b6Out = $0 }
        h.runTimers()
        if case let .refused(code, _, _, _) = b6Out { XCTAssertEqual(code, "NOT_PICKABLE") } else { XCTFail("expected NOT_PICKABLE, got \(String(describing: b6Out))") }
        h.web.failCommands = []

        // S3: async .preparing holds exclusive lock (rejects concurrent request as BUSY) and honors Create+Options TAKEOVER
        let gen = h.web.generation
        h.web.holdNextStatus = true
        var firstOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["\(gen):0"], action: "press")) { firstOut = $0 }
        XCTAssertNil(firstOut, "waiting for async page.status")

        var concurrentOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["\(gen):1"], action: "press")) { concurrentOut = $0 }
        if case let .refused(code, _, _, _) = concurrentOut { XCTAssertEqual(code, "BUSY") } else { XCTFail("expected BUSY during async prepare") }

        _ = h.feed(DesktopInput.Snapshot(buttons: [.create, .options]))
        _ = h.feed(DesktopInput.Snapshot())
        if case let .refused(code, _, _, _) = firstOut { XCTAssertEqual(code, "TAKEOVER") } else { XCTFail("expected TAKEOVER during async prepare") }
        // Late callback after takeover is ignored safely
        for cb in h.web.heldCallbacks { cb() }
        h.web.heldCallbacks.removeAll()
    }

    func testWave3GuideCandidatesFocusOnlyOptionNotFoundAndNativeEdgeScroll() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.service.timing.scrollStepInterval = 0
        h.service.timing.scrollSettleDelay = 0
        h.service.pickList(refresh: false) { _ in }

        // S7: guide passes `candidates` and `pulse: true` to web `hints.open`
        h.setConfirmed(Configuration.Agent(tier: .guide))
        var guideOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0", "1:1"], action: "press", why: "请选择")) { guideOut = $0 }
        let openCmd = h.web.sentCommands.last { $0.0 == "hints.open" }
        XCTAssertEqual(openCmd?.1["candidates"] as? [String], ["1:0", "1:1"])
        XCTAssertEqual(openCmd?.1["pulse"] as? Bool, true)
        // Cancel cleanly
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertNotNil(guideOut)

        // S11: `focus` action passes `focusOnly: true` to `hints.activate`
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.web.items.append(["id": "2:2", "kind": "input", "label": "Search", "rect": ["left": 100.0, "top": 140.0, "width": 160.0, "height": 28.0]])
        h.service.pickList(refresh: true) { _ in }
        var focusOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["2:2"], action: "focus")) { focusOut = $0 }
        h.runTimers(maxDelay: 1.0)
        let actCmd = h.web.sentCommands.last { $0.0 == "hints.activate" }
        XCTAssertEqual(actCmd?.1["focusOnly"] as? Bool, true)
        if case .acted = focusOut {} else { XCTFail("expected acted for focus, got \(String(describing: focusOut))") }

        // M6: native scroll at edge reports dx == 0, dy == 0
        h.front = (42, "com.apple.TextEdit", "TextEdit")
        h.service.pickList(refresh: true) { _ in }
        var nativeScrollOut: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { nativeScrollOut = $0 }
        h.runTimers(maxDelay: 1.0)
        if case let .scrolled(_, _, _, dx, dy, atEdge, _) = nativeScrollOut {
            XCTAssertTrue(atEdge)
            XCTAssertEqual(dx, 0)
            XCTAssertEqual(dy, 0)
        } else {
            XCTFail("expected scrolled outcome, got \(String(describing: nativeScrollOut))")
        }
    }

    func testWave4AutoDeltaLightweightProbeAndPickRunInvariants() throws {
        let h = try Harness()

        // 1. W4.1 Auto post-action Delta + `--no-refresh` skip + W4.2 lightweight `probe` skips full `refresh`
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.pickList(refresh: false) { _ in }
        let refreshesBeforeAct = h.ax.refreshes
        let afterSnap = pickSnapshot(
            [CGRect(x: 80, y: 120, width: 140, height: 32), CGRect(x: 320, y: 120, width: 140, height: 32), CGRect(x: 680, y: 540, width: 140, height: 32), CGRect(x: 80, y: 200, width: 140, height: 32)],
            identities: [1, 2, 3, 4],
            labels: ["Session A", "Session B", "Settings", "New Row"],
            generation: 2
        )
        h.ax.refreshAnswer = afterSnap

        var actDeltaOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { actDeltaOut = $0 }
        h.runTimers(maxDelay: 1.0)
        XCTAssertTrue(h.ax.probed.contains(1), "W4.2 probed target identity before acting")
        // Only the post-action delta refresh ran (1 refresh, NOT 2)
        XCTAssertEqual(h.ax.refreshes - refreshesBeforeAct, 1)
        if case let .acted(_, _, _, _, _, _, _, delta) = actDeltaOut {
            XCTAssertEqual(delta?.added.map(\.label), ["New Row"])
        } else {
            XCTFail("expected acted with delta, got \(String(describing: actDeltaOut))")
        }

        // `--no-refresh` skips post-action Delta refresh entirely; unchanged element `"Session A"` kept its stable `"1:0"` handle!
        let refreshesBeforeNoRefresh = h.ax.refreshes
        var noRefreshOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", noRefresh: true)) { noRefreshOut = $0 }
        h.runTimers(maxDelay: 1.0)
        XCTAssertEqual(h.ax.refreshes, refreshesBeforeNoRefresh)
        if case let .acted(_, _, _, _, _, _, _, delta) = noRefreshOut {
            XCTAssertNil(delta)
        } else {
            XCTFail("expected acted without delta")
        }

        // 2. W4.3 `pickRun`: paced direct delay floor (>= 0.25s) + domain upgrade mid-script (`direct` -> `guide`)
        h.timers.removeAll()
        h.front = (101, "com.google.Chrome", "Google Chrome")
        h.web.url = "https://safe.example.com/form"
        h.web.items = [
            ["id": "1:0", "kind": "button", "label": "Continue", "rect": ["left": 100.0, "top": 80.0, "width": 80.0, "height": 28.0]],
            ["id": "1:1", "kind": "button", "label": "Confirm Pay", "rect": ["left": 240.0, "top": 80.0, "width": 100.0, "height": 28.0]],
        ]
        h.setConfirmed(Configuration.Agent(tier: .direct, domains: ["pay.example.com": .guide]))
        h.service.timing.scriptStepGap = 0.25

        // Run a 2-step script: step 1 succeeds in direct tier (with >=0.25s dwell), then page navigates to `pay.example.com`
        // before step 2 -> step 2 must upgrade to `guide` (user cancels with Circle -> fail-fast report with remaining=[])
        var runOut: CLIPickOutcome?
        h.service.pickRun(.init(
            steps: [
                CLIPickRunStep(index: 1, raw: "find button Continue", kind: .find(kind: "button", label: "Continue", action: "press", text: nil), why: "step 1"),
                CLIPickRunStep(index: 2, raw: "find button \"Confirm Pay\"", kind: .find(kind: "button", label: "Confirm Pay", action: "press", text: nil), why: "step 2"),
            ],
            stepDelay: 0.1 // caller passes <0.25 -> must clamp to >=0.25s
        )) { runOut = $0 }
        // First timer is the direct dwell for step 1 — verify it is clamped to >= 0.25s!
        XCTAssertGreaterThanOrEqual(h.timers.first?.0 ?? 0, 0.25)
        h.runTimers(maxDelay: 0.3) // completes step 1, queues step gap
        // Page navigates to restricted domain before step 2 starts
        h.web.url = "https://pay.example.com/checkout"
        h.runTimers(maxDelay: 0.3) // starts step 2 -> must enter guide tier!
        XCTAssertTrue(h.web.sentCommands.contains(where: { $0.0 == "hints.open" }), "step 2 upgraded to guide on restricted domain")
        // User cancels guide on step 2
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        h.runTimers(maxDelay: 1.0)
        if case let .ran(report) = runOut {
            XCTAssertEqual(report.completed.count, 1)
            XCTAssertEqual(report.failure?.step, 2)
            XCTAssertEqual(report.failure?.code, "DECLINED")
            XCTAssertNotNil(report.delta)
        } else {
            XCTFail("expected ran report, got \(String(describing: runOut))")
        }

        // 3. W4.3 `pickRun`: 0-match (`NOT_FOUND`) & 2-match (`AMBIGUOUS_TARGET`) fail fast with remaining steps
        h.web.url = "https://safe.example.com/list"
        h.web.items = [
            ["id": "1:0", "kind": "button", "label": "Delete item A", "rect": ["left": 100.0, "top": 80.0, "width": 80.0, "height": 28.0]],
            ["id": "1:1", "kind": "button", "label": "Delete item B", "rect": ["left": 240.0, "top": 80.0, "width": 80.0, "height": 28.0]],
        ]
        var ambigOut: CLIPickOutcome?
        h.service.pickRun(.init(steps: [
            CLIPickRunStep(index: 1, raw: "find button Delete", kind: .find(kind: "button", label: "Delete", action: "press", text: nil)),
            CLIPickRunStep(index: 2, raw: "find button Next", kind: .find(kind: "button", label: "Next", action: "press", text: nil)),
        ])) { ambigOut = $0 }
        h.runTimers(maxDelay: 1.0)
        if case let .ran(report) = ambigOut {
            XCTAssertEqual(report.completed.count, 0)
            XCTAssertEqual(report.failure?.code, "AMBIGUOUS_TARGET")
            XCTAssertEqual(report.remaining.count, 1)
        } else {
            XCTFail("expected ambiguous failure report, got \(String(describing: ambigOut))")
        }

        // 4. W4.3 `pickRun`: Create + Options mid-script takeover aborts script cleanly
        h.web.items = [
            ["id": "1:0", "kind": "button", "label": "Step One", "rect": ["left": 100.0, "top": 80.0, "width": 80.0, "height": 28.0]],
            ["id": "1:1", "kind": "button", "label": "Step Two", "rect": ["left": 240.0, "top": 80.0, "width": 80.0, "height": 28.0]],
        ]
        var takeoverOut: CLIPickOutcome?
        h.service.pickRun(.init(steps: [
            CLIPickRunStep(index: 1, raw: "find button \"Step One\"", kind: .find(kind: "button", label: "Step One", action: "press", text: nil)),
            CLIPickRunStep(index: 2, raw: "find button \"Step Two\"", kind: .find(kind: "button", label: "Step Two", action: "press", text: nil)),
        ])) { takeoverOut = $0 }
        // User presses Create + Options (`[.options, .menu]`) while step 1 is dwelling
        _ = h.feed(DesktopInput.Snapshot(buttons: [.create, .options]))
        _ = h.feed(DesktopInput.Snapshot())
        h.runTimers(maxDelay: 1.0)
        if case let .ran(report) = takeoverOut {
            XCTAssertEqual(report.failure?.code, "TAKEOVER")
            XCTAssertEqual(report.completed.count, 0)
        } else {
            XCTFail("expected takeover cancel report, got \(String(describing: takeoverOut))")
        }
    }

    func testStickyTargetBackgroundReadAndAutoActivateOnAct() throws {
        let h = try Harness()
        var currentFront: AgentPickService.AppRef = (pid: 42, bundle: "com.google.Chrome", name: "Google Chrome")
        let grokBuild: AgentPickService.AppRef = (pid: 77, bundle: "com.xai.grokbuild", name: "Grok Build")
        var running: [AgentPickService.AppRef] = [currentFront, grokBuild]
        var activatedPids: [ProcessID] = []
        var activateShouldSucceed = true

        h.service.frontmost = { currentFront }
        h.service.runningApps = { running }
        h.service.activateApp = { _, pid in
            activatedPids.append(pid)
            guard activateShouldSucceed else { return false }
            if let match = running.first(where: { $0.pid == pid }) {
                currentFront = match
                h.service.frontmostDidChange()
                return true
            }
            return false
        }
        h.web.peerByPid = [42: 7]

        // User starts in Chrome, then switches to Grok Build to chat with the Agent
        h.service.frontmostDidChange()
        currentFront = grokBuild
        h.service.frontmostDidChange()

        // 1. Pin `previous` (Chrome) while Grok Build stays frontmost
        var targetInfo: Result<CLIPickTargetInfo, CLIPickListError>?
        h.service.pickTarget(query: "previous", clear: false) { targetInfo = $0 }
        guard case .success(let info) = targetInfo else {
            return XCTFail("expected pinned target info, got \(String(describing: targetInfo))")
        }
        XCTAssertEqual(info.pinned?.pid, 42)
        XCTAssertEqual(info.pinned?.isWebBridge, true)
        XCTAssertEqual(info.frontmost?.pid, 77)
        XCTAssertTrue(activatedPids.isEmpty, "pinning must not steal chat focus")

        // 2. Background `pickList` and `pickRead` read Chrome directly WITHOUT activating Chrome!
        var listed: Result<CLIPickSnapshot, CLIPickListError>?
        h.service.pickList(refresh: true, app: nil) { listed = $0 }
        guard case .success(let snap) = listed else {
            return XCTFail("expected background Chrome snapshot, got \(String(describing: listed))")
        }
        XCTAssertEqual(snap.appBundle, "com.google.Chrome")
        XCTAssertTrue(snap.pinnedTarget)
        XCTAssertTrue(activatedPids.isEmpty, "pickList on pinned app must stay in background")

        var readRes: Result<CLIPickReadResult, CLIPickListError>?
        h.service.pickRead(app: nil) { readRes = $0 }
        guard case .success(let read) = readRes else {
            return XCTFail("expected background page.read result, got \(String(describing: readRes))")
        }
        XCTAssertTrue(read.pinnedTarget)
        XCTAssertEqual(read.panelLines, 2)
        XCTAssertEqual(read.lines.first?.text, "购物清单 (2)")
        XCTAssertEqual(read.lines.first?.inPanel, true)
        XCTAssertTrue(activatedPids.isEmpty, "pickRead on pinned app must stay in background")

        // 3. Acting on Chrome auto-activates Chrome before executing
        h.setConfirmed(Configuration.Agent(tier: .direct))
        var actOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: [snap.elements[0].id], action: "press")) { actOut = $0 }
        h.runTimers(maxDelay: 1.0)
        XCTAssertEqual(activatedPids, [42], "pickAct must auto-activate pinned background target")
        if case .acted(let tier, _, _, _, _, _, _, _) = actOut {
            XCTAssertEqual(tier, .direct)
        } else {
            XCTFail("expected acted outcome after auto-activation, got \(String(describing: actOut))")
        }

        // 4. Switch back to Grok Build; if activation fails, refuse explicitly with ACTIVATE_FAILED (never act on wrong app!)
        currentFront = grokBuild
        h.service.frontmostDidChange()
        activateShouldSucceed = false
        var failOut: CLIPickOutcome?
        h.service.pickScroll(.init(direction: "down", pages: 1)) { failOut = $0 }
        h.runTimers(maxDelay: 1.0)
        if case .refused(let code, _, _, _) = failOut {
            XCTAssertEqual(code, "ACTIVATE_FAILED")
        } else {
            XCTFail("expected ACTIVATE_FAILED, got \(String(describing: failOut))")
        }

        // 5. If pinned app exits, pin is cleared and call fails explicitly instead of silently reading chat app
        running = [grokBuild]
        h.web.peerByPid = [:]
        var exitedRes: Result<CLIPickSnapshot, CLIPickListError>?
        h.service.pickList(refresh: true, app: nil) { exitedRes = $0 }
        if case .failure(let err) = exitedRes {
            XCTAssertEqual(err.code, "NOT_PICKABLE")
            XCTAssertNil(h.service.pinnedApp)
        } else {
            XCTFail("expected NOT_PICKABLE when pinned app exits, got \(String(describing: exitedRes))")
        }
    }

    func testWebNodeIdContinuityAmbiguousDiagnosticsDisambiguatorsAndAdaptivePostActSettle() throws {
        let h = try Harness()
        h.front = (88, "com.google.Chrome", "Google Chrome")
        h.setConfirmed(Configuration.Agent(tier: .direct))
        func drain() {
            for _ in 0..<6 where !h.timers.isEmpty {
                h.runTimers(maxDelay: 1.0)
            }
        }

        // 1. Web `nodeId` preserves exact DOM element continuity across `userLayerDidClose` (even when generation bumps 1 -> 2!)
        h.web.items = [
            ["id": "1:0", "nodeId": 101, "kind": "button", "label": "Delete", "rect": ["left": 80.0, "top": 80.0, "width": 80.0, "height": 28.0]],
            ["id": "1:1", "nodeId": 102, "kind": "button", "label": "Delete", "state": "selected", "rect": ["left": 800.0, "top": 680.0, "width": 80.0, "height": 28.0]],
        ]
        h.service.pickList(refresh: false) { _ in }
        h.userLayerOpen = true
        var queuedWebOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:1"], action: "press")) { queuedWebOut = $0 }
        h.userLayerOpen = false
        // Reorder items in DOM (e.g. header inserted before buttons) while keeping `nodeId: 102` intact!
        h.web.items = [
            ["id": "2:0", "nodeId": 999, "kind": "link", "label": "Home", "rect": ["left": 20.0, "top": 20.0, "width": 60.0, "height": 24.0]],
            ["id": "2:1", "nodeId": 101, "kind": "button", "label": "Delete", "rect": ["left": 80.0, "top": 80.0, "width": 80.0, "height": 28.0]],
            ["id": "2:2", "nodeId": 102, "kind": "button", "label": "Delete", "state": "selected", "rect": ["left": 800.0, "top": 680.0, "width": 80.0, "height": 28.0]],
        ]
        h.service.userLayerDidClose()
        drain()
        if case let .acted(_, el, _, _, _, _, _, _) = queuedWebOut {
            XCTAssertEqual(el.id, "2:2", "queued web action remapped to exact nodeId 102 at 2:2 despite DOM insertion & generation bump")
        } else {
            XCTFail("expected queued web action to succeed via nodeId continuity, got \(String(describing: queuedWebOut))")
        }

        // 2. Ambiguous `find` lists candidate IDs/positions/states, and `--position` / `--state` disambiguates cleanly
        var ambigOut: CLIPickOutcome?
        h.service.pickRun(.init(steps: [
            CLIPickRunStep(index: 1, raw: "find button Delete", kind: .find(kind: "button", label: "Delete", action: "press", text: nil)),
        ])) { ambigOut = $0 }
        drain()
        if case let .ran(report) = ambigOut {
            XCTAssertEqual(report.failure?.code, "AMBIGUOUS_TARGET")
            XCTAssertEqual(report.failure?.candidates.count, 2)
            XCTAssertTrue(report.failure?.reason.contains("top-left") == true, String(describing: report.failure?.reason))
            XCTAssertTrue(report.failure?.reason.contains("bottom-right") == true, String(describing: report.failure?.reason))
        } else {
            XCTFail("expected AMBIGUOUS_TARGET report")
        }

        var disambigOut: CLIPickOutcome?
        h.service.pickRun(.init(steps: [
            CLIPickRunStep(index: 1, raw: "find button Delete --position bottom-right --state selected", kind: .find(kind: "button", label: "Delete", action: "press", text: nil, position: "bottom-right", state: "selected")),
        ])) { disambigOut = $0 }
        drain()
        if case let .ran(report) = disambigOut {
            XCTAssertNil(report.failure)
            XCTAssertEqual(report.completed.first?.element?.nodeIdentity, 102)
        } else {
            XCTFail("expected disambiguated find step to succeed")
        }

        // 3. Adaptive post-act settle: when first refresh reports `domMutating == true` and empty delta, waits once more and catches async notice!
        var refreshCall = 0
        h.web.notices = []
        h.web.domMutating = true
        h.web.onListRefresh = { [weak web = h.web] in
            refreshCall += 1
            if refreshCall >= 2 {
                web?.domMutating = false
                web?.notices = ["Saved changes successfully"]
            }
        }
        var latestSnap: CLIPickSnapshot?
        h.service.pickList(refresh: false) { latestSnap = try? $0.get() }
        let firstId = try XCTUnwrap(latestSnap?.elements.first?.id)
        var adaptiveOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: [firstId], action: "press")) { adaptiveOut = $0 }
        drain()
        if case let .acted(_, _, _, _, _, _, _, delta) = adaptiveOut {
            XCTAssertEqual(delta?.notices, ["Saved changes successfully"])
        } else {
            XCTFail("expected adaptive settle to capture async notice, got \(String(describing: adaptiveOut))")
        }

        // 4. Web `element.input` controlled fallback emits fallback haptic cue and surfaces `fillStatus`
        h.web.onListRefresh = nil
        h.web.domMutating = false
        h.web.items = [
            ["id": "9:0", "nodeId": 500, "kind": "input", "label": "Phone", "rect": ["left": 100.0, "top": 120.0, "width": 200.0, "height": 28.0]],
        ]
        h.web.inputReplyExtra = [
            "fallback": true,
            "fallbackReason": "direct value write left field unchanged; activated field and retried via execCommand/events",
            "fillStatus": "transformed",
            "valuePreview": "555-1234",
        ]
        var inputSnap: CLIPickSnapshot?
        h.service.pickList(refresh: true) { inputSnap = try? $0.get() }
        let inputId = try XCTUnwrap(inputSnap?.elements.first?.id)
        h.webCues.removeAll()
        var fillOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: [inputId], action: "fill", text: "5551234", noRefresh: true)) { fillOut = $0 }
        drain()
        XCTAssertTrue(h.webCues.contains(where: { $0.0 == .fallback }), "web controlled-input fallback must emit tactile fallback cue")
        if case let .acted(_, el, _, _, fallback, reason, _, _) = fillOut {
            XCTAssertTrue(fallback)
            XCTAssertTrue(reason?.contains("unchanged") == true)
            XCTAssertEqual(el.fillStatus, "transformed")
            XCTAssertEqual(el.valuePreview, "555-1234")
        } else {
            XCTFail("expected fill outcome with fillStatus and fallback")
        }
    }

    func testZeroSideEffectPreflightNativeHandleContinuityWebErrorClassificationAndProgress() throws {
        let h = try Harness()
        let chrome: AgentPickService.AppRef = (42, "com.google.Chrome", "Google Chrome")
        let grokBuild: AgentPickService.AppRef = (77, "com.xai.grok-build", "Grok Build")
        var currentFront: AgentPickService.AppRef = chrome
        var activatedPids: [ProcessID] = []

        h.service.frontmost = { currentFront }
        h.service.runningApps = { [chrome, grokBuild] }
        h.service.activateApp = { _, pid in
            activatedPids.append(pid)
            currentFront = chrome
            return true
        }
        h.web.peerByPid = [42: 7]
        h.web.items = [
            ["id": "1:0", "nodeId": 11, "kind": "button", "label": "Run Check", "rect": ["left": 100.0, "top": 80.0, "width": 90.0, "height": 28.0]],
            ["id": "1:1", "nodeId": 12, "kind": "button", "label": "Reset", "rect": ["left": 220.0, "top": 80.0, "width": 80.0, "height": 28.0]],
        ]

        // Capture initial Chrome snapshot, then switch foreground to chat app (`Grok Build`) and pin Chrome!
        h.service.pickList(refresh: false, app: "chrome") { _ in }
        currentFront = grokBuild
        h.service.frontmostDidChange()
        h.service.pickTarget(query: "chrome", clear: false) { _ in }
        activatedPids.removeAll()

        // Invariant 3 (Zero-Side-Effect Preflight): invalid ID, unsupported action, multi-ID in confirm, and missing --why in guide
        // MUST all fail BEFORE calling `activateApp` (leaving Grok Build untouched in front)!
        h.setConfirmed(Configuration.Agent(tier: .confirm))
        var badIdOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["999:1"], action: "press")) { badIdOut = $0 }
        XCTAssertTrue(activatedPids.isEmpty, "invalid handle 999:1 must fail preflight with ZERO window activation")
        if case let .refused(code, _, _, _) = badIdOut { XCTAssertEqual(code, "STALE_ELEMENT") } else { XCTFail() }

        var badActOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "new-tab")) { badActOut = $0 }
        XCTAssertTrue(activatedPids.isEmpty, "unsupported action must fail preflight with ZERO window activation")
        if case let .refused(code, _, _, _) = badActOut { XCTAssertEqual(code, "UNSUPPORTED_ACTION") } else { XCTFail() }

        var multiIdOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0", "1:1"], action: "press")) { multiIdOut = $0 }
        XCTAssertTrue(activatedPids.isEmpty, "multi-ID in confirm tier must fail preflight with ZERO window activation")
        if case let .refused(code, _, _, _) = multiIdOut { XCTAssertEqual(code, "TIER_POLICY") } else { XCTFail() }

        h.setConfirmed(Configuration.Agent(tier: .guide))
        var missingWhyOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press")) { missingWhyOut = $0 }
        XCTAssertTrue(activatedPids.isEmpty, "missing --why in guide tier must fail preflight with ZERO window activation")
        if case let .refused(code, _, _, _) = missingWhyOut { XCTAssertEqual(code, "NEEDS_WHY") } else { XCTFail() }

        // Valid `guide` request WITH `--why` activates Chrome AND streams an `onProgress` message while waiting!
        var progressNotes: [String] = []
        var guideOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: ["1:0"], action: "press", why: "运行检查"), onProgress: { progressNotes.append($0) }) { guideOut = $0 }
        h.runTimers(maxDelay: 1.0)
        XCTAssertEqual(activatedPids, [42], "valid request activates target once")
        XCTAssertEqual(progressNotes.count, 1, "waiting on controller emits immediate progress message")
        XCTAssertTrue(progressNotes[0].contains("Google Chrome"), progressNotes[0])
        _ = h.feed(DesktopInput.Snapshot(buttons: [.circle]))
        _ = h.feed(DesktopInput.Snapshot())
        XCTAssertNotNil(guideOut)

        // B7: the socket host passes `onProgress` through (it used to forward only the overloads without it).
        h.setConfirmed(Configuration.Agent(tier: .guide))
        let saved = StoreToolHost.pickService
        StoreToolHost.pickService = h.service
        let rig = PadRig(configuration: .shipped)
        defer { StoreToolHost.pickService = saved; rig.close() }
        let host: CLIPickService = StoreToolHost(store: ConfigurationStore(current: .shipped, path: h.dir.appendingPathComponent("c.json").path,
                                                                          source: "builtIn", files: ConfigurationFileSystem(),
                                                                          transaction: ConfigTransaction(history: nil)),
                                                 runtime: rig.pad.connection)
        var hostNotes: [String] = []
        host.pickAct(.init(ids: ["1:0"], action: "press", why: "经套接字"), onProgress: { hostNotes.append($0) }) { _ in }
        h.runTimers(maxDelay: 1.0)
        XCTAssertEqual(hostNotes.count, 1, "progress reaches the socket caller")
        _ = h.feed(DesktopInput.Snapshot(buttons: [.cross]))
        _ = h.feed(DesktopInput.Snapshot())

        // Invariant 5: Structured `WebLink.Failure` classification
        XCTAssertEqual(AgentPickService.classifyWebFailure(WebLink.Failure.remote("unknown-command"), appName: "Google Chrome", fallbackKey: "cli.pick.err.webReadFailed.error").code, "EXTENSION_OUTDATED")
        XCTAssertEqual(AgentPickService.classifyWebFailure(WebLink.Failure.remote("no-content-script"), appName: "Google Chrome", fallbackKey: "cli.pick.err.webReadFailed.error").code, "TAB_NEEDS_REFRESH")
        XCTAssertEqual(AgentPickService.classifyWebFailure(WebLink.Failure.remote("restricted-url"), appName: "Google Chrome", fallbackKey: "cli.pick.err.webReadFailed.error").code, "RESTRICTED_PAGE")
        XCTAssertEqual(AgentPickService.classifyWebFailure(WebLink.Failure.remote("no-tab"), appName: "Google Chrome", fallbackKey: "cli.pick.err.webReadFailed.error").code, "NO_BROWSER_TAB")
        XCTAssertEqual(AgentPickService.classifyWebFailure(nil, appName: "Google Chrome", fallbackKey: "cli.pick.err.extDisconnected.error").code, "EXTENSION_DISCONNECTED")

        // Invariant 4 (AX handle continuity): `captureFresh(forceRefresh: true)` keeps unchanged AX identities at `1:0`/`1:1`
        // and assigns fresh monotonic `1:2` (never reusing retired `1:0`) when an element is removed and a new one appears!
        let finder: AgentPickService.AppRef = (55, "com.apple.finder", "Finder")
        currentFront = finder
        h.service.pickTarget(query: nil, clear: true) { _ in }
        h.ax.openAnswer = pickSnapshot(
            [CGRect(x: 20, y: 20, width: 60, height: 24), CGRect(x: 100, y: 20, width: 60, height: 24)],
            identities: [501, 502], labels: ["Open", "Share"], generation: 1
        )
        var axSnap1: CLIPickSnapshot?
        h.service.pickList(refresh: true) { axSnap1 = try? $0.get() }
        XCTAssertEqual(axSnap1?.elements.map(\.id), ["1:0", "1:1"])

        // `Open` (501) disappears, `Share` (502) stays, `Rename` (503) appears -> `Share` stays `1:1`, `Rename` gets `1:2` (not `1:0` or `2:0`)!
        h.ax.openAnswer = pickSnapshot(
            [CGRect(x: 20, y: 20, width: 60, height: 24), CGRect(x: 100, y: 20, width: 70, height: 24)],
            identities: [502, 503], labels: ["Share", "Rename"], generation: 2
        )
        var axSnap2: CLIPickSnapshot?
        h.service.pickList(refresh: true) { axSnap2 = try? $0.get() }
        XCTAssertEqual(axSnap2?.elements.map { [$0.id, $0.label] }, [["1:1", "Share"], ["1:2", "Rename"]])
    }

    func testSilentPopoverSettleReconciledFillReadbackAndMenuPressGuidance() throws {
        let h = try Harness()
        h.setConfirmed(Configuration.Agent(tier: .direct))
        h.service.timing.directLead = 0
        h.service.timing.directLinger = 0
        h.service.timing.postActSettleDelay = 0.10
        h.service.timing.postActRetryDelay = 0.18

        func drainAll() {
            for _ in 0..<8 where !h.timers.isEmpty {
                h.runTimers(maxDelay: 1.0)
            }
        }

        // 1. `menu` on a `press` control is refused in preflight with `MENU_NOT_OPENED` (no right-click, points to `press`)
        var snap0: CLIPickSnapshot?
        h.service.pickList(refresh: false) { snap0 = try? $0.get() }
        let profileId = try XCTUnwrap(snap0?.elements.first?.id)

        var menuRefused: CLIPickOutcome?
        h.service.pickAct(.init(ids: [profileId], action: "menu")) { menuRefused = $0 }
        if case let .refused(code, reason, _, _) = menuRefused {
            XCTAssertEqual(code, "MENU_NOT_OPENED")
            XCTAssertTrue(reason.contains("press"), reason)
        } else {
            XCTFail("expected MENU_NOT_OPENED refusal, got \(String(describing: menuRefused))")
        }
        XCTAssertTrue(h.ax.activated.isEmpty, "refused menu must not touch target app")

        // 2. `press` where Electron commits popover/settings ONLY on the second read (with `isMutating == false`!)
        //    must still perform the settled retry and report the newly opened items instead of "No visible screen changes"!
        let initialRects = [
            CGRect(x: 80, y: 120, width: 140, height: 32),
            CGRect(x: 320, y: 120, width: 140, height: 32),
            CGRect(x: 680, y: 540, width: 140, height: 32),
        ]
        h.ax.refreshAnswer = pickSnapshot(initialRects, labels: ["Session A", "Session B", "Settings"], generation: 2)
        var postActReads = 0
        h.ax.onRefreshCall = { [weak ax = h.ax] in
            postActReads += 1
            if postActReads >= 2 {
                ax?.refreshAnswer = pickSnapshot(
                    initialRects + [CGRect(x: 80, y: 164, width: 160, height: 28)],
                    identities: [1, 2, 3, 99],
                    labels: ["Session A", "Session B", "Settings", "Personalization"],
                    generation: 3
                )
            }
        }
        var pressOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: [profileId], action: "press")) { pressOut = $0 }
        drainAll()
        if case let .acted(_, _, _, _, _, _, _, delta) = pressOut {
            XCTAssertEqual(delta?.added.map(\.label), ["Personalization"], "settled second read must capture async popover/menu even when isMutating is false")
        } else {
            XCTFail("expected acted with Personalization in delta, got \(String(describing: pressOut))")
        }
        h.ax.onRefreshCall = nil
        h.ax.refreshAnswer = nil

        // 3. Single-source-of-truth reconciliation for `fill`/`insert`: even if initial exec info reported `"unchanged"`,
        //    when settled post-act snapshot shows `"browser"`, `actedElement.fillStatus` reconciles to `"exact"` + `"browser"`!
        h.service.frontmost = { (42, "com.google.Chrome", "Google Chrome") }
        h.web.items = [
            ["id": "1:0", "nodeId": 701, "kind": "input", "label": "Search settings", "rect": ["left": 100.0, "top": 80.0, "width": 240.0, "height": 28.0]],
        ]
        var webSnap: CLIPickSnapshot?
        h.service.pickList(refresh: true) { webSnap = try? $0.get() }
        let searchId = try XCTUnwrap(webSnap?.elements.first?.id)

        // Simulate premature "unchanged" from immediate exec return, followed by settled DOM value "browser" on refresh:
        h.web.inputReplyExtra = ["fillStatus": "unchanged"]
        h.web.onListRefresh = { [weak web = h.web] in
            web?.items = [
                ["id": "2:0", "nodeId": 701, "kind": "input", "label": "Search settings", "focused": true, "valuePreview": "browser", "fullValue": "browser", "rect": ["left": 100.0, "top": 80.0, "width": 240.0, "height": 28.0]],
            ]
        }
        var reconciledFill: CLIPickOutcome?
        h.service.pickAct(.init(ids: [searchId], action: "fill", text: "browser")) { reconciledFill = $0 }
        drainAll()
        if case let .acted(_, settledEl, _, _, _, _, _, delta) = reconciledFill {
            XCTAssertEqual(settledEl.fillStatus, "exact", "must reconcile fillStatus with settled snapshot so reply never contradicts delta")
            XCTAssertEqual(settledEl.valuePreview, "browser")
            XCTAssertEqual(delta?.changed.first?.after, "browser")
            let formattedEn = L10n.using("en") { CLIPick.formatOutcome(reconciledFill!, requestedIds: [searchId]) }
            XCTAssertFalse(formattedEn.text.lowercased().contains("unchanged"), "reply must NEVER claim unchanged when value became browser:\n\(formattedEn.text)")
            XCTAssertTrue(formattedEn.text.contains("now: browser"), formattedEn.text)
            let formattedZh = L10n.using("zh-Hans") { CLIPick.formatOutcome(reconciledFill!, requestedIds: [searchId]) }
            XCTAssertTrue(formattedZh.text.contains("当前：browser"), formattedZh.text)
        } else {
            XCTFail("expected reconciled fill outcome")
        }

        // 4. Custom ARIA web `select` (`editable` omitted) only advertises `press`, and `AMBIGUOUS_TARGET` preserves full copy-back labels without `…`
        h.web.onListRefresh = nil
        let longA = "Create Shopping List Alpha With Very Long Title"
        let longB = "Create Shopping List Beta With Very Long Title"
        h.web.items = [
            ["id": "1:0", "nodeId": 801, "kind": "select", "label": "Status", "valuePreview": "Todo", "rect": ["left": 40.0, "top": 60.0, "width": 120.0, "height": 28.0]],
            ["id": "1:1", "nodeId": 802, "kind": "button", "label": longA, "rect": ["left": 40.0, "top": 140.0, "width": 200.0, "height": 28.0]],
            ["id": "1:2", "nodeId": 803, "kind": "button", "label": longB, "rect": ["left": 40.0, "top": 200.0, "width": 200.0, "height": 28.0]],
        ]
        var selectSnap: CLIPickSnapshot?
        h.service.pickList(refresh: true) { selectSnap = try? $0.get() }
        let selectId = try XCTUnwrap(selectSnap?.elements.first?.id)
        XCTAssertEqual(selectSnap?.elements.first?.actions, ["press"], "non-editable ARIA combobox must not advertise fill")

        var selectFillOut: CLIPickOutcome?
        h.service.pickAct(.init(ids: [selectId], action: "fill", text: "In Progress")) { selectFillOut = $0 }
        if case let .refused(code, reason, _, _) = selectFillOut {
            XCTAssertEqual(code, "UNSUPPORTED_ACTION")
            XCTAssertTrue(reason.contains("dsctl pick \(selectId) press"), reason)
        } else {
            XCTFail("expected UNSUPPORTED_ACTION on custom select fill")
        }

        let steps = [CLIPickRunStep(index: 1, raw: #"find button "Create Shopping List" press"#, kind: .find(kind: "button", label: "Create Shopping List", action: "press", text: nil))]
        var runOut: CLIPickOutcome?
        h.service.pickRun(.init(steps: steps, why: "test ambiguity")) { runOut = $0 }
        drainAll()
        if case let .ran(rep) = runOut, let fail = rep.failure {
            XCTAssertEqual(fail.code, "AMBIGUOUS_TARGET")
            XCTAssertFalse(fail.reason.contains("…"), "ambiguous candidates must not truncate labels with ellipsis:\n\(fail.reason)")
            XCTAssertTrue(fail.reason.contains(longA) && fail.reason.contains(longB), fail.reason)
        } else {
            XCTFail("expected AMBIGUOUS_TARGET failure")
        }
    }
}
