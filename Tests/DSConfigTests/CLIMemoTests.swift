import XCTest
@testable import DSConfig

/// AC-COVER B9: `dsctl memo …` against a fake of the App's notes: reading the folder, a note and its versions, writing
/// a note back (the change in words, links kept unless named, the user's own change in between refused), going back
/// to a version, tags across notes, raising an issue, repositories and the folder.
final class CLIMemoTests: XCTestCase {
    /// `2026-11-27T21:08:40.123` in UTC (the calendar the tests run `dsctl` in), as ms since 1970.
    static func ms(_ text: String) -> Double {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return (f.date(from: text)!.timeIntervalSince1970 * 1000).rounded()
    }
    static let meetingText = "第一段\n\n![](图片/a.png) 第二段\n[合同](附件/合同.pdf)"
    static let meeting = CLIMemoNote(name: "2026-11-27 2105 周会.md", note: MemoNote(
        id: "20261127-210512", title: "周会", time: Date(timeIntervalSince1970: ms("2026-11-27T21:05:12.000") / 1000), seconds: 95, tags: ["工作"],
        audio: "录音/20261127-210512.m4a", text: meetingText), modified: ms("2026-11-27T21:08:40.123"))
    static let shopping = CLIMemoNote(name: "2026-11-28 0900 买菜.md", note: MemoNote(
        id: "20261128-090000", title: "买菜", time: Date(timeIntervalSince1970: ms("2026-11-28T09:00:00.000") / 1000), tags: ["生活", "工作"],
        text: "牛奶 鸡蛋"), modified: ms("2026-11-28T09:01:00.000"))
    /// A file without the header DS Control writes: named by its file name.
    static let plain = CLIMemoNote(name: "旧笔记.md", note: MemoNote(text: "随便写写", headed: false), modified: ms("2026-10-01T08:00:00.000"))
    static let builtIn = CLIMemoRepository(id: "ds-control-issues", kind: "github", host: "github.com", path: "lunar13737/ds-control-feedback", builtIn: true)

    struct Failed: LocalizedError { var errorDescription: String? { "the disk is full" } }

    /// The App's side: the notes folder in memory, recording what it was asked.
    final class Host: CLIHost, CLIMemoService {
        let lab = CLILab()
        var folder = "/Users/someone/Notes"
        var calendar = CLILab.utc
        var repositories = [CLIMemoTests.builtIn]
        var feedback = true
        var raising: [String] = []
        var notes = [CLIMemoTests.shopping, CLIMemoTests.meeting, CLIMemoTests.plain]
        var stored: Set<String> = ["图片/a.png", "附件/合同.pdf"]
        var kept: [String: [CLIMemoVersion]] = [:]
        var writes: [(name: String, title: String, tags: [String], text: String)] = []
        /// The user changes this note just before the next write reaches it.
        var touch: String?
        var fail: String?
        var removed: [String] = []
        var raised: [(name: String, repository: String)] = []
        /// What a raise answers at once; nil: it answers when the test says (`held`).
        var raiseResult: (link: String?, error: String?, notice: String?)? = ("https://github.com/team/app/issues/7", nil, nil)
        var held: ((String?, String?, String?) -> Void)?
        var removedRepositories: [String] = []
        var folders: [String] = []
        var clock = CLIMemoTests.ms("2026-11-30T10:00:00.000")
        /// AC-COVER B10: the App's tidying (`CLIMemoTidyTests`).
        var tidy = CLIMemoTidyState(enabled: false, agent: nil, effective: false, instructions: "", agents: [], entries: [])
        var tidyJob: (agent: String, id: String, name: String)?
        /// MT-01: what the job holds its writes to, and the long route's draft.
        var tidyOriginal: String?, tidyPages: [String]?, tidyWritten: [Int: String] = [:], tidyTitle: String?
        var tidied: [String] = []
        var turnedOff = 0
        var retried: [String] = []

        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime { lab.runtime }
        var canWrite: Bool { lab.canWrite }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }

        var memoState: CLIMemoState { CLIMemoState(folder: folder, repositories: repositories, feedback: feedback, raising: raising) }
        var memoNotes: [CLIMemoNote] { notes }
        func memoStored(_ paths: [String]) -> Set<String> { Set(paths.filter(stored.contains)) }
        func memoWrite(_ name: String, title: String, tags: [String], text: String, unchangedSince: Double) throws -> CLIMemoWritten {
            let i = try XCTUnwrap(notes.firstIndex { $0.name == name })
            if touch == name { notes[i].modified += 5000; touch = nil }
            if fail == name { throw Failed() }
            let old = notes[i]
            guard abs(old.modified - unchangedSince) < 1 else { throw CLIMemoConflict(modified: old.modified) }
            var version: Int?
            if let id = old.note.id {
                if let last = kept[id]?.last, last.note == old.note { version = last.number } else {
                    let number = (kept[id]?.last?.number ?? 0) + 1
                    kept[id, default: []].append(CLIMemoVersion(number: number, saved: Date(timeIntervalSince1970: old.modified / 1000), note: old.note))
                    version = number
                }
            }
            var note = old.note
            note.title = title; note.tags = tags; note.text = text
            let renamed = title != old.note.title ? note.time.map { MemoNote.fileName(title: title, time: $0) + ".md" } : nil
            clock += 60_000
            notes[i] = CLIMemoNote(name: renamed ?? old.name, note: note, modified: clock)
            writes.append((name, title, tags, text))
            return CLIMemoWritten(note: notes[i], version: version)
        }
        func memoVersions(_ id: String) -> [CLIMemoVersion] { kept[id] ?? [] }
        func memoRemove(_ name: String) throws { removed.append(name); notes.removeAll { $0.name == name } }
        func memoRaise(_ name: String, to repository: String, done: @escaping (String?, String?, String?) -> Void) throws {
            raised.append((name, repository))
            if let r = raiseResult { done(r.link, r.error, r.notice) } else { held = done }
        }
        func memoAddRepository(_ link: String, done: @escaping (Result<CLIMemoRepository, CLIMemoRepositoryFailure>) -> Void) {
            let parts = link.hasPrefix("https://") ? link.dropFirst(8).split(separator: "/").map(String.init) : []
            guard parts.count >= 3 else { done(.failure(.badLink)); return }
            let host = parts[0], path = parts.dropFirst().joined(separator: "/")
            if host.contains("gitlab") { done(.failure(.signedOut("glab", host, "glab auth login --hostname " + host))); return }
            let r = CLIMemoRepository(id: "r\(repositories.count)", kind: "github", host: host, path: path)
            repositories.append(r)
            done(.success(r))
        }
        func memoRemoveRepository(_ id: String) { removedRepositories.append(id); repositories.removeAll { $0.id == id } }
        func memoSetFolder(_ path: String) { folders.append(path); folder = path }

        func note(_ id: String) -> CLIMemoNote? { notes.first { $0.handle == id } }

        @discardableResult
        func dsctl(_ line: String, lines: [String]? = nil, agent: String? = nil) -> CLIReply {
            let engine = CLIEngine(host: self)
            engine.humanOnly = lab.humanOnly
            engine.now = { [unowned self] in lab.clock }
            engine.calendar = calendar
            var reply: CLIReply?
            engine.run(CLIRequest(words: try! CLIWords.split(line), agent: agent, lines: lines)) { reply = $0 }
            let end = Date().addingTimeInterval(3)
            while reply == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            lab.clock += 2
            return reply!
        }
    }

    // MARK: Without the App

    func testOnlyTheAppHasTheNotes() {
        let lab = CLILab()
        for line in ["memo", "memo notes", "memo note 20261127-210512", "memo tags", "memo versions 20261127-210512", "memo undo 20261127-210512",
                     "memo restore 20261127-210512 1", "memo tag add 待办 --note 20261127-210512", "memo tag remove 工作", "memo tag rename 工作 事务",
                     "memo raise 20261127-210512 --to team/app", "memo remove 20261127-210512", "memo repo add https://github.com/team/app",
                     "memo repo remove team/app", "memo folder /"] {
            let reply = lab.dsctl(line)
            XCTAssertEqual(reply.code, "NEEDS_APP", "\(line): \(reply.text)")
        }
        XCTAssertEqual(lab.dsctl("memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:40.123", lines: ["新的"]).code, "NEEDS_APP")
        // Written wrong is said even without it.
        XCTAssertEqual(lab.dsctl("memo write 20261127-210512 --file - --unchanged-since soon", lines: ["新的"]).code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("memo folder notes/here").code, "BAD_VALUE")
        // Turning tidying on is the user's, with the controller.
        XCTAssertEqual(lab.dsctl("memo tidy on").code, "HUMAN_ONLY")
        XCTAssertEqual(lab.writes, 0)
    }

    // MARK: Reading

    func testTheOverviewSaysWhereNotesAreAndWhereTheyGo() {
        let host = Host()
        let reply = host.dsctl("memo")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines[0], "Snap Memo: 3 notes in /Users/someone/Notes · 2 tags")
        XCTAssertTrue(reply.text.contains("lunar13737/ds-control-feedback"), reply.text)
        XCTAssertTrue(reply.text.contains("built in: feedback"), reply.text)
        XCTAssertTrue(reply.text.contains("Tags: 工作 2 · 生活 1"), reply.text)
        XCTAssertTrue(reply.text.contains("20261128-090000"), reply.text)
        XCTAssertEqual(reply.data["notes"] as? Int, 3)
        host.feedback = false
        host.raising = [Self.meeting.name]
        let hidden = host.dsctl("memo").text
        XCTAssertTrue(hidden.contains("dsctl set memo-feedback on"), hidden)
        XCTAssertTrue(hidden.contains("Being raised now"), hidden)

        let wrong = host.dsctl("memo wrte")
        XCTAssertEqual(wrong.code, "NO_COMMAND")
        XCTAssertTrue(wrong.text.contains("memo write"), wrong.text)
        XCTAssertTrue(wrong.text.contains("Memo commands:"), wrong.text)
    }

    func testNotesAreFoundByWordAndTag() {
        let host = Host()
        let all = host.dsctl("memo notes")
        XCTAssertEqual(all.lines[0], "3 notes, newest first:")
        XCTAssertTrue(all.text.contains("旧笔记.md"), "a note without a header is named by its file")
        XCTAssertEqual((all.data["notes"] as? [[String: Any]])?.count, 3)
        XCTAssertEqual(host.dsctl("memo notes --tag 工作").lines[0], "2 notes, newest first:")
        let word = host.dsctl("memo notes 牛奶")
        XCTAssertEqual(word.lines[0], "1 notes, newest first:")
        XCTAssertTrue(word.text.contains("20261128-090000"))
        let none = host.dsctl("memo notes 没有这个")
        XCTAssertEqual(none.lines[0], "No notes")
        XCTAssertTrue(none.text.contains("Every note: dsctl memo notes"))
    }

    func testANoteIsReadWholeWithTheTimeToWriteItBack() throws {
        let host = Host()
        let reply = host.dsctl("memo note 20261127-210512")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines[0], "Note 20261127-210512 · title 周会 · 1m35s recorded · tags 工作")
        XCTAssertTrue(reply.text.contains("File 2026-11-27 2105 周会.md · last changed 2026-11-27T21:08:40.123"), reply.text)
        XCTAssertTrue(reply.text.contains("Not raised"), reply.text)
        XCTAssertTrue(reply.text.contains("图片/a.png, 附件/合同.pdf"), reply.text)
        XCTAssertFalse(reply.text.contains("(missing)"))
        for line in Self.meetingText.components(separatedBy: "\n") { XCTAssertTrue(reply.lines.contains(line), line) }
        XCTAssertTrue(reply.text.contains("--- end ---"))
        XCTAssertEqual(reply.lines.last, "Write it back: dsctl memo write 20261127-210512 --file <file|-> --unchanged-since 2026-11-27T21:08:40.123")
        XCTAssertEqual(reply.data["text"] as? String, Self.meetingText)
        XCTAssertEqual(reply.data["changed"] as? String, "2026-11-27T21:08:40.123")

        // By file name, with or without .md; a note without a header by its file name.
        XCTAssertEqual(host.dsctl("memo note \"2026-11-27 2105 周会\"").lines[0], reply.lines[0])
        XCTAssertEqual(host.dsctl("memo note \"2026-11-27 2105 周会.md\"").lines[0], reply.lines[0])
        let plain = host.dsctl("memo note 旧笔记.md")
        XCTAssertEqual(plain.code, "OK", plain.text)
        XCTAssertTrue(plain.lines.contains("随便写写"))
        XCTAssertTrue(plain.text.contains("typed, no recording"))

        host.stored.remove("附件/合同.pdf")
        XCTAssertTrue(host.dsctl("memo note 20261127-210512").text.contains("附件/合同.pdf (missing)"))

        let unknown = host.dsctl("memo note 周")
        XCTAssertEqual(unknown.code, "NO_NOTE")
        XCTAssertTrue(unknown.text.contains("Near: 20261127-210512 周会"), unknown.text)

        var copy = Self.meeting
        copy.name = "2026-11-27 2105 周会 2.md"
        host.notes.append(copy)
        let twice = host.dsctl("memo note 20261127-210512")
        XCTAssertEqual(twice.code, "AMBIGUOUS")
        XCTAssertTrue(twice.text.contains("dsctl memo note"), twice.text)
    }

    func testTheVerbComesBeforeTheNote() {
        let host = Host()
        let write = host.dsctl("memo note 20261127-210512 write")
        XCTAssertEqual(write.code, "USAGE")
        XCTAssertTrue(write.text.contains("Say it as: dsctl memo write 20261127-210512"), write.text)
        let tag = host.dsctl("memo note 20261127-210512 tag")
        XCTAssertTrue(tag.text.contains("Say it as: dsctl memo tag add <tag> --note 20261127-210512"), tag.text)
        XCTAssertTrue(host.writes.isEmpty)
    }

    func testALongNoteComesAPageAtATime() {
        let host = Host()
        host.notes[1].note.text = (1...900).map { "第\($0)行" }.joined(separator: "\n")
        let first = host.dsctl("memo note 20261127-210512")
        XCTAssertTrue(first.text.contains("page 1 of 3"), first.text)
        XCTAssertTrue(first.lines.contains("第400行"))
        XCTAssertFalse(first.lines.contains("第401行"))
        XCTAssertTrue(first.text.contains("dsctl memo note 20261127-210512 --page 2"))
        let last = host.dsctl("memo note 20261127-210512 --page 3")
        XCTAssertTrue(last.lines.contains("第900行"))
        XCTAssertFalse(last.lines.contains("第800行"))
    }

    // MARK: Writing

    /// Zones in which Foundation's DateFormatter crashes on Windows, and the hours that clocks skip and show twice. The times
    /// are the ones a DateFormatter gives.
    func testTimesAreReadAndWrittenInEveryZone() {
        let host = Host()
        func write(_ since: String) -> String { host.dsctl("memo write 20261127-210512 --file - --check --unchanged-since \(since)", lines: [Self.meetingText, "加一句"]).code }
        func zone(_ name: String, changed ms: Double? = nil) {
            host.calendar.timeZone = TimeZone(identifier: name)!
            host.notes[host.notes.firstIndex { $0.handle == "20261127-210512" }!].modified = ms ?? Self.meeting.modified
        }
        for (name, changed, row) in [("Etc/UTC", "2026-11-27T21:08:40.123", "11-27 21:05"), ("Asia/Kolkata", "2026-11-28T02:38:40.123", "11-28 02:35"),
                                     ("America/Whitehorse", "2026-11-27T14:08:40.123", "11-27 14:05"), ("Asia/Shanghai", "2026-11-28T05:08:40.123", "11-28 05:05")] {
            zone(name)
            XCTAssertTrue(host.dsctl("memo note 20261127-210512").text.contains(changed), name)
            XCTAssertTrue(host.dsctl("memo notes").text.contains(row), name)
            XCTAssertEqual(write(changed), "CHECKED", name)
        }
        for text in ["2026-11-27T21:08", "2026-02-30T00:00:00", "2026-11-27T24:00:00", "2026-11-27T21:08:40Z", "2026-11-27T21:08:40."] { XCTAssertEqual(write(text), "BAD_VALUE", text) }
        // New York, 2026: 02:30 on 8 March never was; 01:30 on 1 November was twice, and is read as the second.
        zone("America/New_York", changed: 1_793_514_600_000)
        XCTAssertEqual(write("2026-03-08T02:30:00"), "BAD_VALUE")
        XCTAssertEqual(write("2026-11-01T01:30:00"), "CHECKED"); XCTAssertEqual(write("2026-11-1T1:30:0.0"), "CHECKED")
    }

    func testAWriteSaysWhatChangedAndKeepsWhatItSaid() throws {
        let host = Host()
        let text = ["第一段", "", "![](图片/a.png) 第二段，改过", "[合同](附件/合同.pdf)", "", ""]
        let line = "memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:40.123"
        let check = host.dsctl(line + " --check", lines: text)
        XCTAssertEqual(check.code, "CHECKED", check.text)
        XCTAssertTrue(host.writes.isEmpty)

        let reply = host.dsctl(line, lines: text)
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines[0], "Changed:")
        let was = MemoNote.characters(Self.meetingText), now = MemoNote.characters(text.joined(separator: "\n"))
        XCTAssertTrue(reply.text.contains("text \(was) → \(now) characters, 2 → 2 paragraphs · kept 图片/a.png, 附件/合同.pdf"), reply.text)
        XCTAssertTrue(reply.text.contains("What it said before is kept as version 1"), reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl memo undo 20261127-210512")
        XCTAssertEqual(host.writes.last?.text, "第一段\n\n![](图片/a.png) 第二段，改过\n[合同](附件/合同.pdf)", "trailing blank lines dropped")
        XCTAssertEqual(host.writes.last?.title, "周会")
        XCTAssertEqual(host.kept["20261127-210512"]?.first?.note.text, Self.meetingText)
        XCTAssertEqual(reply.data["changed"] as? String, "2026-11-30T10:01:00.000")
        XCTAssertEqual(host.lab.writes, 0, "notes are not the configuration")

        // The same text again changes nothing; the time from the reply is the one to give back.
        XCTAssertEqual(host.dsctl("memo write 20261127-210512 --file - --unchanged-since 2026-11-30T10:01:00.000", lines: text).code, "UNCHANGED")

        // A new title renames the file, the id stays; ms since 1970 is taken too.
        let retitle = host.dsctl("memo write 20261127-210512 --file - --unchanged-since \(Int(host.notes[1].modified)) --title 周会纪要 --tags 工作，会议", lines: text)
        XCTAssertEqual(retitle.code, "OK", retitle.text)
        XCTAssertTrue(retitle.text.contains("title 周会 → 周会纪要 · tags 工作 → 工作, 会议"), retitle.text)
        let renamed = MemoNote.fileName(title: "周会纪要", time: Self.meeting.note.time!) + ".md"
        XCTAssertTrue(retitle.text.contains("file renamed: 2026-11-27 2105 周会.md → \(renamed) (the id stays)"), retitle.text)
        XCTAssertEqual(host.note("20261127-210512")?.name, renamed)
        XCTAssertEqual(host.note("20261127-210512")?.note.tags, ["工作", "会议"])
    }

    func testAWriteKeepsLinksUnlessTheyAreNamed() {
        let host = Host()
        let line = "memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:40.123"
        let lost = host.dsctl(line, lines: ["第一段", "", "![](图片/a.png) 第二段"])
        XCTAssertEqual(lost.code, "LINKS")
        XCTAssertTrue(lost.text.contains("drops 1 link(s): 附件/合同.pdf"), lost.text)
        XCTAssertTrue(lost.text.contains("add --drop 附件/合同.pdf"), lost.text)
        XCTAssertTrue(host.writes.isEmpty)

        let named = host.dsctl(line + " --drop 附件/合同.pdf", lines: ["第一段", "", "![](图片/a.png) 第二段", "![](图片/new.png)"])
        XCTAssertEqual(named.code, "OK", named.text)
        XCTAssertTrue(named.text.contains("dropped 附件/合同.pdf: that file moves to the "), named.text)
        XCTAssertTrue(named.text.contains("图片/new.png is not in the notes folder"), named.text)
    }

    func testAWriteIsRefusedWhenTheUserChangedTheNote() {
        let host = Host()
        let old = host.dsctl("memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:00:00", lines: ["新的"])
        XCTAssertEqual(old.code, "CHANGED")
        XCTAssertTrue(old.text.contains("this note was changed at 2026-11-27T21:08:40.123, after 2026-11-27T21:00:00.000 when you read it"), old.text)
        XCTAssertTrue(old.text.contains("Read it again: dsctl memo note 20261127-210512"), old.text)

        // Changed between the read and the write: the App's own check.
        let keep = [Self.meetingText, "新的"]
        host.touch = Self.meeting.name
        let raced = host.dsctl("memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:40.123", lines: keep)
        XCTAssertEqual(raced.code, "CHANGED")
        XCTAssertTrue(raced.text.contains("changed at 2026-11-27T21:08:45.123"), raced.text)
        XCTAssertTrue(host.writes.isEmpty)

        XCTAssertEqual(host.dsctl("memo write 20261127-210512 --file -", lines: ["新的"]).code, "USAGE")
        let noText = host.dsctl("memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:45.123")
        XCTAssertEqual(noText.code, "USAGE")
        XCTAssertTrue(noText.text.contains("--file"), noText.text)
        let since = "memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:45.123"
        XCTAssertEqual(host.dsctl(since + " --title \"" + String(repeating: "长", count: 81) + "\"", lines: keep).code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl(since + " --tags " + (1...13).map { "t\($0)" }.joined(separator: ","), lines: keep).code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl(since + " --tags 坏，", lines: keep).code, "OK", "an empty tag between commas is skipped")
        XCTAssertEqual(host.dsctl("memo write 没有 --file - --unchanged-since 2026-11-27T21:08:45.123", lines: ["新的"]).code, "NO_NOTE")
    }

    // MARK: Going back

    func testUndoAndRestoreGoBackAndCanBeTakenBack() {
        let host = Host()
        XCTAssertEqual(host.dsctl("memo versions 20261127-210512").lines[0], "dsctl has not changed note 20261127-210512: no versions")
        XCTAssertEqual(host.dsctl("memo undo 20261127-210512").code, "NO_VERSION")
        host.dsctl("memo write 20261127-210512 --file - --unchanged-since 2026-11-27T21:08:40.123", lines: [Self.meetingText, "加一句"])

        let undo = host.dsctl("memo undo 20261127-210512")
        XCTAssertEqual(undo.code, "OK", undo.text)
        XCTAssertTrue(undo.text.contains("back to version 1 (kept 11-27 21:08)"), undo.text)
        XCTAssertTrue(undo.text.contains("What it said before is kept as version 2"), undo.text)
        XCTAssertEqual(host.note("20261127-210512")?.note.text, Self.meetingText)

        let versions = host.dsctl("memo versions 20261127-210512")
        XCTAssertEqual(versions.lines[0], "Note 20261127-210512 (周会): 2 versions kept (the first, and the newest up to 20 in all), oldest first")
        XCTAssertTrue(versions.text.contains("the first, always kept"), versions.text)
        XCTAssertTrue(versions.text.contains("now"), versions.text)
        XCTAssertEqual((versions.data["versions"] as? [[String: Any]])?.count, 2)

        let restore = host.dsctl("memo restore 20261127-210512 #2")
        XCTAssertEqual(restore.code, "OK", restore.text)
        XCTAssertEqual(host.note("20261127-210512")?.note.text, Self.meetingText + "\n加一句")
        // Undo goes to the newest version that differs from now.
        XCTAssertEqual(host.dsctl("memo undo 20261127-210512 --check").code, "CHECKED")
        XCTAssertEqual(host.dsctl("memo restore 20261127-210512 9").code, "NO_VERSION")
        XCTAssertEqual(host.dsctl("memo restore 20261127-210512 last").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("memo restore 20261127-210512").code, "USAGE")
    }

    func testGoingBackKeepsLinksUnlessTheyAreNamed() {
        let host = Host()
        host.dsctl("memo write 20261128-090000 --file - --unchanged-since 2026-11-28T09:01:00", lines: ["牛奶 鸡蛋", "![](图片/a.png)"])
        let refused = host.dsctl("memo undo 20261128-090000")
        XCTAssertEqual(refused.code, "LINKS", refused.text)
        XCTAssertEqual(host.dsctl("memo undo 20261128-090000 --drop 图片/a.png").code, "OK")
        XCTAssertEqual(host.note("20261128-090000")?.note.text, "牛奶 鸡蛋")

        // A version that links a file no longer in the folder says so.
        host.stored.remove("图片/a.png")
        let back = host.dsctl("memo restore 20261128-090000 2")
        XCTAssertEqual(back.code, "OK", back.text)
        XCTAssertTrue(back.text.contains("that version links files that are gone: 图片/a.png"), back.text)
    }

    // MARK: Tags

    func testTagsOnOneNote() {
        let host = Host()
        let tags = host.dsctl("memo tags")
        XCTAssertEqual(tags.lines[0], "2 tags:")
        XCTAssertTrue(tags.text.contains("2 notes"), tags.text)

        let add = host.dsctl("memo tag add 待办 --note 20261128-090000")
        XCTAssertEqual(add.code, "OK", add.text)
        XCTAssertTrue(add.text.contains("待办 is a new tag"), add.text)
        XCTAssertEqual(add.lines.last, "Undo: dsctl memo tag remove '待办' --note 20261128-090000")
        XCTAssertEqual(host.note("20261128-090000")?.note.tags, ["生活", "工作", "待办"])
        XCTAssertEqual(host.dsctl("memo tag add 待办 --note 20261128-090000").code, "UNCHANGED")
        XCTAssertEqual(host.dsctl("memo tag add a,b --note 20261128-090000").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("memo tag add 待办").code, "USAGE")

        let remove = host.dsctl("memo tag remove 工作 --note 20261127-210512")
        XCTAssertEqual(remove.code, "OK", remove.text)
        XCTAssertEqual(remove.lines.last, "Undo: dsctl memo tag add '工作' --note 20261127-210512")
        XCTAssertEqual(host.note("20261127-210512")?.note.tags, [])
    }

    func testTagsAcrossNotes() {
        let host = Host()
        let check = host.dsctl("memo tag rename 工作 事务 --check")
        XCTAssertEqual(check.code, "CHECKED")
        XCTAssertTrue(host.writes.isEmpty)
        let rename = host.dsctl("memo tag rename 工作 事务")
        XCTAssertEqual(rename.code, "OK", rename.text)
        XCTAssertTrue(rename.text.contains("renamed the tag 工作 to 事务 in 2 notes"), rename.text)
        XCTAssertEqual(rename.lines.last, "Undo: dsctl memo tag rename '事务' '工作'")
        XCTAssertEqual(host.writes.count, 2, "one write, and one version, per note")
        XCTAssertEqual(host.note("20261128-090000")?.note.tags, ["生活", "事务"])

        // Into a tag a note has already: it keeps one, and only each note's own undo takes it back.
        let merge = host.dsctl("memo tag rename 生活 事务")
        XCTAssertTrue(merge.text.contains("1 notes already had 事务: they keep one"), merge.text)
        XCTAssertEqual(host.note("20261128-090000")?.note.tags, ["事务"])
        XCTAssertEqual(merge.lines.last, "Undo: dsctl memo undo 20261128-090000")

        XCTAssertEqual(host.dsctl("memo tag rename 没有 有").code, "NO_TAG")
        let all = host.dsctl("memo tag remove 事务")
        XCTAssertTrue(all.text.contains("removed the tag 事务 from 2 notes"), all.text)
        XCTAssertTrue(all.text.contains("Undo: dsctl memo undo <note>, for each note above"), all.text)
    }

    func testATagChangeSaysWhichNotesItCouldNotWrite() {
        let host = Host()
        host.touch = Self.meeting.name
        host.fail = Self.shopping.name
        let none = host.dsctl("memo tag remove 工作")
        XCTAssertEqual(none.code, "NOT_SAVED", none.text)
        XCTAssertTrue(none.text.contains("20261128-090000 not written: the disk is full"), none.text)
        XCTAssertTrue(none.text.contains("20261127-210512 not written: changed at 2026-11-27T21:08:45.123 meanwhile"), none.text)

        host.fail = nil
        host.touch = Self.shopping.name
        let one = host.dsctl("memo tag remove 工作")
        XCTAssertEqual(one.code, "OK", one.text)
        XCTAssertEqual(one.lines.last, "Undo: dsctl memo tag add '工作' --note 20261127-210512", "only the notes written")
    }

    // MARK: Raising, removing

    func testANoteIsRaisedOnlyWhereItWasNotAlready() {
        let host = Host()
        XCTAssertEqual(host.dsctl("memo raise 20261127-210512").code, "USAGE")
        XCTAssertEqual(host.dsctl("memo repo add https://github.com/team/app").code, "OK")
        let nowhere = host.dsctl("memo raise 20261127-210512 --to nowhere")
        XCTAssertEqual(nowhere.code, "NO_REPOSITORY")
        XCTAssertTrue(nowhere.text.contains("team/app"), nowhere.text)

        host.raiseResult = ("https://github.com/team/app/issues/7", nil, "1 image was left out")
        let raised = host.dsctl("memo raise 20261127-210512 --to team/app")
        XCTAssertEqual(raised.code, "OK", raised.text)
        XCTAssertEqual(raised.lines[0], "Raised as an issue: https://github.com/team/app/issues/7")
        XCTAssertTrue(raised.text.contains("DS Control says: 1 image was left out"), raised.text)
        XCTAssertTrue(raised.text.contains("close it on github.com"), raised.text)
        XCTAssertEqual(host.raised.map(\.name), [Self.meeting.name])
        XCTAssertEqual(host.raised.map(\.repository), ["r1"])

        host.notes[1].note.issues = ["https://github.com/team/app/issues/7"]
        XCTAssertEqual(host.dsctl("memo raise 20261127-210512 --to team/app").code, "ALREADY")
        host.raising = [Self.shopping.name]
        XCTAssertEqual(host.dsctl("memo raise 20261128-090000 --to team/app").code, "BUSY")
        host.raising = []
        host.raiseResult = (nil, "gh: not signed in", nil)
        let failed = host.dsctl("memo raise 20261128-090000 --to https://github.com/team/app")
        XCTAssertEqual(failed.code, "NOT_RAISED", failed.text)
        XCTAssertTrue(failed.text.contains("gh: not signed in"), failed.text)
        XCTAssertEqual(host.raised.count, 2)
    }

    /// M4 (issue #27): an Agent asked to file an issue finds the way from the words it tries first, and every miss
    /// points at a command that exists (the Chinese error used to send to `dsctl memo help`, which was no command).
    func testAnAgentFindsTheWayToRaiseAnIssue() {
        let host = Host()
        for word in ["issue", "report", "feedback", "bug"] {
            let reply = host.dsctl(word)
            XCTAssertEqual(reply.code, "NO_COMMAND")
            XCTAssertTrue(reply.text.contains("dsctl memo raise <note> --to feedback"), reply.text)
        }
        let help = host.dsctl("memo help")
        XCTAssertEqual(help.code, "OK", help.text)
        XCTAssertTrue(help.text.contains("dsctl memo raise <note> --to <repository>"), help.text)
        XCTAssertTrue(host.dsctl("memo nothing").text.contains("dsctl help memo"))
        let repo = host.dsctl("memo repo")
        XCTAssertTrue(repo.text.contains("dsctl memo repo add · dsctl memo repo remove"), repo.text)
        XCTAssertFalse(repo.text.contains("Did you mean: memo repo?"), repo.text)
        XCTAssertTrue(host.dsctl("memo show 20261128-090000").text.contains("dsctl memo note <note>"))
        XCTAssertTrue(host.dsctl("memo list").text.contains("dsctl memo notes"))
        let new = host.dsctl("memo new")
        XCTAssertTrue(new.text.contains(L10n.using("en") { L10n.t("cli.memo.madeByUser.hint") }), new.text)
        // The whole way, as an Agent goes it: the repositories, the note, the raise.
        XCTAssertTrue(host.dsctl("memo").text.contains("feedback"))
        XCTAssertEqual(host.dsctl("memo note 20261128-090000").code, "OK")
        let raised = host.dsctl("memo raise 20261128-090000 --to feedback")
        XCTAssertEqual(raised.code, "OK", raised.text)
        XCTAssertEqual(host.raised.map(\.repository), ["ds-control-issues"])
    }

    func testARaiseThatTakesLongSaysItIsStillGoing() {
        let host = Host(), wait = CLIMemo.raiseWait
        CLIMemo.raiseWait = 0.05
        defer { CLIMemo.raiseWait = wait }
        host.raiseResult = nil
        let reply = host.dsctl("memo raise 20261127-210512 --to feedback")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.lines[0].hasPrefix("Still raising the issue"), reply.text)
        XCTAssertEqual(reply.data["raising"] as? Bool, true)
        XCTAssertEqual(host.raised.map(\.repository), ["ds-control-issues"])
        host.held?("https://github.com/lunar13737/ds-control-feedback/issues/1", nil, nil)   // answered once only
    }

    func testANoteGoesToTheTrash() {
        let host = Host()
        let check = host.dsctl("memo remove 20261128-090000 --check")
        XCTAssertEqual(check.code, "CHECKED")
        XCTAssertTrue(host.removed.isEmpty)
        let reply = host.dsctl("memo remove 20261128-090000")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.text.contains("note 20261128-090000 (买菜) moves to the "), reply.text)
        XCTAssertTrue(reply.text.contains("To get it back: "), reply.text)
        XCTAssertEqual(host.removed, [Self.shopping.name])
    }

    // MARK: Repositories, folder

    func testRepositoriesAreAddedOnceSignedIn() {
        let host = Host()
        let add = host.dsctl("memo repo add https://github.com/team/app")
        XCTAssertEqual(add.code, "OK", add.text)
        XCTAssertTrue(add.text.contains("added team/app: GitHub · team/app, gh signed in"), add.text)
        XCTAssertEqual(add.lines.last, "Undo: dsctl memo repo remove team/app")

        let bad = host.dsctl("memo repo add notalink https://gitlab.example.com/group/project")
        XCTAssertEqual(bad.code, "NOT_SAVED", bad.text)
        XCTAssertTrue(bad.text.contains("notalink is not a GitHub or GitLab repository link"), bad.text)
        XCTAssertTrue(bad.text.contains("glab is not signed in to gitlab.example.com"), bad.text)
        XCTAssertTrue(bad.text.contains("glab auth login --hostname gitlab.example.com"), bad.text)
        XCTAssertEqual(host.dsctl("memo repo add " + (1...6).map { "https://github.com/a/r\($0)" }.joined(separator: " ")).code, "USAGE")

        // Two with the same path are told apart by host.
        host.repositories.append(CLIMemoRepository(id: "lab", kind: "gitlab", host: "git.example.com", path: "team/app"))
        let both = host.dsctl("memo repo remove team/app")
        XCTAssertEqual(both.code, "NO_REPOSITORY")
        XCTAssertTrue(both.text.contains("github.com/team/app · git.example.com/team/app"), both.text)
        XCTAssertEqual(host.dsctl("memo repo remove github.com/team/app --check").code, "CHECKED")
        XCTAssertTrue(host.removedRepositories.isEmpty)
        let remove = host.dsctl("memo repo remove github.com/team/app")
        XCTAssertEqual(remove.code, "OK", remove.text)
        XCTAssertEqual(remove.lines.last, "Undo: dsctl memo repo add https://github.com/team/app")
        XCTAssertEqual(host.removedRepositories, ["r1"])

        let builtIn = host.dsctl("memo repo remove feedback")
        XCTAssertEqual(builtIn.code, "BUILT_IN")
        XCTAssertTrue(builtIn.text.contains("dsctl set memo-feedback off"), builtIn.text)
    }

    func testTheFolderMustBeThereAndOldNotesStay() throws {
        let host = Host()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.md", "b.md", ".hidden.md", "c.txt"] { try "x".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        let path = (folder.path as NSString).standardizingPath

        let check = host.dsctl("memo folder \"\(folder.path)\" --check")
        XCTAssertEqual(check.code, "CHECKED", check.text)
        XCTAssertTrue(host.folders.isEmpty)
        let reply = host.dsctl("memo folder \"\(folder.path)\"")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.text.contains("Snap Memo folder: /Users/someone/Notes → "), reply.text)
        // Shown from `~` when the temporary folder is under the home folder (Windows).
        XCTAssertTrue(reply.text.contains("/\(folder.lastPathComponent) · 2 notes there"), reply.text)
        XCTAssertTrue(reply.text.contains("The 3 notes in the old folder stay there; nothing is moved"), reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl memo folder /Users/someone/Notes")
        XCTAssertEqual(host.folders, [path])
        XCTAssertEqual(host.dsctl("memo folder \"\(folder.path)\"").code, "UNCHANGED")

        let missing = host.dsctl("memo folder \"\(folder.appendingPathComponent("no").path)\"")
        XCTAssertEqual(missing.code, "BAD_VALUE")
        XCTAssertTrue(missing.text.contains("Make the folder first"), missing.text)
        XCTAssertTrue(host.dsctl("memo folder notes").text.contains("is not a full path"))
        XCTAssertEqual(host.dsctl("memo folder \"\(folder.appendingPathComponent("a.md").path)\"").code, "BAD_VALUE", "a file is not a folder")
    }
}
