// AC-COVER B10, moved from the App's MemoTidy.swift (XP-116): which Agents can tidy, where each one's command is, and
// the words the App starts it with. Nothing here starts a process or asks the system anything: the user's login shell
// and the bundle's `dsctl` are found by the App and given in.
import Foundation
import DSBase
import DSConfig

/// AC-COVER B10: the Agents that can tidy, where each one's command is, and how the App starts it.
///
/// The App starts the Agent through the user's login shell, interactive (as Terminal would), so the PATH, the proxy
/// and any wrapper the user set up for the command apply as when they type it; `dsctl` is put first on the PATH.
/// What the Agent may do is narrowed by the Agent's own switches where it has them (Claude Code: only `dsctl memo …`
/// through its shell tool) and always by the engine (`CLIMemoTidy.gate`).
package struct MemoTidyAgents {
    package struct Known {
        package let id: String
        /// `dsctl` starts it (`--agent-run`) and holds its shell to `dsctl`: it has no switch of its own for that.
        package let gated: Bool
        /// The command the shell runs (`gated`: the command that is looked for).
        package let command: String
        /// Where its command may be besides `AgentCommands.folders`: places under the home folder.
        package let extra: [String]
        /// The Skill copy it reads (`ToolSkill.targets`).
        package let skill: String
        /// Its switches after the command, with the prompt, `dsctl` path, and optional model and effort.
        package let arguments: (_ prompt: String, _ dsctl: String, _ model: String?, _ effort: String?) -> [String]
        package init(id: String, gated: Bool = false, command: String, extra: [String], skill: String,
                     arguments: @escaping (_ prompt: String, _ dsctl: String, _ model: String?, _ effort: String?) -> [String]) {
            self.id = id; self.gated = gated; self.command = command; self.extra = extra; self.skill = skill; self.arguments = arguments
        }
    }
    /// Codex's permission profile for the job (`-c` settings, Codex 0.161, tried 2026-11-30 with `codex sandbox`):
    /// its usual workspace sandbox (writes only in the job's folder), plus DS Control's socket and no other; the network
    /// goes through Codex's own proxy, which lets nothing out. `--sandbox` is not given: it would replace the profile.
    /// Codex passes only a few variables to its commands (`shell_environment_policy`), so `DSCTL_AGENT` is set there.
    package static func codexSettings(profile name: String = "ds-control-tidy", agent: String = "codex" + CLIMemoTidy.jobSuffix,
                                      socket: String = ToolWire.socketPath()) -> [String] {
        let profile = "permissions." + name
        let socketKey = socket.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return ["features.network_proxy=true", "default_permissions=\"\(name)\"", "\(profile).extends=\":workspace\"",
                "\(profile).network.enabled=true", "\(profile).network.unix_sockets={\"\(socketKey)\"=\"allow\"}",
                "shell_environment_policy.set.DSCTL_AGENT=\"\(agent)\""].flatMap { ["-c", $0] }
    }
    /// Codex's words for a job. `sandboxed: false` (Windows, XP-301): Codex's sandbox there takes the user's own pipe away
    /// from its commands, so the job runs with `--sandbox danger-full-access`, for this one run only (the maintainer's
    /// decision, 2026-12-22); the user's own Codex settings are not touched, and `dsctl` still lets the job do nothing
    /// but tidy (`CLIMemoTidy.gate`).
    package static func codexArguments(_ prompt: String, model: String?, effort: String?, sandboxed: Bool = true) -> [String] {
        var args = ["exec", "--skip-git-repo-check", "--ephemeral"]
        if let model { args += ["-m", model] }
        args += sandboxed ? codexSettings()
            : ["--sandbox", "danger-full-access", "-c", "shell_environment_policy.set.DSCTL_AGENT=\"codex\(CLIMemoTidy.jobSuffix)\""]
        if let effort { args += ["-c", "model_reasoning_effort=\"\(effort)\""] }
        args.append(prompt)
        return args
    }
    package static let known: [Known] = [
        .init(id: "claude", command: "claude", extra: [".claude/local/claude"], skill: "claude",
              // Its shell tool only, and in it only `dsctl memo …`, by name (on the PATH) or by the path the Skill writes.
              arguments: { prompt, dsctl, model, effort in
                  var args = ["-p", prompt, "--tools", "Bash",
                              "--allowedTools", "Bash(dsctl memo *)", "--allowedTools", "Bash(\"\(dsctl)\" memo *)",
                              "--permission-mode", "dontAsk", "--no-session-persistence"]
                  if let model { args += ["--model", model] }
                  if let effort { args += ["--effort", effort] }
                  return args
              }),
        // Its commands run in its sandbox, which reaches DS Control's socket only through the profile above.
        .init(id: "codex", command: "codex", extra: [], skill: "shared",
              arguments: { prompt, _, model, effort in codexArguments(prompt, model: model, effort: effort) }),
        gated("zcode"), gated("deepseek"),
    ]
    private static func gated(_ id: String) -> Known {
        .init(id: id, gated: true, command: AgentPrograms.commands[id] ?? id, extra: [], skill: "shared",
              arguments: { prompt, _, model, effort in gatedArguments(id, prompt, model: model, effort: effort, thread: nil) })
    }
    /// `dsctl`'s words that start one of these; what it may run follows from `DSCTL_AGENT` (`AgentGate.Scope`).
    package static func gatedArguments(_ id: String, _ prompt: String, model: String?, effort: String?, thread: String?) -> [String] {
        ["--agent-run", id] + (model.map { ["--model", $0] } ?? []) + (effort.map { ["--effort", $0] } ?? [])
            + (thread.map { ["--thread", $0] } ?? []) + ["--", prompt]
    }

    package var home: URL
    package var codexHome: URL? = nil
    /// Whether a command is at this path (tests); nil asks this system.
    package var isExecutable: ((String) -> Bool)?
    /// The state of a Skill copy (`ToolSkill.State` raw value), by target id.
    package var skillState: (String) -> String?
    /// The bundle's `dsctl`, nil when there is none (`swift run`).
    package var dsctl: String?
    /// Only a side-by-side Mac build supplies this. It never grants access to
    /// a shared Skill or makes an automatic memo job eligible.
    package var localAidaSkill: LocalAidaSkill?
    /// Agents whose own sandbox keeps their commands from reaching this App here.
    package var closed: Set<String> = []
    /// Agents DS Control cannot start on this system yet.
    package var elsewhere: Set<String> = []
    /// Where the user said each one's program is (`AidaSettings.programs`).
    package var chosen = LocalStore.programs.withLock { $0 }
    /// Whether the App can start the command it found.
    package var usable: (String) -> Bool = { _ in true }
    package var log: (String) -> Void = { _ in }

    package init(home: URL, codexHome: URL? = nil, isExecutable: ((String) -> Bool)? = nil,
                 skillState: @escaping (String) -> String?, dsctl: String?, log: @escaping (String) -> Void = { _ in }) {
        self.home = home; self.codexHome = codexHome; self.isExecutable = isExecutable; self.skillState = skillState
        self.dsctl = dsctl; self.log = log
    }


    /// Reads Codex's `models_cache.json` when present so the picker offers the exact models (such as `gpt-6-luna`) and
    /// per-model reasoning effort levels installed on this Mac. Reports any read/parse failure explicitly instead of
    /// silently swallowing it.
    package func codexModels() -> (models: [CLIMemoTidyModel], warning: String?) {
        let dir = codexHome ?? home.appendingPathComponent(".codex", isDirectory: true)
        let file = dir.appendingPathComponent("models_cache.json")
        guard FileManager.default.fileExists(atPath: file.path) else {
            return (CLIMemoTidy.defaultModels(for: "codex"), nil)
        }
        do {
            let data = try Data(contentsOf: file)
            let root = try JSONSerialization.jsonObject(with: data)
            let rawList: [[String: Any]]?
            if let dict = root as? [String: Any] { rawList = dict["models"] as? [[String: Any]] }
            else { rawList = root as? [[String: Any]] }
            guard let rawList else {
                let message = L10n.t("app.memo.tidy.modelsCacheShape.error")
                log("⚠️ Codex models_cache.json 格式无法识别，改用内置候选模型")
                return (CLIMemoTidy.defaultModels(for: "codex"), message)
            }
            let validEfforts = Set(Configuration.memoTidyEfforts)
            var parsed: [CLIMemoTidyModel] = []
            for item in rawList {
                if let visibility = item["visibility"] as? String, visibility != "list" { continue }
                guard let slug = (item["slug"] as? String) ?? (item["id"] as? String),
                      Configuration.validMemoTidyModel(slug) else { continue }
                let rawLevels = (item["supported_reasoning_levels"] as? [Any]) ?? (item["reasoning_levels"] as? [Any])
                let efforts: [String]? = rawLevels.flatMap { list in
                    let names = list.compactMap { entry -> String? in
                        if let s = entry as? String { return s.lowercased() }
                        if let d = entry as? [String: Any], let s = d["effort"] as? String { return s.lowercased() }
                        return nil
                    }.filter { validEfforts.contains($0) }
                    return names.isEmpty ? nil : names
                }
                if !parsed.contains(where: { $0.id == slug }) {
                    parsed.append(.init(id: slug, efforts: efforts))
                }
            }
            guard !parsed.isEmpty else {
                let message = L10n.t("app.memo.tidy.modelsCacheEmpty.error")
                log("⚠️ Codex models_cache.json 没有可见模型，改用内置候选模型")
                return (CLIMemoTidy.defaultModels(for: "codex"), message)
            }
            // Keep lightweight models (Luna / mini) at the top so small tidy jobs find them first.
            let light = parsed.filter { let l = $0.id.lowercased(); return l.contains("luna") || l.contains("mini") }
            let rest = parsed.filter { let l = $0.id.lowercased(); return !l.contains("luna") && !l.contains("mini") }
            return (light + rest, nil)
        } catch {
            log("⚠️ Codex models_cache.json 读取失败，改用内置候选模型：\(error.localizedDescription)")
            return (CLIMemoTidy.defaultModels(for: "codex"), error.localizedDescription)
        }
    }

    private func metadata(for id: String) -> (models: [CLIMemoTidyModel], efforts: [String], warning: String?) {
        if id == "codex" {
            let loaded = codexModels()
            return (loaded.models, CLIMemoTidy.defaultEfforts(for: "codex"), loaded.warning)
        }
        return (CLIMemoTidy.defaultModels(for: id), CLIMemoTidy.defaultEfforts(for: id), nil)
    }

    /// The command's path, nil when it is in none of its places.
    package func path(_ id: String) -> String? {
        guard let agent = Self.known.first(where: { $0.id == id }) else { return nil }
        var commands = AgentCommands(home: home, found: isExecutable)
        commands.chosen = chosen
        let found = agent.gated ? AgentPrograms.path(id, commands)
            : AgentPrograms.chosen(id, commands) ?? commands.path(agent.command, extra: agent.extra.map { home.appendingPathComponent($0).path })
        return found.flatMap { usable($0) ? $0 : nil }
    }
    /// The Agent's program at a place the user gave, one the App can start.
    package func program(_ id: String, at given: String) -> String? {
        let found = isExecutable ?? { path in
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue && FileManager.default.isExecutableFile(atPath: path)
        }
        return AgentPrograms.program(id, at: given) { found($0) && usable($0) }
    }
    /// Added to the environment of `dsctl --agent-run`, or of the shell below, when the user chose the program.
    package func place(_ id: String) -> [String: String] {
        guard let own = chosen[id], path(id) == own else { return [:] }
        return [AgentPrograms.place: own]
    }
    /// Whether it can tidy here, why not (`noDsctl`, `system`, `noCommand`, `sandbox`, `noSkill`, `noPlan`, `signIn`), and its model/effort options.
    package func availability(_ id: String) -> CLIMemoTidyAgent { availability(id, use: .tidy) }
    private enum Use { case tidy, guide, aida }
    private func availability(_ id: String, use: Use) -> CLIMemoTidyAgent {
        let meta = metadata(for: id)
        guard let agent = Self.known.first(where: { $0.id == id }) else {
            return .init(id: id, available: false, reason: "noCommand", models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning)
        }
        guard let dsctl else { return .init(id: id, available: false, reason: "noDsctl", models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning) }
        if elsewhere.contains(id) { return .init(id: id, available: false, reason: "system", models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning) }
        if path(id) == nil { return .init(id: id, available: false, reason: "noCommand", models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning) }
        if closed.contains(id) { return .init(id: id, available: false, reason: "sandbox", models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning) }
        let ready: Bool
        if use != .tidy, let localAidaSkill {
            ready = id == "codex" && localAidaSkill.binding(for: dsctl, prepare: use == .aida) != nil
        } else {
            ready = skillState(agent.skill) == ToolSkill.State.installed.rawValue
        }
        if !ready {
            return .init(id: id, available: false, reason: "noSkill", models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning)
        }
        if let reason = AgentPrograms.missingAccount(id, home: home) {
            return .init(id: id, available: false, reason: reason, models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning)
        }
        return .init(id: id, available: true, models: meta.models, efforts: meta.efforts, modelsWarning: meta.warning)
    }
    package var all: [CLIMemoTidyAgent] { Self.known.map { availability($0.id) } }
    package var aidaAgents: [CLIMemoTidyAgent] { Self.known.map { availability($0.id, use: .aida) } }
    package var guideAgentIDs: [String] { Self.known.filter { availability($0.id, use: .guide).available }.map(\.id) }

    /// How the App starts `id` on a prompt: the shell, its words, what is added to its environment.
    package func launch(_ id: String, prompt: String, model: String? = nil, effort: String? = nil,
                shell: String) -> (executable: String, arguments: [String], environment: [String: String])? {
        guard let agent = Self.known.first(where: { $0.id == id }), let dsctl else { return nil }
        return start(id, agent.arguments(prompt, dsctl, model, effort), as: id + CLIMemoTidy.jobSuffix, shell: shell)
    }
    /// The command of `id` with `words` after it, through the login shell; `name` is what `dsctl` knows it by.
    func start(_ id: String, _ words: [String], as name: String, shell: String) -> (executable: String, arguments: [String], environment: [String: String])? {
        guard let agent = Self.known.first(where: { $0.id == id }), let dsctl else { return nil }
        // Not `exec`: a shell function of that name (one that sets a proxy first, say) runs as it does when typed.
        let command = agent.gated ? "dsctl" : agent.command, own = place(id)
        let script = "export PATH=\"$DS_CONTROL_DSCTL_DIR:$PATH\"; " + (agent.gated || own.isEmpty ? command : "\"$\(AgentPrograms.place)\"") + " \"$@\""
        var environment = ["DS_CONTROL_DSCTL_DIR": Paths.parent(dsctl), "DSCTL_AGENT": name]
        if agent.gated { environment[AgentPrograms.marker] = id }
        environment.merge(own) { $1 }
        return (shell, ["-l", "-i", "-c", script, command] + words, environment)
    }
}
