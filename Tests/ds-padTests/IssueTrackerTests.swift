import XCTest
@testable import ds_pad

// Design VOICE R8 / §7: a repository from a pasted link, the gh / glab calls, reading the link back, and the link landing in the note.
final class IssueTrackerTests: XCTestCase {
    func testLinksAndCommandsForGitLabAndGitHub() throws {
        let lab = try XCTUnwrap(MemoRepository.parse(link: " https://gitlab.example.com/group/sub/ds-control/-/issues/3 ", id: "a"))
        XCTAssertEqual(lab, MemoRepository(id: "a", kind: .gitlab, host: "gitlab.example.com", path: "group/sub/ds-control"))
        XCTAssertEqual(IssueTracker.arguments(lab, title: "标题", body: "正文", labels: ["想法", "bug"]),
                       ["api", "--hostname", "gitlab.example.com", "-X", "POST", "projects/group%2Fsub%2Fds-control/issues",
                        "-f", "title=标题", "-f", "description=正文", "-f", "labels=想法,bug"])
        let hub = try XCTUnwrap(MemoRepository.parse(link: "https://github.com/me/board.git", id: "b"))
        XCTAssertEqual(hub, MemoRepository(id: "b", kind: .github, host: "github.com", path: "me/board"))
        XCTAssertEqual(MemoRepository.parse(link: "https://github.com/me/board/issues/1")?.path, "me/board")
        XCTAssertEqual(IssueTracker.arguments(hub, title: "标题", body: "正文", labels: ["想法"]),
                       ["api", "--hostname", "github.com", "-X", "POST", "repos/me/board/issues", "-f", "title=标题", "-f", "body=正文", "-f", "labels[]=想法"])
        for bad in ["http://github.com/me/board", "https://github.com/me", "https://x.com/a/..", "board"] { XCTAssertNil(MemoRepository.parse(link: bad), bad) }

        XCTAssertEqual(IssueTracker.link(from: Data(#"{"web_url":"https://gitlab.example.com/x/-/issues/3"}"#.utf8))?.absoluteString, "https://gitlab.example.com/x/-/issues/3")
        XCTAssertEqual(IssueTracker.link(from: Data(#"{"html_url":"https://github.com/me/board/issues/1"}"#.utf8))?.absoluteString, "https://github.com/me/board/issues/1")
        XCTAssertNil(IssueTracker.link(from: Data(#"{"web_url":"javascript:alert(1)"}"#.utf8)))
    }

    /// 11-30 试用: the note was tidied and renamed before it was raised; the side panel waited by its old name and said
    /// 正在提 issue for good. The result carries the note's id, and a refused raise still ends the attempt.
    func testAnIssueResultNamesTheNoteByIdThroughARename() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let memo = MemoSession().useThisMac(); memo.store = MemoStore(folder: folder)
        let file = try memo.store.save(title: "这个是 DS Control 需要新增的", time: Date(timeIntervalSince1970: 3600), seconds: 3, tags: [],
                                       audio: URL(fileURLWithPath: "/录音/20261130-204605.wav"), text: "正文")
        let id = try XCTUnwrap(memo.noteID(file.lastPathComponent))
        XCTAssertEqual(id, "20261130-204605")
        // Tidying gives it a title, and so a new file name.
        let renamed = folder.appendingPathComponent("2026-11-30 2046 DS Control 新增应用图标自动抓取.md")
        try FileManager.default.moveItem(at: file, to: renamed)
        XCTAssertEqual(memo.currentName(note: id, else: file.lastPathComponent), renamed.lastPathComponent)
        XCTAssertEqual(memo.currentName(note: "20261130-000000", else: "x.md"), "x.md")
        XCTAssertEqual(memo.currentName(note: nil, else: "x.md"), "x.md")

        var heard: [(String, String?, String?, String?)] = []
        memo.onIssue = { heard.append(($0, $1, $2, $3)) }
        memo.send = { _, _, _, _, done in done(.success(URL(string: "https://github.com/Lunar13737/ds-control/issues/12")!)) }
        memo.raiseReporting(renamed.lastPathComponent, to: MemoSession.feedbackRepository.id)
        XCTAssertEqual(memo.issueDone?.name, renamed.lastPathComponent)
        XCTAssertEqual(memo.issueDone?.note, id)
        XCTAssertEqual(heard.first?.1, id); XCTAssertEqual(heard.first?.2, "https://github.com/Lunar13737/ds-control/issues/12")
        XCTAssertEqual(memo.status["issues"].flatMap { ($0 as? [String: Any])?["done"] as? [String: Any] }?["note"] as? String, id)

        // Raised once tidied, to a repository gone meanwhile: the attempt ends with the reason (it was only logged).
        memo.raiseReporting(renamed.lastPathComponent, to: "gone")
        XCTAssertEqual(memo.issueDone?.id, 2); XCTAssertEqual(memo.issueDone?.note, id)
        XCTAssertEqual(memo.issueDone?.error, L10n.t("app.memo.noRepository.error"))
        XCTAssertEqual(heard.count, 2)
        XCTAssertNil(memo.tidyHold(id), "no tidying here")
    }

    /// GITHUB-START: no `gh` or no sign-in is told apart from every other failure, before raising and after.
    func testAComputerWithoutGitHubIsToldApart() throws {
        let hub = MemoSession.feedbackRepository, missing = MemoError(L10n.t("app.issueTrackers.toolMissing.error", ["tool": "gh"]))
        XCTAssertEqual(IssueTracker.access(after: missing, hub), .missing)
        for said in ["You are not logged into any GitHub hosts. To log in, run: gh auth login", "To get started with GitHub CLI, please run:  gh auth login",
                     "gh: Bad credentials (HTTP 401)\nTry authenticating with:  gh auth login"] {
            XCTAssertEqual(IssueTracker.access(after: MemoError(said), hub), .signedOut, said)
        }
        // Offline, `auth status` calls the sign-in invalid; that alone does not send anyone to sign in again.
        for said in ["error connecting to api.github.com", "HTTP 404", "The token in keyring is invalid.\nTo re-authenticate, run: gh auth login -h github.com"] {
            XCTAssertNil(IssueTracker.access(after: MemoError(said), hub), said)
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try MemoStore.note(title: "想法", time: Date(timeIntervalSince1970: 3600), seconds: 3, tags: [], audio: "", text: "正文")
            .write(to: folder.appendingPathComponent("n.md"), atomically: true, encoding: .utf8)
        let memo = MemoSession().useThisMac(); memo.store = MemoStore(folder: folder)
        var status = IssueAccess.missing, answer: [String: Any] = [:]
        memo.probe = { _, done in done(status) }
        memo.access(hub.id) { answer = $0 }
        XCTAssertEqual(answer as? [String: String], ["state": "missing", "kind": "github", "host": "github.com"])
        memo.access("https://gitlab.example.com/x/y") { answer = $0 }; XCTAssertEqual(answer["host"] as? String, "gitlab.example.com")
        memo.access("no link") { answer = $0 }; XCTAssertEqual(answer["state"] as? String, "failed")
        // A sign-in that ran out shows only when a note is raised: said in our words, and explained the next time.
        status = .failed
        memo.access(hub.id) { answer = $0 }; XCTAssertEqual(answer["state"] as? String, "failed")
        memo.send = { _, _, _, _, done in done(.failure(MemoError("gh: Bad credentials (HTTP 401)"))) }
        try memo.raise("n.md", to: hub.id)
        XCTAssertEqual(memo.issueDone?.error, L10n.t("app.issueTrackers.notLoggedIn.error", ["tool": "gh", "host": "github.com"]))
        memo.access(hub.id) { answer = $0 }; XCTAssertEqual(answer["state"] as? String, "signedOut")
    }

    func testRaisedIssueLinkIsWrittenIntoTheNoteAndKeptOnSave() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let memo = MemoSession().useThisMac(); memo.store = MemoStore(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try MemoStore.note(title: "想法", time: Date(timeIntervalSince1970: 3600), seconds: 3, tags: ["bug"], audio: "", text: "正文")
            .write(to: folder.appendingPathComponent("n.md"), atomically: true, encoding: .utf8)
        var signedIn = false, sent: [[String]] = []
        memo.check = { _, done in done(signedIn ? nil : MemoError("还没登录")) }
        memo.send = { _, title, body, labels, done in sent.append([title, body] + labels); done(.success(URL(string: "https://gitlab.example.com/x/y/-/issues/7")!)) }

        var added: Result<MemoRepository, Error>?
        memo.addRepository(link: "https://gitlab.example.com/x/y") { added = $0 }
        XCTAssertThrowsError(try added?.get()); XCTAssertEqual(memo.repositories, [MemoSession.feedbackRepository])   // ships with the app
        signedIn = true
        memo.addRepository(link: "https://gitlab.example.com/x/y") { added = $0 }
        let repository = try XCTUnwrap(added?.get())
        memo.addRepository(link: "https://gitlab.example.com/x/y.git") { added = $0 }
        XCTAssertEqual(memo.repositories.count, 2)
        try memo.raise("n.md", to: repository.id)
        XCTAssertEqual(sent, [["想法", "正文", "bug"]])
        XCTAssertEqual(memo.issueDone?.link, "https://gitlab.example.com/x/y/-/issues/7")
        let read = try memo.store.read("n.md")
        XCTAssertEqual(read.parsed.issues, ["https://gitlab.example.com/x/y/-/issues/7"])
        _ = try memo.store.update("n.md", title: "想法", tags: ["bug"], text: "改过", modified: read.modified)
        XCTAssertEqual(try memo.store.read("n.md").parsed.issues, ["https://gitlab.example.com/x/y/-/issues/7"])

        memo.send = { _, _, _, _, done in done(.failure(MemoError("HTTP 404"))) }
        try memo.raise("n.md", to: repository.id)
        XCTAssertEqual(memo.issueDone?.id, 2); XCTAssertEqual(memo.issueDone?.error, "HTTP 404"); XCTAssertNil(memo.issueDone?.link)
        XCTAssertEqual(try memo.store.read("n.md").parsed.issues.count, 1)
        memo.deleteRepository(repository.id)
        XCTAssertThrowsError(try memo.raise("n.md", to: repository.id))
        // The built-in feedback repository can be switched off, and then is gone from the list.
        memo.setFeedback(false)
        XCTAssertTrue(memo.repositories.isEmpty)
        XCTAssertThrowsError(try memo.raise("n.md", to: MemoSession.feedbackRepository.id))
    }

    // Issue 36: the feedback repository was added by hand before the app shipped it, and showed twice.
    func testEachRepositoryIsListedOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memo-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "MemoRepositories-\(UUID().uuidString)")!
        let copy = MemoRepository(id: "old", kind: .github, host: "github.com", path: "lunar13737/DS-Control-Issues")
        defaults.set(folder.path, forKey: "memoFolder")
        defaults.set(try JSONEncoder().encode([copy, MemoRepository(id: "a", kind: .gitlab, host: "gitlab.example.com", path: "x/y"),
                                               MemoRepository(id: "b", kind: .gitlab, host: "gitlab.example.com", path: "X/Y")]), forKey: "memoRepositories")
        let memo = MemoSession(); memo.restore(from: defaults)
        XCTAssertEqual(memo.repositories.map(\.id), [MemoSession.feedbackRepository.id, "a"])
        XCTAssertEqual(memo.repository("old"), MemoSession.feedbackRepository, "a choice kept under the copy's id still works")
        XCTAssertEqual(memo.repository("b")?.id, "a")
        // With the built-in one hidden, the copy is listed, and under the address that takes issues since 0.6.5.
        defaults.set(false, forKey: "memoFeedbackRepository")
        let hidden = MemoSession(); hidden.restore(from: defaults)
        XCTAssertEqual(hidden.repositories.map(\.id), ["old", "a"])
        XCTAssertEqual(hidden.repositories.first?.path, MemoSession.feedbackRepository.path)

        // Pasted again in other letters, or twice before the sign-in check answers: still once.
        var answers: [(Error?) -> Void] = [], added: [String] = []
        memo.check = { _, done in answers.append(done) }
        let paste = { (link: String) in memo.addRepository(link: link) { added.append((try? $0.get().id) ?? "") } }
        paste("https://gitlab.example.com/X/y"); XCTAssertEqual(added, ["a"]); XCTAssertTrue(answers.isEmpty)
        paste("https://gitlab.example.com/new/one"); paste("https://gitlab.example.com/New/One")
        answers.forEach { $0(nil) }
        XCTAssertEqual(memo.repositories.count, 3); XCTAssertEqual(added.count, 3); XCTAssertEqual(added[1], added[2])

        // Neither deleting one nor hiding the built-in brings a copy up.
        memo.deleteRepository("a"); memo.setFeedback(false)
        XCTAssertEqual(memo.repositories.map(\.path), ["new/one"])
        memo.setFeedback(true)
        XCTAssertEqual(memo.repositories.count, 2)
    }

    // Design MEMO-MD R6/R7, MEMO-RICH R5/R7: references are dropped or swapped per folder; an image is shown, an attachment linked.
    func testNoteReferencesAreLeftOutOrSwappedForLinks() {
        for (text, folder, expected, dropped) in [("前\n![截图](图片/a.png)\n后", "图片", "前\n后", 1), ("看 ![](图片/a.png) 这里", "图片", "看  这里", 1),
                                                  ("没有图", "图片", "没有图", 0), ("![](图片/a.png)\n![](图片/b.png)", "图片", "", 2),
                                                  ("见 [报告](附件/r.pdf)\n![](图片/a.png)", "附件", "见 \n![](图片/a.png)", 1),
                                                  ("[r](附件/r.pdf)\n[图](图片/a.png) ![x](附件/r.pdf)", "附件", "[图](图片/a.png) ![x](附件/r.pdf)", 1)] {
            let result = IssueBody.without(text, folder: folder)
            XCTAssertEqual(result.text, expected, text); XCTAssertEqual(result.dropped, dropped, text)
        }
        XCTAssertEqual(IssueBody.replacing("![截图](图片/a.png) ![](图片/b.png) [报告](附件/r.pdf) [旧](附件/q.zip)",
                                           ["图片/a.png": "/uploads/h/a.png", "附件/r.pdf": "/uploads/h/r.pdf"]),
                       "![截图](/uploads/h/a.png) （图片缺失：b.png） [报告](/uploads/h/r.pdf) （附件缺失：q.zip）")

        let lab = MemoRepository(id: "l", kind: .gitlab, host: "gitlab.example.com", path: "x/y")
        XCTAssertEqual(IssueTracker.uploadArguments(lab, file: URL(fileURLWithPath: "/n/附件/r.pdf")),
                       ["api", "--hostname", "gitlab.example.com", "-X", "POST", "projects/x%2Fy/uploads", "--form", "file=@/n/附件/r.pdf"])
        XCTAssertEqual(IssueTracker.uploadLink(from: Data(#"{"url":"/uploads/h/a.png","markdown":"![a](/uploads/h/a.png)"}"#.utf8)), "/uploads/h/a.png")
        for bad in [#"{"url":"https://evil/x.png"}"#, #"{"url":"/uploads/a b).png"}"#, "{}"] { XCTAssertNil(IssueTracker.uploadLink(from: Data(bad.utf8)), bad) }
        XCTAssertEqual(IssueTracker.attachArguments(issue: URL(string: "https://github.com/o/r/issues/3")!, images: ["图片/a.png", "图片/b.jpg"]),
                       ["issue", "edit", "https://github.com/o/r/issues/3", "--body-file", "-", "--attach", "图片/a.png", "--attach", "图片/b.jpg"])
    }

    // Design MEMO-RICH R5: a self-hosted tracker on a private network is reached directly, whatever the system proxy says.
    // Only documentation addresses here, never a real one.
    func testPrivateNetworkHostsSkipTheProxy() {
        for (address, direct) in [("10.1.2.3", true), ("172.16.0.1", true), ("172.31.255.1", true), ("172.32.0.1", false), ("192.168.1.9", true),
                                  ("127.0.0.1", true), ("169.254.3.4", true), ("203.0.113.7", false), ("8.8.8.8", false),
                                  ("::1", true), ("fd12::1", true), ("fe80::1%en0", true), ("2001:db8::1", false)] {
            XCTAssertEqual(IssueTracker.isPrivate(address), direct, address)
        }
        let direct = { (environment: [String: String]) in (environment["NO_PROXY"] ?? "").split(separator: ",").map(String.init) }
        let inside = IssueTracker.environment(for: "git.example.com:8443") { $0 == "git.example.com" ? ["10.9.8.7"] : [] }
        XCTAssertTrue(direct(inside).contains("git.example.com")); XCTAssertEqual(inside["no_proxy"], inside["NO_PROXY"])
        for answer in [["203.0.113.7"], []] {
            XCTAssertFalse(direct(IssueTracker.environment(for: "git.example.com") { _ in answer }).contains("git.example.com"), "\(answer)")
        }
        XCTAssertTrue(IssueTracker.addresses("localhost").contains(where: IssueTracker.isPrivate))
    }

    func testNoteFilesGoUpToGitLabAndImagesToGitHub() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let memo = MemoSession().useThisMac(); memo.store = MemoStore(folder: folder)
        let suite = "memo-md-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        memo.restore(from: defaults)
        memo.check = { _, done in done(nil) }
        var added: Result<MemoRepository, Error>?
        memo.addRepository(link: "https://gitlab.example.com/x/y") { added = $0 }
        let repository = try XCTUnwrap(added?.get())
        let lines = try memo.store.addFiles([(Data([1]), "a.png"), (Data([2]), "报告.pdf")], at: Date())
        let image = String(lines[0].dropFirst(4).dropLast())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try MemoStore.note(title: "图", time: Date(), seconds: 1, tags: [], audio: "", text: "看\n\(lines[0])\n\(lines[1])\n![](图片/没了.png)")
            .write(to: folder.appendingPathComponent("n.md"), atomically: true, encoding: .utf8)
        var uploaded: [String] = [], sent: [String] = [], attached: [(URL, String, [String], URL)] = []
        memo.upload = { _, file, done in uploaded.append(file.lastPathComponent); done(.success("/uploads/h/\(file.lastPathComponent)")) }
        memo.send = { repository, _, body, _, done in
            sent.append(body); done(.success(URL(string: repository.kind == .gitlab ? "https://gitlab.example.com/x/y/-/issues/1" : "https://github.com/o/r/issues/2")!))
        }
        memo.attach = { _, issue, body, images, folder, done in attached.append((issue, body, images, folder)); done(nil) }

        try memo.raise("n.md", to: repository.id)
        XCTAssertEqual(uploaded, [String(image.dropFirst(3)), "报告.pdf"])
        XCTAssertEqual(sent.last, "看\n![](/uploads/h/\(image.dropFirst(3)))\n[报告.pdf](/uploads/h/报告.pdf)\n（图片缺失：没了.png）")
        XCTAssertEqual(memo.issueDone?.link, "https://gitlab.example.com/x/y/-/issues/1"); XCTAssertEqual(memo.issueDone?.notice, L10n.t("app.memo.filesMissing.status", ["count": 1, "names": "没了.png"]))
        XCTAssertTrue(try memo.store.read("n.md").parsed.text.contains("](\(image))"))   // the note itself keeps its local files
        XCTAssertTrue(attached.isEmpty)

        // GitHub: the issue comes first without files, then gh adds the images; the attachment is left out and said so.
        try memo.raise("n.md", to: MemoSession.feedbackRepository.id)
        XCTAssertEqual(uploaded.count, 2); XCTAssertEqual(sent.last, "看\n（图片缺失：没了.png）")
        XCTAssertEqual(attached.count, 1)
        XCTAssertEqual(attached.last?.0.absoluteString, "https://github.com/o/r/issues/2")
        XCTAssertEqual(attached.last?.1, "看\n![](\(image))\n（图片缺失：没了.png）"); XCTAssertEqual(attached.last?.2, [image])
        XCTAssertEqual(attached.last?.3, folder)
        XCTAssertEqual(memo.issueDone?.link, "https://github.com/o/r/issues/2")
        XCTAssertEqual(memo.issueDone?.notice, L10n.t("app.memo.attachmentsSkipped.status", ["count": 1]) + L10n.t("app.list.clauseSeparator.name") + L10n.t("app.memo.imagesMissing.status", ["count": 1, "names": "没了.png"]))
        XCTAssertTrue(try memo.store.read("n.md").parsed.issues.contains("https://github.com/o/r/issues/2"))

        // gh failing to add the images keeps the issue and says why.
        memo.attach = { _, _, _, _, _, done in done(MemoError("unknown flag: --attach")) }
        try memo.raise("n.md", to: MemoSession.feedbackRepository.id)
        XCTAssertEqual(memo.issueDone?.link, "https://github.com/o/r/issues/2")
        XCTAssertTrue(memo.issueDone?.notice?.hasSuffix(L10n.t("app.memo.imagesNotSent.status", ["error": "unknown flag: --attach"])) == true)

        memo.upload = { _, _, done in done(.failure(MemoError("413"))) }
        try memo.raise("n.md", to: repository.id)
        XCTAssertEqual(sent.count, 3); XCTAssertNil(memo.issueDone?.link)
        XCTAssertEqual(memo.issueDone?.error, L10n.t("app.memo.upload.image.error", ["name": String(image.dropFirst(3)), "reason": "413"])); XCTAssertFalse(memo.raising.contains("n.md"))
    }
}
