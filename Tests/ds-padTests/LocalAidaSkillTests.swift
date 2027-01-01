import DSBase
import DSConfig
import DSRuntime
import XCTest
@testable import ds_pad

/// Synthetic homes, chat directories and launch descriptions. Never start a
/// shell or a real Agent, read a user Skill or rely on a login.
final class LocalAidaSkillTests: XCTestCase {
    private var root: URL!, data: URL!, home: URL!, contents: URL!, source: URL!
    private var dsctl: String!, skill: LocalAidaSkill!, agents: MemoTidyAgents!
    private var work: URL { data.appendingPathComponent("aida") }
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("Private AIDA " + UUID().uuidString)
        try Files.makePrivateFolder(root.path)
        home = root.appendingPathComponent("home")
        data = home.appendingPathComponent("Library/Application Support/DS Control Local")
        contents = root.appendingPathComponent("DS Control.app/Contents")
        source = contents.appendingPathComponent("Resources/agent-skill/ds-control")
        for folder in [data!, contents.appendingPathComponent("MacOS"), source.appendingPathComponent("references")] {
            try Files.makePrivateFolder(folder.path)
        }
        dsctl = contents.appendingPathComponent("MacOS/dsctl").path
        try Files.writeProgram(Data("inert fixture".utf8), to: dsctl)
        let top = "---\nname: ds-control\nmetadata:\n  installedBy: DS Control\n  dsControlVersion: {{version}}\n---\n\"{{dsctl}}\"\n"
        try Files.writePrivate(Data(top.utf8), to: source.appendingPathComponent("SKILL.md").path)
        for module in CLIDocs.modules {
            try Files.writePrivate(Data(module.id.utf8), to: source.appendingPathComponent(module.referencePath).path)
        }
        skill = makeSkill("1.0.0")
        let command = home.appendingPathComponent(".local/bin/codex").path
        agents = MemoTidyAgents(home: home, isExecutable: { $0 == command }, skillState: { _ in nil }, dsctl: dsctl)
        agents.chosen = [:]
        agents.localAidaSkill = skill
    }

    override func tearDownWithError() throws {
        if let root { try fm.removeItem(at: root) }
    }

    private func makeSkill(_ version: String) -> LocalAidaSkill {
        MacAida.isolatedSkill(data: data, contents: contents, version: version, files: .init(trusting: root.path))
    }
    private func launch(_ thread: String? = nil, id: String = "codex")
        -> (executable: String, arguments: [String], environment: [String: String])? {
        agents.aida(id, text: "hello", front: "Editor", thread: thread, shell: "/bin/zsh")
    }
    private func workspace() throws -> URL {
        try LocalAidaSkill.workingDirectory(in: work, launch: XCTUnwrap(launch()).environment)
    }
    private func privateFolder() throws -> URL {
        try workspace().appendingPathComponent(".agents/skills/ds-control-local")
    }
    private func reason() -> String? { agents.aidaAgents.first(where: { $0.id == "codex" })?.reason }

    /// In CI, render the actual templates from this checkout. Set
    /// DS_CONTROL_TEST_LOCAL_APP to the built .app to check the packaged files,
    /// executable path and production directory checks in place, read-only.
    func testXboxTemplatesAndBundledHelperOnFirstTurnAndResume() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let scratch = repo.appendingPathComponent(".build/Private AIDA " + UUID().uuidString)
        var created = false
        defer { if created { try? fm.removeItem(at: scratch) } }
        let version: String
        if let path = ProcessInfo.processInfo.environment["DS_CONTROL_TEST_LOCAL_APP"] {
            contents = URL(fileURLWithPath: path).appendingPathComponent("Contents")
            let fs = ConfigurationFileSystem()
            _ = try fs.folder(contents.path, create: false)
            let plist = try Files.contents(in: contents.path, at: ["Info.plist"], most: 1_048_576)
            let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
            XCTAssertEqual(info["DSControlLocalBuild"] as? Bool, true)
            version = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
            dsctl = contents.appendingPathComponent("MacOS/dsctl").path
            XCTAssertTrue(fm.isExecutableFile(atPath: dsctl))
            // The production filesystem rejects /tmp symlinks and writable
            // ancestors. Use a new private directory beside the test build.
            _ = try fs.folder(scratch.deletingLastPathComponent().path, create: false)
            try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            created = true
            data = scratch.appendingPathComponent("Library/Application Support/DS Control Local")
            try Files.makePrivateFolder(data.path)
            agents.localAidaSkill = MacAida.isolatedSkill(data: data, contents: contents, version: version)
            agents.dsctl = dsctl
        } else {
            version = "1.0.0"
            try fm.removeItem(at: source)
            try fm.copyItem(at: repo.appendingPathComponent("agent-skill/ds-control"), to: source)
        }
        let original = L10n.xboxLayout
        L10n.xboxLayout = true
        defer { L10n.xboxLayout = original }
        XCTAssertEqual(agents.usableIDs, ["codex"])
        let folder = try privateFolder()
        let entry = folder.appendingPathComponent("SKILL.md")
        let top = try String(contentsOf: entry, encoding: .utf8)
        XCTAssertTrue(top.contains("name: ds-control-local"))
        XCTAssertTrue(top.contains("dsControlVersion: \"\(version)\""))
        XCTAssertTrue(top.contains("\"\(dsctl!)\" <command>"))
        XCTAssertTrue(top.contains("A B X Y, LB RB LT RT"))
        XCTAssertFalse(top.contains("Accessibility is already granted"))
        XCTAssertFalse(top.contains("DualSense controller"))
        for file in ["SKILL.md"] + CLIDocs.modules.map(\.referencePath) {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.isEmpty, file)
            XCTAssertFalse(text.contains("{{"), file)
            if file == "references/pick.md" {
                XCTAssertTrue(text.contains("the displayed confirm button"))
                XCTAssertTrue(text.contains("the displayed back button"))
                XCTAssertFalse(text.contains("DualSense controller"))
            }
        }
        for thread: String? in [nil, "T"] {
            let turn = try XCTUnwrap(launch(thread))
            XCTAssertEqual(turn.environment["DS_CONTROL_DSCTL_DIR"], contents.appendingPathComponent("MacOS").path)
            let prompt = try XCTUnwrap(turn.arguments.last)
            XCTAssertTrue(prompt.contains(dsctl))
            XCTAssertTrue(prompt.contains(entry.path))
            XCTAssertEqual(try LocalAidaSkill.workingDirectory(in: work, launch: turn.environment), try workspace())
        }
        XCTAssertEqual(agents.availability("codex").reason, "noSkill")
    }

    func testOnlyUserTriggeredAidaPreparesVerifiedCodexSkill() throws {
        XCTAssertTrue(agents.guideAgentIDs.isEmpty)
        XCTAssertEqual(agents.availability("codex").reason, "noSkill")
        XCTAssertFalse(fm.fileExists(atPath: work.path))
        XCTAssertEqual(agents.usableIDs, ["codex"])
        XCTAssertEqual(agents.guideAgentIDs, ["codex"])
        XCTAssertEqual(agents.availability("codex").reason, "noSkill")
        XCTAssertFalse(agents.all.contains(where: \.available))
        let folder = try privateFolder()
        XCTAssertTrue(folder.path.hasPrefix(work.path + "/codex-"))
        XCTAssertTrue(Files.isPrivate(folder.path))
        let top = try String(contentsOf: folder.appendingPathComponent("SKILL.md"), encoding: .utf8)
        XCTAssertTrue(top.contains("name: ds-control-local"))
        XCTAssertTrue(top.contains(dsctl))
        XCTAssertTrue(top.contains("1.0.0"))
        XCTAssertFalse(top.contains("{{"))
        for module in CLIDocs.modules {
            let file = folder.appendingPathComponent(module.referencePath)
            XCTAssertTrue(Files.isPrivate(file.path))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), module.id)
        }
        for other in [home.appendingPathComponent(".agents"), home.appendingPathComponent(".claude"),
                      home.appendingPathComponent(".codex"), data.appendingPathComponent("memo-tidy")] {
            XCTAssertFalse(fm.fileExists(atPath: other.path))
        }
    }

    func testFirstAndResumedTurnsPinLocalPathsAndKeepSandbox() throws {
        let folder = try privateFolder(), expectedWork = try workspace()
        let socket = data.appendingPathComponent("dsctl.sock").path
        for thread: String? in [nil, "T"] {
            let run = try XCTUnwrap(launch(thread)), prompt = try XCTUnwrap(run.arguments.last)
            XCTAssertEqual(run.environment["DSCTL_AGENT"], "codex-aida")
            XCTAssertNil(run.environment["CODEX_HOME"])
            XCTAssertNil(run.environment["HOME"])
            XCTAssertTrue(prompt.contains(folder.appendingPathComponent("SKILL.md").path))
            XCTAssertTrue(prompt.contains(dsctl))
            XCTAssertTrue(prompt.contains("View + Menu"))
            XCTAssertFalse(prompt.contains("Run it by its plain name"))
            XCTAssertEqual(run.arguments.contains("resume"), thread != nil)
            XCTAssertFalse(run.arguments.contains("--ephemeral"))
            XCTAssertFalse(run.arguments.contains(where: { $0.contains("danger-full-access") }))
            XCTAssertTrue(run.arguments.contains("permissions.ds-control-aida.extends=\":workspace\""))
            XCTAssertTrue(run.arguments.contains("permissions.ds-control-aida.network.unix_sockets={\"\(socket)\"=\"allow\"}"))
            XCTAssertTrue(run.arguments.contains("shell_environment_policy.set.DS_CONTROL_TOOL_SOCKET=\"\(socket)\""))
            XCTAssertEqual(try LocalAidaSkill.workingDirectory(in: work, launch: run.environment), expectedWork)
        }
        XCTAssertThrowsError(try LocalAidaSkill.workingDirectory(in: work, launch: [LocalAidaSkill.workspaceKey: "../shared"]))
        XCTAssertEqual(try LocalAidaSkill.workingDirectory(in: work, launch: [:]), work)
    }

    func testNoFallbackToOtherAgentOrUnverifiedExecutable() {
        agents.isExecutable = { _ in true }
        XCTAssertEqual(agents.usableIDs, ["codex"])
        for id in ["claude", "deepseek", "zcode"] { XCTAssertNil(launch(id: id)) }
        agents.closed = ["codex"]
        XCTAssertNil(launch("T")); XCTAssertEqual(reason(), "sandbox")
        agents.closed = []
        agents.isExecutable = { _ in false }
        XCTAssertNil(launch("T")); XCTAssertEqual(reason(), "noCommand")
        agents.isExecutable = { _ in true }
        agents.dsctl = root.appendingPathComponent("foreign").path
        XCTAssertNil(launch("T")); XCTAssertEqual(reason(), "noSkill")
    }

    func testChangedCopyBlocksResumeWithoutOverwriting() throws {
        let folder = try privateFolder()
        let target = folder.appendingPathComponent("references/memo.md")
        let foreign = Data("different content".utf8)
        try Files.writePrivate(foreign, to: target.path)
        XCTAssertEqual(reason(), "noSkill")
        XCTAssertNil(launch("T"))
        XCTAssertEqual(try Data(contentsOf: target), foreign)
        agents.localAidaSkill = makeSkill("1.0.1")
        XCTAssertNotEqual(try privateFolder(), folder)
        XCTAssertEqual(try Data(contentsOf: target), foreign)
    }

    func testMissingSourceAndExtraPrivateReferenceAreRefused() throws {
        let folder = try privateFolder()
        let file = folder.appendingPathComponent("references/unexpected.md")
        try Files.writePrivate(Data("foreign".utf8), to: file.path)
        XCTAssertNil(launch("T"))
        XCTAssertTrue(fm.fileExists(atPath: file.path))
        try fm.removeItem(at: file)
        XCTAssertNotNil(launch())
        try fm.removeItem(at: source.appendingPathComponent("references/keys.md"))
        XCTAssertNil(launch("T"))
        XCTAssertEqual(reason(), "noSkill")
    }

    func testLinksNeverBecomeTheWorkspaceOrASkillFile() throws {
        let foreign = root.appendingPathComponent("foreign")
        try Files.makePrivateFolder(foreign.path)
        try fm.createSymbolicLink(at: work, withDestinationURL: foreign)
        XCTAssertNil(launch())
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: foreign.path), [])
        try fm.removeItem(at: work)
        let file = try privateFolder().appendingPathComponent("references/keys.md")
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: source.appendingPathComponent("references/keys.md"))
        XCTAssertNil(launch("T"))
        XCTAssertEqual(try Files.facts(file.path)?.kind, .link)
    }

    func testRejectsLinkedOutputAndAllowsPrivateLogOnResume() throws {
        let log = work.appendingPathComponent("last.log")
        let foreign = root.appendingPathComponent("foreign.log")
        let bytes = Data("foreign".utf8)
        try Files.writePrivate(bytes, to: foreign.path)
        XCTAssertNotNil(launch())
        try fm.createSymbolicLink(at: log, withDestinationURL: foreign)
        XCTAssertNil(launch("T"))
        try fm.removeItem(at: log)
        try fm.linkItem(at: foreign, to: log)
        XCTAssertNil(launch("T"))
        try fm.removeItem(at: log)
        try Files.writePrivate(Data(), to: log.path)
        XCTAssertNotNil(launch("T"))
        XCTAssertEqual(try Data(contentsOf: foreign), bytes)
    }
}
