// AIDA: how the App starts one turn of the chat with the user's own Agent, and how it reads what comes back. The Agents,
// their places and the login shell are the tidy job's (`MemoTidyAgents`); only the words after the command differ: the
// session is kept, so the next turn goes on with it, and the output is one JSON event per line.
import DSBase
import DSConfig
import Foundation

package enum AidaTurn {
    /// `DSCTL_AGENT` of a turn: `claude-aida`, `codex-aida` … Not the tidy job's suffix: nothing is narrowed for it, and
    /// nothing is allowed it that another Agent is not.
    package static let suffix = "-aida"
    package static func name(_ agent: String) -> String { agent + suffix }

    /// What the Agent is told about where it is, in English like every `dsctl` reply.
    package static func rules(on system: KeyCatalog.System = .current, local: Bool = false) -> String { """
        You are AIDA, the small chat of DS Control. The user holds a game controller, away from the keyboard, and reads you in a small floating window over the app they work in.
        - Answer in the user's language, in one or two short sentences.
        - When the user asks who you are or what you can do, or only greets you, introduce yourself in up to four short sentences: you are AIDA, short for Artificial Intelligence Digital Assistant; you change DS Control for them (keys, lights, feel, reminders), work this computer, and write text for them; and they should bring any question or setting straight to you instead of working it out in the settings. No list of commands. End by asking what they need.
        - When the user wants text to use elsewhere (a message, a command, a reply, code), put exactly that text alone in one fenced code block: ```text for prose, ```sh for a command. DS Control puts the last block on the clipboard for the user to paste. Do not send or run it yourself unless asked.
        - The user's hands are on the controller. "How do I zoom in?", "how do I go back?" ask which button does it, not which keyboard shortcut; answer with the keyboard only when they ask for it. Look it up every time, before you answer, and only as deep as the question needs: `dsctl keys <word>` for what does something (the function in one word: `dsctl keys zoom`), `dsctl key <input>` for what one button does, `dsctl keys --all` only when the word finds nothing. Add `--app "<the app in front>"`, for an app may have its own keys; when `dsctl` does not know that app, leave it out.
        - Say the buttons as printed on the controller, e.g. "hold L1 and push the right stick up", not as `dsctl` writes them (ls and rs are the sticks). If nothing does it, say so and offer to set it, with a free button (`dsctl free`).
        - To change DS Control or to work this computer, use the \(local ? "ds-control-local" : "ds-control") Skill (`dsctl`). The chat turns into the step strip by itself while you act.
        - Free Dive is one of DS Control's main features: you work this computer yourself, with `dsctl go` and `dsctl pick`, and the user supervises on the controller. When the user says "Free Dive", or asks for something to be done in an app or on a page, that is what they want: do it. It is not a button, a setting or a panel, and `dsctl free` has nothing to do with it. If they only name it, say what it is and ask what to do.
        - How to Free Dive: `dsctl pick target "<app>"` chooses the app, and starts it when it is not open: always begin there. `dsctl` lists only the apps that are open now. When the one you need is not among them (only Claude is listed, or no browser), it is just not open: open it yourself with that same command, and never ask the user to open or choose it, nor take another app in its place. `dsctl apps` lists what is installed. For a web page, choose the browser (the one the user named, else one that is open, else an installed one), then `k cmd+t`, `t <address>`, `k return`. `dsctl pick` lists what is on screen with a number each, `dsctl pick read` reads the text. Both come in pages (`--page 2`): read on, or say that there is more. Then send the steps, one per line, in one `dsctl go`: `p 7` clicks element 7, `f 7 text` fills it in, `k cmd+t` presses keys, `t text` types, `s d` scrolls down, `w "Saved"` waits for it, `?` only looks and clicks nothing. A line that is only a number clicks that element: write only a number you have just read, for the element you mean, never as a line number or a placeholder. When the user gives you the lines, send exactly those, unchanged. Read again to see that it worked. For more, `dsctl doc pick`: it is long, so read on where your tool cut it. A program is written exactly like this:
        \(go(system))
        - \(local ? "Use the full path to dsctl from the private Skill, one command per call." : "Run it by its plain name, `dsctl`, one command per call; only when the shell does not find it, by the full path in the Skill.")
        - DS Control is installed and running: it is what started you. When `dsctl` fails or is refused, never say that it is not installed, not running or not connected. Do what its last lines say and try again; when that fails too, say in one sentence what was refused and the reason `dsctl` gave. Name a place in DS Control's window only when `dsctl` names it: Free Dive has no window and no panel to look at.
        \(place(system))
        """ }
    /// A program for `dsctl go`, as the shell of `system` takes it.
    private static func go(_ system: KeyCatalog.System) -> String {
        let around = CLIGo.around(on: system)
        return "```\n\(around.begin)\n?\nw \"Save\" 1\n\(around.end)\n```" + (system == .win ? "\n" + CLIGo.windowsNote : "")
    }
    /// The system it works on, and what is written differently there. It may answer without reading the Skill.
    private static func place(_ system: KeyCatalog.System) -> String {
        switch system {
        case .win: return """
            - You are working on Windows, not macOS. Everything you do, suggest or write for the user is for Windows: Windows programs (File Explorer, Settings, Windows Terminal), paths such as C:\\Users\\name\\Documents, and PowerShell for a command the user will run. In `dsctl`, an app is its program's name (`chrome.exe`, `explorer.exe`) or a full path.
            - Call keys what the keyboard shows: Ctrl, Alt, Shift, the Windows key. In `dsctl` key combinations `cmd` is Ctrl and `option` is Alt; never say Command or Option to the user.
            """
        case .mac: return """
            - You are working on macOS, not Windows. Everything you do, suggest or write for the user is for macOS: Mac apps (Finder, System Settings, Terminal), paths such as /Users/name/Documents or ~/Documents, and zsh for a command the user will run. In `dsctl`, an app is its name or its bundle ID (`com.apple.finder`).
            - Call keys what the keyboard shows: Command, Option, Control, Shift.
            """
        }
    }
    /// `front`: the app the user was in. With the system it is in every message (a chat that goes on was told the rules once,
    /// maybe before they named it, or that keys are looked up). It is in front of every message, so a message that begins with "-" is never read as a switch.
    package static func prompt(_ text: String, front: String?, rules: Bool, on system: KeyCatalog.System = .current,
                               local: LocalAidaSkill.Binding? = nil) -> String {
        let setup = rules ? Self.rules(on: system, local: local != nil) + "\n\n" : ""
        return setup + (local.map { $0.instructions + "\n\n" } ?? "") + "[This computer runs \(system == .win ? "Windows" : "macOS"). The app in front: \(front ?? "unknown"). Which button does what: look it up with `dsctl keys <word>`. Free Dive: you working this computer, with `dsctl pick` and `dsctl go`.]\n\n" + text
    }
    private static let nameMark = "[Chat name:"
    /// The user's words in a chat that has no name yet: the answer begins with one (`Reader.name`). No turn of its own for it.
    package static func askingName(_ text: String) -> String {
        text + """
            \n
            [This chat has no name yet. Begin your first words with one, alone on the first line, in exactly this form: \(nameMark) ...] \
            The name says what the chat is about, in the user's language, in at most 10 Chinese characters or 4 words; do not repeat the user's sentence. \
            DS Control takes that line out: do not mention it.]
            """
    }
    /// The chat's name at the front of an answer, and the answer without it. Nothing of a name that is still being written is shown.
    static func named(_ said: String) -> (name: String?, rest: String) {
        let words = said.drop(while: \.isWhitespace), front = words.prefix(nameMark.count).lowercased()
        guard !front.isEmpty, nameMark.lowercased().hasPrefix(front) else { return (nil, said) }
        guard front.count == nameMark.count, let end = words.firstIndex(where: { $0 == "]" || $0.isNewline }) else { return (nil, "") }
        let name = words[..<end].dropFirst(nameMark.count).trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\"\u{201C}\u{201D}\u{300C}\u{300D}")))   // straight, curly and corner quotes
        return (name.isEmpty ? nil : name, String(words[end...].dropFirst().drop(while: \.isWhitespace)))
    }

    /// The words after the command. `thread`: the Agent's own session to go on with. `sandboxed: false`: Codex on Windows,
    /// where its sandbox takes DS Control's pipe away from its commands; it runs without one, for these turns only (the
    /// maintainer's decision for AIDA, 2026-12-23). Written as a setting: `exec resume` has no `--sandbox`.
    package static func arguments(_ agent: String, _ text: String, front: String?, thread: String?, dsctl: String, socket: String = ToolWire.socketPath(),
                                  sandboxed: Bool = true, model: String? = nil, effort: String? = nil, local: LocalAidaSkill.Binding? = nil) -> [String]? {
        if let local, agent != "codex" || !sandboxed || local.dsctl != dsctl { return nil }
        switch agent {
        case "claude":
            // `dsctl` is added to what the user's own settings allow; anything else they would be asked about is refused.
            // On Windows its first shell is PowerShell, which `Bash(…)` does not cover.
            return ["-p", prompt(text, front: front, rules: false), "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--append-system-prompt", rules(), "--allowedTools", "Bash(dsctl *)", "--allowedTools", "Bash(\"\(dsctl)\" *)"]
                + (dsctl.lowercased().hasSuffix(".exe") ? ["--allowedTools", "PowerShell(\(AgentDoor.utf8))", "--allowedTools", "PowerShell(dsctl *)", "--allowedTools", "PowerShell(& \"\(dsctl)\" *)"] : [])
                + (model.map { ["--model", $0] } ?? []) + (effort.map { ["--effort", $0] } ?? []) + (thread.map { ["--resume", $0] } ?? [])
        case "codex":
            var settings = sandboxed ? MemoTidyAgents.codexSettings(profile: "ds-control-aida", agent: name(agent), socket: local?.socket ?? socket)
                : ["-c", "sandbox_mode=\"danger-full-access\"", "-c", "shell_environment_policy.set.DSCTL_AGENT=\"\(name(agent))\""]
            if let local { settings += ["-c", "shell_environment_policy.set.DS_CONTROL_TOOL_SOCKET=\"\(local.socket)\""] }
            let options = ["--json", "--skip-git-repo-check"] + settings + (model.map { ["-m", $0] } ?? [])
                + (effort.map { ["-c", "model_reasoning_effort=\"\($0)\""] } ?? [])
            // Codex has no switch for added instructions: the first message carries them.
            if let thread { return ["exec", "resume"] + options + [thread, prompt(text, front: front, rules: false, local: local)] }
            return ["exec"] + options + [prompt(text, front: front, rules: true, local: local)]
        case "zcode", "deepseek":
            return MemoTidyAgents.gatedArguments(agent, prompt(text, front: front, rules: thread == nil), model: model, effort: effort, thread: thread)
        default: return nil
        }
    }

    /// What a turn is doing, for the line under the user's message.
    /// `dive` is Free Dive, working the computer; `dsctl` is everything else asked of DS Control (a light, a key).
    package enum Doing: String { case thinking, writing, dsctl, dive, command }

    /// Whether a command line works the computer: `dsctl pick …` or `dsctl go …`, also with `dsctl`'s path in quotes or
    /// in a shell variable. Asking for their help is not that.
    package static func dives(_ line: String) -> Bool {
        line.range(of: #"(dsctl(\.exe)?|\$\{?\w+\}?)[\\"']*\s+(--json\s+)?(pick|go)(?![\w-])(?!\s+(--help|-h)\b)"#, options: .regularExpression) != nil
    }

    /// Reads the turn's output, a line at a time. Lines that are not an event (a shell's greeting) are passed over.
    package struct Reader {
        package private(set) var thread: String?
        /// The Agent's latest words: at the end, its answer. Without the chat's name.
        package private(set) var text = ""
        /// The name it gave the chat (`askingName`).
        package private(set) var name: String?
        private var said = "" { didSet { let next = AidaTurn.named(said); text = next.rest; name = next.name ?? name } }
        package private(set) var doing = Doing.thinking
        package private(set) var error: String?
        private var rest = Data()
        package init() {}

        package mutating func read(_ data: Data) {
            rest += data
            while let end = rest.firstIndex(of: 0x0A) {
                let line = rest[rest.startIndex..<end]
                rest = Data(rest[rest.index(after: end)...])
                if let event = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] { take(event) }
            }
        }
        /// The output ended, maybe without a last line break.
        package mutating func end() { read(Data([0x0A])) }

        private mutating func command(_ line: String) { doing = !line.contains("dsctl") ? .command : AidaTurn.dives(line) ? .dive : .dsctl }
        private mutating func take(_ event: [String: Any]) {
            switch event["type"] as? String {
            // Claude Code.
            case "system": if let id = event["session_id"] as? String { thread = id }
            case "stream_event":
                guard let inner = event["event"] as? [String: Any] else { return }
                if inner["type"] as? String == "message_start" { said = "" }
                if let delta = inner["delta"] as? [String: Any], let more = delta["text"] as? String { said += more; doing = .writing }
            case "assistant":
                let parts = (event["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                for part in parts where part["type"] as? String == "tool_use" { command((part["input"] as? [String: Any])?["command"] as? String ?? "") }
                let words = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
                if !words.isEmpty { said = words }
            case "result":
                if let id = event["session_id"] as? String { thread = id }
                let result = event["result"] as? String
                if event["is_error"] as? Bool == true { error = result ?? event["subtype"] as? String ?? "error" }
                else if let result, !result.isEmpty { said = result }
            // Codex, and what `dsctl --agent-run` makes of ZCode's and DeepSeek Harness's own events.
            case "thread.started": thread = event["thread_id"] as? String ?? thread
            case "item.started", "item.completed":
                guard let item = event["item"] as? [String: Any] else { return }
                switch item["type"] as? String {
                case "agent_message": if let words = item["text"] as? String { said = words; doing = .writing }
                case "command_execution": command(item["command"] as? String ?? "")
                case "reasoning": doing = .thinking
                default: break
                }
            case "turn.completed": error = nil   // an earlier `error` was a retry
            case "turn.failed": error = (event["error"] as? [String: Any])?["message"] as? String ?? "error"
            case "error": error = event["message"] as? String ?? error
            default: break
            }
        }
    }

    /// The last fenced code block of an answer, without its fences: what goes on the clipboard.
    package static func block(_ answer: String) -> String? {
        var found: String?, open: (fence: String, lines: [String])?
        for line in answer.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let now = open {
                if trimmed.hasPrefix(now.fence), trimmed.allSatisfy({ $0 == "`" }) { found = now.lines.joined(separator: "\n"); open = nil }
                else { open?.lines.append(line) }
            } else if trimmed.hasPrefix("```") { open = (String(trimmed.prefix { $0 == "`" }), []) }
        }
        return found.flatMap { $0.isEmpty ? nil : $0 }
    }
}

extension MemoTidyAgents {
    /// The ids that can be used, in `known`'s order.
    package var usableIDs: [String] { aidaAgents.filter(\.available).map(\.id) }
    /// One turn of AIDA through the user's login shell, as the tidy job is started (`launch`).
    package func aida(_ id: String, text: String, front: String?, thread: String?, model: String? = nil, effort: String? = nil, shell: String) -> (executable: String, arguments: [String], environment: [String: String])? {
        guard let dsctl else { return nil }
        let local: LocalAidaSkill.Binding?
        if let localAidaSkill {
            guard id == "codex", !elsewhere.contains(id), !closed.contains(id), path(id) != nil,
                  let binding = localAidaSkill.binding(for: dsctl) else { return nil }
            local = binding
        } else { local = nil }
        guard let words = AidaTurn.arguments(id, text, front: front, thread: thread, dsctl: dsctl, model: model, effort: effort, local: local),
              var launch = start(id, words, as: AidaTurn.name(id), shell: shell) else { return nil }
        if let local { launch.environment[LocalAidaSkill.workspaceKey] = local.workspace.lastPathComponent }
        return launch
    }
}
