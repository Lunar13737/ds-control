// 录完自动整理 on Windows (XP-301), and the Agents it can use. When and on what is DSAudio's.
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PlatformWindows

package enum WindowsTidy {
    static func agents(log: @escaping (String) -> Void = { print($0) }) -> MemoTidyAgents {
        let codex = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        let skill = AgentSkill.shared.skill, dsctl = AppBundle.dsctl()
        var agents = MemoTidyAgents(home: ToolSkill.home(), codexHome: codex, skillState: { id in
            guard let skill, let target = ToolSkill.targets.first(where: { $0.id == id }) else { return nil }
            return skill.state(target).rawValue
        }, dsctl: FileManager.default.fileExists(atPath: dsctl) ? dsctl : nil, log: log)
        // Not a script (npm's `claude.cmd`): the prompt would go through `cmd`, which reads some of it as its own.
        agents.usable = { $0.lowercased().hasSuffix(".exe") }
        // Its command line has only been tried here with a stand-in model.
        agents.elsewhere = ["zcode"]
        return agents
    }

    /// The program itself, whose PATH is the user's already, with `dsctl` first on it.
    static func launch(_ agents: MemoTidyAgents, _ id: String, prompt: String, model: String?, effort: String?) -> MemoTidyRunner.Launch? {
        guard let agent = MemoTidyAgents.known.first(where: { $0.id == id }), let dsctl = agents.dsctl, let path = agent.gated ? dsctl : agents.path(id) else { return nil }
        // Codex's sandbox takes the user's own pipe away from its commands (0.142.5): this job runs outside it.
        let arguments = id == "codex" ? MemoTidyAgents.codexArguments(prompt, model: model, effort: effort, sandboxed: false)
            : agent.arguments(prompt, dsctl, model, effort)
        return .init(executable: path, arguments: arguments, environment: environment(dsctl, as: id + CLIMemoTidy.jobSuffix, gated: agent.gated ? id : nil).merging(agents.place(id)) { $1 })
    }
    /// `gated`: the Agent that `dsctl` is to start (`--agent-run`).
    static func environment(_ dsctl: String, as name: String, gated: String? = nil) -> [String: String] {
        let path = ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "PATH" }?.value ?? ""
        return ["PATH": Paths.parent(dsctl).replacingOccurrences(of: "/", with: "\\") + ";" + path, "DSCTL_AGENT": name].merging(gated.map { [AgentPrograms.marker: $0] } ?? [:]) { $1 }
    }

    static func start(_ launch: MemoTidyRunner.Launch, directory: URL, log: URL, exit: @escaping (Int32) -> Void) throws -> MemoTidyRunner.Job {
        var environment = ProcessInfo.processInfo.environment
        for (name, value) in launch.environment {
            for same in environment.keys where same.caseInsensitiveCompare(name) == .orderedSame { environment[same] = nil }
            environment[name] = value
        }
        let job = try WindowsJob.start(launch.executable, launch.arguments, environment: environment, directory: directory.path, log: log.path,
                                       engine: AppEngine.loop, exit: exit)
        return .init { job.end() }
    }
}
