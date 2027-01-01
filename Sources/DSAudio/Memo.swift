// Memo.swift — design VOICE R2–R7: record, transcribe, and keep each recording as a Markdown note.
//
// The flow only knows the small interfaces below (design R3); the recorder, the recognizer, the player and the m4a
// encoder are the system's, given by the app (macOS: ds-pad/Memo.swift).

import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

package protocol RecordingSource {
    func start(to file: URL) throws; func stop()
    /// REC-LEVEL: the 10 ms peak cells (0–127) recorded so far, from cell `from` on, for the live strip.
    func peaks(from: Int) -> [Int]
    /// REC-LEVEL (F1): called once if the recording ends on its own (the device went away, the queue stopped).
    func watch(_ lost: @escaping (RecordingStop) -> Void)
}
extension RecordingSource {
    package func peaks(from: Int) -> [Int] { [] }
    package func watch(_ lost: @escaping (RecordingStop) -> Void) {}
}
/// The text, and which recognizer made it (shown beside the text, design R15).
package struct Transcript {
    package var text: String, engine: String
    package init(text: String, engine: String) { self.text = text; self.engine = engine }
}
/// Where a transcription is, for the review window: a stage, how far (nil when unknown), and the text so far.
package struct TranscribeProgress: Equatable {
    package var stage: String, fraction: Double?, text: String
    package init(stage: String, fraction: Double?, text: String = "") { self.stage = stage; self.fraction = fraction; self.text = text }
}
package protocol Transcriber { func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) }
extension Transcriber {
    package func transcribe(_ audio: URL, done: @escaping (Result<Transcript, Error>) -> Void) { transcribe(audio, progress: { _ in }, done: done) }
}
package struct MemoError: LocalizedError {
    package let errorDescription: String?
    package init(_ text: String) { errorDescription = text }
}

/// Plays one note's recording (design VOICE R11).
package protocol MemoPlaying: AnyObject {
    /// The note being played, nil for none.
    var name: String? { get set }
    func play(_ audio: URL, name: String) throws
    func setRate(_ rate: Float); func pause(); func seek(_ seconds: Double); func stop()
    /// `rate`, and while there is a recording also `name`, `playing`, `position`, `duration`.
    var status: Any { get }
}
/// Before the app gives this system's recorder, recognizer and player.
private struct NoRecorder: RecordingSource {
    package func start(to file: URL) throws { throw MemoError(L10n.t("app.microphone.unavailable.error")) }
    package func stop() {}
}
private struct NoTranscriber: Transcriber {
    package func transcribe(_ audio: URL, progress: @escaping (TranscribeProgress) -> Void, done: @escaping (Result<Transcript, Error>) -> Void) {
        done(.failure(MemoError(L10n.t("app.memo.transcribe.language.error"))))
    }
}
private final class NoPlayer: MemoPlaying {
    package var name: String? { get { nil } set {} }
    package func play(_ audio: URL, name: String) throws {}
    package func setRate(_ rate: Float) {}; func pause() {}; func seek(_ seconds: Double) {}; func stop() {}
    package var status: Any { ["rate": Float(1)] }
}

/// 24 kHz mono 16-bit WAV. The header is fixed up when recording ends, and again at launch for a recording
/// cut short by a crash, so everything written before the crash stays playable.
package enum WAV {
    package static let rate = 24000
    package static func header(dataBytes: Int) -> Data {
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); u32(36 + dataBytes); text("WAVE"); text("fmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        text("data"); u32(dataBytes)
        return data
    }
    /// Writes the sizes from the file's length; returns the length in seconds.
    @discardableResult package static func repair(_ file: URL) -> Double {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0, bytes = max(0, size - 44) / 2 * 2
        if let handle = try? FileHandle(forWritingTo: file) { try? handle.write(contentsOf: header(dataBytes: bytes)); try? handle.close() }
        return Double(bytes) / Double(rate * 2)
    }
}

/// Notes on disk: one Markdown file per recording; the recordings themselves in `录音/`.
package struct MemoStore {
    package var folder: URL
    package init(folder: URL) { self.folder = folder }
    package static let defaultFolder = URL(fileURLWithPath: AppFolders.own + "/Documents/" + AppFolders.name + "/随手记", isDirectory: true)   // l10n: data (a name on disk and in note links, never translated)
    package var audioFolder: URL { folder.appendingPathComponent("录音", isDirectory: true) }   // l10n: data (a name on disk and in note links, never translated)

    // AC-COVER B9: the header, the file name and the links are `MemoNote`'s (DSConfig), so `dsctl memo` reads notes
    // by the same rules.
    package typealias Parsed = MemoNote
    package static func note(title: String, time: Date, seconds: Double, tags: [String], audio: String, text: String, issues: [String] = []) -> String {
        MemoNote(title: title, time: time, seconds: seconds, tags: tags, audio: audio, text: text, issues: issues).file(time: time)
    }
    package static func parse(_ note: String) -> Parsed { MemoNote.parse(note) }
    /// The `tags:` and `audio:` lines of a note's header.
    package static func header(_ note: String) -> (tags: [String], audio: String?) { let parsed = parse(note); return (parsed.tags, parsed.audio) }
    package static func stamp(_ time: Date) -> String { MemoNote.stamp(time) }
    package static func fileName(title: String, time: Date) -> String { MemoNote.fileName(title: title, time: time) }

    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "md" }
    }
    private var notes: [String] { files.compactMap { try? String(contentsOf: $0, encoding: .utf8) } }
    /// Every tag used so far, for the review window.
    package var tags: [String] { Array(Set(notes.flatMap { Self.header($0).tags })).sorted() }
    /// Recordings that no note points at yet: unreviewed, or cut short by a crash.
    package var unfinished: [URL] {
        let used = Set(notes.compactMap { Self.header($0).audio.map { split($0).stem } })
        return recordings.filter { $0.pathExtension == "wav" && !used.contains("录音/" + $0.deletingPathExtension().lastPathComponent) }   // l10n: data (a name on disk and in note links, never translated)
    }
    /// WAV recordings a note already points at: waiting to be compressed (design R12).
    package var uncompressed: [URL] {
        let used = Set(notes.compactMap { Self.header($0).audio })
        return recordings.filter { $0.pathExtension == "wav" && used.contains("录音/" + $0.lastPathComponent) }   // l10n: data (a name on disk and in note links, never translated)
    }
    /// A name (or `录音/name`) without its extension, and the extension without its dot.
    private func split(_ name: String) -> (stem: String, ext: String) {
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex, !name[dot...].contains("/") else { return (name, "") }
        return (String(name[..<dot]), String(name[name.index(after: dot)...]))
    }
    private var recordings: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: audioFolder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    private func unused(_ base: String) -> URL {
        var file = folder.appendingPathComponent(base + ".md"), copy = 2
        while FileManager.default.fileExists(atPath: file.path) { file = folder.appendingPathComponent("\(base) \(copy).md"); copy += 1 }
        return file
    }
    package func save(title: String, time: Date, seconds: Double, tags: [String], audio: URL, text: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = unused(Self.fileName(title: title, time: time))
        var note = MemoNote(title: title, time: time, seconds: seconds, tags: tags, audio: "录音/" + audio.lastPathComponent, text: text)   // l10n: data (a name on disk and in note links, never translated)
        note.id = MemoNote.unused(note.idBase(fallback: time), taken: ids)
        try note.file(time: time).write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    // AC-COVER B9: every note has an id in its header, the recording's, which commands call it by.
    /// The ids the notes have now.
    package var ids: Set<String> { Set(notes.compactMap { Self.parse($0).id }) }
    /// Gives an id to each note that has none (one from before ids), or one another note has too (a copy made in
    /// Finder): only the `id:` line changes, and the file keeps its time of change. A file without the header is left
    /// as it is; commands call it by its file name. Answers how many changed.
    @discardableResult package func assignIDs() -> Int {
        let read = files.compactMap { file in (try? String(contentsOf: file, encoding: .utf8)).map { (file: file, text: $0, note: Self.parse($0)) } }
        let created = { (file: URL) in (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantFuture }
        let existing = Set(read.compactMap(\.note.id))
        var taken = Set<String>(), changed = 0
        // The oldest first, so the original keeps an id its copy also has.
        for (file, text, note) in read.sorted(by: { (created($0.file), $0.file.lastPathComponent) < (created($1.file), $1.file.lastPathComponent) }) where note.headed {
            if let id = note.id, MemoNote.validID(id), !taken.contains(id) { taken.insert(id); continue }
            let when = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? AppEngine.clock.wallNow
            let id = MemoNote.unused(note.idBase(fallback: when), taken: taken.union(existing))
            guard let updated = MemoNote.setting(id: id, in: text), (try? updated.write(to: file, atomically: true, encoding: .utf8)) != nil else { continue }
            try? FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: file.path)
            taken.insert(id); changed += 1
        }
        return changed
    }

    // Design VOICE §9: the notes tab. Notes are named by bare file name and must sit in the folder.
    package struct Conflict: LocalizedError { package var errorDescription: String? { L10n.t("app.memo.conflict.error") } }
    package func file(_ name: String) throws -> URL {
        let file = folder.appendingPathComponent(name)
        guard !name.contains("/"), !name.hasPrefix("."), name.hasSuffix(".md"), FileManager.default.fileExists(atPath: file.path) else { throw MemoError(L10n.t("app.memo.notFound.error", ["name": name])) }
        return file
    }
    /// The recording a note points at, when it is still in `录音/`.
    package func audio(_ parsed: Parsed) -> URL? {
        guard let path = parsed.audio, path.hasPrefix("录音/"), !path.dropFirst(3).contains("/"), !path.contains("..") else { return nil }   // l10n: data (a name on disk and in note links, never translated)
        let file = folder.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
    package static func modified(_ file: URL) -> Double {
        (((try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0) * 1000).rounded()
    }
    package func read(_ name: String) throws -> (parsed: Parsed, audio: URL?, modified: Double) {
        let file = try file(name), parsed = Self.parse(try String(contentsOf: file, encoding: .utf8))
        return (parsed, audio(parsed), Self.modified(file))
    }
    /// Newest first.
    package func list() -> [(name: String, parsed: Parsed, modified: Double)] {
        files.compactMap { file in (try? String(contentsOf: file, encoding: .utf8)).map { (file.lastPathComponent, Self.parse($0), Self.modified(file)) } }
            .sorted { $0.name > $1.name }
    }
    /// Writes the note back; a new title renames the file, keeping the stamp. The recording keeps its name, the note
    /// its id (a file without the header gets one).
    package func update(_ name: String, title: String, tags: [String], text: String, modified: Double) throws -> (name: String, modified: Double) {
        let file = try file(name), old = Self.parse(try String(contentsOf: file, encoding: .utf8))
        guard abs(Self.modified(file) - modified) < 1 else { throw Conflict() }
        defer { prune(Self.files(in: old.text).filter { !Self.files(in: text).contains($0) }) }
        let time = old.time ?? Date(timeIntervalSince1970: modified / 1000)
        var note = old
        note.title = title; note.tags = tags; note.text = text; note.audio = old.audio ?? ""
        if note.id == nil { note.id = MemoNote.unused(old.idBase(fallback: time), taken: ids) }
        try note.file(time: time).write(to: file, atomically: true, encoding: .utf8)
        var target = file
        if title != old.title, Self.fileName(title: title, time: time) + ".md" != name {
            target = unused(Self.fileName(title: title, time: time)); try FileManager.default.moveItem(at: file, to: target)
        }
        return (target.lastPathComponent, Self.modified(target))
    }
    /// MP-02 (design.md §3.16 #9): the note's Markdown as it is on disk, header and all; with unsaved edits, the file as
    /// `update` would write it (nothing is written, and a note without an id gets none here).
    package func markdown(_ name: String, title: String? = nil, tags: [String]? = nil, text: String? = nil) throws -> String {
        let file = try file(name), raw = try String(contentsOf: file, encoding: .utf8)
        guard title != nil || tags != nil || text != nil else { return raw }
        var note = Self.parse(raw)
        if let title { note.title = title }
        if let tags { note.tags = tags }
        if let text { note.text = text }
        note.audio = note.audio ?? ""
        return note.file(time: note.time ?? Date(timeIntervalSince1970: Self.modified(file) / 1000))
    }
    /// Points a note at a new recording file, e.g. the m4a that replaced its WAV.
    package func relink(_ old: String, to new: String) throws {
        for file in files {
            guard let note = try? String(contentsOf: file, encoding: .utf8), Self.header(note).audio == old else { continue }
            let quoted = { (value: String) in "audio: " + MemoNote.quoted(value) }
            try note.replacingOccurrences(of: quoted(old), with: quoted(new)).write(to: file, atomically: true, encoding: .utf8)
        }
    }
    /// Design R7/R8: the link of an issue raised from the note goes into its header.
    package func addIssue(_ name: String, link: String) throws {
        let file = try file(name)
        var note = Self.parse(try String(contentsOf: file, encoding: .utf8))
        note.issues.append(link); note.audio = note.audio ?? ""
        try note.file(time: note.time ?? Date(timeIntervalSince1970: Self.modified(file) / 1000)).write(to: file, atomically: true, encoding: .utf8)
    }
    /// Moves the note, its recording and the images only it shows to the Trash.
    package func trash(_ name: String) throws {
        let file = try file(name), parsed = Self.parse(try String(contentsOf: file, encoding: .utf8))
        if let audio = audio(parsed) { try Files.recycle(audio.path) }
        try Files.recycle(file.path)
        prune(Self.files(in: parsed.text))
    }

    // Design MEMO-MD: images inserted into a note sit in `图片/`; the text points at them as `![](图片/name)`.
    // Design MEMO-RICH R7: any other file sits in `附件/` under (nearly) its own name, as `[name](附件/name)`.
    package var imageFolder: URL { folder.appendingPathComponent("图片", isDirectory: true) }   // l10n: data (a name on disk and in note links, never translated)
    package var attachmentFolder: URL { folder.appendingPathComponent("附件", isDirectory: true) }   // l10n: data (a name on disk and in note links, never translated)
    package static let imageTypes = MemoNote.imageTypes
    package static let maxFileBytes = 100 * 1024 * 1024
    package static func imageName(_ name: String) -> Bool { MemoNote.imageName(name) }
    package static func attachmentName(_ name: String) -> Bool { MemoNote.attachmentName(name) }
    /// The images a note's text shows, by file name, in order, each once.
    package static func images(in text: String) -> [String] { MemoNote.images(in: text) }
    /// The attachments a note's text links, by file name, in order, each once.
    package static func attachments(in text: String) -> [String] { MemoNote.attachments(in: text) }
    /// Every stored file the text points at, as `图片/name` or `附件/name`.
    package static func files(in text: String) -> [String] { MemoNote.files(in: text) }
    /// One image in the folder, when the name is a plain image file name and it is there.
    package func image(_ name: String) -> URL? {
        guard Self.imageName(name) else { return nil }
        let file = imageFolder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
    package func attachment(_ name: String) -> URL? {
        guard Self.attachmentName(name) else { return nil }
        let file = attachmentFolder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
    /// A stored file by its path in the text (`图片/name` or `附件/name`).
    package func stored(_ path: String) -> URL? {
        path.hasPrefix("图片/") ? image(String(path.dropFirst(3))) : path.hasPrefix("附件/") ? attachment(String(path.dropFirst(3))) : nil   // l10n: data (a name on disk and in note links, never translated)
    }
    package static func attachmentFileName(_ original: String) -> String { MemoNote.attachmentFileName(original) }
    /// Stores files (`name` is the file's own name): images as `yyyyMMdd-HHmmss-n.ext` in `图片/`, anything else under its
    /// own name in `附件/` (`-2`, `-3`… when taken). Answers the Markdown to insert, one line per file.
    package func addFiles(_ files: [(data: Data, name: String)], at time: Date) throws -> [String] {
        guard files.allSatisfy({ $0.data.count <= Self.maxFileBytes }) else { throw MemoError(L10n.t("app.memo.fileTooLarge.error")) }
        let stamp = MemoSession.id(time)
        var number = 1
        return try files.map { file in
            var ext = split(file.name).ext.lowercased()
            if ext == "jpeg" { ext = "jpg" }
            if Self.imageTypes.contains(ext) {
                try FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
                var target: URL
                repeat { target = imageFolder.appendingPathComponent("\(stamp)-\(number).\(ext)"); number += 1 }
                while FileManager.default.fileExists(atPath: target.path)
                try file.data.write(to: target, options: .withoutOverwriting)
                return "![](图片/\(target.lastPathComponent))"   // l10n: data (a name on disk and in note links, never translated)
            }
            try FileManager.default.createDirectory(at: attachmentFolder, withIntermediateDirectories: true)
            let name = Self.attachmentFileName(file.name), (stem, suffix) = split(name)
            var target = attachmentFolder.appendingPathComponent(name), copy = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = attachmentFolder.appendingPathComponent(stem + "-\(copy)" + (suffix.isEmpty ? "" : "." + suffix)); copy += 1
            }
            try file.data.write(to: target, options: .withoutOverwriting)
            let words = file.name.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "").replacingOccurrences(of: "\n", with: " ")
            return "[\(words.isEmpty ? target.lastPathComponent : words)](附件/\(target.lastPathComponent))"   // l10n: data (a name on disk and in note links, never translated)
        }
    }
    /// Moves to the Trash the named files (`图片/…`, `附件/…`) no note points at any more.
    package func prune(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let used = Set(notes.flatMap { Self.files(in: Self.parse($0).text) })
        for path in paths where !used.contains(path) {
            if let file = stored(path) { try? Files.recycle(file.path) }
        }
    }
    /// Files DS Control stored that no note points at (inserted, then deleted before saving): images it named itself,
    /// and anything in `附件/`, which only DS Control writes to.
    package var orphans: [String] {
        let made = try! NSRegularExpression(pattern: #"^\d{8}-\d{6}-\d+\.[a-z]+$"#)
        let images = ((try? FileManager.default.contentsOfDirectory(atPath: imageFolder.path)) ?? []).filter {
            Self.imageName($0) && made.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
        }
        let attachments = ((try? FileManager.default.contentsOfDirectory(atPath: attachmentFolder.path)) ?? []).filter(Self.attachmentName)
        let used = Set(notes.flatMap { Self.files(in: Self.parse($0).text) })
        return (images.sorted().map { "图片/" + $0 } + attachments.sorted().map { "附件/" + $0 }).filter { !used.contains($0) }   // l10n: data (a name on disk and in note links, never translated)
    }
}

/// One recording at a time; finished recordings wait in `pending` until the review window saves them.
package final class MemoSession {
    package struct Pending { package let id: String; package let audio: URL; package let time: Date; package let seconds: Double; package var text: String?; package var error: String?; package var engine: String?; package var progress: TranscribeProgress?; package var typed = false }
    package private(set) var recording: (id: String, audio: URL, started: Date)? {
        didSet { MicrophoneNeed.shared.set(.memo, recording != nil) }   // MIC-GATE
    }
    package private(set) var pending: [Pending] = []
    package private(set) var tags: [String] = []
    private var defaults: SettingsDefaults?
    package var store = MemoStore(folder: MemoStore.defaultFolder)
    /// AC-COVER B9: what each note said before every change `dsctl` made.
    package var versions = MemoVersions(root: MemoVersions.shipped)
    /// AC-COVER B10: 录完自动整理, set up at launch (none in tests unless a test sets them).
    package var tidy: MemoTidy?
    package var tidyRunner: MemoTidyRunner?
    package var source: RecordingSource = NoRecorder()
    package var transcriber: Transcriber = NoTranscriber()
    package var player: MemoPlaying = NoPlayer()
    /// Writes the WAV as an m4a and answers on the engine with what went wrong; nil: recordings stay WAV.
    package var encoder: ((_ wav: URL, _ m4a: URL, _ done: @escaping (Error?) -> Void) -> Void)?
    /// Design R8: where notes can be raised as issues, through the user's own gh / glab sign-in.
    /// Repositories the user added, after the built-in feedback one while it is on.
    /// Each repository once: one added before the app shipped it, or added twice, is listed as the first of them.
    package var repositories: [MemoRepository] {
        ((feedback ? [Self.feedbackRepository] : []) + added).reduce(into: []) { list, next in
            if !list.contains(where: next.same) { list.append(next) }
        }
    }
    /// The listed repository an id stands for, also when the id is that of a copy no longer listed.
    package func repository(_ id: String) -> MemoRepository? {
        let listed = repositories
        return listed.first { $0.id == id } ?? added.first { $0.id == id }.flatMap { copy in listed.first(where: copy.same) }
    }
    private var added: [MemoRepository] = []
    /// Ships with the app so anyone can send the maintainer an issue from a note; a switch in 随手记设置 hides it.
    /// The id stays the one shipped before 0.6.5, since notes waiting to be raised and the panel's last choice keep it.
    package static let feedbackRepository = MemoRepository(id: "ds-control-issues", kind: .github, host: "github.com", path: "Lunar13737/ds-control")
    /// Where it pointed before 0.6.5. A copy someone added by hand follows to the new address, so it is not listed as a
    /// second repository that no longer takes issues.
    private static let retiredFeedbackRepository = MemoRepository(id: "", kind: .github, host: "github.com", path: "Lunar13737/ds-control-issues")
    private static func current(_ repository: MemoRepository) -> MemoRepository {
        guard repository.same(as: retiredFeedbackRepository) else { return repository }
        var moved = feedbackRepository; moved.id = repository.id
        return moved
    }
    package private(set) var feedback = true
    package private(set) var raising: Set<String> = []
    package private(set) var issueError: (name: String, error: String)?
    /// Every attempt ends here, with the link or the reason; `id` grows so the page shows each result once. `note` is the
    /// note's id, which stays when tidying renames the file (the panel and the review window wait by it).
    package private(set) var issueDone: (id: Int, name: String, note: String?, link: String?, error: String?, notice: String?)?
    package var check: (MemoRepository, @escaping (Error?) -> Void) -> Void = IssueTracker.check
    package var probe: (MemoRepository, @escaping (IssueAccess) -> Void) -> Void = IssueTracker.access
    /// Hosts that refused the sign-in the last time a note was raised, until one goes through.
    private var refused: Set<String> = []
    package var send: (MemoRepository, String, String, [String], @escaping (Result<URL, Error>) -> Void) -> Void = IssueTracker.raise
    /// Design MEMO-MD R6: one image to the repository's uploads, answering the link the issue text should use.
    package var upload: (MemoRepository, URL, @escaping (Result<String, Error>) -> Void) -> Void = IssueTracker.upload
    /// Design MEMO-RICH R5: GitHub's images, added to the issue just made (issue, text, `图片/…` paths, notes folder).
    package var attach: (MemoRepository, URL, String, [String], URL, @escaping (Error?) -> Void) -> Void = IssueTracker.attach
    /// The last re-transcription asked for from the notes tab (design R13).
    package private(set) var retranscribed: (name: String, text: String?, error: String?, engine: String?)?
    /// Recording started (true) or ended (false), for the light and the haptic.
    package var onRecording: (Bool) -> Void = { _ in }
    /// A recording is ready for the review window.
    package var onReady: () -> Void = {}
    /// The recording held no sound and was dropped; the controller should say so by feel.
    package var onFailed: () -> Void = {}
    /// REC-LEVEL (F1): who started the recording ends it when it stops on its own (the side panel); nil ends it here.
    package var endLost: (() -> Void)?
    /// Set while a recording that stopped on its own is being ended, so the ordinary 「录音结束」 cue is not played too.
    package private(set) var lostReason: RecordingStop?
    package var stops = RecordingStops.shared
    /// Design R16: an issue attempt ended (note name, note id, link, reason), for the side panel.
    package var onIssue: (_ name: String, _ note: String?, _ link: String?, _ error: String?) -> Void = { _, _, _, _ in }
    /// AC-COVER B10: tidying this note (by id) failed; it is not raised until the user says so.
    package var onTidyFailed: (_ note: String) -> Void = { _ in }
    package var log: (String) -> Void = { _ in }
    package static let shared = MemoSession()
    package init() {}

    package static func id(_ time: Date) -> String { MemoNote.id(time) }
    package func restore(from defaults: SettingsDefaults) {
        self.defaults = defaults
        added = defaults.data(forKey: "memoRepositories").flatMap { try? JSONDecoder().decode([MemoRepository].self, from: $0) }?.map(Self.current) ?? []
        feedback = defaults.object(forKey: "memoFeedbackRepository") as? Bool ?? true
        if let path = defaults.string(forKey: "memoFolder") { store.folder = URL(fileURLWithPath: path, isDirectory: true) }
        resume()
    }
    package func setFolder(_ folder: URL) {
        store.folder = folder; defaults?.set(folder.path, forKey: "memoFolder"); resume()
    }
    /// Picks up recordings not saved as notes yet, including one cut short by a crash.
    private func resume() {
        store.assignIDs()
        tags = store.tags
        store.prune(store.orphans)
        store.uncompressed.forEach { compress($0) }
        for audio in store.unfinished where !pending.contains(where: { $0.audio.lastPathComponent == audio.lastPathComponent }) && recording?.audio.lastPathComponent != audio.lastPathComponent {
            let time = (try? audio.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? AppEngine.clock.wallNow
            process(Pending(id: audio.deletingPathExtension().lastPathComponent, audio: audio, time: time, seconds: WAV.repair(audio)))
        }
    }

    /// Starts a recording, or ends it and answers its id. `typed` (design R16): the words came from the user's voice
    /// input method into the side panel, which saves it; it is not transcribed and the review window leaves it alone.
    @discardableResult package func toggle(typed: Bool = false) -> String? {
        if let recording {
            source.stop(); self.recording = nil; onRecording(false)
            let seconds = WAV.repair(recording.audio)
            log("🎙 录音结束：\(Int(seconds)) 秒")
            let memo = Pending(id: recording.id, audio: recording.audio, time: recording.started, seconds: seconds)
            if typed { pending.removeAll { $0.id == memo.id }; pending.append(Pending(id: memo.id, audio: memo.audio, time: memo.time, seconds: seconds, text: "", engine: L10n.t("app.memo.engine.typed.name"), typed: true)) }
            else if process(memo) {
                onReady()   // the review window shows the transcription's progress straight away (R15 follow-up)
            } else { onFailed(); return nil }
            return memo.id
        } else {
            let time = AppEngine.clock.wallNow, id = Self.id(time), audio = store.audioFolder.appendingPathComponent(id + ".wav")
            do {
                try source.start(to: audio); recording = (id, audio, time); onRecording(true); log("🎙 开始录音：\(audio.path)")
                source.watch { [weak self] reason in AppEngine.loop.post { self?.lost(reason) } }
            }
            catch { log("🎙 录音没能开始：\(error.localizedDescription)"); stops.report(.memo, RecordingStops.reason(starting: error)) }
            return nil
        }
    }
    /// REC-LEVEL (F1): the recording stopped on its own. The cue and the line say why, then it is ended as if the user
    /// had pressed 录音 (what was recorded is kept and goes on to be transcribed).
    package func lost(_ reason: RecordingStop) {
        guard recording != nil else { return }
        stops.report(.memo, reason)
        lostReason = reason
        if let endLost { endLost() }
        if recording != nil { toggle() }
        lostReason = nil
    }
    /// The live strip's cells, from cell `from` on.
    package func livePeaks(from: Int) -> [Int] { recording == nil ? [] : source.peaks(from: from) }
    /// Transcribes a recording; false (and the file is deleted) when it holds no sound at all. Apple's recognizer never
    /// answers for an empty file: a 0-second recording left from 11-26 kept 正在转写 up at every launch (11-30).
    @discardableResult private func process(_ memo: Pending) -> Bool {
        pending.removeAll { $0.id == memo.id }
        guard memo.seconds > 0 else {
            try? FileManager.default.removeItem(at: memo.audio)
            log("🎙 录音里没有声音，已删掉：\(memo.audio.lastPathComponent)")
            return false
        }
        pending.append(memo)
        transcriber.transcribe(memo.audio, progress: { [weak self] progress in
            guard let self, let index = self.pending.firstIndex(where: { $0.id == memo.id }), self.pending[index].text == nil else { return }
            self.pending[index].progress = progress
        }) { [weak self] result in
            guard let self, let index = self.pending.firstIndex(where: { $0.id == memo.id }) else { return }
            self.pending[index].progress = nil
            switch result {
            case .success(let transcript): self.pending[index].text = transcript.text; self.pending[index].engine = transcript.engine; self.pending[index].error = nil
            case .failure(let error):
                self.pending[index].error = error.localizedDescription; self.log("🎙 转写失败：\(error.localizedDescription)")
                self.stops.report(.transcribe, .error)
            }
            self.onReady()
        }
        return true
    }
    package func retry(_ id: String) -> Bool {
        guard let memo = pending.first(where: { $0.id == id }) else { return false }
        process(Pending(id: memo.id, audio: memo.audio, time: memo.time, seconds: memo.seconds)); return true
    }
    /// Adds or changes a repository. A new one needs a token; nil keeps the stored one.
    /// Adds the repository a pasted link points to, once gh / glab is signed in to its host.
    package func addRepository(link: String, done: @escaping (Result<MemoRepository, Error>) -> Void) {
        guard let repository = MemoRepository.parse(link: link) else {
            done(.failure(MemoError(L10n.t("app.memo.repositoryLink.error")))); return
        }
        if let known = repositories.first(where: repository.same) { done(.success(known)); return }
        check(repository) { [weak self] error in
            guard let self else { return }
            if let error { done(.failure(error)); return }
            // The check takes a moment: a second press may have added it meanwhile.
            if let known = self.repositories.first(where: repository.same) { done(.success(known)); return }
            self.added.append(repository); self.storeRepositories(); done(.success(repository))
        }
    }
    /// Whether a note can be raised to `target`, a listed repository's id or a pasted link: asked before raising, so that
    /// someone without GitHub is told what it is instead of an error. What the page needs to say it comes along.
    package func access(_ target: String, done: @escaping ([String: Any]) -> Void) {
        guard let repository = repository(target) ?? MemoRepository.parse(link: target) else { done(["state": IssueAccess.failed.rawValue]); return }
        probe(repository) { [weak self] found in
            let state = found == .failed && self?.refused.contains(repository.host) == true ? .signedOut : found
            done(["state": state.rawValue, "kind": repository.kind.rawValue, "host": repository.host])
        }
    }
    /// Removes it with its copies, so none of them takes its place in the list.
    package func deleteRepository(_ id: String) {
        guard let gone = added.first(where: { $0.id == id }) else { return }
        added.removeAll(where: gone.same); storeRepositories()
    }
    private func storeRepositories() { defaults?.set(try? JSONEncoder().encode(added), forKey: "memoRepositories") }
    package func setFeedback(_ on: Bool) {
        // Turning it off hides it: a copy added by hand, not listed until now, must not show up instead.
        if !on, feedback, added.contains(where: Self.feedbackRepository.same) {
            added.removeAll(where: Self.feedbackRepository.same); storeRepositories()
        }
        feedback = on; defaults?.set(on, forKey: "memoFeedbackRepository")
    }
    /// AC-COVER B9: who waits for an attempt to end (`dsctl memo raise`), by note.
    private var raiseWaiters: [String: [(String?, String?, String?) -> Void]] = [:]
    /// `raise`, and `done` once the attempt ends (link, reason, what was left out).
    package func raise(_ name: String, to repositoryID: String, done: @escaping (String?, String?, String?) -> Void) throws {
        try raise(name, to: repositoryID)
        if raising.contains(name) { raiseWaiters[name, default: []].append(done) }
    }
    /// Raises the note as an issue: title, text, tags as labels; the link is written back into the note.
    package func raise(_ name: String, to repositoryID: String) throws {
        guard !raising.contains(name) else { return }
        guard let repository = repository(repositoryID) else { throw MemoError(L10n.t("app.memo.noRepository.error")) }
        let note = try store.read(name).parsed
        raising.insert(name); if issueError?.name == name { issueError = nil }
        // Design MEMO-MD R6/R7, MEMO-RICH R5/R7: GitLab gets every image and attachment uploaded and linked in place.
        // GitHub gets the issue first, then its images through gh's own upload; it takes no other files.
        let paths = MemoStore.files(in: note.text), store = store
        let present = paths.filter { store.stored($0) != nil }, missing = paths.filter { store.stored($0) == nil }
        let bare = { (path: String) in String(path.dropFirst(3)) }
        let finished: (Result<URL, Error>, [String]) -> Void = { [weak self] result, notices in
            guard let self else { return }
            self.raising.remove(name)
            let notice = notices.isEmpty ? nil : notices.joined(separator: L10n.t("app.list.clauseSeparator.name"))
            switch result {
            case .success(let link):
                self.refused.remove(repository.host)
                self.issueFinished(name, link: link.absoluteString, error: nil, notice: notice)
            case .failure(let error):
                // Not the tool's own words about a sign-in ("please run: gh auth login"): pressing again explains it.
                let signedOut = IssueTracker.access(after: error, repository) == .signedOut
                if signedOut { self.refused.insert(repository.host) }
                self.issueFinished(name, link: nil, error: (signedOut ? IssueTracker.signedOut(repository) : error).localizedDescription)
            }
        }
        let created: (Result<URL, Error>, @escaping (URL) -> Void) -> Void = { [weak self] result, then in
            guard let self else { return }
            do { let link = try result.get(); try self.store.addIssue(name, link: link.absoluteString); then(link) }
            catch { finished(.failure(error), []) }
        }

        if repository.kind == .github {
            let attachments = MemoStore.attachments(in: note.text).count
            let images = present.filter { $0.hasPrefix("图片/") }, lost = missing.filter { $0.hasPrefix("图片/") }   // l10n: data (a name on disk and in note links, never translated)
            // Present images stay as they are for gh to swap for its uploads; missing ones become a short note.
            let full = IssueBody.replacing(IssueBody.without(note.text, folder: "附件").text, Dictionary(uniqueKeysWithValues: images.map { ($0, $0) }))   // l10n: data (a name on disk and in note links, never translated)
            var notices: [String] = []
            if attachments > 0 { notices.append(L10n.t("app.memo.attachmentsSkipped.status", ["count": attachments])) }
            if !lost.isEmpty { notices.append(L10n.t("app.memo.imagesMissing.status", ["count": lost.count, "names": lost.map(bare).joined(separator: L10n.t("app.list.itemSeparator.name"))])) }
            send(repository, note.title, IssueBody.without(full, folder: "图片").text, note.tags) { [weak self] result in   // l10n: data (a name on disk and in note links, never translated)
                created(result) { link in
                    guard let self, !images.isEmpty else { finished(.success(link), notices); return }
                    self.attach(repository, link, full, images, store.folder) { error in
                        if let error { notices.append(L10n.t("app.memo.imagesNotSent.status", ["error": error.localizedDescription])) }
                        finished(.success(link), notices)
                    }
                }
            }
            return
        }
        var links: [String: String] = [:]
        let notices = missing.isEmpty ? [] : [L10n.t("app.memo.filesMissing.status", ["count": missing.count, "names": missing.map(bare).joined(separator: L10n.t("app.list.itemSeparator.name"))])]
        func next(_ rest: ArraySlice<String>) {
            guard let path = rest.first else {
                send(repository, note.title, IssueBody.replacing(note.text, links), note.tags) { result in
                    created(result) { link in finished(.success(link), notices) }
                }
                return
            }
            upload(repository, store.stored(path)!) { result in
                switch result {
                case .success(let link): links[path] = link; next(rest.dropFirst())
                case .failure(let error):
                    let image = path.hasPrefix("图片/")   // l10n: data (a name on disk and in note links, never translated)
                    finished(.failure(MemoError(L10n.t(image ? "app.memo.upload.image.error" : "app.memo.upload.file.error", ["name": bare(path), "reason": error.localizedDescription]))), [])
                }
            }
        }
        next(present[...])
    }
    /// `raise`, with a refusal (no such repository, the note unreadable) ending the attempt like a failed one, for
    /// callers with no one to tell: saving with a repository, and raising once tidied.
    package func raiseReporting(_ name: String, to repositoryID: String) {
        do { try raise(name, to: repositoryID) } catch { issueFinished(name, link: nil, error: error.localizedDescription) }
    }
    /// The id in a note's header (nil when it cannot be read).
    package func noteID(_ name: String) -> String? { try? store.read(name).parsed.id }
    /// The note's file name now, found by its id (tidying may have renamed it); `name` when it is not found.
    package func currentName(note: String?, else name: String) -> String { note.flatMap { store.note(id: $0)?.name } ?? name }
    /// AC-COVER B10: how tidying holds back this note's issue (`MemoTidyRunner.hold`).
    package func tidyHold(_ note: String?) -> MemoTidyRunner.Hold? { tidyRunner?.hold(note) }
    private func issueFinished(_ name: String, link: String?, error: String?, notice: String? = nil) {
        issueError = error.map { (name, $0) }
        let note = noteID(name)
        issueDone = ((issueDone?.id ?? 0) + 1, name, note, link, error, notice)
        onIssue(name, note, link, error)
        for waiter in raiseWaiters.removeValue(forKey: name) ?? [] { waiter(link, error, notice) }
        log(link.map { "🎙 已提 issue：\($0)" + (notice.map { "（\($0)）" } ?? "") } ?? "🎙 提 issue 失败：\(error ?? "")")
    }
    /// Drops a finished recording without a note: its audio is deleted for good, not moved to the Trash (VOICE S7 返工三).
    package func discard(_ id: String) {
        guard let memo = pending.first(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: memo.audio)
        log("🎙 已删除录音：\(memo.audio.lastPathComponent)")
    }
    package func finish(_ id: String, title: String, text: String, tags: [String], repository: String? = nil) throws -> URL {
        guard let memo = pending.first(where: { $0.id == id }) else { throw MemoError(L10n.t("app.memo.alreadySaved.error")) }
        let file = try store.save(title: title, time: memo.time, seconds: memo.seconds, tags: tags, audio: memo.audio, text: text)
        pending.removeAll { $0.id == id }; self.tags = store.tags
        // AC-COVER B10: a note to be tidied is raised once tidied (or as it is, when that fails and the user says so).
        let note = try? store.read(file.lastPathComponent).parsed.id
        let tidying = tidyRunner?.queue(id: note, name: file.lastPathComponent, repository: repository) ?? false
        if let repository, !tidying { raiseReporting(file.lastPathComponent, to: repository) }
        // Tidying starts once the note's recording link has changed to the m4a, so the two writes never meet.
        compress(memo.audio) { [weak self] in self?.tidyRunner?.ready(note) }
        return file
    }
    /// Design R12: once a note points at it, the WAV becomes an m4a next to it; the note follows, the WAV goes.
    /// `done` on the engine once that is over, whether it worked or not.
    private func compress(_ wav: URL, done: @escaping () -> Void = {}) {
        guard let encoder else { done(); return }
        let m4a = wav.deletingPathExtension().appendingPathExtension("m4a"), store = store, log = log
        encoder(wav, m4a) { error in
            defer { done() }
            do {
                if let error { throw error }
                // On the engine, like every other note write, so it cannot overwrite an issue link written meanwhile.
                try store.relink("录音/" + wav.lastPathComponent, to: "录音/" + m4a.lastPathComponent)   // l10n: data (a name on disk and in note links, never translated)
                try FileManager.default.removeItem(at: wav)
            } catch { log("🎙 录音压缩失败，保留 WAV：\(error.localizedDescription)") }
        }
    }
    package func retranscribe(_ name: String) throws {
        guard let audio = try store.read(name).audio else { throw MemoError(L10n.t("app.memo.audioMissing.error")) }
        retranscribed = (name, nil, nil, nil)
        transcriber.transcribe(audio) { [weak self] result in
            guard let self, self.retranscribed?.name == name else { return }
            switch result {
            case .success(let transcript): self.retranscribed = (name, transcript.text, nil, transcript.engine)
            case .failure(let error): self.retranscribed = (name, nil, error.localizedDescription, nil)
            }
        }
    }
    package func save(_ name: String, title: String, tags: [String], text: String, modified: Double) throws -> (name: String, modified: Double) {
        let saved = try store.update(name, title: title, tags: tags, text: text, modified: modified)
        if player.name == name { player.name = saved.name }
        if retranscribed?.name == name { retranscribed = nil }
        self.tags = store.tags
        return saved
    }
    /// AC-COVER B9: `save` for `dsctl memo`: what the note says now is kept as a version first, so the change can be
    /// taken back (`MemoVersions`); a note without the header gets its id on this write, and its old text as version 1.
    package func write(_ name: String, title: String, tags: [String], text: String, modified: Double) throws -> (name: String, modified: Double, version: Int?) {
        let file = try store.file(name), before = try String(contentsOf: file, encoding: .utf8), id = MemoStore.parse(before).id
        guard abs(MemoStore.modified(file) - modified) < 1 else { throw MemoStore.Conflict() }
        let changed = Date(timeIntervalSince1970: modified / 1000)
        var version = try id.flatMap { MemoNote.validID($0) ? try versions.keep($0, file: before, at: changed) : nil }
        let saved = try save(name, title: title, tags: tags, text: text, modified: modified)
        if version == nil, let id = try store.read(saved.name).parsed.id { version = try? versions.keep(id, file: before, at: changed) }
        return (saved.name, saved.modified, version)
    }
    package func trash(_ name: String) throws {
        if player.name == name { player.stop() }
        try store.trash(name); tags = store.tags
    }
    package func play(_ name: String, action: String, position: Double?, rate: Double? = nil) throws {
        if let rate { player.setRate(Float(rate)) }
        switch action {
        case "play":
            guard let audio = try store.read(name).audio else { throw MemoError(L10n.t("app.memo.audioMissing.error")) }
            try player.play(audio, name: name)
            if let position { player.seek(position) }
        case "pause": player.pause()
        case "seek": if player.name == name, let position { player.seek(position) }
        case "rate": break
        default: player.stop()
        }
    }

    /// AC-COVER B10: the settings, the Agents, and each note's tidying, by id (null when there is no tidying).
    package var tidyStatus: Any {
        guard let tidy else { return NSNull() }
        var s = tidy.state
        if let runner = tidyRunner { s.merge(runner.state) { $1 } }
        return s
    }
    package var status: [String: Any] {
        let format = DateFormatter(); format.dateFormat = L10n.t("app.memo.stamp.name")
        return ["folder": store.folder.path, "tags": tags, "player": player.status, "tidy": tidyStatus,
                "repositories": repositories.map { ["id": $0.id, "kind": $0.kind.rawValue, "host": $0.host, "path": $0.path, "label": $0.label, "builtIn": $0 == Self.feedbackRepository] },
                "feedback": feedback,
                "issues": ["raising": raising.sorted(), "error": issueError.map { ["name": $0.name, "error": $0.error] } as Any? ?? NSNull(),
                           "done": issueDone.map { ["id": $0.id, "name": $0.name, "note": $0.note as Any? ?? NSNull(), "link": $0.link as Any? ?? NSNull(), "error": $0.error as Any? ?? NSNull(), "notice": $0.notice as Any? ?? NSNull()] } as Any? ?? NSNull()],
                "retranscribed": retranscribed.map { ["name": $0.name, "text": $0.text as Any? ?? NSNull(), "error": $0.error as Any? ?? NSNull(), "engine": $0.engine as Any? ?? NSNull()] } as Any? ?? NSNull(),
                "recording": recording.map { ["id": $0.id, "since": $0.started.timeIntervalSince1970 * 1000] } as Any? ?? NSNull(),
                "pending": pending.map { ["id": $0.id, "time": format.string(from: $0.time), "stamp": MemoStore.stamp($0.time), "seconds": Int($0.seconds.rounded()),
                                          "state": $0.error != nil ? "failed" : $0.text != nil ? "ready" : "processing", "typed": $0.typed,
                                          "text": $0.text as Any? ?? NSNull(), "error": $0.error as Any? ?? NSNull(), "engine": $0.engine as Any? ?? NSNull(),
                                          "progress": $0.progress.map { ["stage": $0.stage, "fraction": $0.fraction as Any? ?? NSNull(), "text": $0.text] } as Any? ?? NSNull()] }]
    }
}

extension MemoStore {
    /// The note with this id: its file name, and whether its title is still the default one.
    package func note(id: String) -> (name: String, defaultTitle: Bool)? {
        list().first { $0.parsed.id == id }.map { ($0.name, $0.parsed.defaultTitle) }
    }
}
