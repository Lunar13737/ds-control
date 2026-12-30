import DSBase
import Foundation

/// HARNESS: ZCode and DeepSeek Harness, which come as apps with their command line inside (Mac; found and tried on
/// 2026-12-23: ZCode 4.2.1, DeepSeek Harness 0.3.0-rc.4). `dsctl --agent-run` starts them; the settings say whether they are here.
package enum AgentPrograms {
    /// Set by the App for the Agents that `dsctl` starts. Without it `--agent-run` does nothing: an Agent that may run
    /// `dsctl` must not start another one with it.
    package static let marker = "DS_CONTROL_AGENT_RUN"
    static let zcodeApp = "ZCode.app/Contents/MacOS/ZCode"
    static let deepseekApp = "DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"
    /// Where their Windows installers put them (this user's own programs), under the home folder.
    static let zcodeWindows = "AppData/Local/Programs/ZCode/ZCode.exe"
    static let deepseekWindows = "AppData/Local/Programs/DeepSeek Harness/DeepSeek Harness.exe"

    /// The command each has when it is installed as one.
    package static let commands = ["zcode": "zcode", "deepseek": "dsh"]
    /// The program: the app's own first, then the command in the usual folders.
    package static func path(_ id: String, _ found: AgentCommands) -> String? {
        if let own = chosen(id, found) { return own }
        guard let command = commands[id] else { return nil }
        let windows = found.home.appendingPathComponent(id == "zcode" ? zcodeWindows : deepseekWindows).path
        return found.inApps(id == "zcode" ? zcodeApp : deepseekApp) ?? (found.found(windows) ? windows : nil) ?? found.path(command)
    }
    /// The program the user chose for this Agent, while it is there: one that was moved or removed is looked for again.
    package static func chosen(_ id: String, _ found: AgentCommands) -> String? { found.chosen[id].flatMap { found.found($0) ? $0 : nil } }
    /// Set for `dsctl --agent-run` when the user chose the program.
    package static let place = "DS_CONTROL_AGENT_PROGRAM"
    /// What each Agent's program is called, in a folder of its own or in its app.
    static let names = [
        "claude": ["claude.exe", "claude"], "codex": ["codex.exe", "codex"],
        "zcode": ["ZCode.exe", "ZCode/ZCode.exe", "Contents/MacOS/ZCode", zcodeApp, "zcode"],
        "deepseek": ["DeepSeek Harness.exe", "DeepSeek Harness/DeepSeek Harness.exe", "Contents/Resources/runtime/cli/bin/dsh", deepseekApp, "dsh"],
    ]
    /// The Agent's program at a place the user gave: the program itself, its app, its folder (or the one above, as an
    /// installer makes one of its own), or a file beside it. Only these
    /// are looked at, no folder is searched. Nil when it is in none of them. `found`: a program, not a folder.
    package static func program(_ id: String, at given: String, home: URL, found: (String) -> Bool) -> String? {
        // As Explorer copies a path: in quotes.
        var path = given.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
        let windows = path.dropFirst().hasPrefix(":") || path.hasPrefix("\\\\")
        if windows { path = path.replacingOccurrences(of: "\\", with: "/") }
        if path.hasPrefix("~/") { path = home.appendingPathComponent(String(path.dropFirst(2))).path }
        guard let names = names[id], path.hasPrefix("/") || windows else { return nil }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let last = path.split(separator: "/").last.map { $0.lowercased() } ?? "", above = path.lastIndex(of: "/").map { String(path[..<$0]) } ?? path
        let itself = names.contains { $0.split(separator: "/").last?.lowercased() == last } ? [path] : []
        return (itself + names.map { path + "/" + $0 } + names.map { above + "/" + $0 }).first(where: found)
    }

    private static func isWindows(_ path: String, _ program: String) -> Bool { path.lowercased().hasSuffix("/" + program.lowercased()) }

    /// ZCode's words and environment: the app itself runs its command line file, or a `zcode` command does.
    package static func zcode(_ path: String) -> (arguments: [String], environment: [String: String]) {
        let resources: String
        if path.hasSuffix(zcodeApp) { resources = Paths.parent(Paths.parent(path)) + "/Resources" }
        else if isWindows(path, "ZCode.exe") { resources = Paths.parent(path) + "/resources" }
        else { return (["app-server", "--stdio"], [:]) }
        return ([resources + "/glm/zcode.cjs", "app-server", "--stdio"],
                ["ELECTRON_RUN_AS_NODE": "1", "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE": resources + "/config/provider/zcode-builtin.json"])
    }

    /// The same for DeepSeek Harness: its Windows app comes with a `dsh.cmd`, whose one line this is (a prompt must not go
    /// through `cmd`).
    package static func deepseek(_ path: String) -> (arguments: [String], environment: [String: String]) {
        guard isWindows(path, "DeepSeek Harness.exe") else { return ([], [:]) }
        return (["--expose-internals", Paths.parent(path) + "/resources/app.asar/dsh/node_modules/@deepseek-ai/dsh-desktop-host/lib/cli.js"],
                ["ELECTRON_RUN_AS_NODE": "1"])
    }

    /// Git's `bash.exe` on Windows, for ZCode's shell tool: where Git installs itself, then beside the `git` on the PATH.
    /// Never the system's own `bash.exe`, which is Linux.
    package static func gitBash(_ environment: [String: String], found: (String) -> Bool) -> String? {
        func value(_ name: String) -> String? { environment.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value.replacingOccurrences(of: "\\", with: "/") }
        let own = ["ProgramFiles", "ProgramW6432", "ProgramFiles(x86)"].compactMap(value).map { $0 + "/Git" } + [value("LOCALAPPDATA").map { $0 + "/Programs/Git" }].compactMap { $0 }
        let beside = (value("PATH") ?? "").split(separator: ";").map { Paths.standardized(String($0)) }
            .filter { found($0 + "/git.exe") }.flatMap { [Paths.parent($0), Paths.parent(Paths.parent($0))] }
        return (own + beside).map { $0 + "/" + "bin/bash.exe" }.first(where: found)
    }

    /// Why its command line has no account to use, nil when it has one (or nothing is known). Only the names of what is
    /// kept are looked at, never a key.
    /// - ZCode: `noPlan`. Its command line takes a Coding Plan or a provider of the user's own; the free plan the app
    ///   signs in to works in the app only.
    /// - DeepSeek Harness: `signIn`. The app's own sign-in, or `DEEPSEEK_API_KEY` in `~/.dsh/.env`.
    package static func missingAccount(_ id: String, home: URL) -> String? {
        func text(_ path: String) -> String? { try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) }
        func object(_ path: String) -> [String: Any] { text(path).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any] ?? [:] }
        switch id {
        case "zcode":
            if object(".zcode/v2/credentials.json").keys.contains(where: { $0.hasPrefix("account-provider:") && $0.hasSuffix(":identity") }) { return nil }
            let own = object(".zcode/v2/provider_config.json")
            let rules = ((own["config"] as? [String: Any] ?? own)["providerConfigRules"] as? [String: Any] ?? own)["providerRules"]
            return (rules as? [Any])?.isEmpty == false ? nil : "noPlan"
        case "deepseek": return deepseekAccount(home) || deepseekKey(home) ? nil : "signIn"
        default: return nil
        }
    }
    package static func deepseekAccount(_ home: URL) -> Bool {
        (try? String(contentsOf: home.appendingPathComponent(".dsh/.credentials.yaml"), encoding: .utf8))?
            .contains("deepseek-account-platform/default:") == true
    }
    private static func deepseekKey(_ home: URL) -> Bool {
        (try? String(contentsOf: home.appendingPathComponent(".dsh/.env"), encoding: .utf8))?
            .split(whereSeparator: \.isNewline).contains { $0.hasPrefix("DEEPSEEK_API_KEY=") && $0.count > "DEEPSEEK_API_KEY=".count } == true
    }
}
