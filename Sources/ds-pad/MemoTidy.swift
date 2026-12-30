import DSConfig
import Darwin
import Foundation

// XP-116: the Agents, their commands and their words are DSRuntime's `MemoTidyAgents`. What asks this Mac stays here:
// the bundle's `dsctl` and the user's login shell.
extension MemoTidyAgents {
    static func live(log: @escaping (String) -> Void = { print($0) }) -> Self {
        let home = ToolSkill.home()
        let codexEnv = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        let skill = AgentSkill.shared.skill
        let dsctl = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/dsctl").path
        var agents = MemoTidyAgents(home: home, codexHome: codexEnv, skillState: { id in
            guard let skill, let target = ToolSkill.targets.first(where: { $0.id == id }) else { return nil }
            return skill.state(target).rawValue
        }, dsctl: FileManager.default.isExecutableFile(atPath: dsctl) ? dsctl : nil, log: log)
        agents.localAidaSkill = MacAida.localSkill
        return agents
    }

    /// The user's login shell (zsh, bash or sh; anything else gets zsh, which reads its own files).
    static func shell() -> String {
        if let entry = getpwuid(getuid()), let pointer = entry.pointee.pw_shell {
            let path = String(cString: pointer)
            if ["zsh", "bash", "sh"].contains((path as NSString).lastPathComponent), FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/bin/zsh"
    }
    /// How the App starts `id` on a prompt, through the user's login shell.
    func launch(_ id: String, prompt: String, model: String? = nil, effort: String? = nil)
        -> (executable: String, arguments: [String], environment: [String: String])? {
        launch(id, prompt: prompt, model: model, effort: effort, shell: Self.shell())
    }
}
