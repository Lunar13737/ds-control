// AIDA: a small chat over the app in front, with the user's own Agent (Claude Code, Codex,
// ZCode or DeepSeek Harness) behind it. What it does is here, shared by both systems; its window is DSApp's
// `AidaPage` and its page is `aida.html`. Everything here is on the engine.
//
// The page is a text box with the keyboard, and the user's own keys type into it. While it has the keyboard, the controller's
// ✕ ○, directions, Options and sticks move around in it instead (`AidaKeys`): sent on to the page here (`pad`).
// Two things happen without the Agent: the last code block of an answer goes on the clipboard, and while the Agent works
// the computer the chat gives way to the step strip (`AgentPickService.onWorking`).
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

/// The window with the page in it.
package protocol AidaSurface: AnyObject {
    /// Over the app in front, with the keyboard in it.
    func show()
    /// Away; the keyboard goes back to the app in front at once. Answers how long until its body dives off the screen, when
    /// the window acts that out.
    func hide() -> Double?
    /// That much further right and up, kept on its screen; true when it had to be held back. `placed`: it stays there.
    func move(x: Double, y: Double) -> Bool
    func placed()
    /// Into the step strip, or back out of it (the strip is the presence's own window).
    func fold(_ folded: Bool)
    /// The keyboard is in it.
    var keyboard: Bool { get }
    /// Calls a function of the page with one argument, a JSON value; nil calls it without.
    func call(_ function: String, _ argument: Any?)
}

/// The chats, in `aida.json`: their names, the Agent's own session to go on with, and the words shown. The Agent keeps
/// its session itself.
package struct AidaChats: Codable, Equatable {
    package struct Line: Codable, Equatable {
        package var me: Bool, text: String
        /// Why there is no answer (`CLIMemoTidy.classify`, `stopped`, `noCommand`, `other`), with `text` the Agent's own error.
        package var failed: String?
    }
    package struct Chat: Codable, Equatable {
        package var id: String, name: String, agent: String, thread: String? = nil, lines: [Line] = []
    }
    package var chats: [Chat] = [], current: String?
    /// The Agent chosen when the chat was last in view: once the settings (`AidaSettings`) say another, a new chat starts.
    package var agent: String?
    package static let keep = 20
    package init() {}
    package var index: Int? { chats.firstIndex { $0.id == current } }
}

package final class AidaFlow {
    package struct Port {
        /// The Agents that can be used here, best first (`MemoTidyAgents.known`'s ids).
        package var agents: () -> [String]
        package var launch: (_ agent: String, _ text: String, _ front: String?, _ thread: String?, _ options: AidaSettings.Options) -> MemoTidyRunner.Launch?
        package var start: (MemoTidyRunner.Launch, _ directory: URL, _ log: URL, _ exit: @escaping (Int32) -> Void) throws -> MemoTidyRunner.Job
        /// The name of the app in front.
        package var front: () -> String?
        package var clipboard: (String) -> Void
        /// The turn of this Agent name is over: its control of the computer ends too.
        package var finished: (String) -> Void
        package var shell: () -> String
        package var cue: (String) -> Void
        /// The page's `padCue`; answers why not, or nil (`PadRequests.handle`).
        package var pad: (_ type: String, _ payload: [String: Any]) -> String?
        package init(agents: @escaping () -> [String], launch: @escaping (String, String, String?, String?, AidaSettings.Options) -> MemoTidyRunner.Launch?,
                     start: @escaping (MemoTidyRunner.Launch, URL, URL, @escaping (Int32) -> Void) throws -> MemoTidyRunner.Job,
                     front: @escaping () -> String?, clipboard: @escaping (String) -> Void, finished: @escaping (String) -> Void,
                     shell: @escaping () -> String = { Configuration.live.appearance.shell }, cue: @escaping (String) -> Void = { HapticEvents.shared.emit($0) },
                     pad: @escaping (String, [String: Any]) -> String? = { _, _ in nil }) {
            self.agents = agents; self.launch = launch; self.start = start; self.front = front; self.clipboard = clipboard
            self.finished = finished; self.shell = shell; self.cue = cue; self.pad = pad
        }
    }
    private struct Turn { let id = UUID(), agent: String; var job: MemoTidyRunner.Job?, reader = AidaTurn.Reader(), offset: UInt64 = 0, watch: Cancellation? }

    private let folder: URL, port: Port, surface: AidaSurface, settings: AidaSettings
    package private(set) var store = AidaChats()
    package private(set) var visible = false, folded = false
    private var turn: Turn?, ready = false
    /// The page handles the controller (`padReady`); a name is being written in it (`padFocus`).
    private var pagePad = false, editing = false
    /// The Agents that can be used, looked up when the chat opens (it reads their files).
    private var usable: [String] = []
    private func lookUp() { usable = port.agents() }
    /// The app the user was in when the chat opened.
    private var front: String?
    /// The line of the chat in view whose text is on the clipboard.
    private var copied: Int?
    /// What AIDA is doing, or how the last turn ended until something else begins: the body's motion and both lights.
    private var mood: AidaMood? { didSet { AidaLight.shared.mood = mood } }
    private var glow: Cancellation?, glowing = "", heard: Bool?, splash: Cancellation?
    private var dragging = false, atEdge = false
    private var file: URL { folder.appendingPathComponent("aida.json") }
    private var log: URL { folder.appendingPathComponent("aida/last.log") }
    package var busy: Bool { turn != nil }

    package init(folder: URL = MemoTidyRunner.Environment.folder, port: Port, surface: AidaSurface, local: LocalStore = .shared) {
        self.folder = folder; self.port = port; self.surface = surface; settings = AidaSettings(local: local, folder: folder)
        if let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode(AidaChats.self, from: data) { store = kept }
        // Before 0.6.1 the user's first sentence was the name: such a chat has none, and gets one with its next answer.
        for at in store.chats.indices where store.chats[at].name == Self.name(Self.opening(store.chats[at])) { store.chats[at].name = "" }
    }

    // MARK: The window

    /// L1 + R1: opens the chat, or puts it away. A turn goes on while it is away.
    package func toggle() {
        guard !folded else { return }   // the strip has its own stop
        if visible { close(); return }
        front = port.front(); lookUp(); follow()
        visible = true; splash?.cancel()
        port.cue("aida-open")
        surface.show(); push(); light()
    }
    package func close() {
        guard visible, !folded else { return }
        visible = false
        port.cue("aida-close")
        if let dive = surface.hide() { splash = AppEngine.loop.schedule(after: dive) { [weak self] in self?.port.cue("aida-dive") } }
        push(); light()
    }
    /// L2 + the right stick (`AidaDrag`), as fast and with the same cues as the floating keyboard.
    package func drag(_ event: AidaDrag.Event) {
        switch event {
        case .move(let x, let y, let dt):
            guard visible, !folded else { return }
            if !dragging { dragging = true; atEdge = false; port.cue("aida-move") }
            let length = (x * x + y * y).squareRoot(), step = PadKeyboardService.dragStep(length, dt: dt)
            guard step > 0 else { return }
            let edge = surface.move(x: x / length * step, y: y / length * step)
            if edge, !atEdge { port.cue("aida-edge") }
            atEdge = edge
        case .end:
            if dragging { surface.placed() }
            dragging = false
        }
    }
    /// What of the controller is the page's now (`InputCoordinator.aidaReach`).
    package var reach: AidaKeys.Reach { visible && !folded && ready && pagePad && surface.keyboard ? (editing ? .edit : .page) : .away }
    package func pad(_ message: PadMessage) { if ready { surface.call("window.__dsControl?.receive", message.object) } }
    /// The step strip shows an act of this Agent, or went (nil).
    package func working(_ agent: String?) {
        let on = turn.map { AidaTurn.name($0.agent) == agent } ?? false
        guard on != folded else { return }
        folded = on
        if visible { surface.fold(on) }
        light()
    }
    /// While the chat is in view its controller wears the light of the one in the user's hands, sent as it changes.
    private func light() {
        glow?.cancel(); glow = nil; glowing = ""; heard = nil
        guard visible, !folded else { return }
        glow = AppEngine.loop.schedule(after: 0, repeating: 0.04) { [weak self] in
            guard let self, ready else { return }
            let hears = AidaLight.shared.listening
            if hears != heard { heard = hears; surface.call("window.__dsAida?.listen", hears) }
            let next = AidaLight.shared.body(settings: Configuration.live.light).map(LightNames.hex) ?? ""
            guard next != glowing else { return }
            glowing = next
            surface.call("window.__dsAida?.light", next)
        }
    }
    /// The page started over.
    package func reloaded() { ready = false; pagePad = false; editing = false; glowing = ""; heard = nil }

    // MARK: The page

    package func receive(_ message: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        let text = message["text"] as? String ?? ""
        switch message["type"] as? String {
        case "ready": ready = true; push()
        case "send": send(text)
        case "stop": stop()
        case "close", "cancel": close()
        case "new": leave(); start(new: nil); save(); push()
        case "open": if store.chats.contains(where: { $0.id == text }), text != store.current { leave(); store.current = text; save(); push() }
        case "rename":
            let name = Self.name(text)
            if let at = store.index, !name.isEmpty { store.chats[at].name = name; save(); push() }
        case "agent":
            if MemoTidyAgents.known.contains(where: { $0.id == text }) { settings.set(agent: text); leave(); store.agent = text; start(new: text); save(); push() }
        case "padReady", "padCue", "padFocus":
            let type = message["type"] as? String ?? ""
            guard let payload = message["payload"] as? [String: Any], Set(payload.keys) == PadRequests.types[type] else { reply(nil, "bad message"); return }
            if type == "padReady" { pagePad = payload["ready"] as? Bool ?? false }
            if type == "padFocus" { editing = ["edit", "native"].contains(payload["kind"] as? String) }
            if type == "padCue", let reason = port.pad(type, payload) { reply(nil, reason); return }
        case "copied": copied = message["line"] as? Int; port.cue("aida-copied"); push()
        default: reply(nil, "bad message"); return
        }
        reply(nil, nil)
    }
    /// A name is one line, at most 40 characters.
    private static func name(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
    }
    private static func opening(_ chat: AidaChats.Chat) -> String { chat.lines.first { $0.me }?.text ?? "" }
    /// The name its Agent or the user gave it. Without one (the first turn failed) a chat goes by its first words, cut
    /// short, to be found again in the menu; until that turn is over it has none.
    private static func title(_ chat: AidaChats.Chat) -> String {
        guard chat.name.isEmpty, chat.lines.count > 1 else { return chat.name }
        let words = name(opening(chat))
        return words.count > 12 ? String(words.prefix(12)) + "…" : words
    }

    private func push() {
        guard ready else { return }
        let at = store.index
        let chat = at.map { store.chats[$0] }
        surface.call("window.__dsAida?.update", [
            "open": visible, "shell": port.shell(), "name": chat.map(Self.title) ?? "",
            "lines": (chat?.lines ?? []).map { ["me": $0.me, "text": $0.text, "failed": $0.failed ?? ""] as [String: Any] },
            "doing": turn?.reader.doing.rawValue ?? "", "mood": mood?.rawValue ?? "", "writing": turn?.reader.text ?? "", "copied": copied ?? -1,
            "chats": store.chats.map { ["id": $0.id, "name": Self.title($0), "current": $0.id == store.current] as [String: Any] },
            "agent": chat?.agent ?? agent ?? "", "agents": usable,
        ] as [String: Any])
    }

    // MARK: The chats

    private var agent: String? { settings.agent(among: usable, tidy: MemoSession.shared.tidy?.settings.agent) }
    /// Another Agent was chosen in the settings since the chat was last in view: the next words are for that one. The old
    /// chats stay in the menu, each with its own Agent. A turn that is still going is left alone until it is over.
    private func follow() {
        guard turn == nil, let chosen = settings.agent, chosen != store.agent, usable.contains(chosen) else { return }
        let first = store.agent == nil && store.index.map { store.chats[$0].agent == chosen } ?? true
        store.agent = chosen
        if !first { leave(); start(new: chosen) }
        save()
    }
    /// A chat with nothing in it is not kept beside another.
    private func start(new wanted: String?) {
        store.chats.removeAll { $0.lines.isEmpty }
        let chat = AidaChats.Chat(id: UUID().uuidString, name: "", agent: wanted ?? agent ?? "")
        store.chats.insert(chat, at: 0)
        store.chats = Array(store.chats.prefix(AidaChats.keep)); store.current = chat.id
    }
    /// Another chat comes into view: the turn belongs to this one, and ends with it.
    private func leave() { stop(); copied = nil; mood = nil }
    private func add(_ line: AidaChats.Line) {
        guard let at = store.index else { return }
        store.chats[at].lines.append(line)
        save()
    }
    private func save() {
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Files.writePrivate(encoder.encode(store), to: file.path)
        } catch { print("⚠️ aida.json 写入失败：\(error)") }
    }

    // MARK: A turn

    private func send(_ text: String) {
        guard turn == nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if store.index == nil { start(new: nil) }
        guard let at = store.index else { return }
        // A chat begun when no Agent could be used takes one that can be now.
        if store.chats[at].thread == nil, store.chats[at].agent.isEmpty { store.chats[at].agent = agent ?? "" }
        copied = nil
        add(.init(me: true, text: text))
        port.cue("aida-sent")
        let chat = store.chats[at]
        guard !chat.agent.isEmpty, let launch = port.launch(chat.agent, chat.name.isEmpty ? AidaTurn.askingName(text) : text, front, chat.thread, settings.options(chat.agent)) else { fail("noCommand", nil); return }
        var next = Turn(agent: chat.agent)
        let id = next.id
        turn = next
        do {
            try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            let work = try LocalAidaSkill.workingDirectory(in: log.deletingLastPathComponent(), launch: launch.environment)
            next.job = try port.start(launch, work, log) { [weak self] code in self?.exited(id, code) }
            guard turn?.id == id else { return }
            next.watch = AppEngine.loop.schedule(after: 0.15, repeating: 0.15) { [weak self] in self?.look(id) }
            turn = next; mood = .thinking
        } catch { turn = nil; fail("noCommand", "\(error)"); return }
        push()
    }
    /// Takes what the Agent wrote since last time.
    private func look(_ id: UUID) {
        guard var now = turn, now.id == id, let handle = try? FileHandle(forReadingFrom: log) else { return }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: now.offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty else { return }
        let before = (now.reader.doing, now.reader.text, now.reader.name)
        now.offset += UInt64(data.count); now.reader.read(data)
        turn = now
        keep(now.reader)
        if before != (now.reader.doing, now.reader.text, now.reader.name) {
            switch now.reader.doing {
            case .thinking: mood = .thinking
            case .writing: mood = .writing
            case .dsctl, .dive, .command: mood = .acting
            }
            push()
        }
    }
    /// The Agent's session and the chat's first name, kept at once: a turn stopped half way is still in that session.
    private func keep(_ reader: AidaTurn.Reader) {
        guard let at = store.index else { return }
        var chat = store.chats[at]
        if let thread = reader.thread { chat.thread = thread }
        if chat.name.isEmpty, let name = reader.name { chat.name = Self.name(name) }
        if chat != store.chats[at] { store.chats[at] = chat; save() }
    }
    private func exited(_ id: UUID, _ code: Int32) {
        guard turn?.id == id else { return }
        look(id)
        guard var now = turn else { return }
        now.reader.end()
        over()
        keep(now.reader)
        let answer = now.reader.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code == 0, now.reader.error == nil, !answer.isEmpty else {
            let output = MemoTidyRunner.tail(log), said = now.reader.error ?? ""
            fail(code == 127 ? "noCommand" : CLIMemoTidy.classify(said.isEmpty ? output : said) ?? "other", said.isEmpty ? CLIMemoTidy.lastError(output) : said)
            return
        }
        add(.init(me: false, text: answer))
        if let block = AidaTurn.block(answer), let at = store.index { port.clipboard(block); copied = store.chats[at].lines.count - 1 }
        mood = .done; port.cue("aida-answered")
        push()
    }
    private func fail(_ reason: String, _ detail: String?) {
        add(.init(me: false, text: String((detail ?? "").prefix(300)), failed: reason))
        mood = .failed; port.cue("aida-failed")
        push()
    }
    package func stop() {
        guard let now = turn else { return }
        over()
        now.job?.terminate()
        let half = now.reader.text.trimmingCharacters(in: .whitespacesAndNewlines)
        mood = nil
        add(.init(me: false, text: half, failed: "stopped"))
        push()
    }
    /// The turn is over, however it ended: the strip becomes the chat again without waiting for its idle time.
    private func over() {
        guard let now = turn else { return }
        now.watch?.cancel(); turn = nil
        port.finished(AidaTurn.name(now.agent))
        working(nil)
    }
}
