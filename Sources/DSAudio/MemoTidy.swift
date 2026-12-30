import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B10: 录完自动整理 — whether it is on, with which Agent, model, reasoning effort, and instructions.
///
/// The settings are in `local.json` (`memo.tidy {enabled, agent, model, effort, instructions}`), which anyone who can
/// write the user's files can edit. Turning it on and choosing the Agent take effect only once confirmed on the
/// controller (PICK-GUARD): the App then keeps the Agent confirmed in `ConfirmedValues`, which nothing else writes,
/// and tidying runs only while the file says on with that same Agent. Turning off needs no confirmation and is seen at
/// once: the page, `dsctl memo tidy off`, or the file edited to off all clear what was confirmed, so turning on again
/// asks again.
///
/// Like `FactoryReset`, this file has no timing, gesture or anti-forgery of its own; the confirmation service owns it.
package final class MemoTidy {
    package static let prompt = "memo.tidy.confirm.prompt"
    package static func subject(_ agent: String) -> String { "memo-tidy:" + agent }
    /// Seconds to hold and to wait; the service clamps both.
    package static let hold = 3.0, timeout = 30.0
    package static let confirmedKey = "memo.tidy.agent"
    package static let section = "memo", field = "tidy"

    package struct Settings: Equatable {
        package var enabled = false
        package var agent: String?
        package var model: String?
        package var effort: String?
        package var instructions = ""
        package init(enabled: Bool = false, agent: String? = nil, model: String? = nil, effort: String? = nil, instructions: String = "") {
            self.enabled = enabled; self.agent = agent; self.model = model; self.effort = effort; self.instructions = instructions
        }
        package init(_ stored: Any?) {
            let o = stored as? [String: Any] ?? [:]
            enabled = o["enabled"] as? Bool ?? false
            agent = (o["agent"] as? String).flatMap { Configuration.memoTidyAgents.contains($0) ? $0 : nil }
            model = (o["model"] as? String).flatMap { Configuration.validMemoTidyModel($0) ? $0 : nil }
            effort = (o["effort"] as? String).flatMap { Configuration.memoTidyEfforts.contains($0) ? $0 : nil }
            instructions = o["instructions"] as? String ?? ""
        }
        package var stored: [String: Any]? {
            var o: [String: Any] = [:]
            if enabled { o["enabled"] = true }
            if let agent { o["agent"] = agent }
            if let model { o["model"] = model }
            if let effort { o["effort"] = effort }
            if !instructions.isEmpty { o["instructions"] = instructions }
            return o.isEmpty ? nil : o
        }
    }

    package struct Environment {
        package var confirm: () -> PhysicalConfirm
        /// `local.json` memo.tidy, read again each time (an edit by hand is seen).
        package var read: () -> Any?
        package var write: (Any?) -> Void
        package var confirmed: ConfirmedValues
        package var agents: () -> MemoTidyAgents
        package var now: () -> Date
        package var log: (String) -> Void
        package init(confirm: @escaping () -> PhysicalConfirm, read: @escaping () -> Any?, write: @escaping (Any?) -> Void, confirmed: ConfirmedValues,
                     agents: @escaping () -> MemoTidyAgents, now: @escaping () -> Date, log: @escaping (String) -> Void) {
            self.confirm = confirm; self.read = read; self.write = write; self.confirmed = confirmed
            self.agents = agents; self.now = now; self.log = log
        }
    }
    /// How the last request ended: `confirmed`, `cancelled`, `untrusted`, `unavailable` (with `reason`; for
    /// `untrusted` also the failed check's `detail` and `subject`, which the page names).
    package struct Last: Equatable {
        package var outcome: String
        package var reason: String?
        package var detail: String? = nil, subject: String? = nil
        package var agent: String
        package var at: Date
        package var json: [String: Any] {
            var o: [String: Any] = ["outcome": outcome, "agent": agent, "at": at.timeIntervalSince1970 * 1000]
            if let reason { o["reason"] = reason }
            if let detail { o["detail"] = detail }
            if let subject { o["subject"] = subject }
            return o
        }
    }

    package var environment: Environment
    /// The Agent a confirmation is being asked for.
    package private(set) var asking: String?
    package private(set) var last: Last?
    /// Called on the main thread after anything here changed what runs (the runner starts or stops).
    package var onChange: () -> Void = {}
    package init(environment: Environment) { self.environment = environment }

    /// Which Agents can tidy, looked up at most every 5 s: the page's status is rebuilt about every second, and the
    /// lookup reads the Skill copies. Asking to turn on looks again.
    private var agentsCache: (uptime: TimeInterval, agents: MemoTidyAgents)?
    package var agents: MemoTidyAgents {
        let now = AppEngine.clock.now
        if let agentsCache, now - agentsCache.uptime < 5 { return agentsCache.agents }
        let found = environment.agents()
        agentsCache = (now, found)
        return found
    }
    /// What the page shows of them. Finding out goes through the disk (each one's command, its Skill copy, its models), some
    /// 60 ms on Windows, and the page's status is built four times a second on the thread that also moves the pointer. So
    /// only the first answer is waited for; after 5 s it is looked up again beside the engine, and shown when it is there.
    private var shown: (uptime: TimeInterval, agents: [CLIMemoTidyAgent])?, looking = false
    /// The user said where one is: the next answer is a new one.
    package func lookAgain() { shown = nil; agentsCache = nil }
    private var shownAgents: [CLIMemoTidyAgent] {
        let now = AppEngine.clock.now
        guard let shown else { let found = agents.all; self.shown = (now, found); return found }
        if now - shown.uptime >= 5, !looking {
            looking = true
            let find = environment.agents
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let found = find().all
                AppEngine.loop.post { [weak self] in self?.looking = false; self?.shown = (AppEngine.clock.now, found) }
            }
        }
        return shown.agents
    }

    /// The file's settings. Off there clears what was confirmed (off is seen at once, from anywhere).
    package var settings: Settings {
        let s = Settings(environment.read())
        if !s.enabled, environment.confirmed.value(Self.confirmedKey) != nil {
            environment.confirmed.set(Self.confirmedKey, nil)
            environment.log("录完自动整理：文件里关掉了")
        }
        return s
    }
    /// On, with the Agent confirmed on the controller: what lets the runner start an Agent.
    package var effective: Bool {
        let s = settings
        guard s.enabled, let agent = s.agent else { return false }
        return environment.confirmed.value(Self.confirmedKey) == agent
    }

    /// Asks the controller to confirm turning it on with `agent` (or switching to it). False when it cannot start
    /// (`last` says why) or one is already waiting.
    @discardableResult package func start(agent: String) -> Bool {
        precondition(AppEngine.loop.isOnEngine)
        guard asking == nil, Configuration.memoTidyAgents.contains(agent) else { return false }
        agentsCache = nil; shown = nil
        let found = agents.availability(agent)
        guard found.available else {
            last = Last(outcome: "unavailable", reason: found.reason, agent: agent, at: environment.now()); return false
        }
        asking = agent
        let confirm = environment.confirm(), subject = Self.subject(agent)
        let started = confirm.request(.init(prompt: Self.prompt, subject: subject, hold: Self.hold, timeout: Self.timeout)) { [weak self] outcome in
            self?.confirmed(outcome, agent: agent, by: confirm)
        }
        return started != nil
    }
    private func confirmed(_ outcome: PhysicalConfirm.Outcome, agent: String, by confirm: PhysicalConfirm) {
        asking = nil
        guard case .confirmed(let proof) = outcome else {
            last = Last(outcome: outcome.kind, reason: outcome.reason, detail: outcome.detail, subject: outcome.subject,
                        agent: agent, at: environment.now()); return
        }
        guard confirm.redeem(proof, subject: Self.subject(agent)) else {
            last = Last(outcome: "untrusted", reason: "redeem", agent: agent, at: environment.now()); return
        }
        var s = Settings(environment.read())
        s.enabled = true; s.agent = agent
        environment.write(s.stored)
        environment.confirmed.set(Self.confirmedKey, agent)
        last = Last(outcome: "confirmed", agent: agent, at: environment.now())
        environment.log("录完自动整理：已打开（\(agent)）")
        onChange()
    }

    /// Off at once, no confirmation; what was confirmed goes too. A confirmation waiting for this is cancelled.
    package func turnOff() {
        if asking != nil { environment.confirm().cancel() }
        var s = Settings(environment.read())
        environment.confirmed.set(Self.confirmedKey, nil)
        if s.enabled { s.enabled = false; environment.write(s.stored); environment.log("录完自动整理：已关掉") }
        onChange()
    }

    /// Model passed to the Agent (`nil` uses the Agent's own default). Validated against `forAgent` (or the stored Agent).
    package func setModel(_ raw: String?, forAgent targetAgent: String? = nil) throws {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (trimmed?.isEmpty ?? true) ? nil : trimmed
        var s = Settings(environment.read())
        let checkAgent = targetAgent.flatMap { Configuration.memoTidyAgents.contains($0) ? $0 : nil } ?? s.agent
        let knownAgents = agents.all
        if let next {
            guard Configuration.validMemoTidyModel(next) else {
                throw MemoError(L10n.t("app.memo.tidy.model.error", ["bytes": Configuration.memoTidyModelBytes]))
            }
            if CLIMemoTidy.modelIssue(agent: checkAgent, model: next, agents: knownAgents) != nil {
                let name = checkAgent.map { L10n.of("cli.memo.tidy.agent", $0 + ".name", fallback: $0) } ?? "Agent"
                throw MemoError(L10n.t("app.memo.tidy.modelUnsupported.error", ["agent": name, "model": next]))
            }
        }
        guard s.model != next else { return }
        s.model = next
        environment.write(s.stored)
        onChange()
    }

    /// Reasoning effort passed to the Agent (`nil` uses the Agent/model default).
    package func setEffort(_ raw: String?, forAgent targetAgent: String? = nil) throws {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let next = (trimmed?.isEmpty ?? true) ? nil : trimmed
        var s = Settings(environment.read())
        let checkAgent = targetAgent.flatMap { Configuration.memoTidyAgents.contains($0) ? $0 : nil } ?? s.agent
        let knownAgents = agents.all
        if let next {
            guard Configuration.memoTidyEfforts.contains(next),
                  CLIMemoTidy.effortIssue(agent: checkAgent, model: s.model, effort: next, agents: knownAgents) == nil else {
                let target = s.model ?? checkAgent.map { L10n.of("cli.memo.tidy.agent", $0 + ".name", fallback: $0) } ?? "Agent"
                throw MemoError(L10n.t("app.memo.tidy.effortUnsupported.error", ["target": target, "effort": raw ?? next]))
            }
        }
        guard s.effort != next else { return }
        s.effort = next
        environment.write(s.stored)
        onChange()
    }

    /// What the Agent is told besides the fixed steps (`Configuration.memoTidyInstructionsBytes` at most).
    package func setInstructions(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= Configuration.memoTidyInstructionsBytes,
              !trimmed.unicodeScalars.contains(where: { ($0.value < 0x20 && $0.value != 0x0a && $0.value != 0x09) || $0.value == 0x7f }) else {
            throw MemoError(L10n.t("app.memo.tidy.instructions.error", ["bytes": Configuration.memoTidyInstructionsBytes]))
        }
        var s = Settings(environment.read())
        guard s.instructions != trimmed else { return }
        s.instructions = trimmed
        environment.write(s.stored)
    }

    /// An Agent, as both settings pages read it (`AidaSettings` too).
    static func json(_ a: CLIMemoTidyAgent) -> [String: Any] {
        ["id": a.id, "available": a.available, "reason": a.reason as Any? ?? NSNull(), "signIn": CLIMemoTidy.signIn[a.id] as Any? ?? NSNull(),
         "models": a.models.map { ["id": $0.id, "efforts": $0.efforts as Any? ?? NSNull()] }, "efforts": a.efforts,
         "modelsWarning": a.modelsWarning as Any? ?? NSNull()]
    }
    /// What the page reads (inside the notes' `status`, as `tidy`).
    package var state: [String: Any] {
        let s = settings, on = effective, knownAgents = shownAgents
        let modelIssue = CLIMemoTidy.modelIssue(agent: s.agent, model: s.model, agents: knownAgents)
        let effortIssue = CLIMemoTidy.effortIssue(agent: s.agent, model: s.model, effort: s.effort, agents: knownAgents)
        return [
            "enabled": s.enabled,
            "agent": s.agent as Any? ?? NSNull(),
            "model": s.model as Any? ?? NSNull(),
            "effort": s.effort as Any? ?? NSNull(),
            "modelIssue": modelIssue as Any? ?? NSNull(),
            "effortIssue": effortIssue as Any? ?? NSNull(),
            "effective": on,
            "unconfirmed": s.enabled && !on,
            "instructions": s.instructions,
            "asking": asking as Any? ?? NSNull(),
            "last": last?.json ?? NSNull(),
            "agents": knownAgents.map(Self.json),
            "unavailable": asking != nil ? NSNull() : (environment.confirm().unavailable?.rawValue ?? NSNull()),
        ]
    }
}

extension MemoTidy.Environment {
    /// The App's: `local.json` through `LocalStore`, the shared confirmation, what was confirmed in Application Support.
    package static func live(local: LocalStore, agents: @escaping () -> MemoTidyAgents) -> Self {
        .init(confirm: { PhysicalConfirm.shared }, read: { local.value(MemoTidy.section, MemoTidy.field) },
              write: { local.set(MemoTidy.section, MemoTidy.field, $0) }, confirmed: .shared, agents: agents,
              now: { AppEngine.clock.wallNow }, log: { print($0) })
    }
}
