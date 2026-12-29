import XCTest
@testable import DSConfig

/// AC-TEXT: the engine every `dsctl` call runs (the App's and the offline one), on a configuration and a history in a
/// temporary folder. Writes go through AC-CORE as the App's do; every call is recorded as the App records it.
final class CLILab: CLIHost {
    let folder: URL
    let history: ConfigHistory?
    let transaction: ConfigTransaction
    var current: Configuration
    var canWrite = true
    var running = true, unreachable = false
    var notRead: (file: String, error: String)?
    var humanOnly = ToolHumanOnly.blocks
    var writes = 0
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    /// The calendar `alarm` counts in: UTC, so the clock above is Friday 2027-01-15 08:00.
    static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    var callFolder: URL? { history?.directory }
    var runtime: CLIRuntime {
        var runtime = CLIRuntime(running: running, controller: running ? "bluetooth" : nil, uiLanguage: "zh-Hans", appVersion: "test")
        runtime.unreachable = unreachable
        return runtime
    }

    init(_ start: Configuration = .shipped) {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cli-\(UUID().uuidString)", isDirectory: true)
        let history = ConfigHistory(directory: folder.appendingPathComponent("history"))
        self.history = history
        transaction = ConfigTransaction(history: history)
        current = start
        transaction.now = { [unowned self] in clock }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) {
        let result = transaction.commit(request, current: current) { [self] candidate in current = candidate; writes += 1; return true }
        history?.flush()
        completion(result)
    }
    var skillStale = false
    func skillStatus() -> [String: Any] { ["targets": [[String: Any]](), "agents": [[String: Any]](), "stale": skillStale] }

    /// `dsctl <line>`, split as a shell would.
    @discardableResult
    func dsctl(_ line: String, lines: [String]? = nil, agent: String? = nil) -> CLIReply {
        let request = CLIRequest(words: try! CLIWords.split(line), agent: agent, lines: lines)
        let engine = CLIEngine(host: self)
        engine.humanOnly = humanOnly
        engine.now = { [unowned self] in clock }
        engine.calendar = Self.utc
        var reply: CLIReply?
        engine.run(request) { reply = $0 }
        ToolCalls.append(ToolCalls.line(source: "app", request: request, reply: reply!, ms: 1, now: clock), in: history!.directory)
        clock += 2
        return reply!
    }
}

final class CLITests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    // MARK: Replies

    func testAChangeIsCheckedMadeSaidAndTakenBack() throws {
        let lab = CLILab(), start = lab.current.version
        let check = lab.dsctl("bind l1+cross keys cmd+t --check")
        XCTAssertEqual(check.code, "CHECKED", check.text)
        XCTAssertEqual(check.lines.first, "Would change (nothing changed yet):")
        XCTAssertTrue(check.text.contains("l1+cross"), check.text)
        XCTAssertEqual(lab.writes, 0, "--check writes nothing")

        let bound = lab.dsctl("bind l1+cross keys cmd+t", agent: "Claude Code")
        XCTAssertEqual(bound.code, "OK", bound.text)
        XCTAssertEqual(lab.writes, 1)
        XCTAssertTrue(bound.lines[0].hasPrefix("Changed (version "), bound.text)
        let version = try XCTUnwrap(bound.data["version"] as? String)
        XCTAssertEqual(bound.lines.last, "Undo: dsctl undo " + CLISpell.quoted(version))
        XCTAssertNotNil(bound.version, "the call log gets the version the write made")

        let again = lab.dsctl("bind l1+cross keys cmd+t")
        XCTAssertNotEqual(again.code, "OK", "nothing new: \(again.text)")
        XCTAssertEqual(lab.writes, 1)

        let history = lab.dsctl("history")
        XCTAssertEqual(history.code, "OK")
        XCTAssertTrue(history.text.contains("Claude Code"), "who made it, from the call log: \(history.text)")
        XCTAssertTrue(lab.dsctl("history " + version).text.contains("l1+cross"))

        let undone = lab.dsctl("undo " + version)
        XCTAssertEqual(undone.code, "OK", undone.text)
        XCTAssertEqual(lab.current.version, start, "back to what it was")
        XCTAssertTrue(undone.text.contains("Took back version " + version), undone.text)
    }

    func testARefusedWriteStartsNotChangedAndAReadDoesNot() {
        let lab = CLILab()
        let write = lab.dsctl("bind crss keys cmd+t")
        XCTAssertEqual(write.code, "NO_INPUT")
        XCTAssertTrue(write.lines[0].hasPrefix("Not changed: "), write.text)
        XCTAssertTrue(write.text.contains("cross"), "the nearest spelling: \(write.text)")
        let read = lab.dsctl("key crss")
        XCTAssertEqual(read.code, "NO_INPUT")
        XCTAssertFalse(read.lines[0].hasPrefix("Not changed"), read.text)
        XCTAssertFalse(read.ok)
        let setting = lab.dsctl("set haptic-strenght 50%")
        XCTAssertEqual(setting.code, "NO_SETTING")
        XCTAssertTrue(setting.text.contains("haptic-strength"), setting.text)
        XCTAssertEqual(lab.dsctl("frob").code, "NO_COMMAND")
        XCTAssertEqual(lab.dsctl("plan").code, "NO_COMMAND")
        XCTAssertTrue(lab.dsctl("commit").text.contains("dsctl apply"), "an old command says what replaced it")
        XCTAssertEqual(lab.writes, 0)
    }

    func testOptionsAreCheckedPerCommand() {
        let lab = CLILab()
        let macro = lab.dsctl("macro remove foo --name x")
        XCTAssertEqual(macro.code, "USAGE")
        XCTAssertTrue(macro.lines[0].contains("macro remove"), macro.text)
        XCTAssertTrue(macro.text.contains("dsctl macro remove <macro>"), macro.text)
        XCTAssertEqual(lab.dsctl("keys --replace").code, "USAGE")
        XCTAssertEqual(lab.dsctl("bind l1+cross keys cmd+t --json --check").code, "CHECKED", "--json goes anywhere")
    }

    /// A first double or hold on a button changes how its single press feels there; the reply says how, and L2, R2,
    /// R3 (single press only) are refused for the pattern the caller wrote, not with the validator's rule.
    func testABindSaysWhatItDoesToTheSinglePress() {
        let lab = CLILab()
        let double = lab.dsctl("bind double circle keys cmd+t --check")
        XCTAssertEqual(double.code, "CHECKED", double.text)
        XCTAssertTrue(double.text.contains("circle alone now acts 0.25 s after release"), double.text)
        XCTAssertTrue(double.text.contains("combo-double"), double.text)
        let hold = lab.dsctl("bind hold cross keys cmd+t --check")
        XCTAssertTrue(hold.text.contains("cross alone now acts on release and can't be held down"), hold.text)
        // Options already has a hold (escape): nothing new to say about its press.
        XCTAssertFalse(lab.dsctl("bind hold options keys cmd+t --check").text.contains("alone now acts"))
        for pattern in ["double l2", "hold r3", "l2+cross", "hold r2 then cross"] {
            let fixed = lab.dsctl("bind \(pattern) keys cmd+t --check")
            XCTAssertEqual(fixed.code, "BAD_INPUT", pattern)
            XCTAssertTrue(fixed.lines[0].contains("\(pattern) can't be bound: L2, R2 and R3 take a single press only"), fixed.text)
            XCTAssertTrue(fixed.text.contains("dsctl free"), fixed.text)
        }
        XCTAssertEqual(lab.dsctl("bind hold l2 then cross keys cmd+t --check").code, "CHECKED", "L2 may be held first")
        let file = lab.dsctl("apply changes.txt --app global", lines: ["bind l2 keys cmd+t"])
        XCTAssertEqual(file.code, "USAGE")
        XCTAssertTrue(file.text.contains("write --app on each line"), file.text)
        XCTAssertEqual(lab.writes, 0)
    }

    /// In `dsctl key`, the patterns, the layer and the deeper layers start their texts in one column.
    func testKeyRowsShareOneColumn() {
        let lab = CLILab()
        for input in ["l1", "l2", "r1"] {
            let reply = lab.dsctl("key " + input)
            let block = reply.lines.dropFirst(2).prefix { !$0.isEmpty }.filter { !$0.hasPrefix(" ") && $0.contains("  ") }
            let starts = Set(block.map { line -> Int in
                let head = line.components(separatedBy: "  ")[0]
                return CLIText.width(head) + line.dropFirst(head.count).prefix { $0 == " " }.count
            })
            XCTAssertLessThanOrEqual(starts.count, 1, reply.text)
            print("KEYROWS", input, starts, block.count)
        }
    }

    /// An app bundle with no bundle id is no app a Profile can name; a blank name shows as the file's.
    func testAnAppWithBlankFieldsIsReadSensibly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("apps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func bundle(_ file: String, _ info: [String: String]) throws -> String {
            let contents = folder.appendingPathComponent(file + "/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            XCTAssertTrue(NSDictionary(dictionary: info).write(to: contents.appendingPathComponent("Info.plist"), atomically: true))
            return folder.appendingPathComponent(file).path
        }
        XCTAssertNil(InstalledApps.read(try bundle("Blank.app", ["CFBundleIdentifier": "", "CFBundleName": ""])))
        XCTAssertEqual(InstalledApps.read(try bundle("Tool Studio.app", ["CFBundleIdentifier": "org.example.tool", "CFBundleName": " "]))?.name, "Tool Studio")
        XCTAssertEqual(InstalledApps.read(try bundle("X.app", ["CFBundleIdentifier": "org.example.x", "CFBundleDisplayName": "", "CFBundleName": "Ex"]))?.name, "Ex")
    }

    /// `dsctl apps <word>` counts only the apps it lists (seen live: "1 app · 3 with their own settings").
    func testAppsCountsWhatItLists() {
        let saved = InstalledApps.provider; defer { InstalledApps.provider = saved }
        InstalledApps.provider = { [.init(id: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app"),
                                    .init(id: "com.apple.finder", name: "Finder", path: "/System/Library/CoreServices/Finder.app")] }
        let lab = CLILab()
        XCTAssertEqual(lab.dsctl("bind l2 keys cmd+[ --app Safari").code, "OK")
        XCTAssertEqual(lab.dsctl("apps safari").lines.first, "1 app · 1 with their own settings")
        XCTAssertEqual(lab.dsctl("apps finder").lines.first, "1 app · 0 with their own settings")
    }

    /// Windows knows a program by its path or by its file, and its settings may have either. An Agent names it as the App does.
    func testAnAppOnWindowsIsFoundByAnyOfItsNames() throws {
        let saved = InstalledApps.provider, system = AppRef.readingSystem; defer { InstalledApps.provider = saved; AppRef.readingSystem = system }
        AppRef.readingSystem = .win
        InstalledApps.provider = { [.init(id: #"win:path:C:\Chrome\chrome.exe"#, name: "Google Chrome", path: ""), .init(id: "win:aumid:Pkg_1!App", name: "Packaged", path: "")] }
        let lab = CLILab()
        for name in ["\"Google Chrome\"", "chrome.exe", "Chrome.exe", "win:exe:chrome.exe", #"'C:\Chrome\chrome.exe'"#, "Packaged"] {
            XCTAssertTrue(lab.dsctl("keys zoom --app " + name).ok, name)
        }
        XCTAssertEqual(lab.dsctl("keys --app edge.exe").code, "NO_APP")
        // `open` takes the same names; without this a packaged app needed a script, and that a window (0.6.5).
        XCTAssertEqual(try CLISpell.actionSpec(["open", "packaged"]), .open("win:aumid:Pkg_1!App"))
        XCTAssertEqual(try CLISpell.actionSpec(["open", "Google", "Chrome"]), .open(#"win:path:C:\Chrome\chrome.exe"#))
        XCTAssertEqual(try CLISpell.actionSpec(["open", "wt.exe"]), .open("wt.exe"))
        // What Free Dive starts, and how the program is known once it runs.
        for name in ["google chrome", "chrome.exe", "chrome", "Google"] {
            guard case .one(let app) = InstalledApps.called(name) else { XCTFail(name); continue }
            XCTAssertTrue(app.isCalled(#"win:path:D:\Other\CHROME.EXE"#)); XCTAssertTrue(app.isCalled("win:exe:chrome.exe")); XCTAssertFalse(app.isCalled("win:exe:edge.exe"))
        }
        InstalledApps.provider = { [.init(id: "win:exe:explorer.exe", name: "Files here", path: ""), .init(id: "win:aumid:A!App", name: "Settings", path: ""), .init(id: "win:exe:b.exe", name: "Settings", path: "")] }
        for name in ["File Explorer", "Windows Explorer", "explorer", "explorer.exe"] {
            guard case .one(let app) = InstalledApps.called(name) else { XCTFail(name); continue }
            XCTAssertEqual(app.id, "win:exe:explorer.exe"); XCTAssertTrue(app.isCalled(#"win:path:C:\Windows\explorer.exe"#))
        }
        XCTAssertEqual(InstalledApps.called("settings"), .several(["Settings (win:aumid:A!App)", "Settings (win:exe:b.exe)"]), "told apart by the id")
        XCTAssertEqual(InstalledApps.called("shutdown.exe"), .none, "only what is in the Start menu")
        InstalledApps.provider = { [.init(id: #"win:path:C:\Chrome\chrome.exe"#, name: "Google Chrome", path: "")] }
        // Its settings stand under the file's name: found there, and no second set is begun.
        let kept = try Configuration.candidate(Data(#"{"schemaVersion":2,"apps":{"app:chrome":{"base":{"circle":"copy"}}}}"#.utf8), cli: .init())
        for name in ["Google Chrome", "chrome.exe"] { XCTAssertEqual(try CLISpell.app(name, in: kept).id, "win:exe:chrome.exe", name) }
        XCTAssertEqual(CLISpell.appName("win:exe:chrome.exe"), "Google Chrome")
    }

    /// The same command again (a retry after a timeout) is already so, named shortcuts included; only a different
    /// shortcut under a name that is taken is refused.
    // Issue 32: an app's own settings turned off and on without deleting them.
    func testAProfileIsTurnedOffAndOnAgain() {
        let saved = InstalledApps.provider; defer { InstalledApps.provider = saved }
        InstalledApps.provider = { [.init(id: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")] }
        let lab = CLILab(), chrome = "com.google.Chrome"
        XCTAssertEqual(lab.dsctl("profile off \"Google Chrome\"").code, "NO_PROFILE")
        XCTAssertTrue(lab.dsctl("bind l2 action copy --app \"Google Chrome\"").ok)
        let off = lab.dsctl("profile off \"Google Chrome\"")
        XCTAssertTrue(off.text.contains("Google Chrome  own settings: on → off"), off.text)
        XCTAssertTrue(lab.current.profileOff(chrome)); XCTAssertEqual(lab.current.apps[chrome]?.base["l2"], .copy)
        XCTAssertEqual(lab.dsctl("profile off \"Google Chrome\"").code, "UNCHANGED")
        // Shown as off wherever it is read or changed.
        for line in ["keys --app \"Google Chrome\"", "bind r2 action paste --app \"Google Chrome\""] {
            let text = lab.dsctl(line).text
            XCTAssertTrue(text.contains("Turn it on: dsctl profile on"), text)
        }
        XCTAssertTrue(lab.dsctl("apps chrome").text.contains("turned off"))
        XCTAssertTrue(lab.dsctl("profile on \"Google Chrome\"").ok); XCTAssertFalse(lab.current.profileOff(chrome))
        for word in ["global", "\"DS Control\""] { XCTAssertEqual(lab.dsctl("profile off " + word).code, "BAD_APP") }
    }

    func testTheSameWriteAgainIsUnchanged() {
        let lab = CLILab()
        let lines = ["bind l2 keys 'cmd+shift+[' --name 上一个标签页", "bind double circle keys cmd+t --name 新标签页"]
        XCTAssertEqual(lab.dsctl("apply changes.txt", lines: lines).code, "OK")
        let again = lab.dsctl("apply changes.txt", lines: lines)
        XCTAssertEqual(again.code, "UNCHANGED", again.text)
        XCTAssertEqual(lab.dsctl("bind l2 keys 'cmd+shift+[' --name 上一个标签页").code, "UNCHANGED")
        XCTAssertEqual(lab.dsctl("bind r2 keys 'cmd+shift+]' --name 上一个标签页").code, "TAKEN")
        XCTAssertEqual(lab.writes, 1)
    }

    /// Audit 11-30: the same shortcut again where a named macro already sends it is already so (exit 0), not taken.
    func testTheSameShortcutWhereANamedOneIsIsAlreadySo() {
        let saved = InstalledApps.provider; defer { InstalledApps.provider = saved }
        InstalledApps.provider = { [.init(id: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app")] }
        let lab = CLILab()
        XCTAssertEqual(lab.dsctl("bind r1 keys 'cmd+shift+]' --name 下一个标签页 --app Safari").code, "OK")
        let again = lab.dsctl("bind r1 keys 'cmd+shift+]' --app Safari")
        XCTAssertEqual(again.code, "UNCHANGED", again.text)
        XCTAssertTrue(again.ok)
        XCTAssertEqual(lab.dsctl("bind r1 keys 'cmd+shift+[' --app Safari").code, "TAKEN")
    }

    /// Audit 11-30: an empty key name is said as such, never guessed; a key name in capitals is the same key.
    func testAKeyNameIsNeverGuessedFromNothing() {
        let lab = CLILab()
        let empty = lab.dsctl("bind l3 keys 'cmd+shift+]+' --check")
        XCTAssertEqual(empty.code, "NO_KEY", empty.text)
        XCTAssertEqual(empty.lines, ["Not changed: cmd+shift+]+ has a + with no key after it", "The + key itself is shift+=", "Key names: dsctl keyboard"])
        XCTAssertEqual(lab.dsctl("bind l3 keys 'cmd++t' --check").code, "NO_KEY")
        XCTAssertTrue(lab.dsctl("bind l3 keys CMD+SHIFT+T --replace --check").ok)
        XCTAssertNil(ToolSugar.nearest("", in: ["p", "q"]))
        XCTAssertNil(ToolSugar.nearest("x", in: ["p", "q"]), "two names as near: no guess")
        XCTAssertEqual(ToolSugar.nearest("retrun", in: ["return", "escape"]), "return")
    }

    /// Audit 11-30: a refusal quotes what was typed, not the value rounded for showing.
    func testARefusedValueIsQuotedAsTyped() {
        let lab = CLILab()
        XCTAssertEqual(lab.dsctl("set cursor-speed 0.123456789 --check").lines.first, "Not changed: 0.123456789 is outside cursor-speed's range: 1–10000")
        XCTAssertTrue(lab.dsctl("set cursor-speed +2000000% --check").lines.first?.hasPrefix("Not changed: +2000000% (that makes ") == true)
    }

    /// Audit 11-30: every area says where the app shows it, in the app's own words.
    func testSettingsSayWhereTheAppShowsThem() {
        let lab = CLILab()
        let all = lab.dsctl("settings")
        XCTAssertTrue(all.text.contains("设置 › 光标与按键 › 光标与滚动"), all.text)
        XCTAssertTrue(all.text.contains("设置 › 手柄 (+6 elsewhere: dsctl settings controller)"), all.text)
        let controller = lab.dsctl("settings controller --all")
        XCTAssertTrue(controller.lines.contains("In the app: 设置 › 手柄"), controller.text)
        XCTAssertTrue(controller.text.contains("in the app: 设置 › 手柄 › 手柄锁"), controller.text)
        XCTAssertTrue(controller.text.contains("in the app: 设置 › 光标与按键 › 按键"), controller.text)
        // Every place names keys the app has.
        for keys in Array(CLISettings.areaPlaces.values) + Array(CLISettings.settingPlaces.values) {
            for key in keys { XCTAssertNotEqual(L10n.using("zh-Hans") { L10n.t(key) }, key, key) }
        }
        for s in CLISettings.table { XCTAssertFalse(CLISettings.placeKeys(s).isEmpty, s.name) }
        for name in CLISettings.settingPlaces.keys { XCTAssertNotNil(CLISettings.setting(name), name) }
    }

    func testOfflineReadsAndRefusesEveryWrite() {
        let lab = CLILab()
        lab.canWrite = false; lab.running = false
        let status = lab.dsctl("")
        XCTAssertEqual(status.code, "OK")
        XCTAssertTrue(status.text.contains("DS Control is not running"), status.text)
        XCTAssertTrue(status.text.contains("Chinese"), "the UI language --name is written in")
        XCTAssertEqual(lab.dsctl("keys").code, "OK")
        let write = lab.dsctl("bind l1+cross keys cmd+t")
        XCTAssertEqual(write.code, "OFFLINE")
        XCTAssertTrue(write.lines[0].hasPrefix("Not changed: "))
        XCTAssertEqual(lab.dsctl("bind l1+cross keys cmd+t --check").code, "CHECKED", "checking works offline")
        XCTAssertEqual(lab.writes, 0)
    }

    /// Kept from the App (an Agent's sandbox): nothing says that it is not running, which was what the user was then told.
    func testOutOfReachIsNotSaidToBeNotRunning() {
        let lab = CLILab()
        lab.canWrite = false; lab.running = false; lab.unreachable = true
        for reply in [lab.dsctl(""), lab.dsctl("bind l1+cross keys cmd+t")] {
            XCTAssertFalse(reply.text.contains("not running"), reply.text); XCTAssertTrue(reply.text.contains("can't reach DS Control from here"), reply.text)
        }
        XCTAssertEqual(lab.dsctl("bind l1+cross keys cmd+t").code, "UNREACHABLE"); XCTAssertEqual(lab.dsctl("keys zoom").code, "OK")
        XCTAssertTrue(CLIAgent.startedByApp("codex-aida")); XCTAssertTrue(CLIAgent.startedByApp("claude" + CLIMemoTidy.jobSuffix)); XCTAssertFalse(CLIAgent.startedByApp("Codex")); XCTAssertFalse(CLIAgent.startedByApp(nil))
    }

    /// "How do I zoom in?" (maintainer 2026-12-27): it is on L1 and the right stick, which no list by button showed.
    func testAKeyIsFoundByWhatItDoes() throws {
        let provider = InstalledApps.provider; defer { InstalledApps.provider = provider }
        InstalledApps.provider = { [.init(id: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")] }
        let lab = CLILab()
        for word in ["zoom", "放大", "Zoom in"] {
            let reply = lab.dsctl("keys '\(word)'"); XCTAssertTrue(reply.lines.contains { $0.hasPrefix("hold l1 then rs-up ") && $0.contains("zoom-in") && $0.contains("放大") }, reply.text)
        }
        XCTAssertTrue(lab.dsctl("actions 缩小").text.contains("on: hold l1 then rs-down"))
        // The window in English, the user asking in Chinese.
        let english = L10n.using(CLIEngine.language) { CLIKeySheet.reply("放大", app: .global, current: lab.current, ui: "en") }
        XCTAssertTrue(english.lines.contains { $0.hasPrefix("hold l1 then rs-up ") }, english.text)
        XCTAssertTrue(lab.dsctl("keys").lines.contains { $0.hasPrefix("rs ") && $0.contains("scrolls") && $0.contains("more") })
        // One input says the window's name too.
        XCTAssertTrue(lab.dsctl("key l1").text.contains("放大"))
        XCTAssertTrue(lab.dsctl("key r3").text.contains("pad-lock") && lab.dsctl("key r3").text.contains("手柄锁"))
        XCTAssertTrue(lab.dsctl("keys frobnicate").text.contains("No key does anything called"))
        // The whole list leaves out nothing that is bound.
        let all = lab.dsctl("keys --all").text
        for b in lab.current.bindings where b.effect != "prefix" {
            let phrase = CLISpell.phrase(b.trigger)
            XCTAssertTrue(all.contains(phrase), phrase)
        }
        // An app's own key is the one said there; swapped sticks are said where they matter.
        let bound = lab.dsctl("bind hold l1 then rs-up keys cmd+t --app com.google.Chrome --replace"); XCTAssertEqual(bound.code, "OK", bound.text); lab.dsctl("set swap-sticks on")
        let own = lab.dsctl("keys zoom-in --app com.google.Chrome"); XCTAssertEqual(own.code, "OK", own.text); XCTAssertFalse(own.text.contains("rs-up"))
        let chrome = lab.dsctl("keys --all --app com.google.Chrome").text; XCTAssertTrue(chrome.contains("keys cmd+t"), chrome)
        let zoom = lab.dsctl("keys zoom-in").text; XCTAssertTrue(zoom.contains("push the left one"), zoom)
        XCTAssertTrue(lab.dsctl("keys --all").lines.contains { $0.hasPrefix("ls ") && $0.contains("scrolls") })
    }

    /// AC-COVER B1: a Skill from another DS Control version is said in the status, with where the user refreshes it.
    func testAStaleSkillIsSaid() {
        let lab = CLILab()
        XCTAssertFalse(lab.dsctl("").text.contains("another DS Control version"))
        lab.skillStale = true
        let status = lab.dsctl("")
        XCTAssertTrue(status.text.contains("The Skill your Agent reads came with another DS Control version"), status.text)
        XCTAssertTrue(status.text.contains("Settings › Agents › Install the Skill for Agents"), status.text)
        XCTAssertEqual(status.data["skillStale"] as? Bool, true)
    }

    /// Offline, a file that does not pass the checks leaves the built-in configuration in its place: nothing that
    /// answers from the file describes that one as the user's, and the reply says where the user sees what is wrong.
    func testAFileThatFailsTheChecksIsNotDescribed() {
        let lab = CLILab(.builtIn)
        lab.canWrite = false; lab.running = false
        lab.notRead = ("~/.config/ds-pad/config.json", "frob: unknown field")
        for line in ["", "keys", "key cross", "free", "apps", "actions", "macros", "settings haptics", "history", "macro"] {
            let reply = lab.dsctl(line)
            XCTAssertEqual(reply.code, "NOT_READ", line)
            XCTAssertEqual(reply.lines[0], "Not read: ~/.config/ds-pad/config.json does not pass the checks (frob: unknown field)", line)
            XCTAssertTrue(reply.lines[1].contains("Diagnostics"), line)
            XCTAssertEqual(reply.lines[2], "  The app calls it \"诊断与日志\"", "the place as the user's window shows it")
            XCTAssertEqual(reply.subject, "~/.config/ds-pad/config.json")
        }
        for line in ["bind l1+cross keys cmd+t --check", "unbind l1+cross", "set haptic-strength 50%", "undo 1", "macro add x"] {
            let reply = lab.dsctl(line)
            XCTAssertEqual(reply.code, "NOT_READ", line)
            XCTAssertTrue(reply.lines[0].hasPrefix("Not changed: ~/.config/ds-pad/config.json does not pass"), line)
        }
        // What does not answer from the file still does.
        for line in ["help", "keyboard", "usage", "human-only", "skill"] { XCTAssertTrue(lab.dsctl(line).ok, line) }
        XCTAssertEqual(lab.dsctl("frob").code, "NO_COMMAND")
        XCTAssertEqual(lab.writes, 0)
    }

    func testApplyIsAllOrNothing() throws {
        let lab = CLILab()
        let bad = lab.dsctl("apply changes.txt", lines: ["bind l1+cross keys cmd+t", "set frob 3", "# a note", ""])
        XCTAssertEqual(bad.code, "LINES", bad.text)
        XCTAssertTrue(bad.text.contains("line 2"), bad.text)
        XCTAssertEqual(lab.writes, 0)
        XCTAssertEqual(lab.dsctl("apply changes.txt", lines: ["bind l1+cross keys cmd+t --check"]).code, "LINES", "--check goes on apply")
        XCTAssertEqual(lab.dsctl("apply changes.txt", lines: ["keys"]).code, "LINES", "only writes")
        XCTAssertEqual(lab.dsctl("apply changes.txt", lines: ["# nothing"]).code, "USAGE")
        XCTAssertEqual(lab.dsctl("apply changes.txt").code, "USAGE", "no lines: nothing read")

        let good = lab.dsctl("apply changes.txt", lines: ["bind l1+cross keys cmd+t", "dsctl bind l1+circle keys cmd+w", "set haptic-strength 80%"])
        XCTAssertEqual(good.code, "OK", good.text)
        XCTAssertEqual(lab.writes, 1, "one commit for the whole file")
        XCTAssertTrue(good.text.contains("l1+circle") && good.text.contains("haptic-strength"), good.text)
        let version = try XCTUnwrap(good.data["version"] as? String)
        let undone = lab.dsctl("apply undo.txt", lines: ["undo " + version])
        XCTAssertEqual(undone.code, "OK", undone.text)
        XCTAssertEqual(lab.current.version, Configuration.shipped.version)
    }

    func testTheReplyAsJSONHasTheSameFacts() {
        let reply = CLILab().dsctl("settings haptics --json")
        let json = reply.json
        XCTAssertEqual(json["ok"] as? Bool, true)
        XCTAssertEqual(json["code"] as? String, "OK")
        XCTAssertEqual(json["text"] as? String, reply.text)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: json))
    }

    // MARK: Only the user

    func testWhatOnlyTheUserChangesIsRefusedWithWhereToChangeIt() {
        let lab = CLILab()
        for line in ["set memo-tidy on", "set handoff-passphrase abc", "skill enable", "skill install", "agent level open", "factory-reset"] {
            let reply = lab.dsctl(line)
            XCTAssertEqual(reply.code, "HUMAN_ONLY", "\(line): \(reply.text)")
            XCTAssertTrue(reply.lines[0].hasPrefix("Not changed: only the user can "), "\(line): \(reply.text)")
            XCTAssertTrue(reply.text.contains("dsctl human-only"), line)
        }
        let tidy = lab.dsctl("set memo-tidy on")
        XCTAssertTrue(tidy.text.contains("随手记"), "the place as the app shows it, in its language: \(tidy.text)")
        XCTAssertTrue(tidy.text.contains("confirm"), "the controller's confirmation is said")
        XCTAssertEqual(lab.dsctl("human-only").code, "OK")
        XCTAssertEqual(lab.dsctl("human-only memo-tidy").code, "OK")
        XCTAssertEqual(lab.dsctl("skill").code, "OK", "seeing where the Skill is, is fine")
        XCTAssertEqual(lab.writes, 0)
    }

    func testWhatAChangeWouldTouchIsCheckedToo() {
        // The mechanism, with a block that exists today registered as human-only here only.
        let lab = CLILab()
        lab.humanOnly = ["haptics"]
        XCTAssertEqual(lab.dsctl("set haptic-strength 80%").code, "HUMAN_ONLY")
        XCTAssertEqual(lab.dsctl("set haptic-strength 80% --check").code, "HUMAN_ONLY", "not even as a check")
        XCTAssertEqual(lab.dsctl("apply f", lines: ["bind l1+cross keys cmd+t", "set haptic-strength 80%"]).code, "HUMAN_ONLY")
        XCTAssertEqual(lab.dsctl("settings haptics").code, "OK", "reading it is fine")
        XCTAssertEqual(lab.writes, 0)
    }

    // MARK: The call log

    func testTheCallLogSaysWhatWasTriedButNoSecret() throws {
        let lab = CLILab()
        lab.dsctl("bind l1+cross keys cmd+t", agent: "Codex")
        lab.dsctl("macro add type 'my password is hunter2' --name 'Mac 密码'", agent: "Codex")
        lab.dsctl("set handoff-passphrase hunter2", agent: "Codex")
        lab.dsctl("apply f", lines: ["bind l1+circle type hunter2-token"], agent: "Codex")
        let text = try String(contentsOf: ToolCalls.file(in: try XCTUnwrap(lab.callFolder)), encoding: .utf8)
        XCTAssertFalse(text.contains("hunter2"), text)
        let lines = text.split(separator: "\n").map { try! JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0]["words"] as? [String], ["bind", "l1+cross", "keys", "cmd+t"])
        XCTAssertEqual(lines[0]["agent"] as? String, "Codex")
        XCTAssertEqual(lines[0]["code"] as? String, "OK")
        XCTAssertNotNil(lines[0]["version"])
        let secret = try XCTUnwrap(lines[1]["words"] as? [String])
        XCTAssertEqual(Array(secret.prefix(2)), ["macro", "add"], "the command stays")
        XCTAssertTrue(secret.contains("--name"), "option names stay")
        XCTAssertEqual(lines[2]["code"] as? String, "HUMAN_ONLY")
        XCTAssertEqual(lines[2]["subject"] as? String, "handoff-passphrase", "what was tried, not its value")

        let usage = lab.dsctl("usage")
        XCTAssertEqual(usage.code, "OK")
        XCTAssertTrue(usage.text.contains("Codex"), usage.text)
        XCTAssertTrue(usage.text.contains("handoff-passphrase"), usage.text)
    }

    func testLongWordsAreCutAndTheFileRotates() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tool-calls-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let big = String(repeating: "x", count: 4000)
        let line = ToolCalls.line(source: "app", request: CLIRequest(words: ["bind", "l2", "type", big]),
                                  reply: CLIReply(code: "TOO_LONG", lines: ["x"]), ms: 3)
        XCTAssertEqual(line["words"] as? [String], ["bind", "l2", "type", "(4000 bytes)"])
        XCTAssertEqual(line["ok"] as? Bool, false)
        ToolCalls.append(line, in: folder)
        let file = ToolCalls.file(in: folder)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").count, 1)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int), 0o600)
        try Data(count: ToolCalls.rotateAt).write(to: file)
        ToolCalls.append(line, in: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("calls.1.jsonl").path))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").count, 1)
    }

    // MARK: The wire

    func testTheWireCarriesWordsAgentAndLines() throws {
        let request = CLIRequest(words: ["apply", "f"], agent: "Claude Code", lines: ["bind l2 keys cmd+c"])
        let parsed = try ToolWire.parse(ToolWire.request(request))
        XCTAssertEqual(parsed.words, request.words)
        XCTAssertEqual(parsed.agent, "Claude Code")
        XCTAssertEqual(parsed.lines, request.lines)
        // An older dsctl, or an older App: said, not a crash.
        XCTAssertThrowsError(try ToolWire.parse(["v": 1, "command": "status", "args": [String: Any]()])) { error in
            XCTAssertEqual((error as? CLIProblem)?.code, "PROTOCOL")
            XCTAssertTrue((error as? CLIProblem)?.lines.first?.contains("different versions") ?? false)
        }
        XCTAssertEqual(ToolWire.reply(["ok": false, "code": "PROTOCOL"]).code, "PROTOCOL")
        let reply = CLIReply(code: "OK", lines: ["a", "b"], data: ["n": 1], subject: "s", version: "v")
        let back = ToolWire.reply(reply.json)
        XCTAssertEqual(back.lines, ["a", "b"]); XCTAssertEqual(back.subject, "s"); XCTAssertEqual(back.version, "v")
    }

    func testTheAgentIsToldByItsEnvironment() {
        XCTAssertEqual(CLIAgent.name(environment: ["CLAUDECODE": "1"]), "Claude Code")
        XCTAssertEqual(CLIAgent.name(environment: ["CODEX_SANDBOX": "seatbelt"]), "Codex")
        XCTAssertEqual(CLIAgent.name(environment: ["GEMINI_CLI": "1"]), "Gemini CLI")
        XCTAssertEqual(CLIAgent.name(environment: ["DSCTL_AGENT": " Aider ", "CLAUDECODE": "1"]), "Aider", "named outright first")
        XCTAssertNil(CLIAgent.name(environment: ["HOME": "/Users/x"]), "a person")
    }

    // MARK: Spellings and words

    func testEachSpellingNamesOneThing() {
        let inputs = CLISpell.inputs.map(\.spelling), settings = CLISettings.table.map(\.name)
        let commands = CLIHelp.commands.map(\.name), humanOnly = CLIHumanOnly.rows.map(\.name)
        for list in [inputs, settings, commands, humanOnly] { XCTAssertEqual(Set(list).count, list.count, "\(list)") }
        XCTAssertTrue(Set(settings).isDisjoint(with: humanOnly.flatMap { CLIHumanOnly.row(forSetting: $0)?.settings ?? [] }))
        for word in inputs + settings + humanOnly {
            XCTAssertNotNil(word.range(of: #"^[a-z0-9][a-z0-9+-]*$"#, options: .regularExpression), "one ASCII spelling: \(word)")
        }
    }

    func testQuotedWordsAreSafeInZshAndSplitBack() throws {
        XCTAssertEqual(CLISpell.quoted("cmd+t"), "cmd+t")
        XCTAssertEqual(CLISpell.quoted("cmd+["), "'cmd+['")
        XCTAssertEqual(CLISpell.quoted("Google Chrome"), "'Google Chrome'")
        XCTAssertEqual(CLISpell.quoted("it's $HOME"), #""it's \$HOME""#)
        XCTAssertEqual(CLISpell.quoted(""), "''")
        for word in ["cmd+t", "cmd+[", "a]b", "Google Chrome", "it's $HOME", "back`tick", "~/x", "#1", "随手记", "a*b?"] {
            let quoted = CLISpell.quoted(word)
            XCTAssertEqual(try CLIWords.split(quoted), [word], quoted)
            if quoted == word { XCTAssertNil(word.range(of: #"[\[\]*?~#$`'" ]"#, options: .regularExpression), "zsh reads \(word) as is") }
        }
    }

    /// As an Agent on Windows writes them.
    func testAWindowsPathKeepsItsBackslashesAndWindowsLinesAreLines() throws {
        XCTAssertEqual(try CLIWords.split(#"open C:\Users\me\a.cmd"#), ["open", #"C:\Users\me\a.cmd"#])
        XCTAssertEqual(try CLIWords.split(#""C:\DS Control\(1)\a.cmd" a\ b"#), [#"C:\DS Control\(1)\a.cmd"#, "a b"])
        XCTAssertEqual(CLIWords.lines("a\r\n\r\nb\nc\r\n"), ["a", "", "b", "c"]); XCTAssertEqual(CLIWords.lines(""), [])
    }

    // MARK: Dictionary and Skill

    func testEveryCLITextIsInBothLanguages() throws {
        func table(_ name: String) throws -> [String: String] {
            try JSONSerialization.jsonObject(with: Data(contentsOf: Self.root.appendingPathComponent("locales/\(name).json"))) as! [String: String]
        }
        let zh = try table("zh-Hans"), en = try table("en")
        XCTAssertEqual(Set(zh.keys.filter { $0.hasPrefix("cli.") }), Set(en.keys.filter { $0.hasPrefix("cli.") && !$0.contains("#") }))
        // Every key the code names, in every Swift file of these targets, subfolders included (moving a file into
        // `AgentInterface/…` or renaming it must not drop its keys from this check).
        let sources = ["Sources/DSConfig", "Sources/dsctl", "Sources/ds-pad", "Sources/DSRuntime", "Sources/DSAudio", "Sources/DSApp", "Sources/PickCore"].flatMap { folder in
            (FileManager.default.subpaths(atPath: Self.root.appendingPathComponent(folder).path) ?? [])
                .filter { $0.hasSuffix(".swift") }
                .map { folder + "/" + $0 }
        }
        XCTAssertGreaterThan(sources.count, 10)
        var named = Set<String>()
        for file in sources {
            let text = try String(contentsOf: Self.root.appendingPathComponent(file), encoding: .utf8)
            let pattern = try NSRegularExpression(pattern: #""(cli\.[A-Za-z0-9_.\-]+\.(?:label|hint|title|action|status|error|name))""#)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                named.insert(String(text[Range(match.range(at: 1), in: text)!]))
            }
        }
        XCTAssertGreaterThan(named.count, 200)
        // The families made from tables.
        for row in CLIHumanOnly.rows {
            named.formUnion([".name", ".error", ".why.hint", ".where.hint"].map { "cli.humanOnly." + row.name + $0 })
            if row.confirm { named.insert("cli.humanOnly." + row.name + ".confirm.hint") }
            if row.instead { named.insert("cli.humanOnly." + row.name + ".instead.hint") }
            for key in row.ui { XCTAssertNotNil(zh[key], "\(row.name): \(key), as the app shows it") }
        }
        named.formUnion(CLISettings.table.map { "cli.setting." + $0.name + ".hint" })
        named.formUnion(CLISettings.areas.map { "cli.settings.area." + $0 + ".title" })
        named.formUnion(CLIHelp.commands.map { "cli.help." + ($0.name.isEmpty ? "status" : $0.name.replacingOccurrences(of: " ", with: "-")) + ".hint" })
        for key in named.sorted() {
            XCTAssertNotNil(zh[key], "zh-Hans: \(key)")
            XCTAssertNotNil(en[key], "en: \(key)")
        }
    }

    func testTheSkillIsFilledFromTheTables() throws {
        let skillDir = Self.root.appendingPathComponent("agent-skill/ds-control", isDirectory: true)
        let files = try XCTUnwrap(ToolSkill.renderDirectory(
            skillDir,
            version: "9.9",
            dsctl: "/Applications/DS Control.app/Contents/MacOS/dsctl",
            ui: "zh-Hans"
        ))
        let top = try XCTUnwrap(files["SKILL.md"])
        XCTAssertFalse(top.contains("{{"), "every part filled in SKILL.md")
        XCTAssertTrue(top.contains("now: Chinese"), "the UI language --name is written in")
        // Free Dive is named where every Agent reads first, and its program is written for the shell there is here.
        let win = KeyCatalog.System.current == .win, pick = try XCTUnwrap(files["references/pick.md"])
        for text in [top, pick] {
            XCTAssertTrue(text.contains("This computer runs \(win ? "Windows, not macOS" : "macOS, not Windows")."))
            XCTAssertTrue(text.contains("Free Dive")); XCTAssertTrue(text.contains(CLIGo.around().begin + "\n5\n")); XCTAssertTrue(text.contains("\n" + CLIGo.around().end + "\n```"))
            XCTAssertEqual(text.contains("\ndsctl go <<'EOF'\n"), !win)
        }
        XCTAssertEqual(CLIDocs.module(for: "Free Dive")?.id, "pick"); XCTAssertEqual(CLIDocs.module(for: "free")?.id, "keys")
        XCTAssertEqual(CLIWords.lines("\u{FEFF}7\r\nf 7 标题\r\n"), ["7", "f 7 标题"], "as PowerShell sends it")
        // Top-level SKILL.md stays a lean progressive-disclosure index: no full settings/inputs/humanOnly tables inlined.
        XCTAssertLessThan(top.utf8.count, 9500, "top-level SKILL.md should stay a lean index")
        XCTAssertFalse(top.contains("| setting | takes | what it does |"), "settings table belongs in references/settings.md")
        XCTAssertTrue(top.contains("dsctl doc <module>"), "CLI module query documented")
        XCTAssertTrue(top.contains("--help"), "per-module --help documented")
        for mod in CLIDocs.modules {
            XCTAssertTrue(top.contains(mod.referencePath), "top-level index links \(mod.referencePath)")
            let ref = try XCTUnwrap(files[mod.referencePath], "missing reference file \(mod.referencePath)")
            XCTAssertFalse(ref.contains("{{"), "every part filled in \(mod.referencePath)")
        }
        // AC-COVER B1 (supplement §四 1): what to tell the user when the tool is gone or from another version.
        XCTAssertTrue(top.contains("tell the user that the DS Control installed now has no Agent tool"))
        XCTAssertTrue(top.contains("came with another DS Control version"), "the same words as the status line")

        let allText = files.values.joined(separator: "\n")
        for setting in CLISettings.table { XCTAssertTrue(allText.contains("`\(setting.name)`"), setting.name) }
        for input in CLISpell.inputs { XCTAssertTrue(allText.contains("`\(input.spelling)`"), input.spelling) }
        for row in CLIHumanOnly.rows { XCTAssertTrue(allText.contains("| `\(row.name)` |") || allText.contains(row.name), row.name) }
        XCTAssertTrue(allText.contains("随手记"), "the places as the app shows them")
        // AC-COVER B3: the feel commands, and that a feel goes with its function.
        for command in ["dsctl feel <input> <cue>", "--feel <cue>", "dsctl try feel", "dsctl trigger rest"] { XCTAssertTrue(allText.contains(command), command) }
        XCTAssertTrue(allText.contains("its feel is cleared"))
        // AC-COVER B4: cues, events and trigger effects — built-in ones copied first, `try` saves nothing.
        for command in ["dsctl cue <name>", "dsctl cue add my-tick --like tick", "dsctl cue change <cue>", "dsctl event set <event>",
                        "dsctl trigger effect <name>", "dsctl trigger effect change <effect>", "dsctl trigger use <use>",
                        "dsctl try cue", "dsctl try event", "dsctl try trigger", "dsctl cue export"] {
            XCTAssertTrue(allText.contains(command), command)
        }
        XCTAssertTrue(allText.contains("Nothing is saved"))
        // AC-COVER B5: alarms and voices; recording is the user's, `say -o` is the way round it.
        for command in ["dsctl alarms", "dsctl alarm add at 08:00 21:00 --name <name>", "dsctl alarm set <id> <part>", "dsctl alarm timer <id>",
                        "dsctl voice import", "dsctl voice rename", "dsctl voice remove", "dsctl try alarm", "dsctl try voice", "say -o"] {
            XCTAssertTrue(allText.contains(command), command)
        }
        // Every `dsctl …` in SKILL.md and references/*.md is a command the engine has.
        for (path, text) in files {
            let named = text.components(separatedBy: "`dsctl ").dropFirst().map { $0.prefix { $0 != "`" } }
            for line in named {
                let words = line.split(separator: " ").map(String.init).filter { !$0.hasPrefix("-") && !$0.hasPrefix("<") && !$0.hasPrefix("[") }
                guard let first = words.first, !first.contains("|") else { continue }
                XCTAssertNotNil(CLICommands.find(first, Array(words.dropFirst())), "\(path): dsctl \(line)")
            }
        }
    }

    func testProgressiveDisclosureDocAndModuleHelpFlags() throws {
        let lab = CLILab()
        let engine = CLIEngine(host: lab)
        func run(_ words: [String]) -> CLIReply {
            var out: CLIReply?
            engine.run(CLIRequest(words: words)) { out = $0 }
            return out!
        }

        // `dsctl doc` lists all 9 modules with reference paths.
        let list = run(["doc"])
        XCTAssertTrue(list.ok)
        let mods = try XCTUnwrap(list.data["modules"] as? [[String: Any]])
        XCTAssertEqual(mods.count, CLIDocs.modules.count)
        for mod in CLIDocs.modules { XCTAssertTrue(list.text.contains(mod.id), mod.id) }

        // `dsctl doc <module>` and `dsctl doc <command>` resolve and render full guides.
        let pickDoc = run(["doc", "pick"])
        XCTAssertTrue(pickDoc.ok)
        XCTAssertEqual(pickDoc.data["module"] as? String, "pick")
        XCTAssertTrue(pickDoc.text.contains("CONTROLLER_STILL"))
        XCTAssertTrue(pickDoc.text.contains("Chinese"))

        let bindDoc = run(["doc", "bind"])
        XCTAssertTrue(bindDoc.ok)
        XCTAssertEqual(bindDoc.data["module"] as? String, "keys")
        XCTAssertTrue(bindDoc.text.contains("`touchpad`"))

        let settingsDoc = run(["doc", "settings"])
        XCTAssertTrue(settingsDoc.ok)
        XCTAssertTrue(settingsDoc.text.contains("| setting | takes | what it does |"))
        XCTAssertTrue(settingsDoc.text.contains("agent-permissions"))

        let badDoc = run(["doc", "totally-unknown"])
        XCTAssertFalse(badDoc.ok)
        XCTAssertEqual(badDoc.code, "USAGE")

        // Per-module / per-command `--help` and `-h` flags return focused usage + module guide.
        let topHelp = run(["--help"])
        XCTAssertTrue(topHelp.ok)
        XCTAssertTrue(topHelp.text.contains("dsctl doc"))

        let pickHelp = run(["pick", "--help"])
        XCTAssertTrue(pickHelp.ok)
        XCTAssertEqual(pickHelp.data["module"] as? String, "pick")
        XCTAssertTrue(pickHelp.text.contains("dsctl pick"))
        XCTAssertTrue(pickHelp.text.contains("CONTROLLER_STILL"))

        let wheelShortHelp = run(["wheel", "-h"])
        XCTAssertTrue(wheelShortHelp.ok)
        XCTAssertEqual(wheelShortHelp.data["module"] as? String, "wheels")
        XCTAssertTrue(wheelShortHelp.text.contains("dsctl wheel put"))

        let agentHelp = run(["agent", "--help"])
        XCTAssertTrue(agentHelp.ok, "`dsctl agent --help` must return help rather than HUMAN_ONLY")
        XCTAssertEqual(agentHelp.data["module"] as? String, "pick")

        let macHelp = run(["help", "mac"])
        XCTAssertTrue(macHelp.ok)
        XCTAssertEqual(macHelp.data["module"] as? String, "mac")
        XCTAssertTrue(macHelp.text.contains("dsctl handoff"))

        // `--help` on a write command is never classified as a write.
        XCTAssertFalse(CLIEngine.isWrite(["bind", "--help"]))
        XCTAssertFalse(CLIEngine.isWrite(["wheel", "put", "-h"]))

        // Literal `--help` / `-h` after `--` is preserved as positional text, not a help flag.
        let literal = try CLIArgs.parse(["pick", "1:0", "fill", "--", "--help", "-h"])
        XCTAssertFalse(literal.flags.contains("--help"))
        XCTAssertEqual(literal.words, ["1:0", "fill", "--help", "-h"])
    }

    func testHistorySearchContractMultiAppSummaryUnquotedSingleTokenVersionsAndProgressWire() throws {
        let saved = InstalledApps.provider; defer { InstalledApps.provider = saved }
        InstalledApps.provider = { [
            .init(id: "com.apple.finder", name: "Finder", path: "/System/Library/CoreServices/Finder.app"),
            .init(id: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app"),
        ] }
        let lab = CLILab()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Day 1: two commits in the exact same second (`t0`) -> `.2` suffix without spaces or parentheses!
        lab.clock = t0
        let c1 = lab.dsctl("set light-brightness 40%")
        lab.clock = t0
        let c2 = lab.dsctl("set light-brightness 55%")
        let v1 = try XCTUnwrap(c1.data["version"] as? String)
        let v2 = try XCTUnwrap(c2.data["version"] as? String)
        XCTAssertFalse(v1.contains(" "), v1)
        XCTAssertFalse(v2.contains(" "), v2)
        XCTAssertFalse(v2.contains("("), v2)
        XCTAssertTrue(v2.hasSuffix(".2"), v2)
        XCTAssertEqual(CLISpell.quoted(v2), v2, "version token must never require shell quotes")

        // Next day at the EXACT same HH:mm:ss (`t0 + 86400`), with a multi-scope batch touching Finder + Google Chrome!
        lab.clock = t0 + 86_400
        let batch = lab.dsctl("apply -", lines: [
            "bind l2 keys cmd+delete --name 移到废纸篓 --app Finder",
            "bind l1 keys 'cmd+shift+[' --name 上一个标签页 --app \"Google Chrome\"",
            "bind r1 keys 'cmd+shift+]' --name 下一个标签页 --app \"Google Chrome\"",
        ])
        XCTAssertEqual(batch.code, "OK", batch.text)
        let vDay2 = try XCTUnwrap(batch.data["version"] as? String)
        XCTAssertFalse(vDay2.contains(" "), vDay2)
        // Because Day 1 had a commit at the exact same HH:mm:ss, `ToolVersions.display` widens to `MM-ddTHH:mm:ss` so it stays unique!
        XCTAssertTrue(vDay2.contains("T"), "colliding HH:mm:ss across days must keep MM-ddT prefix for uniqueness: \(vDay2)")
        XCTAssertEqual(lab.dsctl("history " + vDay2).code, "OK", "echoed version token must resolve in `history <v>`")

        // Unfiltered `dsctl history` surfaces `(Google Chrome)` in the multi-change summary so secondary apps are never hidden!
        let list = lab.dsctl("history")
        XCTAssertEqual(list.code, "OK", list.text)
        XCTAssertTrue(list.text.contains("Google Chrome"), "multi-app commit must surface secondary app in summary:\n\(list.text)")
        for row in (list.data["entries"] as? [[String: Any]] ?? []) {
            let emittedVer = try XCTUnwrap(row["version"] as? String)
            XCTAssertFalse(emittedVer.contains(" "), "history version column must be single token: \(emittedVer)")
            XCTAssertFalse(emittedVer.contains("("), "history version column must avoid zsh glob parens: \(emittedVer)")
            XCTAssertEqual(lab.dsctl("history " + emittedVer).code, "OK", "every listed version must round-trip: \(emittedVer)")
        }

        // `dsctl history <word>` and `dsctl history --app <app>` filter changes and prioritize the matching line!
        let byWord = lab.dsctl("history 上一个")
        XCTAssertEqual(byWord.code, "OK", byWord.text)
        XCTAssertTrue(byWord.text.contains("上一个标签页"), byWord.text)

        let byApp = lab.dsctl("history --app \"Google Chrome\"")
        XCTAssertEqual(byApp.code, "OK", byApp.text)
        XCTAssertEqual(byApp.data["count"] as? Int, 1)
        XCTAssertTrue(byApp.text.contains("上一个标签页"), byApp.text)

        let emptySearch = lab.dsctl("history nonexistentkeyword")
        XCTAssertEqual(emptySearch.code, "OK", emptySearch.text)
        XCTAssertEqual(emptySearch.data["count"] as? Int, 0)

        // Typoed timestamp still reports NO_VERSION rather than silent empty search
        let badVer = lab.dsctl("history 99:99")
        XCTAssertEqual(badVer.code, "NO_VERSION", badVer.text)

        // Streaming progress wire frame round-trip
        let frame = ToolWire.progressFrame("Waiting on controller…")
        XCTAssertEqual(ToolWire.progress(frame), "Waiting on controller…")
        XCTAssertNil(ToolWire.progress(batch.json))
    }
}
