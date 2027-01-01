// AC-CLI, AC-TEXT: `dsctl`, the way an Agent (or a person) reads and changes DS Control's configuration.
// It hands its words to the running App over a local socket; when the App is not
// running it runs the same engine on the file itself, read-only. It prints the reply's text (`--json`: the same reply
// as one JSON object) and exits 0 when done or already so, 1 when refused, 2 when the command is written wrong.
import DSBase
import DSConfig
import Foundation
import PlatformHost
import WebWire
import XboxCore

PlatformHost.ignoreBrokenPipes()
// XP-114: the same bytes on every system (Windows would otherwise turn each line feed into two bytes; Agents read this).
PlatformHost.binaryStandardIO()
let started = Date()

// Hidden options for tests and the maintainer: `--offline` never asks the App, `--config <path>` reads another file,
// `--capabilities` prints what this build's tool can do, one per line (the packaging script writes it into Info.plist).
var words: [String] = [], offline = false, configPath: String? = nil
var given = Array(CommandLine.arguments.dropFirst())[...]
// The optional Fusion panel's read-only namespace. It never contacts the running app.
if given.starts(with: ["--controller", "xbox"]) {
    let query = given.dropFirst(2).filter { $0 != "--json" }
    guard query.count <= 1 else { exit(2) }
    // No GameController adapter or Fusion panel is shipped on Windows.
    // Refuse before looking up the user's files, including for --capabilities.
    if Runtime.windows {
        emit(L10n.using(CLIEngine.language) {
            .refused(CLIProblem("UNAVAILABLE", subject: "xbox",
                [L10n.t("app.tool.notYetAvailable.error", ["ref": "dsctl --controller xbox"])]), write: false)
        }, json: given.contains("--json"))
    }
    do {
        let data: Data
        switch query.first {
        case nil, "settings", "status":
            data = try JSONEncoder().encode(XboxStore.installation(localBuild: AppFolders.localBuild).load())
        case "capabilities", "--capabilities":
            data = try JSONSerialization.data(withJSONObject: [
                "family": "xbox", "profile": "Fusion C", "backend": "GameController",
                "hardwareVerified": false, "imu": false, "direct": false, "adaptiveTriggers": false,
                "lockScreenOnLock": false, "emergency": "view+menu"
            ], options: [.sortedKeys])
        default: exit(2)
        }
        try? FileHandle.standardOutput.write(contentsOf: data + Data([10]))
        exit(0)
    } catch { exit(1) }
}
if given.contains("--capabilities") {
    print(ToolCapabilities.list.joined(separator: "\n"))
    exit(0)
}
if given.first == "--agent-run" { AgentRun.run(Array(given.dropFirst())) }
if given.first == "-NoLogo", let door = ProcessInfo.processInfo.environment[AgentDoor.marker] { AgentRun.knock(Array(given), door) }
if given.first == "--agent-gate" { AgentRun.gate(Array(given.dropFirst())) }
while let word = given.popFirst() {
    if word == "--offline" { offline = true }
    else if word == "--config", let path = given.popFirst() { configPath = path }
    else if word.hasPrefix("--config=") { configPath = String(word.dropFirst("--config=".count)) }
    else { words.append(word) }
}

func emit(_ reply: CLIReply, json: Bool) -> Never {
    if json {
        let data = (try? JSONSerialization.data(withJSONObject: reply.json, options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted])) ?? Data()
        try? FileHandle.standardOutput.write(contentsOf: data + Data("\n".utf8))
    } else if !reply.lines.isEmpty {
        // A reader that stops early (`dsctl keys | head -3`) closes the pipe: the rest is dropped (`write(_:)` would raise).
        try? (reply.ok ? FileHandle.standardOutput : FileHandle.standardError).write(contentsOf: Data((reply.text + "\n").utf8))
    }
    exit(reply.ok ? 0 : ["USAGE", "NO_COMMAND", "BAD_VALUE", "BAD_ACTION", "TOO_LONG"].contains(reply.code) ? 2 : 1)
}

var request = CLIRequest(words: words, agent: CLIAgent.name())

// `apply <file|->`, `pick run <file|->`, `go` (standard input) and `--file <file|->` (a cue or an effect as JSON): the file is read here,
// so the App never opens a path an Agent names.
if let args = try? CLIArgs.parse(words), !args.flags.contains("--help"),
   let name = (args.command == "apply" && args.words.count == 1 ? args.words[0]
               : args.command == "pick" && args.words.count == 2 && args.words[0].lowercased() == PickRegistry.scriptSubcommand ? args.words[1]
               : args.command == "go" && args.words.isEmpty ? "-"
               : args.values["--file"]) {
    func refuse(_ key: String) -> Never {
        emit(L10n.using(CLIEngine.language) {
            .refused(CLIProblem("FILE", subject: name, [L10n.t(key, ["file": name, "size": ToolWire.maxInput / 1024])]), write: true)
        }, json: request.json)
    }
    let handle = name == "-" ? FileHandle.standardInput : FileHandle(forReadingAtPath: Paths.expandingTilde(name))
    guard let handle, let data = try? handle.read(upToCount: ToolWire.maxInput + 1) ?? Data() else { refuse("cli.apply.unreadable.error") }
    guard data.count <= ToolWire.maxInput else { refuse("cli.apply.tooLarge.error") }
    guard let text = String(data: data, encoding: .utf8) else { refuse("cli.apply.notText.error") }
    request.lines = CLIWords.lines(text)
}

// `voice import <file>`: the file is copied into the App's inbox here (`ToolInbox`), so the App reads the copy and never
// a path an Agent names. The copy is removed once the App has answered (or is not there to answer).
var inboxed: String?
if !offline, let name = CLICommands.handedFile(words) {
    do { inboxed = try ToolInbox.put(URL(fileURLWithPath: Paths.expandingTilde(name))) } catch let failure as ToolInbox.Failure {
        emit(L10n.using(CLIEngine.language) {
            .refused(CLIProblem("FILE", subject: name, [L10n.t(failure.key, ["file": name, "size": ToolInbox.maxBytes / 1_000_000])]), write: true)
        }, json: request.json)
    } catch {
        emit(L10n.using(CLIEngine.language) {
            .refused(CLIProblem("FILE", subject: name, [L10n.t("cli.inbox.unreadable.error", ["file": name, "size": ToolInbox.maxBytes / 1_000_000])]), write: true)
        }, json: request.json)
    }
    request.inbox = inboxed
}

// The App first.
if !offline, let reply = ask(request) {
    if let inboxed { ToolInbox.remove(inboxed) }
    emit(reply, json: request.json)
}
if let inboxed { ToolInbox.remove(inboxed) }

// Offline: the same engine on the file itself, read-only. A file that does not pass the checks is not described:
// what `resolve` gives back then is the built-in configuration, not the user's.
// AC-COVER B5: `assets/` is next to the configuration file it belongs to (its voices are checked and listed there).
if let configPath { Assets.shared = Assets(root: URL(fileURLWithPath: Paths.expandingTilde(configPath)).deletingLastPathComponent()) }
let resolution = L10n.using(CLIEngine.language) { Configuration.resolve(arguments: configPath.map { ["--config", $0] } ?? []) }
let file = resolution.path ?? (configPath.map { Paths.expandingTilde($0) }
    ?? AppFolders.configuration() + "/config.json")
let folder = URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("history", isDirectory: true)
let host = OfflineHost(current: resolution.configuration,
                       history: FileManager.default.fileExists(atPath: folder.path) ? folder : nil,
                       notRead: resolution.error.map { (shortened(file), $0) },
                       unreachable: !offline && (CLIAgent.startedByApp(request.agent) || PlatformHost.localSocket.isKept(from: ToolWire.socketPath())))
var reply: CLIReply?
CLIEngine(host: host).run(request) { reply = $0 }
let answer = reply ?? ToolWire.broken
if host.history != nil || resolution.path != nil {
    ToolCalls.append(ToolCalls.line(source: "offline", request: request, reply: answer, ms: Int(Date().timeIntervalSince(started) * 1000)), in: folder)
}
emit(answer, json: request.json)

/// What `dsctl` has without the App: the file, its history, the Skill in this bundle. Nothing is written.
final class OfflineHost: CLIHost {
    let current: Configuration
    let history: ConfigHistory?
    let callFolder: URL?
    let notRead: (file: String, error: String)?
    let unreachable: Bool
    init(current: Configuration, history folder: URL?, notRead: (file: String, error: String)?, unreachable: Bool) {
        self.current = current; self.unreachable = unreachable
        history = folder.map { ConfigHistory(directory: $0) }
        callFolder = folder
        self.notRead = notRead
    }
    var runtime: CLIRuntime {
        var runtime = CLIRuntime(running: false, uiLanguage: L10n.appLanguage,
                                 appVersion: AppBundle.version() ?? "dev")   // l10n: data (a version for builds without one)
        runtime.unreachable = unreachable
        return runtime
    }
    var canWrite: Bool { false }
    func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) {
        completion(ConfigCommitResult(before: current.version, version: current.version))
    }
    func skillStatus() -> [String: Any] {
        ToolSkill.bundledFiles().map { ToolSkill(home: ToolSkill.home(), files: $0).status() } ?? ["targets": [Any](), "agents": [Any]()]
    }
}

/// `~/.config/ds-pad/config.json` rather than the whole path, as the user would write it.
func shortened(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

/// The App's answer, or nil when it is not running (no socket, nobody listening).
/// XP-103: the socket is PAL's LocalSocketClient, the system's own (PlatformHost): on macOS the Unix-domain socket this
/// opened itself before; on Windows nobody listens yet, so dsctl answers from the file.
func ask(_ request: CLIRequest) -> CLIReply? {
    let waitSeconds = ToolWire.clientTimeout(for: request.words)
    guard let connection = PlatformHost.localSocket.connect(ToolWire.socketPath(), seconds: Int(waitSeconds)) else { return nil }
    defer { connection.close() }

    guard let frame = try? WebWire.frame(ToolWire.request(request)), connection.write(frame) else { return ToolWire.broken }
    var decoder = WebWire.Decoder()
    while true {
        let bytes: Data
        switch connection.read(most: 65536) {
        case .timedOut: return ToolWire.timedOut(after: waitSeconds)
        case .ended: return ToolWire.broken
        case .bytes(let data): bytes = data
        }
        guard let payloads = try? decoder.append(bytes) else { return ToolWire.broken }
        for payload in payloads {
            guard let object = try? WebWire.object(payload) else { return ToolWire.broken }
            if let note = ToolWire.progress(object) {
                if !request.json {
                    try? FileHandle.standardError.write(contentsOf: Data((note + "\n").utf8))
                }
                continue
            }
            return ToolWire.reply(object)
        }
    }
}
