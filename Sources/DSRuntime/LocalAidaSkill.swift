import DSBase
import DSConfig
import Foundation

/// AIDA on a side-by-side build. The installed release owns the shared Skill.
/// A different build path or language gets a different workspace, never an
/// overwrite. Only the Mac composition root supplies the exclusive file system.
package final class LocalAidaSkill {
    package static let workspaceKey = "DS_CONTROL_AIDA_WORKSPACE"
    private static let name = "ds-control-local"
    private static let documents = ["SKILL.md"] + CLIDocs.modules.map(\.referencePath)
    private let data: URL, contents: URL, version: String
    private let fs: ConfigurationFileSystem
    private let lock = NSLock()
    private var cached: (source: [String: String], ui: String, xbox: Bool, files: [String: String], key: String)?

    package init(data: URL, contents: URL, version: String, exclusiveFiles: ConfigurationFileSystem) {
        self.data = data; self.contents = contents; self.version = version; fs = exclusiveFiles
    }

    package struct Binding {
        package let workspace: URL
        let dsctl: String, socket: String
        var entry: String { workspace.appendingPathComponent(".agents/skills/\(name)/SKILL.md").path }
        // These are instructions, passed as a single argv element, never shell source.
        var instructions: String {
            """
            This turn belongs to DS Control Local. Read the private \(name) Skill at "\(entry)".
            Always run dsctl by its full path "\(dsctl)". Do not use any other copy, shared Skill, or fallback. If unavailable, stop and report it.
            Verify the controller and permission status. On Xbox use the physical names A/B/X/Y for cross/circle/square/triangle, LB/RB/LT/RT for L1/R1/L2/R2, View/Menu for Create/Options, and Share where available for the touchpad button. View + Menu stops control. Do not promise touch or motion sensing, adaptive resistance, a light bar or a built-in microphone on Xbox.
            """
        }
    }

    /// Launch may name only a checked child of this AIDA directory. The
    /// process environment, the shared Skill home and CODEX_HOME are ignored.
    package static func workingDirectory(in parent: URL, launch: [String: String]) throws -> URL {
        guard let key = launch[workspaceKey] else { return parent }
        guard key.hasPrefix("codex-"), key.count == 70, key.dropFirst(6).allSatisfy(\.isHexDigit)
        else { throw CocoaError(.fileReadNoPermission) }
        let folder = parent.appendingPathComponent(key, isDirectory: true)
        guard try Files.facts(folder.path)?.kind == .folder, Files.isPrivate(folder.path)
        else { throw CocoaError(.fileReadNoPermission) }
        return folder
    }

    /// Called on explicit AIDA use and again immediately before every turn,
    /// including resume. A partial or changed copy is never a usable Skill.
    package func binding(for dsctl: String, prepare: Bool = true) -> Binding? {
        lock.lock(); defer { lock.unlock() }
        do {
            guard !version.isEmpty, dsctl == contents.appendingPathComponent("MacOS/dsctl").path,
                  [dsctl, data.path].allSatisfy({ $0.rangeOfCharacter(from: .controlCharacters) == nil &&
                      $0.rangeOfCharacter(from: CharacterSet(charactersIn: "\"\\$`")) == nil }) else { return nil }
            _ = try fs.folder(contents.appendingPathComponent("MacOS").path, create: false)
            guard try Files.facts(dsctl)?.kind == .file, FileManager.default.isExecutableFile(atPath: dsctl) else { return nil }
            let (files, key) = try render(dsctl)
            _ = try fs.folder(data.path, create: false)
            let parent = data.appendingPathComponent("aida", isDirectory: true)
            let directory = try fs.folder(parent.path, create: prepare)
            // The normal AIDA runner truncates its last output on the next turn.
            // Reject links and shared files before handing it a local launch.
            if try directory.stamp("last.log", most: Int.max) != nil {
                let log = parent.appendingPathComponent("last.log").path
                guard Files.isPrivate(log), try FileManager.default.attributesOfItem(atPath: log)[.referenceCount] as? Int == 1
                else { return nil }
            }
            let work = parent.appendingPathComponent(key, isDirectory: true)
            if try Files.facts(work.path) == nil {
                guard prepare else { return nil }
                let stage = parent.appendingPathComponent(".prepare-" + UUID().uuidString, isDirectory: true)
                let anchor = try fs.folder(stage.path, create: true)
                defer {
                    if (try? Files.facts(stage.path))?.identity == anchor.identity {
                        try? FileManager.default.removeItem(at: stage)
                    }
                }
                try check(files, in: stage, writing: true)
                guard directory.rename(stage.lastPathComponent, to: key) else { return nil }
            }
            try check(files, in: work, writing: false)
            return .init(workspace: work, dsctl: dsctl, socket: data.appendingPathComponent("dsctl.sock").path)
        } catch { return nil }
    }

    private func render(_ dsctl: String) throws -> ([String: String], String) {
        var source = [String: String]()
        for file in Self.documents {
            let names = ["Resources", "agent-skill", ToolSkill.name] + file.split(separator: "/").map(String.init)
            let bytes = try Files.contents(in: contents.path, at: names, most: 1_048_576)
            guard let text = String(data: bytes, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw CocoaError(.fileReadCorruptFile) }
            source[file] = text
        }
        let ui = L10n.appLanguage, xbox = L10n.xboxLayout
        if let cached, cached.source == source, cached.ui == ui, cached.xbox == xbox { return (cached.files, cached.key) }
        guard let top = source["SKILL.md"], top.hasPrefix("---\nname: ds-control\n"),
              top.contains(ToolSkill.marker), top.contains("{{dsctl}}"), top.contains("{{version}}") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var local = top.replacingOccurrences(of: "\nname: ds-control\n", with: "\nname: \(Self.name)\n")
            .replacingOccurrences(of: "Accessibility is already granted", with: "check Accessibility before attempting input")
            .replacingOccurrences(of: "DualSense controller", with: "connected controller")
        if xbox {
            let face = ["cross", "circle", "triangle", "square"].compactMap { PadKeys.symbols[$0] }.joined(separator: " ")
            local = local.replacingOccurrences(of: face + ", L1 R1 L2 R2, the left / right stick, the touchpad, PS.",
                                               with: "A B X Y, LB RB LT RT, the left and right sticks, View, Menu and Share where available.")
                .replacingOccurrences(of: "Reach (L1 twice)", with: "Reach (LB twice)")
                .replacingOccurrences(of: "Pad Lock (R3 → R2)", with: "Pad Lock (RS → RT)")
        }
        var templates = source
        templates["SKILL.md"] = local
        if xbox {
            // The guide's confirmation mapping can be swapped. Describe the
            // current roles instead of giving an unconditional button name.
            let confirm = PadKeys.symbol(for: .confirm, swapConfirm: false)
            let back = PadKeys.symbol(for: .back, swapConfirm: false)
            templates["references/pick.md"] = templates["references/pick.md"]?
                .replacingOccurrences(of: "DualSense controller", with: "Xbox controller")
                .replacingOccurrences(of: confirm, with: "the displayed confirm button")
                .replacingOccurrences(of: back, with: "the displayed back button")
            templates["references/wheels.md"] = templates["references/wheels.md"]?
                .replacingOccurrences(of: "L2 + R2", with: "LT + RT")
        }
        let rendered = templates.mapValues { ToolSkill.render($0, version: version, dsctl: dsctl, ui: ui) }
        let key = "codex-" + JSONValue.canonicalHash(rendered)
        cached = (source, ui, xbox, rendered, key)
        return (rendered, key)
    }

    /// All documents and directory entries are checked, not just the marker.
    /// Only a freshly created staging directory may receive writes.
    private func check(_ files: [String: String], in work: URL, writing: Bool) throws {
        let skill = ".agents/skills/" + Self.name
        let tree: [(String, [String])] = [
            ("", [".agents"]), (".agents", ["skills"]), (".agents/skills", [Self.name]),
            (skill, ["SKILL.md", "references"]), (skill + "/references", CLIDocs.modules.map { $0.id + ".md" })
        ]
        for (path, entries) in tree {
            let url = path.isEmpty ? work : work.appendingPathComponent(path, isDirectory: true)
            let folder = try fs.folder(url.path, create: writing)
            guard Files.isPrivate(url.path) else { throw CocoaError(.fileReadNoPermission) }
            if !writing {
                let found = try FileManager.default.contentsOfDirectory(atPath: url.path)
                guard Set(found) == Set(entries) else { throw CocoaError(.fileReadCorruptFile) }
            }
            for name in entries where name.hasSuffix(".md") {
                let file = path == skill ? name : "references/" + name
                guard let expected = files[file] else { throw CocoaError(.fileReadCorruptFile) }
                let bytes = Data(expected.utf8)
                if writing {
                    let staged = try folder.stage(bytes)
                    guard folder.rename(staged, to: name) else { throw CocoaError(.fileWriteFileExists) }
                }
                guard Files.isPrivate(url.appendingPathComponent(name).path),
                      try folder.read(name, most: bytes.count)?.1 == bytes else { throw CocoaError(.fileReadCorruptFile) }
            }
        }
    }
}
