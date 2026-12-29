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

/// N1 (screen-edge glow while DS Control is in control), N4 (the bound target's glow, bring-forward observable) and E1
/// (no polling while bringing the target forward).
final class PickPresenceTests: XCTestCase {
    // MARK: The pure state machine

    func testSessionStartsWithTheFirstCallAndEndsOnce() {
        var presence = PickPresence()
        XCTAssertEqual(presence.called(busy: false), .init(changes: [.edge(.idle)], cue: .controlOn))
        XCTAssertTrue(presence.controlling)
        XCTAssertEqual(presence.called(busy: false), .init(), "a second call changes nothing")
        XCTAssertEqual(presence.ended(), .init(changes: [.edge(nil)], cue: .controlOff))
        XCTAssertEqual(presence.ended(), .init(), "already off")
    }

    func testAnActIsBrighterThanTheIdleSessionAndTheGlowNeverGoesOutBetweenSteps() {
        var presence = PickPresence()
        _ = presence.called(busy: false)
        XCTAssertEqual(presence.announced(pid: 7, bringsForward: false, asks: true), .init(changes: [.edge(.acting)]), "no second start cue")
        XCTAssertEqual(presence.busy(false), .init(changes: [.edge(.idle)]), "dims, does not go out")
        XCTAssertEqual(presence.busy(true), .init(changes: [.edge(.working)]), "busy with nothing to ask: breathes brighter")
        XCTAssertEqual(presence.busy(true), .init())
        var none = PickPresence()
        XCTAssertEqual(none.busy(true), .init(), "being busy alone does not start a session")
        XCTAssertEqual(none.announced(pid: 7, bringsForward: false), .init(changes: [.edge(.working)], cue: .controlOn),
                       "an announcement with no call before it starts the session")
    }

    func testBringingForwardPulsesTheAppEvenWhileAlreadyInControl() {
        var presence = PickPresence()
        XCTAssertEqual(presence.announced(pid: 9, bringsForward: true), .init(changes: [.edge(.working), .pulse(9)], cue: .controlOn))
        XCTAssertEqual(presence.announced(pid: 9, bringsForward: true), .init(changes: [.pulse(9)], cue: nil))
    }

    func testTargetGlowFollowsBindUnbindAndQuit() {
        var presence = PickPresence()
        XCTAssertEqual(presence.bind(42), .init(changes: [.target(42)], cue: .targetOn))
        XCTAssertEqual(presence.bind(42), .init(), "binding the same app again changes nothing")
        XCTAssertEqual(presence.appQuit(43), .init(), "another app quitting changes nothing")
        XCTAssertEqual(presence.bind(43), .init(changes: [.target(43)], cue: .targetOn))
        XCTAssertEqual(presence.appQuit(43), .init(changes: [.target(nil)], cue: .targetOff))
        XCTAssertNil(presence.target)
        XCTAssertEqual(presence.bind(nil), .init(), "already none")
        _ = presence.bind(5)
        XCTAssertEqual(presence.bind(nil), .init(changes: [.target(nil)], cue: .targetOff))
    }

    // MARK: Header and look

    func testHeaderTurnsPlaceholdersIntoButtonIcons() {
        let pieces = PickPresenceHeader.pieces("Hold {create}+{options} to stop {other}", keys: ["create": .create, "options": .options])
        XCTAssertEqual(pieces, [.text("Hold "), .key(.create), .text("+"), .key(.options), .text(" to stop {other}")])
        XCTAssertEqual(PickPresenceHeader.pieces("{create}", keys: ["create": .create]), [.key(.create)])
        XCTAssertEqual(PickPresenceHeader.pieces("no keys", keys: [:]), [.text("no keys")])
    }

    func testHeaderInBothLanguagesShowsTheTakeoverChordAsIcons() {
        for language in ["zh-Hans", "en"] {
            let header = L10n.using(language) { PickPresenceHeader.current() }
            let keys = header.stop.compactMap { if case .key(let k) = $0 { return k } else { return nil } }
            XCTAssertEqual(keys, [.create, .options], language)
            for case .text(let words) in header.stop { XCTAssertFalse(words.contains("{"), "\(language): \(words)") }
            for key in PickPadKey.allCases { XCTAssertFalse(L10n.using(language) { key.fallback }.hasPrefix("pick.")) }
        }
    }

    func testTheGlowIsStrongerWhileActingAndSteadyButStrongUnderReduceMotion() {
        let idle = PickGlowStyle.edge(.idle, reduceMotion: false), acting = PickGlowStyle.edge(.acting, reduceMotion: false)
        guard let idlePulse = idle.pulse, let actingPulse = acting.pulse else { return XCTFail("both pulse") }
        XCTAssertLessThan(actingPulse.cycle / Double(actingPulse.keyTimes.count), idlePulse.cycle / Double(idlePulse.keyTimes.count),
                          "acting pulses faster")
        XCTAssertGreaterThan(idlePulse.opacities.min() ?? 0, 0, "the idle glow never goes out")
        XCTAssertGreaterThan(acting.radius, idle.radius)
        XCTAssertGreaterThan(acting.rim, idle.rim)
        XCTAssertGreaterThanOrEqual(acting.opacity, idle.opacity)
        XCTAssertGreaterThan(actingPulse.radii.max() ?? 0, idlePulse.radii.max() ?? 0)
        // Both reach full strength (the breath has to be seen too); acting is wider, faster and lifts the rim to white.
        XCTAssertGreaterThanOrEqual(actingPulse.opacities.max() ?? 0, idlePulse.opacities.max() ?? 0)
        XCTAssertGreaterThan(actingPulse.lift.max() ?? 0, idlePulse.lift.max() ?? 0)
        for level in [PickControlLevel.idle, .acting] {
            let moving = PickGlowStyle.edge(level, reduceMotion: false), still = PickGlowStyle.edge(level, reduceMotion: true)
            XCTAssertNil(still.pulse)
            XCTAssertEqual(still.opacity, moving.pulse?.opacities.max(), "steady at its brightest")
            XCTAssertEqual(still.rim, moving.rim, "the same width")
            XCTAssertEqual(still.radius, moving.radius)
        }
        XCTAssertEqual(PickGlowStyle.edge(.acting, reduceMotion: true).opacity, 1, "steady but strong")
    }

    func testTheEdgeGlowIsTheBubblesGlowScaled() {
        let bubble = PickGlowStyle.bubble
        XCTAssertEqual(bubble, PickGlowStyle(rim: 1.5, rimAlpha: 0.45, radius: 14, opacity: 0.42, pulse: .ask),
                       "the bubble's values, as it drew them before")
        XCTAssertEqual(PickGlowStyle.Pulse.ask.cycle, AgentPickCue.askPulseCycle, "phase-locked to the ask cue")
        let acting = PickGlowStyle.edge(.acting, reduceMotion: false)
        XCTAssertEqual(acting, bubble.scaled(radius: 4, rim: 3))
        XCTAssertEqual(acting.rimAlpha, bubble.rimAlpha)
        XCTAssertEqual(acting.pulse?.keyTimes, bubble.pulse?.keyTimes, "the bubble's own beat")
        XCTAssertEqual(acting.pulse?.lift, bubble.pulse?.lift)
        XCTAssertEqual(acting.pulse?.radii, bubble.pulse?.radii.map { $0 * 4 })
        let idle = PickGlowStyle.edge(.idle, reduceMotion: false)
        XCTAssertEqual(idle.rimAlpha, bubble.rimAlpha)
        XCTAssertEqual(idle.radius, bubble.radius * 2.5)
        XCTAssertEqual(idle.pulse?.radii, [12, PickGlowStyle.Pulse.breathRadius, 12].map { $0 * 2.5 }, "one deep breath from the bubble's rest")
        for pulse in [acting.pulse, idle.pulse].compactMap({ $0 }) {
            for values in [pulse.radii, pulse.opacities, pulse.lift] { XCTAssertEqual(values.count, pulse.keyTimes.count) }
        }
    }

    /// Device feedback (0.5.4): the blue glow was barely visible next to the red one. A glow adds light, so its
    /// strength is the luminance of its colour times the shadow's opacity; the edge colour is lifted to match.
    func testTheBlueGlowReadsAsStronglyAsTheRedOne() throws {
        let red = PickGlowTone.dangerColor
        XCTAssertEqual(PickGlowColor.edge(red), red, "the red glow is drawn as it is")
        let redLuminance = try XCTUnwrap(PickGlowColor.luminance(red))
        XCTAssertLessThan(try XCTUnwrap(PickGlowColor.luminance("#4b6bfb")), redLuminance * 0.8, "why it read weaker")
        for accent in ["#4b6bfb", "#0000ff", "#1d2a6e", "#7c3aed", "#2f855a"] {
            let lifted = PickGlowColor.edge(accent)
            for level in [PickControlLevel.idle, .working, .acting] {
                let style = PickGlowStyle.edge(level, reduceMotion: false)
                for opacity in style.pulse?.opacities ?? [] {
                    let ratio = PickGlowColor.strength(lifted, opacity: opacity) / PickGlowColor.strength(red, opacity: opacity)
                    XCTAssertGreaterThanOrEqual(ratio, 0.97, "\(accent) → \(lifted) at \(level)")
                    XCTAssertLessThanOrEqual(ratio, 1.1, "\(accent) → \(lifted): no brighter than needed")
                }
            }
            XCTAssertEqual(Self.hue(lifted), Self.hue(accent), accuracy: 2, "\(accent) keeps its hue")
        }
        XCTAssertEqual(PickGlowColor.edge("#ffd84b"), "#ffd84b", "a light accent is drawn as it is")
        XCTAssertEqual(PickGlowColor.edge("oops"), "oops")
    }

    /// The breath has to be seen: deep in opacity and blur, the rim lifting with it, at every level between steps.
    func testEveryTiersSessionBreathesBetweenSteps() {
        for tier in AgentTier.allCases {
            let asks = tier != .direct
            var presence = PickPresence()
            _ = presence.called(busy: false)
            _ = presence.announced(pid: 7, bringsForward: false, asks: asks, step: .act(action: "press", kind: "button", label: "OK"))
            XCTAssertEqual(presence.session, asks ? .acting : .working, "\(tier): during the step")
            _ = presence.busy(true)
            _ = presence.busy(false)
            XCTAssertEqual(presence.session, .idle, "\(tier): between steps")
            _ = presence.busy(true)
            _ = presence.holding(true)
            XCTAssertEqual(presence.session, .idle, "\(tier): waiting for the person")
            for level in [PickControlLevel.idle, .working] {
                let style = PickGlowStyle.edge(level, reduceMotion: false)
                guard let breath = style.pulse else { XCTFail("\(tier) \(level): animates"); continue }
                XCTAssertEqual(breath.cycle, PickGlowStyle.breathCycle)
                let low = breath.opacities.min() ?? 0, high = breath.opacities.max() ?? 0
                XCTAssertGreaterThan(low, 0, "never goes out")
                XCTAssertGreaterThanOrEqual(high / low, 3, "\(level): a breath you can see")
                XCTAssertGreaterThanOrEqual((breath.radii.max() ?? 0) - (breath.radii.min() ?? 0), 40, "\(level): the glow swells")
                XCTAssertGreaterThan(breath.lift.max() ?? 0, 0, "\(level): the rim breathes")
            }
        }
    }

    private static func hue(_ hex: String) -> Double {
        let ink = PickColor(hex), red = Double(ink.red), green = Double(ink.green), blue = Double(ink.blue)
        let top = max(red, green, blue), span = top - min(red, green, blue)
        guard span > 0 else { return 0 }
        let sixth = top == red ? (green - blue) / span : top == green ? 2 + (blue - red) / span : 4 + (red - green) / span
        return (sixth < 0 ? sixth + 6 : sixth) * 60
    }

    func testTheGlowIsRedOnlyWithTheGuardOffAndFullAuto() {
        for guardOn in [true, false] {
            for tier in AgentTier.allCases {
                let tone = PickGlowTone.of(stillnessGuard: guardOn, tier: tier)
                XCTAssertEqual(tone, !guardOn && tier == .direct ? .danger : .healthy, "guard \(guardOn), \(tier)")
                XCTAssertEqual(tone.color(healthy: "#4b6bfb"), tone == .danger ? "#f84b4b" : "#4b6bfb")
            }
        }
        XCTAssertEqual(PickGlowTone.dangerColor, "#f84b4b", "the danger colour (--failure)")
        XCTAssertNil(PickPresenceHeader.current().warning)
        for language in ["zh-Hans", "en"] {
            let warning = L10n.using(language) { PickPresenceHeader.current(tone: .danger).warning }
            XCTAssertNotNil(warning)
            XCTAssertFalse(warning?.hasPrefix("pick.") ?? true, language)
        }
    }

    func testPresenceCuesAreDistinctAndRegistered() {
        let cues: [AgentPickCue] = [.controlOn, .controlOff, .targetOn, .targetOff, .front]
        XCTAssertEqual(Set(cues.map(\.event)).count, cues.count)
        for cue in cues {
            XCTAssertGreaterThan(cue.length, 0, cue.rawValue)
            XCTAssertFalse(cue.grains(strength: 1).isEmpty, cue.rawValue)
            XCTAssertNotNil(Names.table.events[cue.event], "\(cue.rawValue) is a voice-coil event")
        }
    }

    // MARK: The control on the service

    private final class Recorder: PickPresenceDisplay {
        var calls: [String] = []
        /// Each shown edge's colour and warning.
        var edges: [(color: String, warning: String?)] = []
        /// Each shown edge's rows.
        var steps: [[PickStepRow]] = []
        func showEdge(_ header: PickPresenceHeader?, level: PickControlLevel, color: String) {
            calls.append(header == nil ? "edge off" : "edge \(level)")
            if let header { edges.append((color, header.warning)); steps.append(header.steps) }
        }
        func showTarget(_ pid: ProcessID?, color: String) { calls.append("target \(pid.map(String.init) ?? "none")") }
        func pulseTarget(_ pid: ProcessID, color: String) { calls.append("pulse \(pid)") }
    }

    private final class Rig {
        let service = AgentPickService()
        let display = Recorder()
        var cues: [AgentPickCue] = []
        var logs: [String] = []
        var timers: [(Double, () -> Void)] = []
        var front: AgentPickService.AppRef? = (1, "com.example.chat", "Chat")
        var activations: [ProcessID] = []
        var activates = true

        init() {
            service.onMain = { $0() }
            service.after = { [unowned self] delay, work in self.timers.append((delay, work)) }
            service.emitCue = { [unowned self] cue, _ in self.cues.append(cue); return true }
            service.log = { [unowned self] in self.logs.append($0) }
            service.frontmost = { [unowned self] in self.front }
            service.runningApps = { [(1, "com.example.chat", "Chat"), (42, "com.example.notes", "Notes")] }
            service.isBrowser = { _ in false }
            service.ownPid = 999
            service.activateApp = { [unowned self] _, pid in self.activations.append(pid); return self.activates }
            service.attachPresence(display: display)
        }

        /// Fires the idle timeouts armed so far (the latest is the live one) and drops the rest.
        func fireIdle() {
            let idle = timers.filter { $0.0 == PickPresence.idleTimeout }
            timers.removeAll { $0.0 == PickPresence.idleTimeout }
            idle.forEach { $0.1() }
        }

        func runTimers() {
            let batch = timers
            timers = []
            batch.forEach { $0.1() }
        }
    }

    func testTheEdgeColourFollowsTheGuardAndTheTargetsTierMidSession() throws {
        let dir = try ConfigFixture.directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let confirmed = ConfirmedValues(file: dir.appendingPathComponent("confirmed.json"))
        var configured = Configuration.Agent(tier: .confirm, apps: ["com.example.notes": .direct])
        let permissions = AgentPermissions(environment: .init(
            confirm: { PhysicalConfirm.shared }, read: { configured }, confirmed: confirmed,
            cueUnconfirmed: {}, now: Date.init, log: { _ in }))
        /// The person confirmed `agent` on the controller.
        func confirm(_ agent: Configuration.Agent) {
            configured = agent
            confirmed.set(AgentPermissions.confirmedKey, AgentPermissions.encode(agent))
            permissions.onChange()
        }
        confirm(configured)
        let service = AgentPickService()
        let display = Recorder()
        service.onMain = { $0() }
        service.after = { _, _ in }
        service.emitCue = { _, _ in true }
        service.log = { _ in }
        service.frontmost = { (1, "com.example.chat", "Chat") }
        service.ownPid = 999
        service.highlightColor = { "#4b6bfb" }
        service.permissions = permissions
        service.attachPresence(display: display)
        service.presence?.called()
        XCTAssertEqual(display.edges.last?.color, "#4b6bfb", "the bubble's colour")

        var guardOff = configured
        guardOff.stillnessGuard = false
        confirm(guardOff)
        XCTAssertEqual(display.edges.count, 1, "guard off, but the front app is not full-auto: unchanged")

        service.pinnedApp = (42, "com.example.notes", "Notes")
        XCTAssertEqual(display.edges.last?.color, PickGlowTone.dangerColor, "the target is full-auto with the guard off")
        XCTAssertEqual(display.edges.last?.warning, L10n.t("pick.presence.danger.status"))
        XCTAssertEqual(display.calls.filter { $0.hasPrefix("edge") }.last, "edge idle", "the level is kept")
        service.presence?.refreshTone()
        XCTAssertEqual(display.edges.count, 2, "no redraw without a change")

        var guardOn = guardOff
        guardOn.stillnessGuard = true
        confirm(guardOn)
        XCTAssertEqual(display.edges.last?.color, "#4b6bfb", "the guard is back on")
        XCTAssertNil(display.edges.last?.warning)

        confirm(guardOff)
        XCTAssertEqual(display.edges.last?.color, PickGlowTone.dangerColor)
        var stricter = guardOff
        stricter.apps["com.example.notes"] = .confirm
        configured = stricter   // a tightening takes effect at once, before any confirmation
        permissions.onChange()
        XCTAssertEqual(display.edges.last?.color, "#4b6bfb", "the target is no longer full-auto")

        service.presence?.end(.cancelled)
        let shown = display.edges.count
        confirm(guardOff)
        XCTAssertEqual(display.edges.count, shown, "nothing is drawn with no session")
    }

    func testAnnouncementStartsTheSessionAndItsCueWaitsForTheStartCue() {
        let rig = Rig()
        rig.service.scriptAbort = { _, _ in }
        let lead = rig.service.presence?.announced(PickAnnouncement(token: 1, kind: .act, pid: 42, source: "app", target: nil)) ?? 0
        XCTAssertEqual(rig.display.calls, ["edge working"])
        XCTAssertEqual(rig.cues, [.controlOn])
        XCTAssertEqual(lead, AgentPickCue.controlOn.length, accuracy: 1e-9)
        var felt: Bool?
        rig.service.playCue((.act, 0), after: lead) { felt = $0 }
        XCTAssertEqual(rig.cues, [.controlOn], "the step's own cue waits for the start cue instead of cutting it off")
        XCTAssertNil(felt, "felt only once the cue really played")
        rig.runTimers()
        XCTAssertEqual(rig.cues, [.controlOn, .act])
        XCTAssertEqual(felt, true)

        rig.service.scriptAbort = nil
        XCTAssertEqual(rig.display.calls, ["edge working", "edge idle"], "the run ended: dimmer, still on")
        XCTAssertEqual(rig.cues, [.controlOn, .act], "no end cue between steps")
    }

    private func call(_ rig: Rig) {
        let done: (Result<Int, CLIPickListError>) -> Void = { _ in }
        rig.service.agentCall(done, stop: AgentPickService.stopCode)(.success(1))
    }

    func testTheSessionStartsAtTheFirstCallStaysAcrossStepsAndEndsWhenIdle() {
        let rig = Rig()
        call(rig)
        XCTAssertEqual(rig.display.calls, ["edge idle"])
        XCTAssertEqual(rig.cues, [.controlOn])
        XCTAssertTrue(rig.logs.contains(L10n.t("pick.presence.log.sessionOn.status")))
        for _ in 0..<3 {
            rig.service.scriptAbort = { _, _ in }   // a step in progress
            _ = rig.service.presence?.announced(PickAnnouncement(token: 1, kind: .act, pid: 42, source: "app", target: nil))
            rig.service.scriptAbort = nil
            call(rig)
        }
        XCTAssertEqual(rig.display.calls, ["edge idle"] + Array(repeating: ["edge working", "edge idle"], count: 3).flatMap { $0 })
        XCTAssertEqual(rig.cues, [.controlOn], "one start cue, nothing per step from the session")

        let armed = rig.timers.filter { $0.0 == PickPresence.idleTimeout }
        armed.dropLast().forEach { $0.1() }
        XCTAssertEqual(rig.display.calls.last, "edge idle", "an older idle timer does nothing after a newer call")
        rig.fireIdle()
        XCTAssertEqual(rig.display.calls.last, "edge off")
        XCTAssertEqual(rig.cues, [.controlOn, .controlOff], "one end cue")
        XCTAssertTrue(rig.logs.contains(L10n.t("pick.presence.log.sessionOff.idle.status", ["seconds": 30])))
        rig.fireIdle()
        XCTAssertEqual(rig.cues, [.controlOn, .controlOff])
    }

    func testTheIdleTimerDoesNotEndTheSessionWhileAStepIsInProgress() {
        let rig = Rig()
        call(rig)
        rig.service.scriptAbort = { _, _ in }
        rig.fireIdle()
        XCTAssertEqual(rig.cues, [.controlOn])
        XCTAssertTrue(rig.service.presence?.state.controlling == true)
        rig.service.scriptAbort = nil
        rig.fireIdle()
        XCTAssertEqual(rig.cues, [.controlOn, .controlOff])
    }

    func testTakeoverEndsTheSessionAtOnceEvenBetweenSteps() {
        let rig = Rig()
        call(rig)
        var input = DesktopInput.Snapshot()
        input.buttons = AgentPickService.takeoverChord
        rig.service.receive(&input, at: 0, enabled: true)
        XCTAssertEqual(rig.display.calls, ["edge idle", "edge off"])
        XCTAssertEqual(rig.cues, [.controlOn, .takeover], "the end cue follows the takeover cue")
        rig.runTimers()
        XCTAssertEqual(rig.cues, [.controlOn, .takeover, .controlOff])
        XCTAssertTrue(rig.logs.contains(L10n.t("pick.presence.log.sessionOff.takeover.status")))
        var again = DesktopInput.Snapshot()
        again.buttons = AgentPickService.takeoverChord
        rig.service.receive(&again, at: 0.1, enabled: true)
        XCTAssertEqual(rig.cues.count, 3, "held on: nothing more to stop")
    }

    func testAReplySayingTakeoverEndsTheSessionButThePersonWorkingDoesNot() {
        let rig = Rig()
        call(rig)
        let done: (CLIPickOutcome) -> Void = { _ in }
        for code in ["PERSON_BUSY", "CHANGED_BY_PERSON"] {
            rig.service.agentCall(done, stop: AgentPickService.stopCode)(.refused(code: code, reason: "", otherElement: nil))
            XCTAssertTrue(rig.service.presence?.state.controlling == true, "the person and the Agent work together: \(code)")
        }
        rig.service.agentCall(done, stop: AgentPickService.stopCode)(.refused(code: "TAKEOVER", reason: "", otherElement: nil))
        XCTAssertFalse(rig.service.presence?.state.controlling == true)
        XCTAssertEqual(rig.cues, [.controlOn, .controlOff])
    }

    func testCancelEndsTheSession() {
        let rig = Rig()
        call(rig)
        _ = rig.service.agentCancel()
        XCTAssertEqual(rig.display.calls, ["edge idle", "edge off"])
        XCTAssertEqual(rig.cues, [.controlOn, .controlOff])
        XCTAssertTrue(rig.logs.contains(L10n.t("pick.presence.log.sessionOff.cancelled.status")))
    }

    func testClearingTheTargetEndsTheSessionOnlyWhenNothingRuns() {
        let rig = Rig()
        call(rig)
        rig.service.scriptAbort = { _, _ in }
        rig.service.agentClearedTarget()
        XCTAssertTrue(rig.service.presence?.state.controlling == true, "a run is still going")
        rig.service.scriptAbort = nil
        rig.service.agentClearedTarget()
        XCTAssertFalse(rig.service.presence?.state.controlling == true)
        XCTAssertTrue(rig.logs.contains(L10n.t("pick.presence.log.sessionOff.cleared.status")))
    }

    func testTheSocketForwardsEveryCallIntoTheSession() {
        let rig = Rig()
        let saved = StoreToolHost.pickService
        StoreToolHost.pickService = rig.service
        let connection = PadRig(configuration: .shipped)
        defer { StoreToolHost.pickService = saved; connection.close() }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("presence-\(UUID().uuidString).json").path
        let host: CLIPickService = StoreToolHost(store: ConfigurationStore(current: .shipped, path: path, source: "builtIn",
                                                                          files: ConfigurationFileSystem(),
                                                                          transaction: ConfigTransaction(history: nil)),
                                                 runtime: connection.pad.connection)
        host.pickTarget(query: "notes", clear: false) { _ in }
        XCTAssertTrue(rig.service.presence?.state.controlling == true)
        host.pickTarget(query: nil, clear: true) { _ in }
        XCTAssertFalse(rig.service.presence?.state.controlling == true, "cleared with nothing running")
        XCTAssertEqual(rig.cues.filter { $0 == .controlOn || $0 == .controlOff }, [.controlOn, .controlOff])
    }

    func testBindingTheTargetGlowsItAndClearingOrQuittingPutsItOut() {
        let rig = Rig()
        var info: CLIPickTargetInfo?
        rig.service.pickTarget(query: "notes", clear: false) { info = try? $0.get() }
        XCTAssertEqual(info?.pinned?.pid, 42)
        XCTAssertEqual(rig.display.calls, ["target 42"])
        XCTAssertEqual(rig.cues, [.targetOn])
        XCTAssertTrue(rig.logs.contains { $0.contains("Notes") })

        rig.service.presence?.appQuit(42)
        XCTAssertEqual(rig.display.calls, ["target 42", "target none"])
        XCTAssertEqual(rig.cues, [.targetOn, .targetOff])

        rig.service.pickTarget(query: "notes", clear: false) { _ in }
        rig.service.pickTarget(query: nil, clear: true) { _ in }
        XCTAssertEqual(rig.display.calls, ["target 42", "target none", "target 42", "target none"])
    }

    /// 2026-12-29, Windows: "open GitHub" with Chrome closed ended at `No running app matches`.
    func testATargetThatIsNotOpenIsStartedAnnouncedAndBound() {
        let saved = InstalledApps.provider; defer { InstalledApps.provider = saved }
        InstalledApps.provider = { [.init(id: "com.google.Chrome", name: "Google Chrome", path: ""), .init(id: "com.example.draw", name: "Draw One", path: ""),
                                    .init(id: "com.example.draw2", name: "Draw Two", path: "")] }
        let rig = Rig()
        var time = 0.0, opened: [String] = [], apps: [AgentPickService.AppRef] = [(1, "com.example.chat", "Chat")]
        var reply: Result<CLIPickTargetInfo, CLIPickListError>?
        func ask(_ query: String) { reply = nil; rig.service.pickTarget(query: query, clear: false) { reply = $0 } }
        func code() -> String? { if case .failure(let error)? = reply { return error.code }; return nil }
        rig.service.uptime = { time }
        rig.service.runningApps = { apps }
        rig.service.openApp = { proof, id in XCTAssertTrue(proof.cueFelt); opened.append(id); return true }

        ask("google chrome")
        for _ in 0..<4 where opened.isEmpty { rig.runTimers() }
        XCTAssertEqual(opened, ["com.google.Chrome"]); XCTAssertTrue(rig.cues.contains(.front)); XCTAssertNil(reply, "no window yet")
        apps.append((50, "com.google.Chrome", "Google Chrome")); rig.front = apps[1]
        rig.runTimers()
        XCTAssertEqual(try? reply?.get().pinned?.pid, 50)
        ask("google chrome")
        XCTAssertEqual(opened.count, 1, "an open one is only bound")

        ask("draw"); XCTAssertEqual(code(), "AMBIGUOUS_TARGET")
        ask("nothing"); XCTAssertEqual(code(), "NOT_FOUND")
        ask("previous"); XCTAssertEqual(opened.count, 1)

        ask("draw one")
        for _ in 0..<4 where opened.count == 1 { rig.runTimers() }
        time = 60; rig.runTimers()
        XCTAssertEqual(code(), "NOT_PICKABLE", "no window came"); XCTAssertEqual(rig.service.pinnedApp?.pid, 50, "the target stays")

        rig.service.controllerHere = { false }
        ask("draw two"); XCTAssertEqual(code(), "CONTROLLER_AWAY"); XCTAssertEqual(opened.count, 2)
    }

    func testBindingReportsTheAccessibilitySwitch() {
        let rig = Rig()
        let ax = PickFakeSource()
        ax.prepareAnswer = .switched(accepted: true)
        rig.service.axSource = ax
        var info: CLIPickTargetInfo?
        rig.service.pickTarget(query: "notes", clear: false) { info = try? $0.get() }
        XCTAssertEqual(ax.prepared, [42], "prepare once, at binding")
        XCTAssertEqual(info?.prepared, .switched)

        ax.prepareAnswer = .switched(accepted: false)
        rig.service.pickTarget(query: "notes", clear: false) { info = try? $0.get() }
        XCTAssertEqual(info?.prepared, .refused)

        rig.service.pickTarget(query: nil, clear: false) { info = try? $0.get() }
        XCTAssertNil(info?.prepared, "only a binding asks")
        XCTAssertEqual(ax.prepared, [42, 42])

        rig.service.isBrowser = { $0 == "com.example.notes" }
        rig.service.pickTarget(query: "notes", clear: false) { info = try? $0.get() }
        XCTAssertNil(info?.prepared, "a browser is read through the extension")
        XCTAssertEqual(ax.prepared, [42, 42])
    }

    // MARK: ensureFrontmost: observable, answered by the notification

    func testBringingTheTargetForwardIsAnnouncedAndAnsweredByTheNotification() {
        let rig = Rig()
        rig.service.pinnedApp = (42, "com.example.notes", "Notes")
        rig.cues = []
        rig.display.calls = []
        var result: Result<Void, CLIPickListError>?
        rig.service.ensureFrontmost(target: (42, "com.example.notes", "Notes")) { result = $0 }
        XCTAssertNil(result)
        XCTAssertEqual(rig.activations, [], "F7: nothing is brought forward before the front cue has played")
        XCTAssertEqual(rig.display.calls, ["edge working", "pulse 42"], "the glow comes on and the target pulses")
        XCTAssertEqual(rig.cues, [.controlOn], "the front cue follows the glow-on cue")
        XCTAssertTrue(rig.logs.contains { $0.contains("Notes") })
        XCTAssertEqual(rig.timers.count, 1, "the front cue")
        rig.runTimers()
        XCTAssertEqual(rig.cues, [.controlOn, .front])
        XCTAssertEqual(rig.activations, [42], "brought forward once the cue was felt")
        XCTAssertEqual(rig.timers.count, 1, "the one deadline; no polling (the test activator does not escalate)")

        rig.front = (42, "com.example.notes", "Notes")
        rig.service.frontmostDidChange()
        guard case .success = result else { return XCTFail("expected success, got \(String(describing: result))") }
        XCTAssertNil(rig.service.activatingTargetPid)
        XCTAssertEqual(rig.display.calls, ["edge working", "pulse 42", "edge idle", "edge idle"], "brought forward: its row is done, the session stays on, dimmer")
        XCTAssertEqual(rig.cues, [.controlOn, .front])
        rig.fireIdle()
        XCTAssertEqual(rig.cues, [.controlOn, .front, .controlOff], "no further call: the idle timeout ends it")
        XCTAssertEqual(rig.display.calls, ["edge working", "pulse 42", "edge idle", "edge idle", "edge off"])
    }

    func testBringingForwardFailsAtTheDeadlineWhenTheAppNeverComesForward() {
        let rig = Rig()
        var result: Result<Void, CLIPickListError>?
        rig.service.ensureFrontmost(target: (42, "com.example.notes", "Notes")) { result = $0 }
        rig.runTimers()   // the front cue, then the bring-forward
        rig.runTimers()   // the deadline
        guard case .failure(let err) = result else { return XCTFail("expected failure, got \(String(describing: result))") }
        XCTAssertEqual(err.code, "ACTIVATE_FAILED")
        rig.service.frontmostDidChange()   // a late notification changes nothing
        XCTAssertNil(rig.service.pendingActivation)
    }

    func testAlreadyInFrontIsInstantAndSilent() {
        let rig = Rig()
        rig.front = (42, "com.example.notes", "Notes")
        var ok = false
        rig.service.ensureFrontmost(target: (42, "com.example.notes", "Notes")) { if case .success = $0 { ok = true } }
        XCTAssertTrue(ok)
        XCTAssertTrue(rig.cues.isEmpty)
        XCTAssertTrue(rig.display.calls.isEmpty)
        XCTAssertTrue(rig.timers.isEmpty)
    }

    // MARK: Full-auto breath, step line, header place (2026-12-03 device feedback)

    private static func element(_ label: String, kind: String = "button", value: String? = nil) -> CLIPickElement {
        CLIPickElement(id: "1:2", kind: kind, label: label, position: "center", rect: [0, 0, 10, 10], actions: ["press"],
                       valuePreview: value)
    }

    private static func acted(_ label: String, action: String = "press", text: String? = nil, value: String? = nil) -> CLIPickOutcome {
        .acted(tier: .direct, element: element(label, kind: text == nil ? "button" : "input", value: value), action: action,
               text: text, fallback: false, focused: false)
    }

    func testAFullAutoStepKeepsTheBreathAndDoesNotPulse() throws {
        var presence = PickPresence()
        _ = presence.called(busy: false)
        XCTAssertEqual(presence.announced(pid: 7, bringsForward: false, asks: false).changes, [.edge(.working)])
        XCTAssertEqual(presence.busy(true), .init(), "still working: no switch to the pulse")
        XCTAssertEqual(presence.busy(false).changes, [.edge(.idle)])
        let idle = PickGlowStyle.edge(.idle, reduceMotion: false), working = PickGlowStyle.edge(.working, reduceMotion: false)
        XCTAssertEqual(working.shape, idle.shape, "one breath for both: the animation is not restarted between steps")
        XCTAssertEqual(working.pulse?.cycle, PickGlowStyle.breathCycle, "the session's slow breath")
        XCTAssertEqual(working.pulse?.keyTimes.count, 3, "one breath, no beats")
        XCTAssertEqual(working.pulse?.lift.max(), PickGlowStyle.Pulse.breathLift, "the rim breathes too")
        XCTAssertLessThanOrEqual(working.pulse?.lift.max() ?? 1, 0.5, "but never flashes white")
        XCTAssertGreaterThan(working.gain, idle.gain, "a little brighter while the step runs")
        XCTAssertLessThan(idle.gain, 1)
        XCTAssertGreaterThan(idle.gain, 0.7, "only slightly")
        XCTAssertEqual(PickGlowStyle.gainFade, PickGlowStyle.breathCycle / 2, "eased in and out over the breath")
        let marks = try String(contentsOf: Repository.root.appendingPathComponent("ui/src/pick/pick.css"), encoding: .utf8)
        XCTAssertTrue(marks.contains("transition: opacity \(PickGlowStyle.gainFade)s ease-in-out"), "the page takes as long")
        let still = PickGlowStyle.edge(.working, reduceMotion: true)
        XCTAssertNil(still.pulse, "Reduce Motion: steady")
        XCTAssertEqual(still.shape, PickGlowStyle.edge(.idle, reduceMotion: true).shape)
    }

    func testAStepThatAsksThePersonStillPulses() {
        var presence = PickPresence()
        _ = presence.called(busy: false)
        XCTAssertEqual(presence.announced(pid: 7, bringsForward: false, asks: true).changes, [.edge(.acting)])
        XCTAssertEqual(presence.busy(true), .init(), "the pulse stays while it waits for the person")
        XCTAssertEqual(PickGlowStyle.edge(.acting, reduceMotion: false).pulse, PickGlowStyle.bubble.scaled(radius: 4, rim: 3).pulse,
                       "the bubble's three-beat ask pulse")
        XCTAssertEqual(presence.holding(true).changes, [.edge(.idle)], "answered; now waiting for the person to be still")
        XCTAssertEqual(presence.holding(false).changes, [.edge(.working)], "answered: no pulse when it goes on")
        XCTAssertEqual(presence.busy(false).changes, [.edge(.idle)])
    }

    func testTheStepLineNeverShowsWhatWasTyped() {
        for language in ["zh-Hans", "en"] {
            L10n.using(language) {
                let named = PickStepLine.of(.act(action: "fill", kind: "input", label: "名称", text: "hunter2"))
                XCTAssertEqual(named, L10n.t("pick.presence.step.fill.status", ["label": "名称"]))
                let echoed = PickStepLine.of(.act(action: "fill", kind: "input", label: "hunter2", text: "hunter2"))
                XCTAssertFalse(echoed.contains("hunter2"), "\(language): \(echoed)")
                XCTAssertTrue(echoed.contains(PickMasking.mask))
                var presence = PickPresence()
                _ = presence.announced(pid: 7, bringsForward: false, step: .act(action: "insert", kind: "input", label: "x", text: "hunter2"))
                _ = presence.stepEnded(PickStepEnd.of(Self.acted("pw hunter2", action: "insert", text: "hunter2", value: PickMasking.mask))!)
                XCTAssertEqual(presence.rows.count, 1)
                XCTAssertFalse(presence.rows[0].text.contains("hunter2"))
            }
        }
    }

    func testTheStepLineIsShortenedInTheMiddleInBothLanguages() {
        let long = String(repeating: "很长的按钮名字", count: 8) + "末尾"
        for language in ["zh-Hans", "en"] {
            L10n.using(language) {
                let facts: [PickStepFact] = [
                    .act(action: "press", kind: "button", label: long), .act(action: "new-tab", kind: "link", label: "x"),
                    .act(action: "increment", kind: "other", label: "x"), .act(action: "menu", kind: "select", label: "x"),
                    .act(action: "focus", kind: "toggle", label: "x"), .act(action: "insert", kind: "input", label: "x"),
                    .scroll(direction: "left", area: nil), .activate(app: "Notes"),
                    .wait(name: "x"), .wait(name: nil),
                ]
                for fact in facts {
                    let line = PickStepLine.of(fact)
                    XCTAssertLessThanOrEqual(CLIText.width(line), PickStepLine.maxColumns, line)
                    XCTAssertFalse(line.contains("pick.presence") || line.contains("{"), "\(language): \(line)")
                }
                let line = PickStepLine.of(.act(action: "press", kind: "button", label: long))
                XCTAssertTrue(line.contains("…") && line.contains("末尾"), "cut in the middle: \(line)")
                let refused = PickStepLine.missed(long, PickMiss("NOT_FOUND", name: long))
                XCTAssertLessThanOrEqual(CLIText.width(refused), PickStepLine.maxColumns)
            }
        }
    }

    func testTheRepliesReachTheHeaderThroughTheService() {
        let rig = Rig()
        rig.service.highlightColor = { "#4b6bfb" }
        var replied: [CLIPickOutcome] = []
        let answer = rig.service.agentStep { replied.append($0) }
        rig.service.scriptAbort = { _, _ in }
        _ = rig.service.presence?.announced(PickAnnouncement(token: 1, kind: .act, pid: 42, source: "app", target: nil,
                                                             step: .act(action: "press", kind: "button", label: "Save")))
        XCTAssertEqual(rig.display.steps.last, [PickStepRow(.doing, PickStepLine.of(.act(action: "press", kind: "button", label: "Save")))])
        rig.service.scriptAbort = nil
        answer(.refused(code: "CHANGED_BY_PERSON", reason: "gone", otherElement: nil))
        XCTAssertEqual(replied.count, 1)
        XCTAssertEqual(rig.display.steps.last?.map(\.mark), [.failed])
        XCTAssertEqual(rig.display.calls.filter { $0.hasPrefix("edge") }.last, "edge idle", "kept across idle")
        rig.fireIdle()
        XCTAssertEqual(rig.display.calls.last, "edge off")
    }
}
