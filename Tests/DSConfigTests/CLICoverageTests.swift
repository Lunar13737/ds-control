import XCTest
@testable import DSConfig

/// AC-COVER B0: every field the reader accepts — in `config.json` and `local.json`, at every depth — has a row in
/// `CLIAttributes` saying who writes it, and every row names something that exists. Walked from the reader itself
/// (`Configuration.keyObserver`) on a configuration with every block written in full, an app with every section and
/// every section of `local.json`, so a field added anywhere fails here until it is given an owner.
final class CLICoverageTests: XCTestCase {
    /// What waits for a later step on 2026-11-30. Steps take rows out; nothing comes back in.
    static let frozenPending: Set<String> = [
        "apps.*.returnGuard", "apps.*.wheels", "slashText", "atText", "returnGuard", "handBack", "wheel", "wheels",
        "haptics.bindings", "haptics.appBindings", "haptics.cues", "haptics.events", "haptics.materials",
        "triggerEffects.global", "triggerEffects.apps", "triggerEffects.library", "triggerUses", "light", "reminders",
        "local.memo.folder", "local.memo.repositories", "local.microphone.fallback", "local.handoff.edge", "local.handoff.host",
        "parameters.standReminderMinutes", "parameters.waterReminderMinutes", "parameters.workdayStart", "parameters.workdayEnd",
        "parameters.reminderVolume",
    ]

    /// A configuration with every block written in full and the top-level parts the shipped one leaves out.
    static func everything() throws -> [String: Any] {
        var root = Configuration.shipped.fileObject
        for block in Configuration.blocks { root[block.key] = block.write(Configuration.shipped, nil) }
        let perApp = try XCTUnwrap(Configuration.parameterSpecs.first { !$0.globalOnly })
        let value = try XCTUnwrap(ConfigDocument(Configuration.shipped).value(at: ["parameters", perApp.name]) ?? Configuration.shipped.parameters.numbers[perApp.name])
        root["slashText"] = "/"; root["atText"] = "@"; root["returnGuard"] = "paste"
        root["handBack"] = ["com.example.game": true]
        root["wheel"] = [String: Any]()
        root["triggers"] = ["double:square": "selectAll"]
        root["editedAt"] = ["base.cross": 1_800_000_000]
        root["trash"] = ["double:circle": ["action": "copy"]]
        root["apps"] = ["com.example.app": ["base": ["cross": "copy"], "macro": ["cross": "paste"], "triggers": ["double:square": "selectAll"],
                                            "returnGuard": "paste", "parameters": [perApp.name: value], "wheels": [String: Any](), "enabled": false]]
        return root
    }
    static let local: [String: Any] = [
        "schemaVersion": 1, "cards": ["trash": [String: Any](), "editedAt": [String: Any]()],
        "memo": ["folder": "~/Notes", "repositories": [["id": "a", "kind": "github", "host": "github.com", "path": "owner/repo"]],
                 "tidy": ["enabled": true, "agent": "claude", "model": "haiku", "effort": "low", "instructions": "保留口语"]],
        "microphone": ["fallback": "MacBook Pro Microphone"], "handoff": ["edge": "left", "host": "other.local", "computers": ["other.local": ["name": "书房", "symbol": "laptop", "slot": "upRight", "seen": "Mini"]]],
        "aida": ["place": "1,2", "agent": "codex", "options": [String: Any](), "programs": ["deepseek": "F:/DSH/DeepSeek Harness.exe"]],
    ]

    /// Every field the reader was told it may read: (file, path of the field).
    func observed() throws -> [(file: CLIAttributes.File, path: [String])] {
        var seen: [(CLIAttributes.File, String, Set<String>)] = []
        var file = CLIAttributes.File.config
        Configuration.keyObserver = { seen.append((file, $0, $1)) }
        defer { Configuration.keyObserver = nil }
        let config = try Self.everything()
        _ = try Configuration.candidate(try JSONSerialization.data(withJSONObject: config), cli: .init())
        file = .local
        _ = try Configuration.localRoot(try JSONSerialization.data(withJSONObject: Self.local))
        var dotted = Set<String>()
        func keys(_ node: Any) {
            if let o = node as? [String: Any] { for (k, v) in o { if k.contains(".") { dotted.insert(k) }; keys(v) } }
            if let a = node as? [Any] { a.forEach(keys) }
        }
        keys(config); keys(Self.local)
        func pattern(_ raw: String, _ file: CLIAttributes.File) -> [String] {
            var path = raw
            if path.hasPrefix("$") { path.removeFirst(); if path.hasPrefix(".") { path.removeFirst() } }
            if file == .local, path.hasPrefix("local") { path = String(path.dropFirst(5)); if path.hasPrefix(".") { path.removeFirst() } }
            for key in dotted { path = path.replacingOccurrences(of: key, with: key.replacingOccurrences(of: ".", with: "\u{1}")) }
            path = path.replacingOccurrences(of: #"\[\d+\]"#, with: ".[]", options: .regularExpression)
            return path.split(separator: ".").map { part in
                let name = part.replacingOccurrences(of: "\u{1}", with: ".")
                return Int(name) != nil ? "[]" : name
            }
        }
        var out: [(file: CLIAttributes.File, path: [String])] = seen.flatMap { file, path, keys in
            keys.sorted().map { (file, pattern(path, file) + [$0]) }
        }
        // `local.json`'s sections are read by name, not as an object of known fields.
        out += Configuration.localSections.keys.sorted().map { (.local, [$0]) }
        return out
    }

    func testEveryFieldHasAnOwner() throws {
        let fields = try observed()
        XCTAssertGreaterThan(fields.count, 150, "the walk reached the blocks")
        var missing: [String] = []
        for field in fields where CLIAttributes.owner(of: field.path, in: field.file) == nil {
            // An object on the way to rows below it (`haptics.voicing`): its own fields are walked too.
            let between = CLIAttributes.rows.contains { row in
                row.file == field.file && row.pattern.count > field.path.count && zip(field.path, row.pattern).allSatisfy { $1 == "*" || $0 == $1 }
            }
            if !between { missing.append((field.file == .local ? "local." : "") + field.path.joined(separator: ".")) }
        }
        XCTAssertEqual(missing, [], "give each a row in CLIAttributes.rows: a command, the user's, DS Control's own, or the step that takes it")
    }

    func testEveryRowNamesAField() throws {
        let fields = try observed()
        let unused = CLIAttributes.rows.filter { row in !fields.contains { $0.file == row.file && CLIAttributes.matches(row.pattern, prefixOf: $0.path) } }
        XCTAssertEqual(unused.map(\.dotted), [], "a row for a field the reader does not have")
        let patterns = CLIAttributes.rows.map(\.dotted)
        XCTAssertEqual(Set(patterns).count, patterns.count, "one row per field")
    }

    func testPendingOnlyShrinks() {
        let pending = Set(CLIAttributes.rows.filter { if case .pending = $0.owner { return true }; return false }.map(\.dotted))
        XCTAssertEqual(pending.subtracting(Self.frozenPending), [], "a field no step had taken on 2026-11-30 cannot be put off now")
        XCTAssertTrue(CLISettings.pending.isSubset(of: Self.frozenPending))
    }

    func testOwnersExist() {
        for row in CLIAttributes.rows {
            switch row.owner {
            case .human(let name): XCTAssertNotNil(CLIHumanOnly.row(name), "\(row.dotted): \(name) is in CLIHumanOnly.rows")
            case .setting(let name): XCTAssertNotNil(CLISettings.setting(name), row.dotted)
            case .commands(let names):
                for name in names {
                    let words = name.split(separator: " ").map(String.init).filter { !$0.hasPrefix("--") }
                    XCTAssertEqual(CLICommands.find(words[0], Array(words.dropFirst()))?.name, words.joined(separator: " "), "\(row.dotted): \(name)")
                }
            case .replaced(let field): XCTAssertTrue(CLIAttributes.rows.contains { $0.dotted == field && $0.owner != row.owner }, "\(row.dotted): \(field) has a row")
            case .kept, .pending: break
            }
        }
        for name in Configuration.localSections.keys { XCTAssertTrue(CLIAttributes.rows.contains { $0.file == .local && $0.pattern.first == name }, name) }
    }
}

/// AC-COVER B0: the engine's table is the one place commands are: every one is listed by `help`, takes only options
/// the parser knows, has one name, and is called at least once here with an answer that is not "written wrong".
final class CLICommandTableTests: XCTestCase {
    /// One call of every command (an `apply` file is given by the test).
    static let samples: [String: String] = [
        "": "", "help": "help bind", "keys": "keys", "key": "key cross", "free": "free", "bind": "bind l1+cross keys cmd+t --check",
        "unbind": "unbind triangle --check", "apps": "apps", "actions": "actions tab", "macros": "macros", "keyboard": "keyboard",
        "macro": "macro paste", "macro add": "macro add keys cmd+shift+t --name reopen --check",
        "macro rename": "macro rename paste --name x --check", "macro remove": "macro remove paste --check",
        "settings": "settings haptics", "set": "set haptic-strength 50% --check", "history": "history", "usage": "usage",
        "undo": "undo 1 --check", "human-only": "human-only", "skill": "skill", "apply": "apply f --check",
        "feel": "feel cross click --check", "try feel": "try feel cross", "trigger rest": "trigger rest l2 off --check",
        "cues": "cues tick", "cue": "cue tick", "cue export": "cue export confirm", "materials": "materials", "material": "material rubber",
        "try cue": "try cue tick", "cue add": "cue add my-tick --like tick --check", "cue set": "cue set my-tap amp 0:0 4ms:1 --check",
        "cue change": "cue change my-tap softer --check", "cue rename": "cue rename my-tap my-knock --check",
        "cue remove": "cue remove my-tap --check", "material add": "material add soft-wood --like wood --check",
        "material set": "material set wood decay 0.1 --check", "material remove": "material remove wood --check",
        "events": "events wheel", "event": "event wheel-pick", "try event": "try event wheel-pick",
        "event set": "event set wheel-pick click --check", "trigger effects": "trigger effects wall",
        "trigger effect": "trigger effect confirm-wall", "trigger effect export": "trigger effect export confirm-wall",
        "trigger uses": "trigger uses", "try trigger": "try trigger confirm-wall r2 --for 2s",
        "trigger effect add": "trigger effect add my-wall feedback strength 6 --check",
        "trigger effect set": "trigger effect set my-wall strength 6 --check", "trigger effect change": "trigger effect change my-wall firmer --check",
        "trigger effect rename": "trigger effect rename my-wall hard-wall --check", "trigger effect remove": "trigger effect remove my-wall --check",
        "trigger use": "trigger use press-confirm light-feedback --check",
        "alarms": "alarms", "alarm": "alarm stand", "alarm add": "alarm add at 08:00 --name x --check",
        "alarm set": "alarm set stand days weekdays --check", "alarm on": "alarm on stand --check", "alarm off": "alarm off stand --check",
        "alarm remove": "alarm remove stand --check", "alarm timer": "alarm timer stand start", "try alarm": "try alarm stand",
        "voices": "voices", "voice import": "voice import a.wav", "voice rename": "voice rename a b", "voice remove": "voice remove a",
        "try voice": "try voice builtin:stand",
        "light": "light normal", "light apps": "light apps", "light set": "light set normal colour red --check",
        "light change": "light change normal slower --check", "light order": "light order low-battery above listening --check",
        "light agent": "light agent done listening --check", "try light": "try light agent-done --for 2s",
        "wheels": "wheels", "wheel": "wheel main", "wheel put": "wheel put main next action copy --check",
        "wheel clear": "wheel clear main up --check", "wheel move": "wheel move main up down --check",
        "wheel icon": "wheel icon main up icon.png", "wheel symbols": "wheel symbols clip", "wheel set": "wheel set main places 8 --check",
        "wheel add": "wheel add tools --check", "wheel remove": "wheel remove tools --check",
        "handoff": "handoff", "handoff edge": "handoff edge left --check", "handoff host": "handoff host 192.168.1.20 --check",
        "handoff computer": "handoff computer Mini --name 书房 --check",
        "handoff reconnect": "handoff reconnect", "microphones": "microphones", "web": "web",
        "agent": "agent", "pick": "pick", "pick list": "pick list", "pick show": "pick show 1:0", "pick read": "pick read", "pick target": "pick target", "pick fill": "pick fill hello", "pick insert": "pick insert hello",
        "pick scroll": "pick scroll down", "pick cancel": "pick cancel",
        "pick keys": "pick keys cmd+a", "pick type": "pick type hello", "pick clipboard": "pick clipboard",
        "keyboard open": "keyboard open", "keyboard close": "keyboard close", "keyboard lang": "keyboard lang", "keyboard type": "keyboard type hello", "keyboard page": "keyboard page emoji", "keyboard move": "keyboard move left", "keyboard size": "keyboard size 120",
        "set mic-fallback": "set mic-fallback none --check", "hand-back": "hand-back",
        "profile on": "profile on com.google.Chrome --check", "profile off": "profile off com.google.Chrome --check",
        "hand-back set": "hand-back set com.valvesoftware.steam keep --check", "set return-guard": "set return-guard action new-line --check",
        "memo": "memo", "memo notes": "memo notes 周会", "memo note": "memo note 20261127-210512", "memo tags": "memo tags",
        "memo versions": "memo versions 20261127-210512",
        "memo write": "memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:40.123 --check",
        "memo undo": "memo undo 20261127-210512 --check", "memo restore": "memo restore 20261127-210512 1 --check",
        "memo tag add": "memo tag add 健康 --note 20261127-210512 --check", "memo tag remove": "memo tag remove 健康 --check",
        "memo tag rename": "memo tag rename 工作 职场 --check", "memo raise": "memo raise 20261127-210512 --to team/app",
        "memo remove": "memo remove 20261127-210512 --check", "memo repo add": "memo repo add https://gitlab.example.com/team/app",
        "memo repo remove": "memo repo remove team/app --check", "memo folder": "memo folder /tmp --check",
        "memo tidy": "memo tidy", "memo tidy off": "memo tidy off --check",
        "memo tidy model": "memo tidy model haiku --check", "memo tidy effort": "memo tidy effort low --check",
        "memo tidy instructions": "memo tidy instructions 保留口语 --check",
        "memo tidy retry": "memo tidy retry --check",
        "pick run": "pick run -", "go": "go",
        "theme": "theme", "theme show": "theme show grid", "theme export": "theme export grid", "theme use": "theme use grid --check",
        "theme copy": "theme copy grid night-desk --check", "theme set": "theme set grid alert #ff0000 --check",
        "theme rename": "theme rename grid --name x --check", "theme remove": "theme remove grid --check",
        "theme import": "theme import night-desk dstheme:1/para/12/flat/ffffff-0b1026-0062f2-d4ff2a-ff4b26/夜里的桌子 --check",
        "filter": "filter", "filter export": "filter export",
        "filter add": "filter add comic ink=2 --check", "filter set": "filter set 1 ink 2 --check",
        "filter remove": "filter remove 1 --check", "filter clear": "filter clear --check",
        "filter save": "filter save night --check", "filter use": "filter use night --check", "filter drop": "filter drop night --check",
        "filter import": "filter import night dsfilter:1/real+comic:ink=2/夜里的漫画 --check",
        "doc": "doc",
    ]

    func testEveryCommandHasOneNameAndKnownOptions() {
        let names = CLICommands.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "one row per command")
        let known = Set(CLIArgs.options.map(\.name))
        for command in CLICommands.all {
            XCTAssertTrue(command.options.isSubset(of: known), "\(command.name): \(command.options.subtracting(known))")
            XCTAssertEqual([command.read != nil, command.edit != nil, command.act != nil].filter { $0 }.count, 1, "\(command.name) does one thing")
            XCTAssertTrue(command.usage.hasPrefix("dsctl" + (command.name.isEmpty ? "" : " " + command.name)), command.usage)
            if command.listed { XCTAssertTrue(CLIHelp.commands.contains { $0.name == command.name }, command.name) }
        }
        XCTAssertEqual(Set(CLIArgs.options.map(\.name)).count, CLIArgs.options.count)
    }

    func testEveryCommandIsCalled() {
        XCTAssertEqual(Set(Self.samples.keys), Set(CLICommands.all.map(\.name)), "a sample call for each command")
        // The shipped configuration and one own cue, event, trigger effect and use (B4), so each sample does its work.
        let lab = try! CLICuesTests.lab()
        // `voices` and `voice …` look in `assets/voice/`: an empty one of the test's own.
        let saved = Assets.shared
        Assets.shared = Assets(root: lab.folder)
        defer { Assets.shared = saved }
        for (name, line) in Self.samples {
            let words = try! CLIWords.split(line), args = try! CLIArgs.parse(words)
            XCTAssertEqual(CLICommands.find(args.command, args.words)?.name, name, line)
            let reply = lab.dsctl(line, lines: name == "apply" ? ["bind l1+cross keys cmd+t"] : name == "memo write" ? ["新的正文"] : name == "pick run" ? ["find button Save"] : name == "go" ? ["p \"Save\""] : nil)
            XCTAssertFalse(["USAGE", "NO_COMMAND"].contains(reply.code), "\(line): \(reply.text)")
        }
    }

    /// What only the user changes is refused before any command runs, even one that exists for the rest of its
    /// words (`skill install`, `memo tidy on`, `handoff passphrase …`).
    func testHumanOnlyComesFirst() {
        let lab = CLILab()
        for line in ["skill install", "memo tidy on", "handoff passphrase x", "trigger calibrate", "factory-reset"] {
            XCTAssertEqual(lab.dsctl(line).code, "HUMAN_ONLY", line)
        }
        XCTAssertEqual(lab.writes, 0)
    }

    /// S4 (issue #26): 手感校准 is gone from the app (TASTE-405), so dsctl no longer sends anyone to 「顶栏 › 手感校准」.
    func testNoHumanOnlyRowPointsAtTheRemovedFeelCalibration() {
        XCTAssertFalse(CLIHumanOnly.rows.contains { $0.name == "feel-calibration" })
        XCTAssertNotEqual(CLILab().dsctl("feel calibrate").code, "HUMAN_ONLY")
    }
}
