// HARNESS: `dsctl --agent-run`, how the App starts ZCode and DeepSeek Harness (through the user's login shell, like the
// other Agents), and `dsctl --agent-gate`, what DeepSeek Harness's shell asks before it runs a command. Both hidden.
// What is said and allowed is DSConfig's (`ZCodeTurn`, `DeepSeekTurn`, `AgentGate`); here is only the process.
import DSBase
import DSConfig
import Foundation

enum AgentRun {
    /// `--agent-gate <memo|dsctl> <command>`: exit 0 when it may run.
    static func gate(_ words: [String]) -> Never {
        guard words.count == 2, let scope = AgentGate.Scope(rawValue: words[0]) else { exit(2) }
        if AgentGate.allows(words[1], scope, dsctl: dsctl) { exit(0) }
        say(AgentGate.refusal(scope), to: .standardError)
        exit(126)
    }

    private static let environment = ProcessInfo.processInfo.environment
    /// This tool, by the path the Skill writes.
    private static let dsctl = environment["DS_CONTROL_DSCTL_DIR"].map { $0 + "/dsctl" } ?? Bundle.main.executablePath ?? "dsctl"

    /// `--agent-run <zcode|deepseek> [--model m] [--effort e] [--thread t] -- <prompt>`
    static func run(_ words: [String]) -> Never {
        guard let id = words.first, environment[AgentPrograms.marker] == id, let split = words.firstIndex(of: "--"), words.count == split + 2 else { fail("only DS Control starts an Agent this way", 2) }
        var options: [String: String] = [:]
        for at in stride(from: 1, to: split - 1, by: 2) { options[words[at]] = words[at + 1] }
        let home = URL(fileURLWithPath: Paths.home, isDirectory: true)
        guard let program = environment[AgentPrograms.place] ?? AgentPrograms.path(id, AgentCommands(home: home)) else { fail("command not found: \(id)", 127) }
        let scope: AgentGate.Scope = environment["DSCTL_AGENT"]?.hasSuffix("-aida") == true ? .dsctl : .memo
        let door = id == "deepseek" && isWindows(program)
        let prompt = words[split + 1] + "\n\n[" + (door ? AgentDoor.refusal(scope) : AgentGate.refusal(scope)) + "]"
        let folder = Paths.currentFolder
        if id == "zcode" { zcode(program, prompt, folder, options, scope) }
        deepseek(program, prompt, folder, options, scope, home)
    }

    private static func isWindows(_ program: String) -> Bool { program.lowercased().hasSuffix(".exe") }

    /// This tool as the shell of DeepSeek Harness on Windows, inside its sandbox (`AgentDoor`).
    static func knock(_ words: [String], _ door: String) -> Never {
        guard let text = AgentDoor.text(words) else { exit(126) }
        guard let answer = AgentDoor.ask(text, door: door) else { fail("DS Control does not answer", 1) }
        try? FileHandle.standardOutput.write(contentsOf: answer.out)
        try? FileHandle.standardError.write(contentsOf: answer.err)
        exit(answer.code)
    }
    /// The same command outside it, when it may run.
    private static func answer(_ text: String, _ scope: AgentGate.Scope) -> AgentDoor.Answer {
        guard let command = AgentDoor.command(text, scope, dsctl: dsctl) else { return .init(code: 126, out: Data(), err: Data((AgentDoor.refusal(scope) + "\n").utf8)) }
        let child = Process(), input = Pipe(), out = Pipe(), err = Pipe()
        child.executableURL = URL(fileURLWithPath: dsctl); child.arguments = command.words
        var environment = environment
        environment[AgentPrograms.marker] = nil
        child.environment = environment
        child.standardInput = input; child.standardOutput = out; child.standardError = err
        do { try child.run() } catch { return .init(code: 127, out: Data(), err: Data("\(error)\n".utf8)) }
        // Each on its own thread: a full pipe would stop the other two.
        nonisolated(unsafe) var said = Data()
        let read = DispatchGroup()
        DispatchQueue.global().async(group: read) { said = err.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async { try? input.fileHandleForWriting.write(contentsOf: Data((command.input ?? "").utf8)); try? input.fileHandleForWriting.close() }
        let told = out.fileHandleForReading.readDataToEndOfFile()
        read.wait(); child.waitUntilExit()
        return .init(code: child.terminationStatus, out: told, err: said)
    }

    private static func zcode(_ program: String, _ prompt: String, _ folder: String, _ options: [String: String], _ scope: AgentGate.Scope) -> Never {
        let words = AgentPrograms.zcode(program), input = Pipe(), windows = isWindows(program)
        let bash = windows ? AgentPrograms.gitBash(environment) { FileManager.default.fileExists(atPath: $0) } : nil
        if windows, bash == nil { fail("ZCode needs Git for Windows (its bash) to run dsctl", 1) }
        // Git's bash would turn a word that begins with "/" into a Windows path.
        let plain = windows ? ["MSYS_NO_PATHCONV": "1", "MSYS2_ARG_CONV_EXCL": "*"] : [:]
        var turn = ZCodeTurn(prompt: prompt, folder: folder, model: options["--model"], effort: options["--effort"], thread: options["--thread"],
                             scope: scope, dsctl: dsctl, bash: bash)
        func take(_ step: ZCodeTurn.Step) -> Int32? {
            step.out.forEach { say($0) }
            for line in step.send { try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8)) }
            return step.done
        }
        let child = start(program, words.arguments, words.environment.merging(plain) { $1 }, input: input)
        _ = take(turn.start())
        var code: Int32?
        child.lines { line in
            code = take(turn.receive(line))
            return code == nil
        }
        // The session is kept by ZCode; closing its input ends the server.
        try? input.fileHandleForWriting.close()
        child.end()
        guard let code else { fail("ZCode ended before the turn did", 1) }
        exit(code)
    }

    private static func deepseek(_ program: String, _ prompt: String, _ folder: String, _ options: [String: String], _ scope: AgentGate.Scope, _ home: URL) -> Never {
        // In the App's own folder for these runs, written again each time.
        let own = folder + "/.deepseek", shell = own + "/bin", patch = own + "/patch.yml"
        let desktop = try? String(contentsOf: home.appendingPathComponent(".dsh/profiles/desktop/cordis.patch.yml"), encoding: .utf8)
        let choice = DeepSeekTurn.choice(model: options["--model"], effort: options["--effort"], account: AgentPrograms.deepseekAccount(home), desktop: desktop)
        if isWindows(program) { behindDoor(program, prompt, own, patch, choice, options, scope) }
        do {
            try FileManager.default.createDirectory(atPath: shell, withIntermediateDirectories: true)
            try Files.writePrivate(Data(DeepSeekTurn.patch(choice).utf8), to: patch)
            try Files.writeProgram(Data(AgentGate.script(scope, dsctl: dsctl).utf8), to: shell + "/bash")
        } catch { fail("\(error)", 1) }
        var turn = DeepSeekTurn()
        let child = start(program, DeepSeekTurn.arguments(prompt, patch: patch, thread: options["--thread"]),
                          ["PATH": shell + ":" + (environment["PATH"] ?? "")], input: nil)
        child.lines { line in turn.receive(line).forEach { say($0) }; return true }
        let code = child.end()
        exit(code == 0 && !turn.complete ? 1 : code)
    }

    /// On Windows. The Agent's folder is one with nothing in it but the door: its sandbox may write there, and marks it so.
    private static func behindDoor(_ program: String, _ prompt: String, _ own: String, _ patch: String, _ choice: DeepSeekTurn.Choice,
                                   _ options: [String: String], _ scope: AgentGate.Scope) -> Never {
        let room = own + "/room", door = room + "/" + UUID().uuidString
        do {
            // Left by a turn that was stopped.
            for old in (try? FileManager.default.contentsOfDirectory(atPath: room)) ?? [] { try? FileManager.default.removeItem(atPath: room + "/" + old) }
            try FileManager.default.createDirectory(atPath: door, withIntermediateDirectories: true)
            try Files.writePrivate(Data(DeepSeekTurn.patch(choice, shell: dsctl).utf8), to: patch)
        } catch { fail("\(error)", 1) }
        var turn = DeepSeekTurn()
        let words = AgentPrograms.deepseek(program)
        let child = start(program, words.arguments + DeepSeekTurn.arguments(prompt, patch: patch, thread: options["--thread"]),
                          words.environment.merging([AgentDoor.marker: door]) { $1 }, input: nil, folder: room)
        let process = child.process
        Thread.detachNewThread { AgentDoor.serve(door, while: { process.isRunning }) { answer($0, scope) } }
        child.lines { line in turn.receive(line).forEach { say($0) }; return true }
        let code = child.end()
        try? FileManager.default.removeItem(atPath: door)
        exit(code == 0 && !turn.complete ? 1 : code)
    }

    // MARK: The process

    private struct Child {
        let process: Process, output: Pipe
        /// Each line as it comes, until there are no more or `take` says stop.
        func lines(_ take: (String) -> Bool) {
            var rest = Data()
            while true {
                let more = output.fileHandleForReading.availableData
                if more.isEmpty { break }
                rest += more
                while let end = rest.firstIndex(of: 0x0A) {
                    let line = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
                    rest = Data(rest[rest.index(after: end)...])
                    if !take(line) { return }
                }
            }
            if !rest.isEmpty { _ = take(String(decoding: rest, as: UTF8.self)) }
        }
        /// Waits for it, at most three seconds once nothing more is wanted of it.
        @discardableResult func end() -> Int32 {
            for _ in 0..<150 where process.isRunning { Thread.sleep(forTimeInterval: 0.02) }
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            return process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
        }
    }

    private static func start(_ program: String, _ words: [String], _ extra: [String: String], input: Pipe?, folder: String? = nil) -> Child {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = words
        var environment = environment
        environment[AgentPrograms.marker] = nil
        process.environment = environment.merging(extra) { $1 }
        if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        process.standardOutput = output
        process.standardInput = input ?? FileHandle.nullDevice
        // Stopped by the App: the Agent goes too.
        StopRequest.heard { if process.isRunning { process.terminate() }; exit(143) }
        do { try process.run() } catch { fail("\(error)", 127) }
        return Child(process: process, output: output)
    }

    private static func say(_ line: String, to handle: FileHandle = .standardOutput) { try? handle.write(contentsOf: Data((line + "\n").utf8)) }
    private static func fail(_ message: String, _ code: Int32) -> Never { say("error: " + message, to: .standardError); exit(code) }
}
