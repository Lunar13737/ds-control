import XCTest
@testable import DSConfig

/// HARNESS: ZCode and DeepSeek Harness are held to `dsctl` by DS Control itself: what passes, and what each one's turn says.
final class AgentGateTests: XCTestCase {
    private let dsctl = "/Applications/DS Control.app/Contents/MacOS/dsctl"
    private func allows(_ line: String, _ scope: AgentGate.Scope = .dsctl) -> Bool { AgentGate.allows(line, scope, dsctl: dsctl) }

    func testOnlyOnePlainDsctlCommandPasses() {
        for line in ["dsctl", "  dsctl keys", "\"\(dsctl)\" memo note a", "'\(dsctl)' pick press 3", "dsctl set x 'a; b $(c) `d`'", "dsctl set x \"a; b | c\"",
                     "dsctl memo write a --file - <<'NOTE'\n$x `y`; | > (\nNOTE", "dsctl memo write a \\\n  --file - <<\"N\" --tidied\ntext\nN\n", "\ndsctl keys\n"] {
            XCTAssertTrue(allows(line), line)
        }
        for line in ["", "ls", "dsctlx", "/tmp/dsctl keys", "X=1 dsctl", "dsctl a; ls", "dsctl a && ls", "dsctl a & ls", "dsctl a | sh", "dsctl a\nls", "dsctl $(ls)",
                     "dsctl `ls`", "dsctl \"$(ls)\"", "dsctl \"`ls`\"", "dsctl $HOME", "dsctl a > /tmp/x", "dsctl a < /tmp/x", "dsctl <(ls)", "dsctl a <<N\n$(ls)\nN",
                     "dsctl a <<'N'\nx\nN\nls", "dsctl a <<'N'\nx", "dsctl a <<<'x'", "dsctl a <<'N' <<'M'\nN\nM", "<<'N' dsctl\nN", "dsctl 'a", "dsctl \"a", "dsctl a\rls",
                     "dsctl a <<'N'; ls\nN", "(dsctl a)", "{ dsctl a; }", "dsctl a \\"] {
            XCTAssertFalse(allows(line), line)
        }
        XCTAssertTrue(allows("dsctl memo note a", .memo)); XCTAssertFalse(allows("dsctl keys", .memo)); XCTAssertFalse(allows("dsctl", .memo))
    }

    /// On Windows a path has either slash; a shell of ours takes the words from PowerShell's writing (`AgentDoor`).
    func testOnWindowsTheWordsAreTakenAndNoShellRuns() throws {
        let exe = "C:/Users/a b/DS Control/dsctl.exe"
        XCTAssertTrue(AgentGate.allows(#""C:\Users\a b\DS Control\dsctl.exe" keys"#, .dsctl, dsctl: exe)); XCTAssertTrue(AgentGate.allows("'c:/users/a b/ds control/dsctl' keys", .dsctl, dsctl: exe))
        XCTAssertFalse(AgentGate.allows("'C:/Users/dsctl.exe' keys", .dsctl, dsctl: exe)); XCTAssertFalse(AgentGate.allows(#"C:\Users\dsctl.exe"#, .dsctl, dsctl: exe))
        func words(_ text: String, _ scope: AgentGate.Scope = .dsctl) -> [String]? { AgentDoor.command(text, scope, dsctl: exe)?.words }
        XCTAssertEqual(words("dsctl"), []); XCTAssertEqual(words("\n& 'C:\\Users\\a b\\DS Control\\dsctl.exe' pick press 3\r\n"), ["pick", "press", "3"])
        XCTAssertEqual(words("dsctl set x 'it''s; $y' \"a \"\"b\"\" | c\" --a='b c' `\n  D:\\e"), ["set", "x", "it's; $y", "a \"b\" | c", "--a=b c", "D:\\e"])
        XCTAssertEqual(words("dsctl go @'\npress 'a' $x\nread\n'@ --json"), ["go", "press 'a' $x\nread", "--json"]); XCTAssertEqual(words("dsctl go @'\n'@"), ["go", ""])
        XCTAssertEqual(AgentDoor.command("@'\r\n标题 “a” `b`\r\n'@ | dsctl memo write a --file -", .memo, dsctl: exe), .init(words: ["memo", "write", "a", "--file", "-"], input: "标题 “a” `b`\n"))
        let go = CLIGo.around(on: .win)
        XCTAssertEqual(AgentDoor.command("\(go.begin)\n7\nf 7 标题\n\(go.end)", .dsctl, dsctl: exe), .init(words: ["go"], input: "7\nf 7 标题\n"), "as the Skill writes it")
        XCTAssertNil(words(AgentDoor.utf8 + "\nls")); XCTAssertNil(words(AgentDoor.utf8 + " dsctl a"))
        for text in ["", "ls", "dsctl a; ls", "dsctl a | ls", "dsctl a && ls", "dsctl a\nls", "dsctl $x", "dsctl \"$x\"", "dsctl \"`n\"", "dsctl (ls)", "dsctl a > b", "dsctl {a}", "dsctl a,b",
                     "'x' | ls", "'x' dsctl", "'dsctl' a", "& ls", "@'\nx\n'@ | dsctl a; ls", "@\"\n$x\n\"@ | dsctl a", "dsctl go @'\nx", "dsctl go @'\nx\n'@ls", "dsctl 'a", "@'\nx\n'@", "& dsctlx"] {
            XCTAssertNil(words(text), text)
        }
        XCTAssertNil(words("dsctl keys", .memo)); XCTAssertEqual(words("dsctl memo note a", .memo), ["memo", "note", "a"])
        let set = "[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false); $OutputEncoding = [System.Text.UTF8Encoding]::new($false); "
        XCTAssertEqual(AgentDoor.text(["-NoLogo", "-Command", set + "dsctl keys"]), "dsctl keys"); XCTAssertNil(AgentDoor.text(["-NoLogo"]))

        let door = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: door, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: door) }
        let path = door.path
        nonisolated(unsafe) var asked: [String] = []
        let end = Date().addingTimeInterval(5)
        Thread.detachNewThread { AgentDoor.serve(path, while: { asked.isEmpty && Date() < end }) { asked.append($0); return .init(code: 3, out: Data("好".utf8), err: Data()) } }
        let answer = AgentDoor.ask("dsctl 好", door: path, patience: 5)
        XCTAssertEqual(answer?.code, 3); XCTAssertEqual(answer.map { String(decoding: $0.out, as: UTF8.self) }, "好"); XCTAssertEqual(asked, ["dsctl 好"])

        let home = URL(fileURLWithPath: "/h", isDirectory: true), there = AgentPrograms.path("deepseek", AgentCommands(home: home) { $0.hasSuffix("/DeepSeek Harness.exe") })
        XCTAssertEqual(there?.hasSuffix("/AppData/Local/Programs/DeepSeek Harness/DeepSeek Harness.exe"), true)
        XCTAssertEqual(AgentPrograms.deepseek(there ?? "").arguments.first, "--expose-internals"); XCTAssertEqual(AgentPrograms.deepseek("/usr/local/bin/dsh").arguments, [])
        XCTAssertEqual(AgentPrograms.zcode("C:/P/ZCode/ZCode.exe").arguments.first, "C:/P/ZCode/resources/glm/zcode.cjs")
        XCTAssertEqual(AgentPrograms.gitBash(["Path": #"C:\Windows\System32;D:\Git\cmd"#]) { ["D:/Git/cmd/git.exe", "D:/Git/bin/bash.exe", "C:/Windows/System32/bash.exe"].contains($0) }, "D:/Git/bin/bash.exe")
    }

    /// Issue 15: the user says where an Agent is; what they give may be the program, its folder, or a file beside it.
    func testAnAgentIsWhereTheUserSaysAndIsLookedForAgainWhenItIsGone() {
        let home = URL(fileURLWithPath: "/h", isDirectory: true), own = "F:/DSH/DeepSeek Harness.exe", mac = "/Volumes/A/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"
        func at(_ given: String, _ id: String = "deepseek") -> String? { AgentPrograms.program(id, at: given, home: home) { [own, mac].contains($0) || $0.hasSuffix("/h/bin/claude") } }
        for given in ["F:/DSH", #"F:\DSH\"#, #""F:\DSH\DeepSeek Harness.exe""#, "F:/DSH/dsh.cmd"] { XCTAssertEqual(at(given), own, given) }
        XCTAssertEqual(at("/Volumes/A/DeepSeek Harness.app"), mac); XCTAssertEqual(at("~/bin", "claude")?.hasSuffix("/h/bin/claude"), true)
        for given in ["", "DSH", "F:/", "F:/DSH/more/deeper"] { XCTAssertNil(at(given), given) }
        XCTAssertNil(at("F:/DSH", "zcode"))
        XCTAssertEqual(AgentPrograms.deepseek(own).arguments.last?.hasPrefix("F:/DSH/resources/"), true)

        var commands = AgentCommands(home: home) { $0 == own || $0.contains("/AppData/Local/Programs/") }
        commands.chosen = ["deepseek": own]; XCTAssertEqual(AgentPrograms.path("deepseek", commands), own)
        commands.chosen = ["deepseek": "G:/gone.exe"]; XCTAssertEqual(AgentPrograms.path("deepseek", commands)?.contains("/AppData/Local/Programs/"), true)
    }

    private func object(_ line: String?) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data((line ?? "").utf8))) as? [String: Any] ?? [:] }

    /// ZCode's server, as it answered on 2026-12-23 (0.18.4).
    func testAZCodeTurn() throws {
        var turn = ZCodeTurn(prompt: "go", folder: "/w", model: "glm-5.2", effort: "off", thread: nil, scope: .memo, dsctl: dsctl)
        let open = object(turn.start().send.first), params = open["params"] as? [String: Any]
        XCTAssertEqual(open["method"] as? String, "session/create"); XCTAssertNil(open["jsonrpc"]); XCTAssertEqual(params?["mode"] as? String, "build")
        XCTAssertNil(params?["toolAllowlist"], "what is on it runs unasked"); XCTAssertTrue((params?["toolDenylist"] as? [String])?.contains("Read") == true)
        let models = #"{"available":[{"ref":{"providerId":"p","modelId":"GLM-5.3"},"reasoning":{"defaultLevel":"max"}},{"ref":{"providerId":"p","modelId":"GLM-5.2"},"reasoning":{"defaultLevel":"max"}}],"current":{"providerId":"p","modelId":"GLM-5.3","options":{"reasoningLevel":"high"}}}"#
        let opened = { (mode: String) in #"{"id":1,"result":{"session":{"sessionId":"S","mode":"\#(mode)"},"settings":{"model":\#(models)}}}"# }
        var loose = turn; XCTAssertEqual(loose.receive(opened("yolo")).done, 1, "every command would run unasked")
        let next = turn.receive(opened("build"))
        XCTAssertEqual(object(next.out.first)["thread_id"] as? String, "S")
        let set = (object(next.send.first)["params"] as? [String: Any])?["model"] as? [String: Any]
        XCTAssertEqual(set?["modelId"] as? String, "GLM-5.2"); XCTAssertEqual((set?["options"] as? [String: String])?["reasoningLevel"], "disabled")
        XCTAssertEqual(object(turn.receive(#"{"id":2,"result":{}}"#).send.first)["method"] as? String, "session/subscribe")
        XCTAssertEqual((object(turn.receive(#"{"id":3,"result":{}}"#).send.first)["params"] as? [String: Any])?["content"] as? String, "go")
        let ask = { (tool: String, command: String) -> String in #"{"id":"server-1","method":"interaction/requestPermission","params":{"toolName":"\#(tool)","input":{"command":"\#(command)"}}}"# }
        func decision(_ line: String) -> String? { (object(turn.receive(line).send.first)["result"] as? [String: Any])?["decision"] as? String }
        XCTAssertEqual(decision(ask("Bash", "dsctl memo note a")), "allow"); XCTAssertEqual(decision(ask("Bash", "dsctl keys")), "deny")
        XCTAssertEqual(decision(ask("mcp__x__js", "dsctl memo note a")), "deny")
        let event = { (type: String, payload: String) in #"{"method":"session/event","params":{"sessionId":"S","type":"\#(type)","payload":\#(payload)}}"# }
        XCTAssertNil(turn.receive(event("turn.completed", #"{"response":"x"}"#).replacingOccurrences(of: #""S""#, with: #""other""#)).done)
        let end = turn.receive(event("turn.completed", #"{"response":"done"}"#)); XCTAssertEqual(end.done, 0); XCTAssertEqual(end.out.count, 2)
        // Nothing chosen keeps the user's own model and level; no model at all is not being signed in.
        var plain = ZCodeTurn(prompt: "go", folder: "/w", model: nil, effort: nil, thread: "S", scope: .dsctl, dsctl: dsctl)
        XCTAssertEqual(object(plain.start().send.first)["method"] as? String, "session/resume")
        let kept = (object(plain.receive(opened("build")).send.first)["params"] as? [String: Any])?["model"] as? [String: Any]
        XCTAssertEqual(kept?["modelId"] as? String, "GLM-5.3"); XCTAssertEqual((kept?["options"] as? [String: String])?["reasoningLevel"], "high")
        XCTAssertNotNil(object(plain.receive(#"{"id":"s","method":"session/requestRuntimePreferences","params":{}}"#).send.first)["error"])
        var windows = ZCodeTurn(prompt: "go", folder: "/w", model: nil, effort: nil, thread: nil, scope: .dsctl, dsctl: dsctl, bash: "D:/Git/bin/bash.exe")
        XCTAssertTrue(windows.receive(#"{"id":"s","method":"session/requestRuntimePreferences","params":{}}"#).send[0].contains(#""dialect":"git-bash""#), "never cmd")
        var none = ZCodeTurn(prompt: "go", folder: "/w", model: nil, effort: nil, thread: nil, scope: .dsctl, dsctl: dsctl)
        XCTAssertEqual(CLIMemoTidy.classify(none.receive(#"{"id":1,"result":{"session":{"sessionId":"S","mode":"build"}}}"#).out.joined()), "signIn")
    }

    /// DeepSeek Harness's events and settings (0.3.0-rc.4).
    func testADeepSeekTurn() {
        let desktop = "- id: ui\n  config:\n    model: other\n- id: agent-default-model\n  config:\n    provider: deepseek-account\n    model: deepseek-v4-pro\n    reasoningEffort: high\n- id: x\n  config:\n    model: y\n"
        XCTAssertEqual(DeepSeekTurn.choice(model: nil, effort: nil, account: true, desktop: desktop), .init(provider: "deepseek-account", model: "deepseek-v4-pro", effort: "high"))
        XCTAssertEqual(DeepSeekTurn.choice(model: "deepseek-flash", effort: nil, account: true, desktop: desktop).effort, nil, "the level was chosen for another model")
        XCTAssertEqual(DeepSeekTurn.choice(model: nil, effort: "off", account: false, desktop: nil), .init(provider: "deepseek-official", model: "deepseek-flash", effort: "off"))
        let patch = DeepSeekTurn.patch(.init(provider: "p", model: "m", effort: "off"))
        XCTAssertTrue(patch.contains(#"config: {provider: p, model: "m", reasoningEffort: "off"}"#)); XCTAssertTrue(patch.contains("- id: tool-fs\n  disabled: true"))
        var turn = DeepSeekTurn()
        XCTAssertEqual(object(turn.receive(#"{"type":"session","sessionId":"D"}"#).first)["thread_id"] as? String, "D")
        XCTAssertTrue(turn.receive(#"{"type":"tool_call","input":{"command":"dsctl keys"}}"#)[0].contains("command_execution"))
        let failed = turn.receive(#"{"type":"final","reason":{"kind":"error","error":{"code":"ACCOUNT_SIGN_IN_REQUIRED","message":"Sign in"}}}"#).joined()
        XCTAssertFalse(turn.complete); XCTAssertEqual(CLIMemoTidy.classify(failed), "signIn")
        XCTAssertEqual(turn.receive(#"{"type":"final","reason":{"kind":"completed"},"text":"hi"}"#).count, 2); XCTAssertTrue(turn.complete)
    }

    func testAnAccountIsLookedForByNameOnly() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at: home) }
        func write(_ path: String, _ text: String) throws {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(text.utf8).write(to: file)
        }
        XCTAssertEqual(AgentPrograms.missingAccount("zcode", home: home), "noPlan"); XCTAssertEqual(AgentPrograms.missingAccount("deepseek", home: home), "signIn")
        XCTAssertNil(AgentPrograms.missingAccount("codex", home: home))
        try write(".zcode/v2/provider_config.json", #"{"config":{"providerConfigRules":{"providerRules":[]}}}"#); XCTAssertEqual(AgentPrograms.missingAccount("zcode", home: home), "noPlan")
        try write(".zcode/v2/provider_config.json", #"{"config":{"providerConfigRules":{"providerRules":[{"providerId":"own"}]}}}"#); XCTAssertNil(AgentPrograms.missingAccount("zcode", home: home))
        try write(".dsh/.env", "DEEPSEEK_API_KEY=x\n"); XCTAssertNil(AgentPrograms.missingAccount("deepseek", home: home))
    }
}
