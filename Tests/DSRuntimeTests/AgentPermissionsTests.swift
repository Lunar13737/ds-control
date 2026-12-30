import DSBase
import DSProtocol
import Foundation
import PAL
import VoiceCoil
import XCTest
@testable import DSConfig
@testable import DSRuntime
@testable import DSTesting

final class AgentPermissionsTests: XCTestCase {
    private final class Harness {
        let rig: ConfirmRig
        let dir: URL
        let confirmed: ConfirmedValues
        var configured = Configuration.Agent()
        var cues = 0
        var emitted: [PhysicalConfirm.Cue] = []
        /// What `writeGuard` wrote, in order; `writes` answers each (true unless a test says otherwise).
        var guardWrites: [Bool] = []
        var writeSucceeds = true
        var changes = 0
        var logs: [String] = []
        var now = Date(timeIntervalSince1970: 1_760_000_000)

        lazy var subject: AgentPermissions = {
            let perm = AgentPermissions(environment: .init(
                confirm: { [unowned self] in self.rig.confirm },
                read: { [unowned self] in self.configured },
                confirmed: confirmed,
                cueUnconfirmed: { [unowned self] in self.cues += 1 },
                now: { [unowned self] in self.now },
                log: { [unowned self] in self.logs.append($0) },
                onStillnessChanged: {},
                emit: { [unowned self] in self.emitted.append($0) },
                writeGuard: { [unowned self] on, done in
                    self.guardWrites.append(on)
                    if self.writeSucceeds { self.configured.stillnessGuard = on }
                    done(self.writeSucceeds)
                }
            ))
            perm.onChange = { [unowned self] in self.changes += 1 }
            return perm
        }()

        init() throws {
            rig = ConfirmRig(targets: [2, 6])
            dir = try ConfigFixture.directory()
            confirmed = ConfirmedValues(file: dir.appendingPathComponent("confirmed.json"))
        }

        deinit {
            try? FileManager.default.removeItem(at: dir)
        }

        private var handSeed: UInt64 = 11
        private var sensorClock: UInt32 = 100_000

        func satisfyPhysicalConfirm() {
            guard let t = rig.confirm.status.targets else { return }
            // test-slim: the session itself, not `state` (which validates the whole configuration on every frame).
            let startStep = subject.session?.step ?? 0
            var hand = Hand(seed: handSeed)
            handSeed &+= 1
            sensorClock &+= 500_000
            rig.now += 0.05
            let neutral = Frame(sensor: sensorClock, host: rig.now)
            rig.confirm.receive(neutral.raw(rig.link ?? .usb))
            sensorClock &+= 60_000
            rig.now += 0.02
            hand.sensor = sensorClock
            hand.host = rig.now
            let frames = hand.gesture(left: Double(t.left), right: Double(t.right), holdSeconds: AgentPermissions.hold + 0.4)
            for frame in frames {
                rig.now = frame.host
                sensorClock = frame.sensor
                rig.confirm.receive(frame.raw(rig.link ?? .usb))
                let nowAsking = subject.session != nil
                let nowStep = subject.session?.step ?? 0
                if !nowAsking || nowStep != startStep { break }
            }
        }
    }

    func testUnconfirmedLooseningStaysAtConfirmedTierUntilControllerConfirms() throws {
        let h = try Harness()
        // Shipped baseline is `confirm`. Disk config tries to jump to `direct` + `github.com: direct`.
        h.configured = Configuration.Agent(tier: .direct, domains: ["github.com": .direct])
        let (_, looser) = h.subject.sync()
        XCTAssertEqual(looser.count, 2)
        XCTAssertEqual(h.cues, 1, "emits unconfirmed cue once for the new looser set")
        _ = h.subject.sync()
        XCTAssertEqual(h.cues, 1)

        // Effective tier remains `confirm` before physical confirmation!
        XCTAssertEqual(h.subject.resolve(bundle: "com.apple.Finder", domain: nil).effective, .confirm)
        XCTAssertEqual(h.subject.resolve(bundle: "com.google.Chrome", domain: "github.com").effective, .confirm)

        // Start physical confirmation and complete it on the controller.
        XCTAssertTrue(h.subject.requestConfirmation())
        XCTAssertEqual(h.rig.confirm.status.prompt, AgentPermissions.prompt)
        XCTAssertFalse(h.subject.requestConfirmation(), "one at a time")
        h.satisfyPhysicalConfirm()
        XCTAssertEqual(h.subject.last?.outcome, "confirmed", "last=\(String(describing: h.subject.last))")
        XCTAssertTrue(h.subject.looserChanges.isEmpty)
        XCTAssertEqual(h.changes, 1)

        XCTAssertTrue(Files.isPrivate(h.confirmed.file.path))

        // Now `direct` is active!
        XCTAssertEqual(h.subject.resolve(bundle: "com.apple.Finder", domain: nil).effective, .direct)
        XCTAssertEqual(h.subject.resolve(bundle: "com.google.Chrome", domain: "gist.github.com").effective, .direct)
    }

    func testTighteningAppliesImmediatelyAndAdvancesBaselineSoReLooseningAsksAgain() throws {
        let h = try Harness()
        h.configured = Configuration.Agent(tier: .direct)
        XCTAssertTrue(h.subject.requestConfirmation())
        h.satisfyPhysicalConfirm()
        XCTAssertEqual(h.subject.resolve(bundle: nil, domain: nil).effective, .direct)

        // User tightens global tier to `guide`: applies at once without confirmation, and baseline advances to `guide`.
        h.configured = Configuration.Agent(tier: .guide)
        _ = h.subject.sync()
        XCTAssertEqual(h.subject.resolve(bundle: nil, domain: nil).effective, .guide)
        XCTAssertTrue(h.subject.looserChanges.isEmpty)

        // Later someone edits `config.json` to `confirm` (looser than `guide`!): gated at `guide` until confirmed!
        h.configured = Configuration.Agent(tier: .confirm)
        XCTAssertEqual(h.subject.resolve(bundle: nil, domain: nil).effective, .guide)
        XCTAssertEqual(h.subject.looserChanges.count, 1)
    }

    /// A pick read describes the tier with `peek`: same answer as `resolve`, but nothing is written or logged.
    func testPeekAnswersLikeResolveWithoutWriting() throws {
        let h = try Harness()
        h.configured = Configuration.Agent(tier: .direct)
        XCTAssertTrue(h.subject.requestConfirmation())
        h.satisfyPhysicalConfirm()
        h.configured = Configuration.Agent(tier: .guide)
        h.logs.removeAll()
        XCTAssertEqual(h.subject.peek(bundle: nil, domain: nil).effective, .guide)
        XCTAssertTrue(h.logs.isEmpty, "peek writes no baseline and logs nothing")
        XCTAssertEqual(h.subject.resolve(bundle: nil, domain: nil).effective, .guide)
        XCTAssertFalse(h.logs.isEmpty, "resolve tightens the baseline and says so")
    }

    func testMidConfirmationConfigSwapIsRejectedByTOCTOUCheck() throws {
        let h = try Harness()
        h.configured = Configuration.Agent(tier: .confirm, domains: ["github.com": .direct])
        XCTAssertTrue(h.subject.requestConfirmation())

        // While user holds sticks/triggers, an attacker rewrites `config.json` to `tier = direct`!
        h.configured = Configuration.Agent(tier: .direct, domains: ["github.com": .direct])
        h.satisfyPhysicalConfirm()

        XCTAssertEqual(h.subject.last?.outcome, "untrusted")
        XCTAssertEqual(h.subject.last?.reason, "changed")
        XCTAssertEqual(h.subject.resolve(bundle: nil, domain: nil).effective, .confirm)
        XCTAssertEqual(h.subject.resolve(bundle: "com.google.Chrome", domain: "github.com").effective, .confirm)
    }

    func testRepeatedBaselineReadsFollowChangesCorruptionAndRemoval() throws {
        let h = try Harness(), key = AgentPermissions.confirmedKey
        let direct = AgentPermissions.encode(Configuration.Agent(tier: .direct))
        h.confirmed.set(key, direct)
        for _ in 0..<500 { XCTAssertEqual(h.subject.readBaseline().tier, .direct) }
        h.confirmed.set(key, AgentPermissions.encode(Configuration.Agent(tier: .guide)))
        XCTAssertEqual(h.subject.readBaseline().tier, .guide)
        h.confirmed.set(key, direct)
        XCTAssertEqual(h.subject.readBaseline().tier, .direct)
        h.confirmed.set(key, "{bad")
        XCTAssertEqual(h.subject.readBaseline().tier, .guide)
        XCTAssertEqual(h.subject.readBaseline().tier, .guide)
        XCTAssertEqual(h.logs.count, 1)
        h.confirmed.set(key, direct)
        XCTAssertEqual(h.subject.readBaseline().tier, .direct)
        h.confirmed.set(key, nil)
        XCTAssertEqual(h.subject.readBaseline().tier, .confirm)
    }

    func testCorruptConfirmedFileFallsBackToGuideAndLogsExplicitly() throws {
        let h = try Harness()
        h.confirmed.set(AgentPermissions.confirmedKey, "{not-valid-json")
        h.configured = Configuration.Agent(tier: .direct)

        let resolved = h.subject.resolve(bundle: nil, domain: nil)
        XCTAssertEqual(resolved.effective, .guide)
        XCTAssertTrue(resolved.unconfirmed)
        XCTAssertFalse(h.logs.isEmpty, "corrupt confirmed.json must be reported, never silently ignored")
    }

    func testAllAgentPickCuesAreRegisteredAndRenderStereoPCM() {
        let table = Names.table
        XCTAssertEqual(table.duplicates, [])
        XCTAssertEqual(AgentPickCue.allCases.count, 40)
        for cue in AgentPickCue.allCases {
            XCTAssertEqual(table.events[cue.event]?.cue, cue.event, cue.event)
            guard case .grains(let render)? = table.cues[cue.event]?.kind else {
                XCTFail("\(cue.event) must be a PCM grain cue so Bluetooth plays it")
                continue
            }
            let stereo = render(.init(feel: "rubber", strength: 1.0, pan: -0.6))
            XCTAssertFalse(stereo.L.isEmpty, cue.event)
            XCTAssertEqual(stereo.L.count, stereo.R.count, cue.event)
            XCTAssertTrue(stereo.L.contains { abs($0) > 0.01 }, cue.event)
            XCTAssertNotNil(HapticBuiltInCues.definition(cue.event), cue.event)
        }

        // Ask cue: 3 pulses across 1.0 s (0, 1/3, 2/3 s) + 0.5 s rest (1.5 s cycle) with stereo L/R pan following target position
        let askGrains = AgentPickCue.ask.grains(strength: 1.0, pan: -0.75)
        XCTAssertEqual(askGrains.count, 3)
        XCTAssertEqual(askGrains[0].delay ?? 0, 0.0, accuracy: 0.005)
        XCTAssertEqual(askGrains[1].delay ?? 0, 1.0 / 3.0, accuracy: 0.005)
        XCTAssertEqual(askGrains[2].delay ?? 0, 2.0 / 3.0, accuracy: 0.005)
        XCTAssertEqual(AgentPickCue.askPulseCycle, 1.5, accuracy: 0.001)
        let leftStereo = AgentPickCue.ask.render(strength: 1.0, pan: -0.8)
        let leftEnergy = leftStereo.L.reduce(0.0) { $0 + Double($1 * $1) }
        let rightEnergy = leftStereo.R.reduce(0.0) { $0 + Double($1 * $1) }
        XCTAssertGreaterThan(leftEnergy, rightEnergy * 5, "left-panned ask cue concentrates energy in left voice coil")
        let rightStereo = AgentPickCue.ask.render(strength: 1.0, pan: 0.8)
        let rLeft = rightStereo.L.reduce(0.0) { $0 + Double($1 * $1) }
        let rRight = rightStereo.R.reduce(0.0) { $0 + Double($1 * $1) }
        XCTAssertGreaterThan(rRight, rLeft * 5, "right-panned ask cue concentrates energy in right voice coil")
    }

    /// Establishes a confirmed `direct` tier with the guard on (the only state the guard can be turned off from).
    private func directWithGuardOn() throws -> Harness {
        let h = try Harness()
        h.configured = Configuration.Agent(tier: .direct)
        XCTAssertTrue(h.subject.requestConfirmation())
        h.satisfyPhysicalConfirm()
        XCTAssertEqual(h.subject.resolve(bundle: nil, domain: nil).effective, .direct)
        XCTAssertTrue(h.subject.isStillnessGuardEnabled)
        h.rig.targets = []
        h.logs.removeAll(); h.emitted.removeAll(); h.cues = 0
        return h
    }

    func testGuardOffOnlyFromADirectRuleWithTheGuardOn() throws {
        let h = try Harness()
        h.configured = Configuration.Agent(tier: .confirm)
        XCTAssertFalse(h.subject.requestGuardOff(), "no direct rule: nothing to turn off")
        // Outside `direct`, `stillnessGuard = false` on disk is ignored and cannot be confirmed off.
        h.configured = Configuration.Agent(tier: .confirm, stillnessGuard: false)
        XCTAssertTrue(h.subject.isStillnessGuardEnabled)
        XCTAssertFalse(h.subject.requestConfirmation())
    }

    /// N2: three warnings, each its own reason and cue, each answered on the controller; only then is the guard off.
    func testGuardOffIsThreeWarningsEachConfirmedThenOff() throws {
        let h = try directWithGuardOn()
        XCTAssertTrue(h.subject.requestGuardOff())
        XCTAssertFalse(h.subject.requestGuardOff(), "one run at a time")
        var reasons: [String] = []
        for step in 1...3 {
            let state = h.subject.state
            XCTAssertEqual(state["purpose"] as? String, "guardOff")
            XCTAssertEqual(state["confirmStep"] as? Int, step)
            XCTAssertEqual(state["confirmTotal"] as? Int, 3)
            reasons.append(state["warning"] as? String ?? "")
            XCTAssertEqual(h.rig.confirm.status.prompt, AgentPermissions.guardOffPrompt)
            XCTAssertEqual(h.emitted.last, .warning(step), "each step has its own warning cue")
            XCTAssertTrue(h.subject.isStillnessGuardEnabled, "still on before the third confirmation")
            XCTAssertEqual(h.guardWrites, [], "nothing written before the third confirmation")
            h.satisfyPhysicalConfirm()
        }
        XCTAssertEqual(reasons, AgentPermissions.guardWarnings)
        XCTAssertEqual(Set(reasons).count, 3, "a different reason each time")
        XCTAssertEqual(Set([PhysicalConfirm.Cue.warning(1), .warning(2), .warning(3)].map(\.event)).count, 3)
        XCTAssertEqual(h.guardWrites, [false])
        XCTAssertFalse(h.subject.isStillnessGuardEnabled)
        XCTAssertEqual(h.subject.last?.outcome, "confirmed")
        XCTAssertEqual(h.emitted.last, .guardOff)
        XCTAssertEqual(h.subject.state["asking"] as? Bool, false)

        // Turning it back on applies at once; turning it off again asks for all three again.
        h.configured.stillnessGuard = true
        _ = h.subject.sync()
        XCTAssertTrue(h.subject.isStillnessGuardEnabled)
        h.configured.stillnessGuard = false
        XCTAssertTrue(h.subject.isStillnessGuardEnabled, "off again needs three fresh confirmations")
    }

    /// Cancel, timeout, a refused hold or a changed configuration at any step voids the run; the guard stays on.
    func testGuardOffVoidsOnCancelTimeoutOrChange() throws {
        // Cancel at step 2.
        let cancelled = try directWithGuardOn()
        XCTAssertTrue(cancelled.subject.requestGuardOff())
        cancelled.satisfyPhysicalConfirm()
        XCTAssertEqual(cancelled.subject.state["confirmStep"] as? Int, 2)
        cancelled.subject.cancelConfirmation()
        XCTAssertEqual(cancelled.subject.last?.voided, true)
        XCTAssertEqual(cancelled.subject.last?.step, 2)
        XCTAssertEqual(cancelled.subject.last?.json["voided"] as? Bool, true)
        XCTAssertEqual(cancelled.emitted.last, .guardKept)
        XCTAssertTrue(cancelled.subject.isStillnessGuardEnabled)
        XCTAssertEqual(cancelled.guardWrites, [], "the configuration already says on")
        // Starting again begins at warning 1.
        XCTAssertTrue(cancelled.subject.requestGuardOff())
        XCTAssertEqual(cancelled.subject.state["confirmStep"] as? Int, 1)
        cancelled.subject.cancelConfirmation()

        // Timeout at step 3: the physical confirmation's one timer.
        let late = try directWithGuardOn()
        XCTAssertTrue(late.subject.requestGuardOff())
        late.satisfyPhysicalConfirm(); late.satisfyPhysicalConfirm()
        XCTAssertEqual(late.subject.state["confirmStep"] as? Int, 3)
        late.rig.now += AgentPermissions.timeout
        late.rig.fire()
        XCTAssertEqual(late.subject.last?.reason, "timeout")
        XCTAssertEqual(late.subject.last?.voided, true)
        XCTAssertEqual(late.subject.last?.step, 3)
        XCTAssertTrue(late.subject.isStillnessGuardEnabled)
        XCTAssertEqual(late.subject.state["asking"] as? Bool, false)

        // The configuration changes mid-run (someone loosens a domain): void.
        let changed = try directWithGuardOn()
        XCTAssertTrue(changed.subject.requestGuardOff())
        changed.configured.domains = ["github.com": .direct]
        _ = changed.subject.sync(emitCue: false)
        XCTAssertEqual(changed.subject.last?.reason, "changed")
        XCTAssertEqual(changed.subject.last?.voided, true)
        XCTAssertTrue(changed.subject.isStillnessGuardEnabled)

        // The configuration cannot be written at the end: void, still on.
        let unwritten = try directWithGuardOn()
        unwritten.writeSucceeds = false
        XCTAssertTrue(unwritten.subject.requestGuardOff())
        for _ in 1...3 { unwritten.satisfyPhysicalConfirm() }
        XCTAssertEqual(unwritten.subject.last?.reason, "write")
        XCTAssertEqual(unwritten.subject.last?.voided, true)
        XCTAssertTrue(unwritten.subject.isStillnessGuardEnabled)
    }

    /// An Agent writes `stillnessGuard: false` to disk: the guard stays on; confirming runs the same three warnings,
    /// and a void writes the guard back on.
    func testGuardOffWrittenOnDiskRunsTheSameWarningsAndAVoidRestoresIt() throws {
        let h = try directWithGuardOn()
        h.configured.stillnessGuard = false
        _ = h.subject.sync()
        XCTAssertTrue(h.subject.isStillnessGuardEnabled)
        XCTAssertTrue(h.subject.requestConfirmation())
        XCTAssertEqual(h.subject.state["purpose"] as? String, "guardOff")
        XCTAssertEqual(h.subject.state["confirmTotal"] as? Int, 3)
        h.subject.cancelConfirmation()
        XCTAssertEqual(h.guardWrites, [true], "void: written back on")
        XCTAssertTrue(h.configured.stillnessGuard)
        XCTAssertTrue(h.subject.isStillnessGuardEnabled)

        h.configured.stillnessGuard = false
        XCTAssertTrue(h.subject.requestConfirmation())
        for _ in 1...3 { h.satisfyPhysicalConfirm() }
        XCTAssertEqual(h.subject.last?.outcome, "confirmed")
        XCTAssertFalse(h.subject.isStillnessGuardEnabled)
    }

    func testGuardOffCuesArePCMGrains() {
        let table = Names.table
        for cue in [PhysicalConfirm.Cue.warning(1), .warning(2), .warning(3), .guardKept, .guardOff] {
            guard case .grains(let render)? = table.cues[cue.event]?.kind else {
                XCTFail("\(cue.event) must be a PCM grain cue so Bluetooth plays it"); continue
            }
            let stereo = render(.init(feel: "rubber", strength: 1.0, pan: 0))
            XCTAssertTrue(stereo.L.contains { abs($0) > 0.01 }, cue.event)
            XCTAssertEqual(table.events[cue.event]?.cue, cue.event)
        }
        XCTAssertLessThan(PhysicalConfirm.Cue.warning(1).grains(strength: 1).count, PhysicalConfirm.Cue.warning(3).grains(strength: 1).count,
                          "each step more urgent")
    }
}
