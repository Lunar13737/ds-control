import DSConfig
import XCTest
@testable import DSTesting
@testable import ds_pad

/// AIDA: what each Agent's output means, and the chat with real processes (`/bin/sh` in place
/// of the Agent): the session goes on, the last block is on the clipboard, a turn stops, the strip takes the chat's place.
final class AidaTests: XCTestCase {
    private var folder: URL!, window: FakeAidaWindow!
    private var script = "", threads: [String?] = [], texts: [String] = [], clipboard: String?, finished: [String] = [], cues: [String] = []
    private var agents: [String] = [], chosen: [AidaSettings.Options] = []
    private let local = LocalStore()
    override func setUpWithError() throws { folder = try ConfigFixture.directory(); window = FakeAidaWindow() }

    func testOnlyTheConfiguredMacDictationShortcutBorrowsActivation() {
        let plan = Configuration.KeyPlan(code: 2, flags: [.maskControl, .maskAlternate, .maskShift])
        func matches(_ parameters: [Int], enabled: Bool = true) -> Bool {
            MacPagePanel.matchesDictation(plan, shortcuts: ["164": ["enabled": enabled, "value": ["parameters": parameters]]])
        }
        XCTAssertTrue(matches([100, 2, 917504]))
        XCTAssertFalse(matches([100, 2, 917504], enabled: false))
        XCTAssertFalse(matches([100, 2, 0]))
        XCTAssertFalse(matches([100, 3, 917504]))
        XCTAssertFalse(matches([]))
        XCTAssertFalse(MacPagePanel.matchesDictation(plan, shortcuts: nil))
    }

    private func flow() -> AidaFlow {
        let flow = AidaFlow(folder: folder, port: .init(
            agents: { ["claude", "codex"] },
            launch: { [unowned self] agent, text, _, thread, options in
                agents.append(agent); chosen.append(options)
                texts.append(text); threads.append(thread)
                return .init(executable: "/bin/sh", arguments: ["-c", script], environment: [:])
            },
            start: { try MemoTidyRunner.spawn($0, directory: $1, log: $2, exit: $3) },
            front: { "Terminal" }, clipboard: { [unowned self] in clipboard = $0 }, finished: { [unowned self] in finished.append($0) },
            shell: { "#ffffff" }, cue: { [unowned self] in cues.append($0) },
            pad: { "asked \($1["cue"] ?? $0)" }), surface: window, local: local)
        say(flow, "ready")
        say(flow, "agent", "codex")
        return flow
    }
    private func say(_ flow: AidaFlow, _ type: String, _ text: String = "") { flow.receive(["type": type, "text": text]) { _, error in XCTAssertNil(error) } }
    private func wait(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(done())
    }
    private func codex(_ answer: String) -> String {
        let text = String(decoding: try! JSONEncoder().encode(answer), as: UTF8.self)
        return "cat <<'END'\nhello from the shell\n{\"type\":\"thread.started\",\"thread_id\":\"T1\"}\n{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\(text)}}\n{\"type\":\"turn.completed\"}\nEND\n"
    }

    func testAnAnswerIsKeptItsBlockIsCopiedAndTheNextTurnGoesOn() throws {
        let chat = flow()
        chat.toggle(); XCTAssertTrue(window.shown)
        script = codex("[Chat name: 找大文件]\n\n好了：\n```text\n第一段\n```\n```sh\nls -l\n```")
        say(chat, "send", "列出文件"); wait { !chat.busy }
        XCTAssertEqual(window.state["mood"] as? String, "done"); XCTAssertEqual(AidaLight.shared.mood, .done); wait { !window.lights.isEmpty }
        XCTAssertEqual(clipboard, "ls -l"); XCTAssertEqual(window.state["copied"] as? Int, 1); XCTAssertEqual(window.state["name"] as? String, "找大文件")
        XCTAssertEqual(window.lines[1]["text"] as? String, "好了：\n```text\n第一段\n```\n```sh\nls -l\n```")
        script = codex("没有代码")
        say(chat, "send", "再来"); wait { !chat.busy }
        XCTAssertEqual(threads, [nil, "T1"]); XCTAssertEqual(clipboard, "ls -l"); XCTAssertEqual(window.lines.count, 4)
        XCTAssertEqual(texts, [AidaTurn.askingName("列出文件"), "再来"])   // named once
        XCTAssertEqual(finished, ["codex-aida", "codex-aida"])
        XCTAssertEqual(cues, ["aida-open", "aida-sent", "aida-answered", "aida-sent", "aida-answered"])
        // Another run of the App has the chat again; a new one starts its own session.
        let again = flow(); XCTAssertEqual(again.store.chats.count, 2)
        say(again, "open", again.store.chats[1].id); XCTAssertEqual(window.lines.count, 4)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("aida.json").path)[.posixPermissions] as? Int, 0o600)
    }

    /// Maintainer 2026-12-24: the Agent names a chat in its first answer, not the user's first sentence. A chat without a name
    /// (its Agent gave none, or it is from before) goes by a few of its first words and is asked again with the next message.
    func testAChatIsNamedByItsAgentOrTheUser() throws {
        let said = "我发现我现在装备栏里的打开向日葵基本上没有用"
        // What a version before 0.6.1 left: the first sentence as the name.
        let old: [String: Any] = ["id": "A", "name": said, "agent": "codex", "thread": "T1", "lines": [["me": true, "text": said], ["me": false, "text": "换好了"]] as [[String: Any]]]
        try JSONSerialization.data(withJSONObject: ["chats": [old], "current": "A", "agent": "codex"] as [String: Any]).write(to: folder.appendingPathComponent("aida.json"))
        let chat = flow()
        func names() -> [String] { (window.state["chats"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String } }
        say(chat, "open", "A"); XCTAssertEqual(names().last, "我发现我现在装备栏里的打…")
        script = "echo '{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\"[Chat name: 装备栏换图标]\"}}'; sleep 30"
        say(chat, "send", "再换一个"); wait { self.window.state["name"] as? String == "装备栏换图标" }   // while it still works
        say(chat, "stop"); XCTAssertEqual(chat.store.chats.first { $0.id == "A" }?.name, "装备栏换图标")
        script = codex("[Chat name: 别的]\n好"); say(chat, "rename", "图标"); say(chat, "send", "三"); wait { !chat.busy }
        XCTAssertEqual(window.state["name"] as? String, "图标"); XCTAssertEqual(texts.last, "三"); XCTAssertEqual(window.lines.last?["text"] as? String, "好")
        chat.toggle()   // opening looks up the Agents
        say(chat, "new"); script = "sleep 30"; say(chat, "send", "一句话"); XCTAssertTrue(chat.busy); XCTAssertEqual(window.state["name"] as? String, "")
        say(chat, "stop"); XCTAssertEqual(window.state["name"] as? String, "一句话")
    }

    func testTheSettingsChooseTheAgentItsModelAndItsEffort() throws {
        let chat = flow(), settings = AidaSettings(local: local, folder: folder)
        XCTAssertEqual(settings.agent, "codex")   // chosen in the chat: the same setting
        script = codex("好")
        chat.toggle(); say(chat, "send", "一"); wait { !chat.busy }
        XCTAssertEqual(chosen, [.init()])   // nothing chosen: the Agent's own
        let known = [CLIMemoTidyAgent(id: "codex", available: true), CLIMemoTidyAgent(id: "claude", available: true)]
        XCTAssertThrowsError(try settings.set(.init(model: "haiku"), for: "codex", agents: known))
        try settings.set(.init(model: "gpt-6-luna", effort: "low"), for: "codex", agents: known)
        say(chat, "send", "二"); wait { !chat.busy }
        XCTAssertEqual(chosen.last, .init(model: "gpt-6-luna", effort: "low")); XCTAssertEqual(threads.last, "T1")   // the same chat goes on
        // Another Agent: a new chat when it is opened next, and each keeps its own model.
        settings.set(agent: "claude"); try settings.set(.init(model: "opus"), for: "claude", agents: known)
        chat.toggle(); chat.toggle(); XCTAssertEqual(window.lines.count, 0)
        say(chat, "send", "三"); wait { !chat.busy }
        XCTAssertEqual(agents, ["codex", "codex", "claude"]); XCTAssertEqual(chosen.last, .init(model: "opus")); XCTAssertNil(threads.last!)
        // An old chat opened from the menu stays in view the next time.
        say(chat, "open", chat.store.chats[1].id); chat.toggle(); chat.toggle(); XCTAssertEqual(window.lines.count, 4)
        // Before 0.6.1 the choice was in aida.json only.
        XCTAssertEqual(AidaSettings(local: LocalStore(), folder: folder).agent, "claude")
        XCTAssertNil(AidaSettings(local: LocalStore(), folder: folder.appendingPathComponent("none")).agent)
    }

    func testStopAndFailureAreSaidAndNothingIsCopied() {
        let chat = flow()
        script = "echo '{\"type\":\"thread.started\",\"thread_id\":\"T1\"}'; sleep 30"
        say(chat, "send", "一"); wait { chat.store.chats.first?.thread == "T1" }
        say(chat, "send", "忙着"); XCTAssertEqual(texts.count, 1)   // one turn at a time
        say(chat, "stop"); XCTAssertFalse(chat.busy); XCTAssertEqual(window.lines.last?["failed"] as? String, "stopped")
        script = "echo 'Error: Not logged in' >&2; exit 1"
        say(chat, "send", "二"); wait { !chat.busy }
        XCTAssertEqual(window.lines.last?["failed"] as? String, "signIn"); XCTAssertNil(clipboard); XCTAssertEqual(cues.last, "aida-failed"); XCTAssertEqual(AidaLight.shared.mood, .failed)
    }

    func testTheChatGivesWayToTheStripOnlyWhileItsOwnAgentActs() {
        let chat = flow()
        chat.toggle()
        chat.working("codex-aida"); XCTAssertEqual(window.folds, [])   // no turn runs
        script = "sleep 0.4;" + codex("开了")
        say(chat, "send", "打开夜览")
        chat.working("claude"); XCTAssertEqual(window.folds, [])
        chat.working("codex-aida"); chat.toggle(); XCTAssertTrue(chat.visible)   // the strip has its own stop
        chat.working(nil); chat.working("codex-aida")
        wait { !chat.busy }
        XCTAssertEqual(window.folds, [true, false, true, false])
    }

    /// The real window, page and Codex, two turns, and the way into the strip and back. Only when `AIDA_REAL=<folder>`
    /// (it costs the Agent's tokens and needs `npm run build` in ui/); pictures of the window go there.
    func testTheRealWindowAndAgent() throws {
        guard let out = ProcessInfo.processInfo.environment["AIDA_REAL"] else { throw XCTSkip("set AIDA_REAL=<folder>") }
        func run(_ seconds: Double, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            // `nextEvent` and not only the run loop: the window hears that it is on screen through it, and a hidden page draws nothing.
            while !done(), Date() < end { if let event = NSApplication.shared.nextEvent(matching: .any, until: Date().addingTimeInterval(0.03), inMode: .default, dequeue: true) { NSApplication.shared.sendEvent(event) } }
        }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let windows = SeenWindows(MacPageWindows(resources: AppResources(root: repo.appendingPathComponent("ui/dist")))), page = AidaPage(in: windows, local: LocalStore())
        let agents = { MemoTidyAgents(home: FileManager.default.homeDirectoryForCurrentUser, skillState: { _ in nil }, dsctl: repo.appendingPathComponent(".build-o/debug/dsctl").path) }
        let chat = AidaFlow(folder: folder, port: .init(
            agents: { agents().usableIDs }, launch: { MacAida.launch(agents(), $0, $1, $2, $3, $4) }, start: { try MemoTidyRunner.spawn($0, directory: $1, log: $2, exit: $3) },
            front: { NSWorkspace.shared.frontmostApplication?.localizedName },
            clipboard: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) }, finished: { _ in }), surface: page, local: LocalStore())
        page.attach(chat)
        let board = NSPasteboard.general, kept = board.string(forType: .string)
        defer { board.clearContents(); if let kept { board.setString(kept, forType: .string) } }
        func picture(_ name: String) throws {
            var done = false
            windows.panel?.web?.takeSnapshot(with: nil) { image, _ in
                // The window around the shell is clear: a page with a ground of its own shows as a solid slab.
                let bits = image?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
                XCTAssertEqual(bits?.colorAt(x: bits!.pixelsWide - 3, y: 3)?.alphaComponent, 0)
                if let data = image?.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) })?.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
                }
                done = true
            }
            run(5) { done }
        }
        func type(_ text: String) {
            windows.panel?.web?.evaluateJavaScript("document.execCommand('insertText', false, \(String(decoding: try! JSONEncoder().encode(text), as: UTF8.self))); document.activeElement.tagName") { value, _ in XCTAssertEqual(value as? String, "TEXTAREA") }
            run(0.3)
            let key = { (down: Bool) in NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: windows.panel!.panel.windowNumber, context: nil,
                                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)! }
            windows.panel?.panel.sendEvent(key(true)); windows.panel?.panel.sendEvent(key(false))
            run(3) { chat.busy }
            XCTAssertTrue(chat.busy)
        }
        NSApplication.shared.setActivationPolicy(.accessory); NSApplication.shared.finishLaunching()
        chat.toggle(); run(3)
        chat.receive(["type": "agent", "text": "codex"]) { _, _ in }
        try picture("open")
        // The live 3D controller, not the flat first picture that stands in until the scene starts.
        windows.panel?.web?.evaluateJavaScript("[document.hidden, document.querySelectorAll('.aida canvas').length, document.querySelectorAll('.dualsense-first-frame').length].join()") { value, _ in XCTAssertEqual(value as? String, "false,1,0") }
        type("给我一条命令，列出当前文件夹里大于 100 兆的文件"); run(1); try picture("busy")
        run(90) { !chat.busy }; run(0.5); try picture("answer")
        print("AIDA_NAME", chat.store.chats[0].name); XCTAssertFalse(chat.store.chats[0].name.isEmpty); XCTAssertLessThanOrEqual(chat.store.chats[0].name.count, 14)
        XCTAssertNil(chat.store.chats[0].lines.last?.failed); XCTAssertTrue(board.string(forType: .string)?.contains("find") == true)
        let thread = chat.store.chats[0].thread
        type("改成 200 兆"); run(90) { !chat.busy }; run(0.5); try picture("second")
        page.call("window.__dsAida?.listen", true); run(1); try picture("listen"); page.call("window.__dsAida?.listen", false)
        XCTAssertEqual(chat.store.chats[0].thread, thread); XCTAssertTrue(board.string(forType: .string)?.contains("200") == true)
        page.fold(true); XCTAssertFalse(windows.panel!.panel.isKeyWindow); XCTAssertTrue(windows.panel!.panel.isVisible); run(0.7); XCTAssertFalse(windows.panel!.panel.isVisible)
        page.fold(false); run(0.7); XCTAssertTrue(windows.panel!.panel.isVisible); XCTAssertTrue(windows.panel!.panel.isKeyWindow)
        let before = windows.panel!.panel.frame
        for _ in 0..<10 { chat.drag(.move(x: -1, y: 0.5, dt: 0.02)) }
        XCTAssertLessThan(windows.panel!.panel.frame.minX, before.minX - 100); XCTAssertGreaterThan(windows.panel!.panel.frame.minY, before.minY + 50)
        for _ in 0..<200 { chat.drag(.move(x: 0, y: 1, dt: 0.05)) }
        XCTAssertGreaterThan(windows.panel!.panel.screen!.visibleFrame.maxY, windows.panel!.panel.frame.maxY - 30)
        let now = windows.panel!.panel.frame; _ = page.move(x: before.minX - now.minX, y: before.minY - now.minY)
        // It never leaves the screen on its way out but by the dive, and the keyboard is already the front app's.
        chat.close(); XCTAssertFalse(windows.panel!.panel.isKeyWindow); XCTAssertNil(NSApplication.shared.keyWindow); XCTAssertTrue(windows.panel!.panel.isVisible); XCTAssertTrue(windows.panel!.panel.occlusionState.contains(.visible))
        var focus: CFTypeRef?, pid: pid_t = 0
        if AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &focus) == .success, let focus { AXUIElementGetPid(focus as! AXUIElement, &pid); XCTAssertEqual(pid, NSWorkspace.shared.frontmostApplication?.processIdentifier); print("AIDA_FOCUS", pid) }
        let home = windows.panel!.panel.frame; var tops: [CGFloat] = [], sides = Set<CGFloat>()
        run(4) { tops.append(windows.panel!.panel.frame.maxY); sides.insert(windows.panel!.panel.frame.minX); return !windows.panel!.panel.isVisible }
        XCTAssertFalse(windows.panel!.panel.isVisible); XCTAssertGreaterThan(tops.max()!, home.maxY + 60); XCTAssertLessThan(tops.max()!, home.maxY + 110); XCTAssertLessThan(tops.min()!, home.minY + 100); XCTAssertEqual(sides.count, 1)
        XCTAssertEqual(windows.panel!.panel.frame, home)
        print("AIDA_REAL", chat.store.chats[0].lines.map(\.text))
    }

    /// Where 0.6.0 kept its place: the bottom left corner, counted from below.
    func testItsPlaceFromBefore() {
        // By a path: its file is in the test's own folder, not among the user's preferences.
        let old = UserDefaults(suiteName: folder.appendingPathComponent("old").path)!, local = LocalStore()
        old.set([100.0, 50.0], forKey: "Aida.panelPlace")
        MacAida.bringPlace(from: old, to: local, height: 1000); XCTAssertEqual(local.string(forKey: "aidaPlace"), "100,266"); XCTAssertNil(old.array(forKey: "Aida.panelPlace"))
        old.set([1.0, 1.0], forKey: "Aida.panelPlace"); MacAida.bringPlace(from: old, to: local, height: 1000); XCTAssertEqual(local.string(forKey: "aidaPlace"), "100,266")
    }
}
