import Foundation
import DSBase
import DSConfig

/// AC-CLI: the 「为本机 Agent 安装 Skill」 switch (design 1.7). On by default; kept in the App's UserDefaults (a setting of
/// this Mac, not of the configuration, so it is neither shared nor in the history). While on, every launch replaces a
/// copy of another version with this App's (installs and self-updates both end in a launch, so the installer needs no
/// change). Turning it off deletes our copies.
package final class AgentSkill {
    // The installed release owns the shared agent folders. A local copy must
    // neither update those files on launch nor uninstall them from Settings.
    package static let shared = AgentSkill(files: AppFolders.localBuild ? nil : ToolSkill.bundledFiles())
    package static let key = "agentSkillEnabled"

    package let defaults: UserDefaults
    /// This App's rendered Skill files (`SKILL.md` + `references/*.md`); nil outside the bundle (`swift run`).
    package let files: [String: String]?
    package let home: URL
    private let lock = NSLock()

    package init(defaults: UserDefaults = .standard, files: [String: String]? = ToolSkill.bundledFiles(), home: URL = ToolSkill.home()) {
        self.defaults = defaults; self.files = files; self.home = home
    }
    package convenience init(defaults: UserDefaults = .standard, content: String?, home: URL = ToolSkill.home()) {
        self.init(defaults: defaults, files: content.map { ["SKILL.md": $0] }, home: home)
    }

    package var enabled: Bool { !AppFolders.localBuild && (defaults.object(forKey: Self.key) as? Bool ?? true) }
    package var skill: ToolSkill? { files.map { ToolSkill(home: home, files: $0) } }

    /// At launch: bring every copy up to this version, quietly (no Agent here is not a failure).
    package func sync() {
        lock.lock(); defer { lock.unlock() }
        guard enabled, let skill else { return }
        _ = try? skill.install()
    }

    package func status() -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        return statusUnlocked()
    }

    /// The switch on, and installed now. No Agent on this Mac: on, and `SKILL_NO_TARGET` says so.
    package func enable() throws -> [String: Any] {
        guard !AppFolders.localBuild else { return status() }
        defaults.set(true, forKey: Self.key)
        lock.lock()
        defer { lock.unlock() }
        if let skill { try skill.install() }
        return statusUnlocked()
    }
    /// The switch off, and our copies deleted.
    package func disable() throws -> [String: Any] {
        guard !AppFolders.localBuild else { return status() }
        defaults.set(false, forKey: Self.key)
        lock.lock()
        defer { lock.unlock() }
        if let skill { try skill.uninstall() }
        return statusUnlocked()
    }
    private func statusUnlocked() -> [String: Any] {
        var here = skill
        here?.commands.chosen = LocalStore.programs.withLock { $0 }
        var o = here?.status() ?? ["targets": [Any](), "agents": [Any](), "stale": false]
        o["enabled"] = enabled
        o["available"] = files != nil
        o["dsctl"] = AppBundle.dsctl()
        return o
    }
}
