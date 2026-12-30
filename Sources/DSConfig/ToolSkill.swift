import DSBase
import Foundation

/// AC-CLI: the `ds-control` Skill in this Mac's Agents (design 1.7 and approved change 3).
///
/// Two copies, no more, so an Agent never lists the Skill twice:
/// - `~/.agents/skills/ds-control/`: the shared directory (`npx skills` keeps its copies there). Codex and Cursor read
///   it (checked in their binaries, 2026-11-26), and so do the Agents that follow the same convention (Copilot, Gemini
///   CLI, OpenCode). Installed when any of those Agents' own folders exists.
/// - `~/.claude/skills/ds-control/`: Claude Code reads only its own directory. Installed when `~/.claude` exists.
///
/// A copy is real files (no link, `~/.agents/.skill-lock.json` untouched). Only a copy carrying our marker
/// (`installedBy: DS Control` in the front matter) is ever overwritten or deleted; anything else there is `foreign`.
package struct ToolSkill {
    package static let name = "ds-control"
    package static let marker = "installedBy: DS Control"

    package enum State: String { case installed, stale, foreign, absent, noAgent }

    package struct Target {
        package var id: String
        /// Folders (relative to home) whose presence means an Agent that reads this copy is here.
        package var agents: [String]
        /// The `skills` directory, relative to home.
        package var skills: String
    }
    package static let targets: [Target] = [
        .init(id: "shared", agents: [".agents", ".codex", ".cursor", ".copilot", ".gemini", ".config/opencode", ".zcode", ".dsh"], skills: ".agents/skills"),
        .init(id: "claude", agents: [".claude"], skills: ".claude/skills"),
    ]
    /// An Agent the settings page lists: its folder, the copy it reads, and its command or app, one of which must be
    /// here too (a folder alone may be left by something else: `~/.copilot` with only logs, 2026-11-30).
    package struct Agent {
        package var id: String
        package var folder: String
        package var target: String
        package var commands: [String]
        /// Other places of a command (`~/.claude/local/claude`).
        package var extra: [String] = []
        package var apps: [String] = []
    }
    package static let agents: [Agent] = [
        .init(id: "claude", folder: ".claude", target: "claude", commands: ["claude"], extra: ["~/.claude/local/claude"], apps: ["Claude.app"]),
        .init(id: "codex", folder: ".codex", target: "shared", commands: ["codex"], apps: ["Codex.app"]),
        .init(id: "cursor", folder: ".cursor", target: "shared", commands: ["cursor-agent"], apps: ["Cursor.app"]),
        .init(id: "copilot", folder: ".copilot", target: "shared", commands: ["copilot"]),
        .init(id: "gemini", folder: ".gemini", target: "shared", commands: ["gemini"]),
        .init(id: "opencode", folder: ".config/opencode", target: "shared", commands: ["opencode"]),
        .init(id: "zcode", folder: ".zcode", target: "shared", commands: ["zcode"], apps: ["ZCode.app"]),
        .init(id: "deepseek", folder: ".dsh", target: "shared", commands: ["dsh"], apps: ["DeepSeek Harness.app"]),
    ]

    package var home: URL
    /// Every rendered file in this Skill folder (`"SKILL.md"`, `"references/keys.md"`, …).
    package var files: [String: String]
    /// The rendered `SKILL.md` this App would install.
    package var content: String { files["SKILL.md"] ?? "" }
    /// Where the Agents' commands and apps are looked for.
    package var commands: AgentCommands

    /// `home`: `DS_CONTROL_SKILL_HOME` (tests), else the user's home.
    package static func home(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["DS_CONTROL_SKILL_HOME"], !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        return URL(fileURLWithPath: Paths.home, isDirectory: true)
    }
    /// The template with this App's version and `dsctl`'s absolute path filled in.
    /// AC-TEXT: also the tables made from code (`CLISkill`), with the app's places in the UI language `ui`.
    package static func render(_ template: String, version: String, dsctl: String, ui: String = L10n.shared.language) -> String {
        CLISkill.fill(template, ui: ui).replacingOccurrences(of: "{{version}}", with: version).replacingOccurrences(of: "{{dsctl}}", with: dsctl)
    }

    /// Renders `SKILL.md` and every `references/*.md` file inside `directory`.
    package static func renderDirectory(_ directory: URL, version: String, dsctl: String, ui: String = L10n.shared.language) -> [String: String]? {
        let manager = FileManager.default
        let topURL = directory.appendingPathComponent("SKILL.md")
        guard let topTemplate = try? String(contentsOf: topURL, encoding: .utf8) else { return nil }
        var rendered: [String: String] = [
            "SKILL.md": render(topTemplate, version: version, dsctl: dsctl, ui: ui),
        ]
        let refsDir = directory.appendingPathComponent("references", isDirectory: true)
        if let entries = try? manager.contentsOfDirectory(atPath: refsDir.path) {
            for entry in entries.sorted() where entry.hasSuffix(".md") {
                let fileURL = refsDir.appendingPathComponent(entry)
                if let template = try? String(contentsOf: fileURL, encoding: .utf8) {
                    rendered["references/\(entry)"] = render(template, version: version, dsctl: dsctl, ui: ui)
                }
            }
        }
        return rendered
    }

    /// The Skill's `SKILL.md` as this App bundle would install it, nil outside a bundle (`swift run`, tests).
    package static func bundled(_ bundle: Bundle = .main) -> String? {
        bundledFiles(bundle)?["SKILL.md"]
    }

    /// Every file of the Skill (`SKILL.md` + `references/*.md`) as this App bundle would install it, nil outside a bundle.
    package static func bundledFiles(_ bundle: Bundle = .main, ui: String = L10n.shared.language) -> [String: String]? {
        guard let directory = AppBundle.resources()?.appendingPathComponent("agent-skill/\(name)", isDirectory: true) else { return nil }
        return renderDirectory(directory, version: AppBundle.version() ?? "dev", dsctl: AppBundle.dsctl(), ui: ui)
    }

    package init(home: URL, content: String, commands: AgentCommands? = nil) {
        self.home = home; self.files = ["SKILL.md": content]; self.commands = commands ?? AgentCommands(home: home)
    }

    package init(home: URL, files: [String: String], commands: AgentCommands? = nil) {
        self.home = home; self.files = files; self.commands = commands ?? AgentCommands(home: home)
    }
    /// Whether the Agent itself is here: its folder, and its command or app.
    package func here(_ agent: Agent) -> Bool {
        exists(agent.folder) && (agent.commands.contains { commands.path($0, extra: agent.extra) != nil } || agent.apps.contains(where: commands.app)
            || AgentPrograms.path(agent.id, commands) != nil)
    }

    func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: home.appendingPathComponent(relative).path) }
    package func folder(_ target: Target) -> URL { home.appendingPathComponent(target.skills, isDirectory: true).appendingPathComponent(Self.name, isDirectory: true) }

    package func state(_ target: Target) -> State {
        guard target.agents.contains(where: exists) else { return .noAgent }
        let folder = folder(target), file = folder.appendingPathComponent("SKILL.md")
        let manager = FileManager.default
        if (try? manager.destinationOfSymbolicLink(atPath: folder.path)) != nil { return .foreign }
        guard manager.fileExists(atPath: folder.path) else { return .absent }
        guard let text = try? String(contentsOf: file, encoding: .utf8), text.contains(Self.marker) else { return .foreign }
        for (relative, expected) in files {
            let targetFile = folder.appendingPathComponent(relative)
            guard let actual = try? String(contentsOf: targetFile, encoding: .utf8), actual == expected else { return .stale }
        }
        let expectedRefs = Set(files.keys.filter { $0.hasPrefix("references/") }.map { String($0.dropFirst("references/".count)) })
        let refsDir = folder.appendingPathComponent("references", isDirectory: true)
        if let existingRefs = try? manager.contentsOfDirectory(atPath: refsDir.path) {
            let actualMd = Set(existingRefs.filter { $0.hasSuffix(".md") })
            if actualMd != expectedRefs { return .stale }
        } else if !expectedRefs.isEmpty {
            return .stale
        }
        return .installed
    }

    /// Every target's state, and the Agents found with the copy each reads.
    package func status() -> [String: Any] {
        let states = Dictionary(uniqueKeysWithValues: Self.targets.map { ($0.id, state($0)) })
        return [
            "targets": Self.targets.map { ["id": $0.id, "path": folder($0).path, "state": states[$0.id]!.rawValue] },
            "agents": Self.agents.filter(here).map {
                ["id": $0.id, "label": L10n.of("app.tool.skill.agent", $0.id + ".name"), "target": $0.target, "state": states[$0.target]!.rawValue]
            },
            "stale": states.values.contains(.stale),
        ]
    }

    /// Installs or refreshes every copy whose Agent is here. Foreign copies are left alone (and reported).
    @discardableResult
    package func install() throws -> [String: Any] {
        let present = Self.targets.filter { state($0) != .noAgent }
        guard !present.isEmpty else { throw ToolProblem(.skillNoTarget) }
        let manager = FileManager.default
        let expectedRefs = Set(files.keys.filter { $0.hasPrefix("references/") }.map { String($0.dropFirst("references/".count)) })
        for target in present where [.absent, .stale].contains(state(target)) {
            let folder = folder(target)
            do {
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                for (relative, text) in files.sorted(by: { $0.key < $1.key }) {
                    let destination = folder.appendingPathComponent(relative)
                    try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(text.utf8).write(to: destination, options: .atomic)
                }
                let refsDir = folder.appendingPathComponent("references", isDirectory: true)
                if let existingRefs = try? manager.contentsOfDirectory(atPath: refsDir.path) {
                    for entry in existingRefs where entry.hasSuffix(".md") && !expectedRefs.contains(entry) {
                        try manager.removeItem(at: refsDir.appendingPathComponent(entry))
                    }
                }
            } catch {
                throw ToolProblem(.skillWrite, ref: folder.path, values: ["path": folder.path, "detail": "\(error.localizedDescription)"])
            }
        }
        return status()
    }

    /// Deletes our copies (never a foreign one).
    @discardableResult
    package func uninstall() throws -> [String: Any] {
        for target in Self.targets where [.installed, .stale].contains(state(target)) {
            let folder = folder(target)
            do { try FileManager.default.removeItem(at: folder) } catch {
                throw ToolProblem(.skillWrite, ref: folder.path, values: ["path": folder.path, "detail": "\(error.localizedDescription)"])
            }
        }
        return status()
    }
}
