// MemoPanelFlow.swift — design VOICE R16 (§12), FIX-PANEL-FORM, MP-01: what the note panel does, without its window. 录音
// opens it and records while the user's voice input (or keyboard) types into the page `memo-editor.html`; 录音 again ends
// both, and the page becomes the tidy-up form, saved through MemoSession. The window is DSApp's
// `NotePage`. Everything here is on the engine.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

/// The window with the page in it.
package protocol MemoPanelSurface: AnyObject {
    /// At the side of the screen, with the keyboard in it; the page's language and theme are the window's to keep.
    func show()
    func hide()
    /// The keyboard to the page itself.
    func focus()
    var visible: Bool { get }
    /// Calls a function of the page with one argument, a JSON value; nil calls it without.
    func call(_ function: String, _ argument: Any?)
    /// A line under the page; empty takes it away.
    func hint(_ text: String)
}

package final class MemoPanelFlow {
    package enum Stage { case closed, recording, review, issue }
    package private(set) var stage = Stage.closed { didSet { if stage != oldValue { onPadChanged() } } }
    package struct Port {
        /// Taps the voice input toggle key, when dictation may start; false when it could not be sent.
        var startDictation: () -> Bool, endDictation: () -> Void
        /// The files dropped on the page last, or the ones the user chooses.
        var dropped: () throws -> [(data: Data, name: String)], chosen: () throws -> [(data: Data, name: String)]
        var open: (URL) -> Void
        /// `padCue`, `padFocus`, `padText`, `padTrigger`: nil when handled, else the reason.
        var pad: (String, [String: Any]) -> String?
        package init(startDictation: @escaping () -> Bool, endDictation: @escaping () -> Void, dropped: @escaping () throws -> [(data: Data, name: String)],
                     chosen: @escaping () throws -> [(data: Data, name: String)], open: @escaping (URL) -> Void, pad: @escaping (String, [String: Any]) -> String?) {
            self.startDictation = startDictation; self.endDictation = endDictation; self.dropped = dropped; self.chosen = chosen; self.open = open; self.pad = pad
        }
    }
    /// TSK-PAD-NATIVE (spec §8.1): the controller drives the panel only while it tidies up and its page can be driven.
    package var padReady: Bool { (stage == .review || stage == .issue) && pagePad && surface.visible }
    /// The stage or the page's readiness changed: the coordinator looks again (`InputCoordinator.padChanged`).
    package var onPadChanged: () -> Void = {}
    private let session: MemoSession, port: Port, surface: MemoPanelSurface
    private var dictating = false { didSet { MicrophoneNeed.shared.set(.panel, dictating) } }   // MIC-GATE
    // The page.
    private var ready = false, pagePad = false, wantsFocus = false, form: [String: Any] = [:]
    // What it holds.
    private var text = "", title = "", tags: [String] = [], target = ""
    private var started = AppEngine.clock.wallNow, id: String?, saved: (name: String, repository: String, note: String?)?
    /// How many of the live strip's cells the page has; the line when a recording stopped on its own.
    private var meter: Cancellation?, sent = 0, lostLine: String?
    private var raising = false
    /// MP-01: the recording the sound card plays, under a name of its own in the session's player; kept after saving.
    private var audio: URL?
    private var playing: String? { audio.map { "memo-panel:" + $0.lastPathComponent } }
    private static let new = "new"

    package init(session: MemoSession, port: Port, surface: MemoPanelSurface) {
        self.session = session; self.port = port; self.surface = surface
        session.onIssue = { [weak self] name, note, link, error in self?.issued(name, note: note, link: link, error: error) }
        session.onTidyFailed = { [weak self] note in self?.tidyFailed(note) }
        // REC-LEVEL (F1): the recording stopped on its own — end it as 录音 would, and say why.
        session.endLost = { [weak self] in self?.end() }
        session.stops.listen { [weak self] kind, reason in
            guard let self, kind == .memo || kind == .transcribe, self.stage != .closed else { return }
            self.lostLine = RecordingStops.line(kind, reason); self.surface.hint(self.lostLine ?? "")
        }
    }

    /// The 录音 action: start, end, or (from the form) save what is there and start a new one.
    package func toggle() {
        switch stage {
        case .recording: end()
        case .review: store(repository: nil); begin()
        case .issue: close(); begin()
        case .closed: begin()
        }
    }
    /// Esc or the window's close: a form is saved as a plain note; while recording, Esc belongs to the input method.
    package func cancel() {
        switch stage {
        case .review: store(repository: nil)
        case .issue: if !raising { close() }
        default: break
        }
    }
    /// `padMode`, `pad`, `padScroll` (spec §7.1), the same envelope the main window's page gets.
    package func pad(_ message: PadMessage) { if ready { surface.call("window.__dsControl?.receive", message.object) } }

    private func begin() {
        guard session.recording == nil else { return }
        session.toggle(typed: true)
        guard session.recording != nil else { return }
        started = AppEngine.clock.wallNow; id = nil; saved = nil; lostLine = nil; sent = 0; tags = []; target = ""
        stage = .recording
        set("")
        surface.hint(L10n.t("app.memoPanel.dictating.status"))
        meter?.cancel()
        meter = AppEngine.loop.schedule(after: 0.1, repeating: 0.1) { [weak self] in self?.measure(live: true) }
        surface.show(); focus()
        // The input method types into the focused field, so the key is tapped once the panel has the keyboard.
        AppEngine.loop.schedule(after: 0.3) { [weak self] in
            guard let self, self.stage == .recording, self.session.recording != nil else { return }
            self.dictating = self.port.startDictation()
            if !self.dictating, self.lostLine == nil { self.surface.hint(L10n.t("app.memoPanel.dictationFailed.status")) }
        }
    }
    /// Keep the draft for review even when a controller goes away. During the input method's
    /// final commit the stage still reads 'recording', but another stop must never start a new take.
    package func end() {
        guard stage == .recording, session.recording != nil else { return }
        if dictating { port.endDictation(); dictating = false }
        measure(live: false); meter?.cancel(); meter = nil
        id = session.toggle(typed: true)
        surface.hint(lostLine ?? L10n.t("app.memoPanel.finishing.status"))
        // Input methods commit the last sentence a moment after they stop, and over Hop they stop later (`VoiceParts.tail`).
        AppEngine.loop.schedule(after: Handoff.shared.target == .controlled ? 1.5 : 1) { [weak self] in self?.review() }
    }
    private func review() {
        guard stage == .recording else { return }
        stage = .review
        title = Self.title(started, text.trimmingCharacters(in: .whitespacesAndNewlines))
        surface.hint(lostLine ?? "")
        form = ["stamp": Self.stamp(started), "seconds": Int(AppEngine.clock.wallNow.timeIntervalSince(started)),
                                    "known": session.tags,
                                    "repositories": session.repositories.map { ["id": $0.id, "label": $0.label] }]
        showForm()
        surface.focus()
        // The whole shape, as the notes tab's player has it; read off the engine (a long recording takes a moment).
        audio = id.flatMap { id in session.pending.first { $0.id == id }?.audio }
        if let audio { DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let peaks = SoundPeaks.file(audio)
            AppEngine.loop.post {
                guard let self, self.audio == audio, self.stage != .closed, self.ready else { return }
                self.surface.call("window.__dsMemoEditor?.sound?.", peaks)
            }
        } }
    }
    /// The page draws the tidy-up form, with what it holds so far; one that is not ready yet asks again with its `ready`.
    private func showForm() {
        guard ready else { return }
        surface.call("window.__dsMemoEditor?.review?.", form.merging(["title": title, "text": text, "tags": tags, "target": target]) { _, new in new })
    }
    /// Saves the note; with a repository the panel stays to show the issue's link or the reason.
    private func store(repository: String?) {
        guard stage == .review, let id else { return }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines), name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let since = session.issueDone?.id ?? 0
            let file = try session.finish(id, title: String((name.isEmpty ? Self.title(started, body) : name).prefix(80)), text: body,
                                          tags: Self.tags(tags), repository: repository)
            self.id = nil
            guard let repository else { close(); return }
            let note = session.noteID(file.lastPathComponent)
            saved = (file.lastPathComponent, repository, note); stage = .issue; raising = false
            // AC-COVER B10: a note to be tidied is raised once tidied, maybe minutes later and under a new name; the
            // panel can be closed meanwhile, and shows the link if it is still open then.
            switch session.tidyHold(note) {
            case .later?: issue("held", ["notice": L10n.t("app.memoPanel.savedTidying.status")])
            case .failed?: tidyFailed(note ?? "")
            case nil:
                raising = true
                issue("raising")
                // It may have ended already (refused at once).
                if let done = session.issueDone, done.id > since, done.name == file.lastPathComponent || (note != nil && done.note == note) {
                    issued(done.name, note: done.note, link: done.link, error: done.error)
                }
            }
        } catch { surface.hint(L10n.t("app.memoPanel.save.error", ["error": error.localizedDescription])) }
    }
    /// The issue's progress on the page's form; `label` is the repository's.
    private func issue(_ state: String, _ more: [String: Any] = [:]) {
        guard let saved, ready else { return }
        let label = session.repository(saved.repository)?.label ?? saved.repository
        surface.call("window.__dsMemoEditor?.issue?.", more.merging(["state": state, "label": label]) { _, new in new })
    }
    /// An attempt ended: shown when it is this note's, by file name or by id (tidying renames the file).
    private var link: String?
    private func issued(_ name: String, note: String?, link: String?, error: String?) {
        guard stage == .issue, saved?.name == name || (note != nil && saved?.note == note) else { return }
        saved?.name = name; raising = false; self.link = link
        if let link { issue("done", ["link": link]) } else { issue("failed", ["error": error ?? "", "repository": saved?.repository ?? ""]) }
    }
    /// Tidying this note failed: it is not raised until the user says so on the notes page.
    private func tidyFailed(_ note: String) {
        guard stage == .issue, let saved, saved.note == note else { return }
        raising = false
        issue("held", ["notice": L10n.t("app.memoPanel.tidyFailed.status")])
    }
    private func retry() {
        guard stage == .issue, !raising, let saved else { return }
        raising = true
        issue("raising")
        let name = session.currentName(note: saved.note, else: saved.name)
        do { try session.raise(name, to: saved.repository) } catch { issued(name, note: saved.note, link: nil, error: error.localizedDescription) }
    }
    private func close() {
        stopPlaying()
        meter?.cancel(); meter = nil; stage = .closed; link = nil
        surface.hide(); surface.hint("")
        if ready { surface.call("window.__dsMemoEditor?.close?.", nil) }
    }

    // MARK: The page

    /// The page starts over: another language, or its process went. What it held comes back with its `ready`.
    package func reloaded() {
        ready = false; pagePad = false; sent = 0
        onPadChanged()
    }
    /// One message from the page; every one is answered, with a value or a reason.
    package func receive(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard let type = body["type"] as? String else { reply(nil, "bad message"); return }
        switch type {
        case "ready":
            ready = true; pagePad = false; reply(nil, nil)
            if stage == .review { showForm() } else if !text.isEmpty { set(text) }
            if wantsFocus { focus() }
        case "padReady":
            guard let value = body["ready"] as? NSNumber, value.isJSONBoolean else { reply(nil, "bad message"); return }
            pagePad = value.boolValue; reply(nil, nil); onPadChanged()
        case "padCue", "padFocus", "padText", "padTrigger":
            guard let payload = body["payload"] as? [String: Any], Set(payload.keys) == PadRequests.types[type] else { reply(nil, "bad message"); return }
            reply(nil, port.pad(type, payload))
        case "change":
            if let value = body["text"] as? String { text = value }
            reply(nil, nil)
        case "addFiles":
            guard let source = body["source"] as? String, ["drop", "file"].contains(source) else { reply(nil, "bad source"); return }
            do { reply(["markdown": try session.store.addFiles(source == "drop" ? port.dropped() : port.chosen(), at: AppEngine.clock.wallNow)], nil) } catch {
                surface.hint(L10n.t("app.memoPanel.insert.error", ["error": error.localizedDescription]))
                reply(["error": error.localizedDescription], nil)
            }
        case "form":
            if let value = body["title"] as? String { title = value }
            if let value = body["tags"] as? [String] { tags = value }
            if let value = body["target"] as? String { target = value }
            reply(nil, nil)
        case "save":
            reply(nil, nil)
            if target != Self.new { store(repository: target.isEmpty ? nil : target) }
        case "discard":
            reply(nil, nil)
            guard stage == .review, let id else { return }
            stopPlaying(); session.discard(id); self.id = nil; close()
        case "issueAccess": session.access(body["target"] as? String ?? "") { reply($0, nil) }
        case "addRepository":
            session.addRepository(link: body["link"] as? String ?? "") { result in
                switch result {
                case .success(let repository): reply(["id": repository.id, "label": repository.label], nil)
                case .failure(let error): reply(["error": error.localizedDescription], nil)
                }
            }
        case "retry": reply(nil, nil); retry()
        case "done": reply(nil, nil); if stage == .issue { close() }
        case "openLink": reply(nil, nil); if let url = link.flatMap(URL.init(string:)), url.scheme == "https" { port.open(url) }
        case "play", "pause", "seek", "playback": reply(play(type, at: body["at"] as? Double), nil)
        case "cancel": reply(nil, nil); cancel()
        default: reply(nil, "bad message")
        }
    }
    /// Replaces the text (a new recording starts empty).
    private func set(_ value: String) { text = value; if ready { surface.call("window.__dsMemoEditor?.set", value) } }
    /// Gives the editor the keyboard, so the input method types into it.
    private func focus() {
        surface.focus()
        wantsFocus = !ready
        if ready { surface.call("window.__dsMemoEditor?.focus", nil) }
    }
    /// REC-LEVEL: the live strip above the text; the cells wait while the page is not ready.
    private func measure(live: Bool) {
        guard ready else { return }
        let cells = session.livePeaks(from: sent)
        var state: [String: Any] = ["seconds": AppEngine.clock.wallNow.timeIntervalSince(started), "add": cells, "live": live, "reset": sent == 0]
        if sent == 0 { state["heading"] = Self.stamp(started) }
        surface.call("window.__dsMemoEditor?.level?.", state)
        sent += cells.count
    }
    /// MP-01: the sound card's player — play, pause, seek (loading it first), or only the state: whether it plays, where it
    /// is, how long it is, how fast it plays; an error when the recording cannot be opened.
    private func play(_ type: String, at: Double?) -> [String: Any] {
        let player = session.player
        guard let audio, let name = playing else { return ["playing": false] }
        do {
            switch type {
            case "play": try player.play(audio, name: name)
            case "pause": if player.name == name { player.pause() }
            case "seek":
                if player.name != name { try player.play(audio, name: name); player.pause() }
                player.seek(at ?? 0)
            default: break
            }
        } catch { return ["playing": false, "error": error.localizedDescription] }
        guard player.name == name, let status = player.status as? [String: Any] else { return ["playing": false] }
        return ["playing": status["playing"] ?? false, "position": status["position"] ?? 0, "duration": status["duration"] ?? 0, "rate": status["rate"] ?? 1]
    }
    private func stopPlaying() { if let name = playing, session.player.name == name { session.player.stop() }; audio = nil }

    /// 「11月16日 23:40」: fixed when the panel opens.
    package static func stamp(_ time: Date) -> String { let format = DateFormatter(); format.dateFormat = L10n.t("app.memo.stamp.name"); return format.string(from: time) }
    /// The date and time, then the start of the text.
    package static func title(_ time: Date, _ text: String) -> String {
        "\(MemoStore.stamp(time)) \(String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(20)))".trimmingCharacters(in: .whitespaces)
    }
    /// At most 12, each 1–20 characters, no commas or line breaks.
    package static func tags(_ tokens: [String]) -> [String] {
        var seen = Set<String>()
        return Array(tokens.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { (1...20).contains($0.count) && !$0.contains(where: { $0.isNewline || $0 == "," }) && seen.insert($0).inserted }.prefix(12))
    }
}
