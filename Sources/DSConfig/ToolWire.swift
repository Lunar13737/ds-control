import DSBase
import Foundation

/// AC-CLI, AC-TEXT: what `dsctl` and the App agree on over the local socket. Frames are WebWire's (4-byte
/// little-endian length + a JSON object); the socket code itself is on each side (`Sources/dsctl`,
/// `Sources/ds-pad/ToolService.swift`).
///
/// v2: `dsctl` sends the words it was given, which Agent ran it, and the lines of an `apply` file (read where `dsctl`
/// runs, so the App never opens a path an Agent names): `{"v":2,"words":[…],"agent":"Claude Code","lines":[…]}`.
/// AC-COVER B5: `"inbox":"<name>"` when `dsctl` copied the call's file into the App's inbox (`ToolInbox`): a key an
/// older App does not read, for commands an older App does not have, so the version stays 2.
/// The App answers with `CLIReply.json`: `{"ok":…,"code":…,"text":…,"data":{…},"subject":…,"version":…}`.
package enum ToolWire {
    package static let version = 2
    /// How long `dsctl` waits for the App's answer (`pickClientTimeout` when waiting on the user's controller);
    /// how long the App waits for a request.
    package static let clientTimeout: TimeInterval = 15
    /// 60 s for the person's answer, up to `PickRegistry.personBusySeconds` waiting for the person to stop, and a margin.
    package static let pickClientTimeout: TimeInterval = 75 + PickRegistry.personBusySeconds
    package static let pickRunClientTimeout: TimeInterval = 300
    /// `dsctl go`: the program's longest run (`GoRegistry.maxRunSeconds`), then a person's answer on its last line and
    /// the closing read.
    package static let goClientTimeout: TimeInterval = GoRegistry.maxRunSeconds + 75
    package static let readTimeout: TimeInterval = 2

    /// `dsctl pick <id>...`, `pick fill`, `pick insert`, and `pick scroll` may wait up to 60 s for the user on the
    /// controller (`confirm` / `guide` / queue), and `pick target` for the person to stop before it starts an app; `pick run` may step through multiple confirmations.
    package static func clientTimeout(for words: [String]) -> TimeInterval {
        let plain = (try? CLIArgs.parse(words)).map { [$0.command] + $0.words } ?? words.filter { !$0.hasPrefix("--") }
        if plain.first == "go" { return goClientTimeout }
        guard plain.first == "pick", plain.count >= 2 else { return clientTimeout }
        let second = plain[1].lowercased()
        if second == PickRegistry.scriptSubcommand {
            return pickRunClientTimeout
        }
        if PickVocabulary.isElementID(plain[1]) || PickRegistry.actingSubcommands.contains(second) || second == "target" {
            return pickClientTimeout
        }
        return clientTimeout
    }
    /// The largest `apply` file `dsctl` reads.
    package static let maxInput = 256 * 1024
    /// The largest request the App reads: the file's lines, the words and the envelope.
    package static let maxRequest = maxInput * 2 + 16 * 1024

    /// `dsctl.sock` in the data folder; `DS_CONTROL_TOOL_SOCKET` overrides it (tests).
    package static func socketPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let path = environment["DS_CONTROL_TOOL_SOCKET"], !path.isEmpty { return path }
        return AppFolders.data() + "/dsctl.sock"
    }

    package static func request(_ request: CLIRequest) -> [String: Any] {
        var o: [String: Any] = ["v": version, "words": request.words]
        if let agent = request.agent { o["agent"] = agent }
        if let lines = request.lines { o["lines"] = lines }
        if let inbox = request.inbox { o["inbox"] = inbox }
        return o
    }

    /// The call, or a `PROTOCOL` refusal (another version of `dsctl`, or not a call at all).
    package static func parse(_ o: [String: Any]) throws -> CLIRequest {
        guard o["v"] as? Int == version, let words = o["words"] as? [String] else { throw mismatch }
        let agent = (o["agent"] as? String).map { String($0.prefix(60)) }.flatMap { $0.isEmpty ? nil : $0 }
        var request = CLIRequest(words: words, agent: agent, lines: o["lines"] as? [String])
        request.inbox = (o["inbox"] as? String).flatMap { ToolInbox.valid($0) ? $0 : nil }
        return request
    }

    /// Optional intermediate progress frame streamed while waiting on the controller (`{"v":2,"progress":"..."}`).
    package static func progressFrame(_ message: String) -> [String: Any] {
        ["v": version, "progress": message]
    }
    package static func progress(_ o: [String: Any]) -> String? {
        guard o["code"] == nil, let note = o["progress"] as? String, !note.isEmpty else { return nil }
        return note
    }

    /// The App's answer as a reply; an answer without text is an App of another version.
    package static func reply(_ o: [String: Any]) -> CLIReply {
        guard let text = o["text"] as? String, let code = o["code"] as? String else { return CLIReply.refused(mismatch, write: false) }
        return CLIReply(code: code, lines: text.isEmpty ? [] : text.components(separatedBy: "\n"), data: o["data"] as? [String: Any] ?? [:],
                        subject: o["subject"] as? String, version: o["version"] as? String)
    }

    static var mismatch: CLIProblem {
        L10n.using(CLIEngine.language) { CLIProblem("PROTOCOL", [L10n.t("cli.wire.version.error")]) }
    }
    /// The App closed the connection or sent something that is not an answer.
    package static var broken: CLIReply {
        L10n.using(CLIEngine.language) { CLIReply(code: "PROTOCOL", lines: [L10n.t("cli.wire.broken.error")]) }
    }
    /// The App did not answer in `seconds`.
    package static func timedOut(after seconds: TimeInterval = clientTimeout) -> CLIReply {
        L10n.using(CLIEngine.language) {
            CLIReply(code: "BUSY", lines: [L10n.t("cli.wire.timeout.error", ["seconds": Int(seconds)]), L10n.t("cli.busy.hint")])
        }
    }
    package static var timedOut: CLIReply { timedOut(after: clientTimeout) }
}

/// AC-TEXT: which Agent ran `dsctl`, from the environment its tools set, for the call log and `dsctl history`.
/// `DSCTL_AGENT` names it outright; nil means a person (or an Agent this list does not know).
package enum CLIAgent {
    /// An environment variable an Agent sets for the commands it runs, and the Agent's name.
    static let known: [(variable: String, name: String)] = [   // l10n: data (product names)
        ("CLAUDECODE", "Claude Code"),
        ("CODEX_SANDBOX", "Codex"),
        ("CODEX_SANDBOX_NETWORK_DISABLED", "Codex"),
        ("GEMINI_CLI", "Gemini CLI"),
        ("OPENCODE", "OpenCode"),
    ]

    /// AIDA and the tidy job: DS Control started this Agent, so it is running whatever a connection says.
    package static func startedByApp(_ name: String?) -> Bool { name.map { $0.hasSuffix("-aida") || $0.hasSuffix(CLIMemoTidy.jobSuffix) } ?? false }

    package static func name(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let given = environment["DSCTL_AGENT"]?.trimmingCharacters(in: .whitespacesAndNewlines), !given.isEmpty {
            return String(given.prefix(60))
        }
        return known.first { !(environment[$0.variable] ?? "").isEmpty }?.name
    }
}
