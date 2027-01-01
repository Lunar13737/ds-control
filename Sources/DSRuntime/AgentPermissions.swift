// PICK-AGENT (requirements 14–15, design §3.2): confirmation gate for Agent interaction tiers.
//
// `config.json` can be edited on disk by any process running as this user (including an Agent). Therefore:
// - Tightening a tier (`direct` -> `confirm` -> `guide`) takes effect immediately and advances the baseline in
//   `ConfirmedValues` (`confirmed.json`), so switching back later asks again.
// - Loosening a tier (`guide` -> `confirm` -> `direct`) stays gated by `ConfirmedValues` until the user completes a
//   physical confirmation on the controller (`PhysicalConfirm.shared.request` + `redeem`).
// - During physical confirmation, the snapshot requested at `start` is bound to `subject` and re-verified on redeem
//   so a concurrent edit to `config.json` (TOCTOU) cannot slip a looser rule through.

import DSBase
import DSConfig
import Foundation

package final class AgentPermissions {
    package static let prompt = "agent.permissions.confirm.prompt"
    /// N2: turning the stillness guard off is three warnings in a row, each with its own reason, each answered with one
    /// physical confirmation within `timeout`. Any other answer (cancel, timeout, a refused hold, a changed
    /// configuration) voids the whole run and the guard stays on.
    package static let guardOffPrompt = "agent.guardOff.confirm.prompt"
    package static let guardWarnings = ["unattended", "stop", "injection"]
    package static let confirmedKey = "agent.permissions"
    package static let hold = 2.0
    /// Each step's time limit: the physical confirmation's own single timeout timer (`PhysicalConfirm.request`).
    package static let timeout = 20.0

    package struct Environment {
        package var confirm: () -> PhysicalConfirm
        package var read: () -> Configuration.Agent
        package var confirmed: ConfirmedValues
        package var cueUnconfirmed: () -> Void
        package var now: () -> Date
        package var log: (String) -> Void
        package var onStillnessChanged: () -> Void = { AgentStillnessGuard.shared.reset() }
        /// Plays one of the guard-off sequence's cues (each warning step has its own).
        package var emit: (PhysicalConfirm.Cue) -> Void = { HapticEvents.shared.emit($0.event) }
        /// Writes `agent.stillnessGuard` to the configuration and answers whether it was written. Set by the App once
        /// its configuration store exists (`main.swift`); without a store nothing can be written, so a guard-off run
        /// cannot complete.
        package var writeGuard: (Bool, @escaping (Bool) -> Void) -> Void = { _, done in done(false) }

        package init(confirm: @escaping () -> PhysicalConfirm, read: @escaping () -> Configuration.Agent, confirmed: ConfirmedValues,
                     cueUnconfirmed: @escaping () -> Void, now: @escaping () -> Date, log: @escaping (String) -> Void,
                     onStillnessChanged: @escaping () -> Void = { AgentStillnessGuard.shared.reset() },
                     emit: @escaping (PhysicalConfirm.Cue) -> Void = { HapticEvents.shared.emit($0.event) },
                     writeGuard: @escaping (Bool, @escaping (Bool) -> Void) -> Void = { _, done in done(false) }) {
            self.confirm = confirm; self.read = read; self.confirmed = confirmed; self.cueUnconfirmed = cueUnconfirmed
            self.now = now; self.log = log; self.onStillnessChanged = onStillnessChanged; self.emit = emit; self.writeGuard = writeGuard
        }
    }

    package struct Last: Equatable {
        package var outcome: String
        package var reason: String?
        package var detail: String? = nil
        package var subject: String? = nil
        package var at: Date
        /// A guard-off run that ended early: everything confirmed so far is void, and the guard stays on.
        package var voided = false
        /// The warning step it reached.
        package var step: Int? = nil

        package var json: [String: Any] {
            var o: [String: Any] = ["outcome": outcome, "at": at.timeIntervalSince1970 * 1000]
            if let reason { o["reason"] = reason }
            if let detail { o["detail"] = detail }
            if let subject { o["subject"] = subject }
            if voided { o["voided"] = true }
            if let step { o["step"] = step }
            return o
        }
    }

    /// What one confirmation run is for.
    package enum Purpose: String { case tiers, guardOff }

    /// The run in progress. Swift owns it: the page only shows it and relays a cancel.
    package struct Session {
        package var purpose: Purpose
        /// The configuration's permission rules when it began; any change to them voids the run.
        package var start: Configuration.Agent
        /// What the confirmed baseline becomes when the last step is confirmed.
        package var target: Configuration.Agent
        package var step = 1
        package var total: Int
        /// The last step is confirmed and the configuration is being written.
        package var finishing = false
    }

    package static let shared = AgentPermissions(environment: .live())

    package var environment: Environment
    package private(set) var session: Session?
    package private(set) var last: Last?
    private var lastNotifiedLooser: [Configuration.Agent.LooserChange] = []
    private var lastNotifiedStillness = false
    private var loggedCorruptRaw: String?
    package var onChange: () -> Void = {}

    package init(environment: Environment) {
        self.environment = environment
    }

    /// The reason the current guard-off step warns about, or nil.
    package var warning: String? {
        guard let session, session.purpose == .guardOff else { return nil }
        return Self.guardWarnings[min(max(session.step, 1), Self.guardWarnings.count) - 1]
    }

    // MARK: Canonical Encoding & Baseline Storage

    /// Canonical JSON string of the permission-bearing fields (`tier`, `apps`, `domains`, `stillnessGuard`), sorted by key.
    package static func encode(_ agent: Configuration.Agent) -> String {
        var root: [String: Any] = [
            "tier": agent.tier.rawValue,
            "apps": agent.apps.mapValues(\.rawValue),
            "domains": agent.domains.mapValues(\.rawValue),
        ]
        if !agent.stillnessGuard {
            root["stillnessGuard"] = false
        }
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"apps":{},"domains":{},"tier":"confirm"}"#
        }
        return text
    }

    package static func subject(for agent: Configuration.Agent) -> String {
        "agent-permissions:" + SHA256.hex(Array(encode(agent).utf8)).prefix(16)   // the digest's first 8 bytes
    }

    // The stillness guard asks on every HID report. Reuse only a successful parse of
    // identical bytes. The live rules and confirmation checks still run on every call.
    private var parsedBaseline: (raw: String, agent: Configuration.Agent)?

    /// Reads the physically confirmed baseline from `ConfirmedValues`. Missing -> shipped default (`confirm`, empty maps).
    /// Corrupt JSON -> logs explicitly once per distinct corrupt string and fails closed to strictest tier (`guide`).
    package func readBaseline() -> Configuration.Agent {
        guard let raw = environment.confirmed.value(Self.confirmedKey) else {
            parsedBaseline = nil
            return Configuration.Agent()
        }
        if let cached = parsedBaseline, cached.raw.utf8.elementsEqual(raw.utf8) { return cached.agent }
        parsedBaseline = nil
        let wrapped = #"{"schemaVersion":1,"agent":\#(raw)}"#
        if let parsed = try? Configuration.validated(Data(wrapped.utf8)).agent {
            parsedBaseline = (raw, parsed)
            loggedCorruptRaw = nil
            return parsed
        }
        if loggedCorruptRaw != raw {
            loggedCorruptRaw = raw
            environment.log(L10n.t("app.agentPermissions.corrupt.status"))
        }
        return Configuration.Agent(tier: .guide)
    }

    private func writeBaseline(_ agent: Configuration.Agent) {
        var clean = agent
        clean.speech = false
        if clean == Configuration.Agent() {
            environment.confirmed.set(Self.confirmedKey, nil)
        } else {
            environment.confirmed.set(Self.confirmedKey, Self.encode(clean))
        }
    }

    private static func samePermissions(_ a: Configuration.Agent, _ b: Configuration.Agent) -> Bool {
        a.tier == b.tier && a.apps == b.apps && a.domains == b.domains && a.stillnessGuard == b.stillnessGuard
    }

    // MARK: Tightening Sync & Effective Resolution

    /// Syncs `ConfirmedValues` with `configured`:
    /// - Any stricter rule immediately tightens the stored baseline.
    /// - Any looser rule remains unconfirmed and emits `agent-pick-unconfirmed` once per distinct looser set.
    @discardableResult
    package func sync(with configured: Configuration.Agent? = nil, emitCue: Bool = true) -> (baseline: Configuration.Agent, looser: [Configuration.Agent.LooserChange]) {
        let current = configured ?? environment.read()
        let oldBaseline = readBaseline()
        let tightened = current.tightenedBaseline(from: oldBaseline)
        if !Self.samePermissions(tightened, oldBaseline) {
            writeBaseline(tightened)
            environment.log(L10n.t("app.agentPermissions.tightened.status"))
        }
        let looser = current.looserChanges(than: tightened)
        let stillnessLooser = current.isStillnessLooser(than: tightened)
        if let session {
            // The run speaks for itself; a change to the rules it was started on voids it.
            if !session.finishing && !Self.samePermissions(current, session.start) {
                end(Last(outcome: "untrusted", reason: "changed", at: environment.now()))
                environment.confirm().cancel()
            }
        } else if looser.isEmpty && !stillnessLooser {
            lastNotifiedLooser = []
            lastNotifiedStillness = false
        } else if looser != lastNotifiedLooser || stillnessLooser != lastNotifiedStillness {
            lastNotifiedLooser = looser
            lastNotifiedStillness = stillnessLooser
            environment.log(L10n.t(stillnessLooser ? "app.agentPermissions.stillnessPending.status" : "app.agentPermissions.unconfirmed.status"))
            if emitCue { environment.cueUnconfirmed() }
        }
        return (tightened, looser)
    }

    package var isStillnessGuardEnabled: Bool {
        let current = environment.read()
        let (baseline, _) = sync(with: current, emitCue: false)
        return current.effectiveStillnessGuard(confirmed: baseline)
    }

    /// Resolves the effective tier for `(bundle, domain)` right now, enforcing the confirmation gate.
    package func resolve(bundle: String?, domain: String?) -> (effective: AgentTier, effectiveSource: Configuration.Agent.RuleSource, configured: Configuration.Agent.ResolvedTier, confirmed: Configuration.Agent.ResolvedTier, unconfirmed: Bool) {
        let current = environment.read()
        let (baseline, _) = sync(with: current, emitCue: false)
        return current.effective(confirmed: baseline, bundle: bundle, domain: domain)
    }

    /// The same answer as `resolve`, read only: no baseline write, no cue, no change to a pending confirmation.
    /// For replies that only describe (a pick read must not change anything).
    package func peek(bundle: String?, domain: String?) -> (effective: AgentTier, effectiveSource: Configuration.Agent.RuleSource, configured: Configuration.Agent.ResolvedTier, confirmed: Configuration.Agent.ResolvedTier, unconfirmed: Bool) {
        let current = environment.read()
        return current.effective(confirmed: current.tightenedBaseline(from: readBaseline()), bundle: bundle, domain: domain)
    }

    /// The effective stillness guard, read only like `peek` (no baseline write, no cue).
    package var peekStillnessGuard: Bool {
        let current = environment.read()
        return current.effectiveStillnessGuard(confirmed: current.tightenedBaseline(from: readBaseline()))
    }

    package var looserChanges: [Configuration.Agent.LooserChange] {
        sync(emitCue: false).looser
    }

    // MARK: Physical Confirmation on the Controller

    /// Confirms what the configuration loosened (a tier, or the stillness guard written off on disk). One step for
    /// tiers; the three warnings when the stillness guard is among it.
    @discardableResult
    package func requestConfirmation() -> Bool {
        precondition(AppEngine.loop.isOnEngine)
        guard session == nil else { return false }
        var target = environment.read()
        target.speech = false
        let (baseline, looser) = sync(with: target, emitCue: false)
        let stillnessLooser = target.isStillnessLooser(than: baseline)
        guard !looser.isEmpty || stillnessLooser else { return false }
        return begin(Session(purpose: stillnessLooser ? .guardOff : .tiers, start: target, target: target,
                             total: stillnessLooser ? Self.guardWarnings.count : 1))
    }

    /// N2: the person turns the stillness guard off. Only with a `direct` rule and while the guard is on; the
    /// configuration is written only after the third warning is confirmed.
    @discardableResult
    package func requestGuardOff() -> Bool {
        precondition(AppEngine.loop.isOnEngine)
        guard session == nil else { return false }
        var current = environment.read()
        current.speech = false
        let (baseline, _) = sync(with: current, emitCue: false)
        guard current.hasDirectRule, current.effectiveStillnessGuard(confirmed: baseline) else { return false }
        var target = current
        target.stillnessGuard = false
        return begin(Session(purpose: .guardOff, start: current, target: target, total: Self.guardWarnings.count))
    }

    private func begin(_ next: Session) -> Bool {
        session = next
        return startStep()
    }

    @discardableResult
    private func startStep() -> Bool {
        guard let session else { return false }
        let confirm = environment.confirm()
        let base = Self.subject(for: session.target)
        let subject = session.total > 1 ? "\(base)#\(session.step)" : base
        let step = session.step
        let prompt = session.purpose == .guardOff ? Self.guardOffPrompt : Self.prompt
        let started = confirm.request(.init(prompt: prompt, subject: subject, hold: Self.hold, timeout: Self.timeout)) { [weak self] outcome in
            self?.finishStep(outcome, step: step, subject: subject, by: confirm)
        }
        guard started != nil else {
            end(Last(outcome: "unavailable", reason: confirm.unavailable?.rawValue, at: environment.now()))
            return false
        }
        if session.purpose == .guardOff {
            environment.log(L10n.t("app.agentPermissions.guardWarning.status", ["step": step, "total": session.total]))
            environment.emit(.warning(step))
        }
        return true
    }

    /// The person gives up (the page's cancel): the whole run is void.
    package func cancelConfirmation() {
        guard session != nil else { return }
        end(Last(outcome: "cancelled", reason: "user", at: environment.now()))
        environment.confirm().cancel()
    }

    private func finishStep(_ outcome: PhysicalConfirm.Outcome, step: Int, subject: String, by confirm: PhysicalConfirm) {
        guard let current = session, current.step == step, !current.finishing else { return }
        guard case .confirmed(let proof) = outcome else {
            end(Last(outcome: outcome.kind, reason: outcome.reason, detail: outcome.detail, subject: outcome.subject, at: environment.now()))
            return
        }
        guard confirm.redeem(proof, subject: subject) else {
            end(Last(outcome: "untrusted", reason: "redeem", at: environment.now()))
            return
        }
        // TOCTOU: the live rules must still be the ones the person is confirming.
        guard Self.samePermissions(environment.read(), current.start) else {
            end(Last(outcome: "untrusted", reason: "changed", at: environment.now()))
            return
        }
        if step < current.total {
            session?.step = step + 1
            onChange()
            startStep()
            return
        }
        guard current.purpose == .guardOff, current.start.stillnessGuard else { adopt(); return }
        // The guard was on in the configuration: write it off, then confirm the baseline. Until the write lands the
        // baseline still says on, so the guard stays on.
        session?.finishing = true
        session?.start.stillnessGuard = false
        environment.writeGuard(false) { [weak self] written in
            guard let self, self.session?.finishing == true else { return }
            if written { self.adopt() } else { self.end(Last(outcome: "untrusted", reason: "write", at: self.environment.now())) }
        }
    }

    private func adopt() {
        guard let done = session else { return }
        session = nil
        writeBaseline(done.target)
        lastNotifiedLooser = []
        lastNotifiedStillness = false
        if !done.target.stillnessGuard { environment.onStillnessChanged() }
        if done.purpose == .guardOff { environment.emit(.guardOff) }
        last = Last(outcome: "confirmed", at: environment.now())
        environment.log(L10n.t("app.agentPermissions.confirmed.status"))
        onChange()
    }

    /// Ends the run without confirming. A guard-off run is void as a whole: the guard stays on, and when the
    /// configuration says off it is written back on.
    private func end(_ outcome: Last) {
        guard let ended = session else { return }
        session = nil
        var record = outcome
        if ended.purpose == .guardOff {
            record.voided = true
            record.step = ended.step
            environment.emit(.guardKept)
            environment.log(L10n.t("app.agentPermissions.guardKept.status"))
            if !environment.read().stillnessGuard { environment.writeGuard(true) { _ in } }
        }
        last = record
        onChange()
    }

    // MARK: UI & CLI State Representation

    package var state: [String: Any] {
        let current = environment.read()
        let (baseline, looser) = sync(with: current, emitCue: false)
        let stillnessLooser = current.isStillnessLooser(than: baseline)
        let items: [[String: Any]] = looser.map { item in
            let (kind, target): (String, Any) = switch item.scope {
            case .global: ("global", NSNull())
            case .app(let b): ("app", b)
            case .domain(let d): ("domain", d)
            }
            return [
                "scope": kind,
                "target": target,
                "confirmed": item.confirmed.rawValue,
                "configured": item.configured.rawValue,
            ]
        }
        return [
            "configured": [
                "tier": current.tier.rawValue,
                "apps": current.apps.mapValues(\.rawValue),
                "domains": current.domains.mapValues(\.rawValue),
                "speech": current.speech,
                "stillnessGuard": current.stillnessGuard,
            ],
            "confirmed": [
                "tier": baseline.tier.rawValue,
                "apps": baseline.apps.mapValues(\.rawValue),
                "domains": baseline.domains.mapValues(\.rawValue),
                "stillnessGuard": baseline.stillnessGuard,
            ],
            "effectiveStillnessGuard": current.effectiveStillnessGuard(confirmed: baseline),
            "stillnessUnconfirmed": stillnessLooser,
            "unconfirmed": !looser.isEmpty || stillnessLooser,
            "looser": items,
            "asking": session != nil,
            "purpose": session?.purpose.rawValue ?? NSNull(),
            "warning": warning ?? NSNull(),
            "confirmStep": session?.step ?? 0,
            "confirmTotal": session?.total ?? 0,
            "last": last?.json ?? NSNull(),
            "unavailable": session != nil ? NSNull() : (environment.confirm().unavailable?.rawValue ?? NSNull()),
        ]
    }
}

extension AgentPermissions {
    /// Writes `agent.stillnessGuard` through the configuration store (atomic, published like a page apply).
    package static func guardWriter(store: ConfigurationStore, runtime: ConnectionRuntime) -> (Bool, @escaping (Bool) -> Void) -> Void {
        { on, done in
            var next = store.current
            next.agent.stillnessGuard = on
            guard next != store.current else { done(true); return }
            guard let data = try? next.encoded() else { done(false); return }
            store.apply(data, expectedRevision: store.revision, runtime: runtime) { result in
                if case .success = result { done(true) } else { done(false) }
            }
        }
    }
}

extension AgentPermissions.Environment {
    package static func live() -> Self {
        .init(
            confirm: { PhysicalConfirm.shared },
            read: { Configuration.live.agent },
            confirmed: .shared,
            cueUnconfirmed: { _ = AgentPickCue.unconfirmed.emit() },
            now: { AppEngine.clock.wallNow },
            log: { print($0) }
        )
    }
}
