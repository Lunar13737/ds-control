import XCTest
import DSConfig
@testable import DSRuntime

/// XP-116: the Agents that can tidy, now in the shared runtime. The expectations are those of the App's
/// `MemoTidyTests` (which still run on macOS against the same type), without anything that asks the system.
final class MemoTidyAgentsTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/home/tester", isDirectory: true)
    private let dsctl = "/Applications/DS Control.app/Contents/MacOS/dsctl"

    private func agents(commands: Set<String> = [], skill: String? = "installed", dsctl: String? = "/Applications/DS Control.app/Contents/MacOS/dsctl",
                        home: URL? = nil) -> MemoTidyAgents {
        MemoTidyAgents(home: home ?? self.home, isExecutable: { commands.contains($0) }, skillState: { _ in skill }, dsctl: dsctl)
    }
    private func under(_ relative: String) -> String { home.appendingPathComponent(relative).path }

    func testAnAgentCanTidyOnlyWithDsctlItsCommandAndItsSkill() {
        let claude = under(".local/bin/claude")
        XCTAssertTrue(agents(commands: [claude]).availability("claude").available)
        XCTAssertEqual(agents(commands: [claude], skill: nil).availability("claude").reason, "noSkill")
        XCTAssertEqual(agents(commands: [claude], skill: "outdated").availability("claude").reason, "noSkill")
        XCTAssertEqual(agents(commands: []).availability("claude").reason, "noCommand")
        XCTAssertEqual(agents(commands: [claude], dsctl: nil).availability("claude").reason, "noDsctl")
        XCTAssertEqual(agents(commands: [claude]).availability("gemini").reason, "noCommand", "an Agent the App does not know")
        XCTAssertEqual(agents(commands: [claude]).all.map(\.id), ["claude", "codex", "zcode", "deepseek"])
        XCTAssertEqual(agents(commands: [claude]).all.map(\.available), [true, false, false, false])
    }

    func testTheCommandIsLookedForInItsOwnPlaceFirst() {
        let own = under(".claude/local/claude"), usual = under(".local/bin/claude")
        XCTAssertEqual(agents(commands: [own, usual]).path("claude"), own, "Claude Code's own installer puts it under the home folder")
        XCTAssertEqual(agents(commands: [usual]).path("claude"), usual)
        XCTAssertNil(agents(commands: [under(".claude/local/codex")]).path("codex"), "that place is Claude's alone")
        XCTAssertNil(agents().path("claude"))
        XCTAssertNil(agents(commands: [own]).path("gemini"))
    }

    func testOneFolderOfAnyNameNewestNameFirst() throws {
        // nvm's node versions: a real folder, because the names are read from the disk.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-control-agents-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let newest = folder.appendingPathComponent(".nvm/versions/node/v26.1.0/bin"), older = folder.appendingPathComponent(".nvm/versions/node/v20.0.0/bin")
        try FileManager.default.createDirectory(at: newest, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: older, withIntermediateDirectories: true)
        var there: Set<String> = []
        let real = MemoTidyAgents(home: folder, isExecutable: { there.contains($0) }, skillState: { _ in "installed" }, dsctl: "/x/dsctl")
        XCTAssertNil(real.path("claude"))
        there = [older.path + "/claude"]
        XCTAssertEqual(real.path("claude"), older.path + "/claude")
        there.insert(newest.path + "/claude")
        XCTAssertEqual(real.path("claude"), newest.path + "/claude")
    }

    func testAProgramTheUserChoseIsStartedAndOneThatIsGoneIsNot() throws {
        let own = "/opt/my tools/claude"
        var subject = agents(commands: [own]); subject.chosen = ["claude": own, "deepseek": "/gone/dsh"]
        XCTAssertTrue(subject.availability("claude").available); XCTAssertEqual(subject.availability("deepseek").reason, "noCommand")
        let launch = try XCTUnwrap(subject.launch("claude", prompt: "x", shell: "/bin/zsh"))
        XCTAssertEqual(launch.environment[AgentPrograms.place], own); XCTAssertTrue(launch.arguments[3].hasSuffix("; \"$DS_CONTROL_AGENT_PROGRAM\" \"$@\""), launch.arguments[3])
        XCTAssertNil(try XCTUnwrap(subject.launch("deepseek", prompt: "x", shell: "/bin/zsh")).environment[AgentPrograms.place])
        XCTAssertEqual(subject.program("claude", at: "/opt/my tools"), own); XCTAssertNil(subject.program("claude", at: "/opt"))
    }

    func testTheAgentStartsThroughTheUsersShellOnItsName() throws {
        let subject = agents()
        let launch = try XCTUnwrap(subject.launch("claude", prompt: "tidy it", shell: "/bin/zsh"))
        XCTAssertEqual(launch.executable, "/bin/zsh")
        XCTAssertEqual(Array(launch.arguments.prefix(3)), ["-l", "-i", "-c"])
        let script = launch.arguments[3]
        XCTAssertFalse(script.contains("exec "), "a shell function named claude (one that sets a proxy) must run")
        XCTAssertTrue(script.hasSuffix("claude \"$@\""), script)
        XCTAssertTrue(script.contains("$DS_CONTROL_DSCTL_DIR"), script)
        XCTAssertEqual(launch.arguments[4], "claude", "$0")
        XCTAssertTrue(launch.arguments.contains("tidy it"))
        XCTAssertTrue(launch.arguments.contains("Bash(dsctl memo *)"))
        XCTAssertTrue(launch.arguments.contains("Bash(\"/Applications/DS Control.app/Contents/MacOS/dsctl\" memo *)"))
        XCTAssertEqual(launch.arguments[launch.arguments.firstIndex(of: "--tools")! + 1], "Bash")
        XCTAssertEqual(launch.arguments[launch.arguments.firstIndex(of: "--permission-mode")! + 1], "dontAsk")
        XCTAssertEqual(launch.environment["DSCTL_AGENT"], "claude" + CLIMemoTidy.jobSuffix)
        XCTAssertEqual(launch.environment["DS_CONTROL_DSCTL_DIR"], "/Applications/DS Control.app/Contents/MacOS")
        let withOptions = try XCTUnwrap(subject.launch("claude", prompt: "tidy it", model: "haiku", effort: "low", shell: "/bin/zsh"))
        XCTAssertEqual(withOptions.arguments[withOptions.arguments.firstIndex(of: "--model")! + 1], "haiku")
        XCTAssertEqual(withOptions.arguments[withOptions.arguments.firstIndex(of: "--effort")! + 1], "low")
        XCTAssertNil(agents(dsctl: nil).launch("claude", prompt: "x", shell: "/bin/zsh"))
        XCTAssertNil(subject.launch("gemini", prompt: "x", shell: "/bin/zsh"))
    }

    /// On Windows the job runs outside Codex's sandbox, for that run only, and still names itself to `dsctl`.
    func testCodexOutsideItsSandboxIsSaidForThisRunOnly() {
        let words = MemoTidyAgents.codexArguments("tidy it", model: nil, effort: "low", sandboxed: false)
        XCTAssertEqual(words, ["exec", "--skip-git-repo-check", "--ephemeral", "--sandbox", "danger-full-access",
                               "-c", "shell_environment_policy.set.DSCTL_AGENT=\"codex\(CLIMemoTidy.jobSuffix)\"",
                               "-c", "model_reasoning_effort=\"low\"", "tidy it"])
    }

    /// Codex runs its commands in its sandbox: the job's profile lets them reach DS Control's socket and nothing else,
    /// and gives them `DSCTL_AGENT`, which Codex would not pass on.
    func testCodexGetsAProfileThatReachesOnlyTheApp() throws {
        let launch = try XCTUnwrap(agents().launch("codex", prompt: "tidy it", shell: "/bin/zsh"))
        XCTAssertTrue(launch.arguments[3].hasSuffix("codex \"$@\""))
        let words = Array(launch.arguments.dropFirst(5))
        XCTAssertEqual(Array(words.prefix(3)), ["exec", "--skip-git-repo-check", "--ephemeral"])
        XCTAssertEqual(words.last, "tidy it")
        XCTAssertFalse(words.contains("--sandbox"), "--sandbox would replace the profile")
        let socket = "/Users/x/Library/Application Support/DS Control/dsctl.sock"
        let settings = MemoTidyAgents.codexSettings(socket: socket)
        XCTAssertEqual(settings.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), Array(repeating: "-c", count: settings.count / 2))
        let values = settings.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        XCTAssertEqual(values, ["features.network_proxy=true", "default_permissions=\"ds-control-tidy\"", "permissions.ds-control-tidy.extends=\":workspace\"",
                                "permissions.ds-control-tidy.network.enabled=true",
                                "permissions.ds-control-tidy.network.unix_sockets={\"\(socket)\"=\"allow\"}",
                                "shell_environment_policy.set.DSCTL_AGENT=\"codex\(CLIMemoTidy.jobSuffix)\""])
        XCTAssertTrue(words.contains(MemoTidyAgents.codexSettings()[9]), "the App's own socket")
        XCTAssertEqual(launch.environment["DSCTL_AGENT"], "codex" + CLIMemoTidy.jobSuffix)
        let withModel = try XCTUnwrap(agents().launch("codex", prompt: "tidy it", model: "gpt-6-luna", effort: "low", shell: "/bin/zsh"))
        let modelWords = Array(withModel.arguments.dropFirst(5))
        XCTAssertEqual(modelWords[modelWords.firstIndex(of: "-m")! + 1], "gpt-6-luna")
        XCTAssertTrue(modelWords.contains("model_reasoning_effort=\"low\""))
    }

    func testASocketPathWithQuotesOrBackslashesIsEscapedInTheProfile() {
        // A Windows pipe name or a home folder with a quote in it must not end the setting early.
        let values = MemoTidyAgents.codexSettings(socket: #"C:\Users\a "b"\dsctl.sock"#)
        XCTAssertEqual(values[9], #"permissions.ds-control-tidy.network.unix_sockets={"C:\\Users\\a \"b\"\\dsctl.sock"="allow"}"#)
    }

    func testCodexModelsComeFromItsCacheWhenItIsThere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-control-codex-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var subject = MemoTidyAgents(home: folder, codexHome: folder, skillState: { _ in nil }, dsctl: nil)
        var logged: [String] = []
        subject.log = { logged.append($0) }
        let defaults = CLIMemoTidy.defaultModels(for: "codex")
        XCTAssertEqual(subject.codexModels().models, defaults, "no cache: the built-in list")
        XCTAssertNil(subject.codexModels().warning)

        let file = folder.appendingPathComponent("models_cache.json")
        try Data(#"{"models":[{"slug":"gpt-6","supported_reasoning_levels":["LOW",{"effort":"high"},"bogus"]},{"slug":"gpt-6-luna"},{"slug":"hidden-one","visibility":"hide"},{"slug":"gpt-6"}]}"#.utf8).write(to: file)
        let read = subject.codexModels()
        XCTAssertNil(read.warning)
        XCTAssertEqual(read.models.map(\.id), ["gpt-6-luna", "gpt-6"], "light models first, hidden and repeated ones left out")
        XCTAssertEqual(read.models.last?.efforts, ["low", "high"])
        XCTAssertNil(read.models.first?.efforts)

        try Data(#"{"something":"else"}"#.utf8).write(to: file)
        XCTAssertEqual(subject.codexModels().models, defaults)
        XCTAssertNotNil(subject.codexModels().warning, "a cache that cannot be read is said, not swallowed")
        try Data(#"{"models":[{"slug":"x","visibility":"hide"}]}"#.utf8).write(to: file)
        XCTAssertEqual(subject.codexModels().models, defaults)
        XCTAssertNotNil(subject.codexModels().warning)
        try Data("not json".utf8).write(to: file)
        XCTAssertEqual(subject.codexModels().models, defaults)
        XCTAssertNotNil(subject.codexModels().warning)
        XCTAssertFalse(logged.isEmpty)
    }
}
