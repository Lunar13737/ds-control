import DSBase
import DSConfig
import DSRuntime
import Foundation

/// HARNESS: which Agent AIDA is, and the model and reasoning effort for each Agent (设置 › Agent). In `local.json`, `aida
/// {agent, options: {<agent>: {model, effort}}, programs: {<agent>: path}}`; nothing set means the Agent's own defaults, as before there was a choice.
///
/// Tidying keeps its own (`MemoTidy`): it is a small job that suits a small model, and its Agent is confirmed on the controller.
package struct AidaSettings {
    package static let section = "aida"
    package struct Options: Equatable {
        package var model: String?, effort: String?
        package init(model: String? = nil, effort: String? = nil) { self.model = model; self.effort = effort }
    }
    package var local: LocalStore
    /// Where `aida.json` is: until 0.6.0 the Agent was chosen in the chat and kept there.
    package var folder: URL
    package init(local: LocalStore = .shared, folder: URL = MemoTidyRunner.Environment.folder) { self.local = local; self.folder = folder }

    /// The one chosen, nil when none was.
    package var agent: String? {
        let kept = local.value(Self.section, "agent") as? String
            ?? (try? Data(contentsOf: folder.appendingPathComponent("aida.json"))).flatMap { try? JSONDecoder().decode(AidaChats.self, from: $0) }?.agent
        return kept.flatMap { Configuration.memoTidyAgents.contains($0) ? $0 : nil }
    }
    /// The Agent a new chat is with: the one chosen, else the tidy job's, else the first that can be used.
    package func agent(among usable: [String], tidy: String?) -> String? {
        [agent, tidy].compactMap { $0 }.first(where: usable.contains) ?? usable.first
    }
    package func options(_ agent: String) -> Options {
        let kept = (local.value(Self.section, "options") as? [String: Any])?[agent] as? [String: Any]
        return .init(model: (kept?["model"] as? String).flatMap { Configuration.validMemoTidyModel($0) ? $0 : nil },
                     effort: (kept?["effort"] as? String).flatMap { Configuration.memoTidyEfforts.contains($0) ? $0 : nil })
    }

    package func set(agent: String) {
        guard Configuration.memoTidyAgents.contains(agent), agent != local.value(Self.section, "agent") as? String else { return }
        local.set(Self.section, "agent", agent)
    }
    /// Refused with the reason in words when this Agent cannot use it. A level the new model does not have goes with the old one.
    package func set(_ next: Options, for agent: String, agents: [CLIMemoTidyAgent]) throws {
        var next = next
        let old = options(agent), name = L10n.of("cli.memo.tidy.agent", agent + ".name", fallback: agent)
        if let model = next.model, model != old.model {
            guard Configuration.validMemoTidyModel(model) else { throw MemoError(L10n.t("app.memo.tidy.model.error", ["bytes": Configuration.memoTidyModelBytes])) }
            guard CLIMemoTidy.modelIssue(agent: agent, model: model, agents: agents) == nil else {
                throw MemoError(L10n.t("app.memo.tidy.modelUnsupported.error", ["agent": name, "model": model]))
            }
        }
        if let effort = next.effort, CLIMemoTidy.effortIssue(agent: agent, model: next.model, effort: effort, agents: agents) != nil {
            guard effort == old.effort else { throw MemoError(L10n.t("app.memo.tidy.effortUnsupported.error", ["target": next.model ?? name, "effort": effort])) }
            next.effort = nil
        }
        guard next != old else { return }
        var all = local.value(Self.section, "options") as? [String: Any] ?? [:]
        var kept: [String: String] = [:]
        kept["model"] = next.model; kept["effort"] = next.effort
        all[agent] = kept.isEmpty ? nil : kept
        local.set(Self.section, "options", all.isEmpty ? nil : all)
    }

    /// Where the user said each Agent's program is.
    package var programs: [String: String] { local.value(Self.section, "programs") as? [String: String] ?? [:] }
    /// `place`: the program, its app, or the folder it is in; empty: DS Control looks for it again. Refused in words when the
    /// program is not there.
    package func set(place: String, for agent: String, agents: MemoTidyAgents) throws {
        var all = programs
        if place.trimmingCharacters(in: .whitespaces).isEmpty { all[agent] = nil } else {
            guard let program = agents.program(agent, at: place), program.utf8.count <= 1024 else {
                throw MemoError(L10n.t("app.agent.program.missing.error", ["agent": L10n.of("cli.memo.tidy.agent", agent + ".name", fallback: agent)]))
            }
            all[agent] = program
        }
        guard all != programs else { return }
        local.set(Self.section, "programs", all.isEmpty ? nil : all)
    }

    /// What the settings page reads. `agent` is the one a new chat gets now.
    package func state(_ found: MemoTidyAgents, _ agents: [CLIMemoTidyAgent], tidy: String?) -> [String: Any] {
        let places = programs
        return ["agent": agent(among: agents.filter(\.available).map(\.id), tidy: tidy) ?? agent as Any? ?? NSNull(),
         "options": Dictionary(uniqueKeysWithValues: agents.map { a -> (String, Any) in
             let chosen = options(a.id)
             return (a.id, ["model": chosen.model as Any? ?? NSNull(), "effort": chosen.effort as Any? ?? NSNull()])
         }),
         "programs": Dictionary(uniqueKeysWithValues: agents.filter { $0.reason != "system" }.map { a -> (String, Any) in
             (a.id, ["chosen": places[a.id] as Any? ?? NSNull(), "path": found.path(a.id) as Any? ?? NSNull()])
         }),
         "agents": agents.map(MemoTidy.json)]
    }
}
