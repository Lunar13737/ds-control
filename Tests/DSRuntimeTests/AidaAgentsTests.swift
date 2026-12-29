import DSConfig
@testable import DSRuntime
import XCTest

/// AIDA: each Agent's words and what its output means, on both systems.
final class AidaAgentsTests: XCTestCase {
    // Free Dive is only the part that works the computer; a light or a key changed in DS Control is not (maintainer 2026-12-23).
    func testOnlyWorkingTheComputerIsAFreeDive() {
        let doing = { (line: String) -> AidaTurn.Doing in
            var reader = AidaTurn.Reader()
            let event: [String: Any] = ["type": "item.started", "item": ["type": "command_execution", "command": line]]
            reader.read(try! JSONSerialization.data(withJSONObject: event)); reader.end()
            return reader.doing
        }
        for line in ["dsctl pick", "\"/Applications/DS Control.app/Contents/MacOS/dsctl\" pick press 3", "/bin/zsh -lc \"dsctl go <<'EOF'\nclick Save\nEOF\"",
                     "/bin/zsh -lc \"\\\"/x/dsctl\\\" go 'click Save'\"", "D=/x/dsctl; \"$D\" pick read", "dsctl --json pick", "C:\\x\\dsctl.exe go x",
                     "dsctl keys && dsctl pick"] {
            XCTAssertEqual(doing(line), .dive, line)
        }
        for line in ["dsctl", "dsctl light set voice 00ff00", "\"/x/dsctl\" theme pick-me", "dsctl doc pick", "dsctl help go", "dsctl go --help",
                     "D=/x/dsctl; $D light"] {
            XCTAssertEqual(doing(line), .dsctl, line)
        }
        XCTAssertEqual(doing("ls"), .command)
    }
    /// The name asked of a new chat is taken out of the answer, also while it is still being written.
    func testTheChatsNameIsNotPartOfTheAnswer() {
        var reader = AidaTurn.Reader(), seen: [String] = []
        for part in ["[Ch", "at name: “改会议", "时间”]", "\r\n\n", "写好了", "[1]"] {
            let event: [String: Any] = ["type": "stream_event", "event": ["type": "content_block_delta", "delta": ["type": "text_delta", "text": part]]]
            reader.read(try! JSONSerialization.data(withJSONObject: event) + Data([0x0A])); seen.append(reader.text)
        }
        XCTAssertEqual(seen, ["", "", "", "", "写好了", "写好了[1]"]); XCTAssertEqual(reader.name, "改会议时间")
        for said in ["[1] 好", "- [Chat name: x]", "好\n[Chat name: x]", "", "看 [The app in front]"] {
            let kept = AidaTurn.named(said); XCTAssertNil(kept.name, said); XCTAssertEqual(kept.rest, said)
        }
        let open = AidaTurn.named("[Chat name: 列表\n好"); XCTAssertEqual(open.name, "列表"); XCTAssertEqual(open.rest, "好")
        XCTAssertTrue(AidaTurn.askingName("-v").hasPrefix("-v\n\n[This chat has no name yet."))
    }
    /// Each system's Agent is told which one it works on, in the rules and again in every message, and nothing of the other's keys.
    func testItIsToldTheSystemItWorksOn() throws {
        let mac = AidaTurn.rules(on: .mac), win = AidaTurn.rules(on: .win)
        XCTAssertTrue(mac.contains("You are working on macOS, not Windows.")); XCTAssertFalse(mac.contains("PowerShell"))
        XCTAssertTrue(win.contains("You are working on Windows, not macOS.")); XCTAssertTrue(win.contains(#"C:\Users\name"#)); XCTAssertFalse(win.contains("zsh"))
        XCTAssertTrue(AidaTurn.prompt("hi", front: "Notes", rules: false, on: .mac).hasPrefix("[This computer runs macOS. The app in front: Notes. "))
        XCTAssertTrue(AidaTurn.prompt("hi", front: nil, rules: true, on: .win).contains("\n\n[This computer runs Windows. The app in front: unknown. "))
        let here = AidaTurn.rules()
        let claude = try XCTUnwrap(AidaTurn.arguments("claude", "hi", front: nil, thread: "S", dsctl: "/x/dsctl")); XCTAssertTrue(claude.contains(here))
        for agent in ["codex", "zcode", "deepseek"] {
            XCTAssertTrue(try XCTUnwrap(AidaTurn.arguments(agent, "hi", front: nil, thread: nil, dsctl: "/x/dsctl")?.last).contains(here), agent)
        }
    }
    /// Claude Code's first shell on Windows is PowerShell, which `Bash(…)` does not allow anything in: `dsctl` was refused there.
    func testClaudeMayRunDsctlInTheShellItHas() throws {
        let win = try XCTUnwrap(AidaTurn.arguments("claude", "hi", front: nil, thread: nil, dsctl: "C:/DS Control/dsctl.exe"))
        for rule in ["Bash(dsctl *)", "PowerShell(dsctl *)", "PowerShell(& \"C:/DS Control/dsctl.exe\" *)"] { XCTAssertTrue(win.contains(rule), rule) }
        XCTAssertFalse(try XCTUnwrap(AidaTurn.arguments("claude", "hi", front: nil, thread: nil, dsctl: "/x/dsctl")).contains { $0.hasPrefix("PowerShell") })
    }
    /// The keys are looked up when they are asked about, a step at a time; the words sent do not carry them.
    func testTheKeysAreLookedUp() {
        for system in KeyCatalog.System.allCases {
            let rules = AidaTurn.rules(on: system)
            for step in ["`dsctl keys <word>`", "`dsctl key <input>`", "`dsctl keys --all` only when", "DS Control is installed and running"] { XCTAssertTrue(rules.contains(step), step) }
        }
        XCTAssertTrue(AidaTurn.prompt("怎么放大", front: "Terminal", rules: false).contains("look it up with `dsctl keys <word>`"))
    }
    /// 2026-12-28, Windows: asked for Free Dive, it looked for a button of that name and for "free" ones, and gave up; and
    /// PowerShell does not take a here-document.
    func testItKnowsFreeDiveAndHowItIsWrittenHere() {
        for system in KeyCatalog.System.allCases {
            let rules = AidaTurn.rules(on: system), go = CLIGo.around(on: system)
            XCTAssertTrue(rules.contains("Free Dive is one of DS Control's main features")); XCTAssertTrue(rules.contains("\n\(go.begin)\n?\n")); XCTAssertTrue(rules.contains("\n\(go.end)\n"))
            XCTAssertTrue(rules.contains("A line that is only a number clicks that element"), "it once numbered its lines, and 1 and 2 were Restore and Close")
            // Told where to look, it sent the user to a Free Dive window that there is not (2026-12-29).
            // The list named only Claude, so it read Claude's window and asked the user to choose a browser.
            XCTAssertTrue(rules.contains("open it yourself with that same command, and never ask the user"))
            XCTAssertTrue(rules.contains("starts it when it is not open")); XCTAssertTrue(rules.contains("Free Dive has no window"))
            // A chat that goes on was told the rules before they named it.
            XCTAssertTrue(AidaTurn.prompt("hi", front: nil, rules: false, on: system).contains("Free Dive: you working this computer"))
        }
        XCTAssertFalse(AidaTurn.rules(on: .win).contains("\ndsctl go <<")); XCTAssertTrue(AidaTurn.dives(CLIGo.around(on: .win).begin + "\n7\n" + CLIGo.around(on: .win).end))
    }
    func testClaudeStreamAndItsWords() throws {
        var reader = AidaTurn.Reader()
        reader.read(Data(#"{"type":"system","subtype":"init","session_id":"S"}"#.utf8)); XCTAssertNil(reader.thread)   // half a line
        reader.read(Data("\n{\"type\":\"stream_event\",\"event\":{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"你\"}}}\n".utf8))
        XCTAssertEqual(reader.thread, "S"); XCTAssertEqual(reader.text, "你"); XCTAssertEqual(reader.doing, .writing)
        reader.read(Data("{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"input\":{\"command\":\"dsctl help\"}}]}}\n".utf8))
        XCTAssertEqual(reader.doing, .dsctl)
        reader.read(Data(#"{"type":"result","is_error":true,"result":"Failed to authenticate","session_id":"S"}"#.utf8)); reader.end()
        XCTAssertEqual(reader.error, "Failed to authenticate")
        let words = try XCTUnwrap(AidaTurn.arguments("claude", "-v", front: "Safari", thread: "S", dsctl: "/x/dsctl"))
        XCTAssertFalse(words.contains("--permission-mode")); XCTAssertEqual(words.suffix(2), ["--resume", "S"]); XCTAssertFalse(words[1].hasPrefix("-"))
        let codex = try XCTUnwrap(AidaTurn.arguments("codex", "hi", front: nil, thread: "T", dsctl: "/x/dsctl", socket: "/s"))
        XCTAssertEqual(Array(codex.prefix(2)), ["exec", "resume"]); XCTAssertFalse(codex.contains("--ephemeral"))
        XCTAssertTrue(codex.contains { $0.contains("DSCTL_AGENT=\"codex-aida\"") })
        XCTAssertFalse(codex.contains("-m"))   // nothing chosen, nothing said
        let chosen = try XCTUnwrap(AidaTurn.arguments("codex", "hi", front: nil, thread: "T", dsctl: "/x/dsctl", model: "gpt-6-luna", effort: "low"))
        XCTAssertTrue(chosen.contains("gpt-6-luna")); XCTAssertTrue(chosen.contains("model_reasoning_effort=\"low\"")); XCTAssertEqual(chosen[chosen.count - 2], "T")
        let deepseek = try XCTUnwrap(AidaTurn.arguments("deepseek", "hi", front: nil, thread: "T", dsctl: "/x/dsctl", model: "deepseek-v4-pro", effort: "off"))
        XCTAssertEqual(deepseek.dropLast(), ["--agent-run", "deepseek", "--model", "deepseek-v4-pro", "--effort", "off", "--thread", "T", "--"])
        // Windows: no sandbox, and a word `exec resume` takes.
        let open = try XCTUnwrap(AidaTurn.arguments("codex", "hi", front: nil, thread: "T", dsctl: "/x/dsctl", sandboxed: false))
        XCTAssertTrue(open.contains("sandbox_mode=\"danger-full-access\"")); XCTAssertFalse(open.contains("--sandbox"))
        XCTAssertFalse(open.contains { $0.contains("permissions.") }); XCTAssertTrue(open.contains { $0.contains("DSCTL_AGENT=\"codex-aida\"") })
    }
}
