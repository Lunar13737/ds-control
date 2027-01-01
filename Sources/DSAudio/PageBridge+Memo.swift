import DSConfig
import DSRuntime
import Foundation

/// CFG-CORE · 随手记: the notes commands. What needs the system (panels, the file manager, the browser) is `MemoAccess`.
package struct MemoAccess {
    /// The files just dropped on the window, and the ones chosen in a panel.
    package var dropped: () throws -> [(data: Data, name: String)]
    package var chosen: () throws -> [(data: Data, name: String)]
    /// Another notes folder; nil when the user cancels.
    package var folder: () -> URL?
    /// An Agent's program; nil when the user cancels.
    package var program: () -> URL?
    /// Shows a file in the file manager; opens a link in the browser, or a folder in the file manager.
    package var reveal: (URL) -> Bool
    package var open: (URL) -> Bool
    package init(dropped: @escaping () throws -> [(data: Data, name: String)], chosen: @escaping () throws -> [(data: Data, name: String)],
                 folder: @escaping () -> URL?, program: @escaping () -> URL?, reveal: @escaping (URL) -> Bool, open: @escaping (URL) -> Bool) {
        self.dropped = dropped; self.chosen = chosen; self.folder = folder; self.program = program; self.reveal = reveal; self.open = open
    }
}

extension MemoAccess {
    /// One file's bytes and own name; nil for a folder. A picture the notes do not show (TIFF, HEIC…) becomes PNG: `png`
    /// answers nil for a file that is no such picture.
    package static func file(at url: URL, png: (_ data: Data, _ type: String) -> Data?) throws -> (data: Data, name: String)? {
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true else { return nil }
        // Too large stays in, so storing it says why instead of the file silently not showing up.
        let data = try Data(contentsOf: url, options: .mappedIfSafe), type = url.pathExtension.lowercased()
        if !MemoStore.imageTypes.contains(type), let picture = png(data, type) { return (picture, url.deletingPathExtension().lastPathComponent + ".png") }
        return (data, url.lastPathComponent)
    }
}

/// The waveforms of recordings, read off the engine, or the controller would stand still: an hour takes about half a second,
/// and eight as m4a on Windows. One at a time; the last one is kept, so a page that gave up waiting gets it when it asks again.
private enum MemoShapes {
    private static let reader = DispatchQueue(label: "ds-control.memo.shape", qos: .userInitiated)
    private static var kept: (audio: URL, peaks: [Double])?          // on `reader`

    /// `done` on the engine.
    static func shape(_ audio: URL, _ done: @escaping ([Double]) -> Void) {
        reader.async {
            let peaks = kept?.audio == audio ? kept!.peaks : SoundPeaks.file(audio)
            if !peaks.isEmpty { kept = (audio, peaks) }
            AppEngine.loop.post { done(peaks) }
        }
    }
}

extension PageBridge {
    package static func memoCommands(_ access: MemoAccess) -> [String: Command] {
        let memo = MemoSession.shared
        return [
            "finishMemo": .init(["id", "title", "text", "tags"], optional: ["repository"]) { request in
                let payload = request.payload, finish = request.finish
                // Design VOICE R6/R7: the review window saves the note (closing it saves too).
                guard let id=payload["id"] as? String,let title=payload["title"] as? String,title.count<=80,let text=payload["text"] as? String,
                      let tags=payload["tags"] as? [String],tags.count<=12,tags.allSatisfy({(1...20).contains($0.count) && !$0.contains(where:{$0.isNewline || $0==","})}) else {
                    finish(false,PageBridge.error("INVALID_MESSAGE",L10n.t("app.appBridge.memoDraft.error")));return
                }
                // `note`: the note's id, which the review window waits by (tidying may rename the file before it is raised).
                do {let file=try memo.finish(id,title:title,text:text,tags:tags,repository:payload["repository"] as? String)
                    finish(true,["file":file.path,"note":memo.noteID(file.lastPathComponent) as Any? ?? NSNull()])}
                catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "retryMemo": .init(["id"]) { request in
                let payload = request.payload, finish = request.finish
                finish(true,["retrying":(payload["id"] as? String).map(memo.retry) ?? false])
            },
            // Design VOICE §9: the notes tab. Notes go by bare file name inside the notes folder.
            "listMemos": .init([]) { request in
                let finish = request.finish
                let format=DateFormatter();format.dateFormat=L10n.t("app.appBridge.memoTitleDate.name")
                finish(true,["memos":memo.store.list().map {["name":$0.name,"title":$0.parsed.title,"time":$0.parsed.time.map(format.string) ?? "","seconds":Int($0.parsed.seconds.rounded()),
                    "tags":$0.parsed.tags,"text":String($0.parsed.text.prefix(2000)),"issues":$0.parsed.issues,"modified":$0.modified,
                    "id":$0.parsed.id as Any? ?? NSNull(),"tidy":memo.tidyRunner?.json($0.parsed.id) ?? NSNull()]},"tags":memo.tags])
            },
            "readMemo": .init(["name"]) { request in
                let payload = request.payload, finish = request.finish
                do {
                    let note=try memo.store.read(payload["name"] as? String ?? "")
                    finish(true,["title":note.parsed.title,"seconds":Int(note.parsed.seconds.rounded()),"tags":note.parsed.tags,"text":note.parsed.text,"audio":note.audio != nil,"issues":note.parsed.issues,"modified":note.modified])
                } catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            // REC-LEVEL: the player's waveform, on its own: the words do not wait for it.
            "memoShape": .init(["name"]) { request in
                let finish = request.finish
                do {
                    guard let audio = try memo.store.read(request.payload["name"] as? String ?? "").audio else { finish(true, ["peaks": [Double]()]); return }
                    MemoShapes.shape(audio) { finish(true, ["peaks": $0]) }
                } catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "saveMemo": .init(["name", "title", "tags", "text", "modified"]) { request in
                let payload = request.payload, finish = request.finish
                guard let name=payload["name"] as? String,let title=payload["title"] as? String,(1...80).contains(title.count),let text=payload["text"] as? String,
                      let modified=payload["modified"] as? Double,let tags=payload["tags"] as? [String],tags.count<=12,
                      tags.allSatisfy({(1...20).contains($0.count) && !$0.contains(where:{$0.isNewline || $0==","})}) else {
                    finish(false,PageBridge.error("INVALID_MESSAGE",L10n.t("app.appBridge.memoTitle.error")));return
                }
                do {let saved=try memo.save(name,title:title,tags:tags,text:text,modified:modified);finish(true,["name":saved.name,"modified":saved.modified])}
                catch let conflict as MemoStore.Conflict {finish(false,PageBridge.error("CONFLICT",conflict.localizedDescription))}
                catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "retranscribeMemo": .init(["name"]) { request in
                let payload = request.payload, finish = request.finish
                do {try memo.retranscribe(payload["name"] as? String ?? "");finish(true,[:])} catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "trashMemo": .init(["name"]) { request in
                let payload = request.payload, finish = request.finish
                do {try memo.trash(payload["name"] as? String ?? "");finish(true,[:])} catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "addMemoFiles": .init(["source"]) { request in
                let payload = request.payload, finish = request.finish
                // Design MEMO-RICH R1, R3, R7: the page only says where the files come from; their bytes never cross the bridge.
                guard let source=payload["source"] as? String,["drop","file"].contains(source) else {
                    finish(false,PageBridge.error("INVALID_MESSAGE",L10n.t("app.appBridge.fileSource.error")));return
                }
                do {let files=try source == "drop" ? access.dropped():access.chosen();finish(true,["markdown":try memo.store.addFiles(files,at:AppEngine.clock.wallNow)])} catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "revealMemo": .init(["name"]) { request in
                let payload = request.payload, finish = request.finish
                do {finish(true,["opened":access.reveal(try memo.store.file(payload["name"] as? String ?? ""))])} catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            /// The notes' folder, made first when no note has been saved yet.
            "revealMemoFolder": .init([]) { request in
                let finish = request.finish, folder = memo.store.folder
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    finish(true,["opened":access.open(folder)])
                } catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "playMemo": .init(["name", "action"], optional: ["position", "rate"]) { request in
                let payload = request.payload, finish = request.finish
                guard let name=payload["name"] as? String,let action=payload["action"] as? String,["play","pause","seek","stop","rate"].contains(action),
                      payload["position"]==nil || (payload["position"] as? Double)?.isFinite == true,
                      payload["rate"]==nil || (payload["rate"] as? Double).map({(0.5...2).contains($0)}) == true else {
                    finish(false,PageBridge.error("INVALID_MESSAGE",L10n.t("app.appBridge.playback.error")));return
                }
                do {try memo.play(name,action:action,position:payload["position"] as? Double,rate:payload["rate"] as? Double);finish(true,["player":memo.player.status])}
                catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            // Design VOICE R8: repositories (added from a link, sent through gh / glab) and raising a note as an issue.
            "addMemoRepository": .init(["link"]) { request in
                let payload = request.payload, finish = request.finish
                guard let link=payload["link"] as? String,link.utf8.count<=500 else {finish(false,PageBridge.error("INVALID_MESSAGE",L10n.t("app.appBridge.repositoryLink.error")));return}
                memo.addRepository(link:link) {result in
                    switch result {
                    case .success(let repository):finish(true,["id":repository.id,"memo":memo.status])
                    case .failure(let error):finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))
                    }
                }
            },
            "deleteMemoRepository": .init(["id"]) { request in
                let payload = request.payload, finish = request.finish
                memo.deleteRepository(payload["id"] as? String ?? "");finish(true,memo.status)
            },
            "issueAccess": .init(["target"]) { request in
                guard let target = request.payload["target"] as? String, (1...500).contains(target.utf8.count) else {
                    request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.repositoryLink.error")); return
                }
                memo.access(target) { request.finish(true, $0) }
            },
            "raiseIssue": .init(["name", "repository"]) { request in
                let payload = request.payload, finish = request.finish
                do {try memo.raise(payload["name"] as? String ?? "",to:payload["repository"] as? String ?? "");finish(true,[:])}
                catch {finish(false,PageBridge.error("IO_ERROR",error.localizedDescription))}
            },
            "openIssue": .init(["url"]) { request in
                let payload = request.payload, finish = request.finish
                // Only https links on a configured repository's host (or github.com), so the page cannot open arbitrary places.
                guard let text=payload["url"] as? String,let url=URL(string:text),url.scheme=="https",let host=url.host?.lowercased(),
                      memo.repositories.contains(where:{$0.host==host || ($0.kind == .github && $0.host=="github.com" && host=="github.com")}) else {
                    finish(false,PageBridge.error("INVALID_MESSAGE",L10n.t("app.appBridge.foreignLink.error")));return
                }
                finish(true,["opened":access.open(url)])
            },
            "setMemoFolder": .init([]) { request in
                let finish = request.finish
                if let folder=access.folder() {memo.setFolder(folder)}
                finish(true,memo.status)
            },
            /// 设置 › Agent: where an Agent's program is. `path`: as the user wrote it, empty to have it looked for again; without
            /// it a panel asks. Answers as `aidaOptions` does.
            "setAgentProgram": .init(["agent"], optional: ["path"]) { request in
                guard let tidy = MemoSession.shared.tidy, let agent = request.payload["agent"] as? String, Configuration.memoTidyAgents.contains(agent),
                      request.payload["path"].map({ ($0 as? String).map { $0.utf8.count <= 1024 } ?? false }) ?? true else {
                    request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
                }
                let settings = AidaSettings()
                do {
                    if let place = request.payload["path"] as? String ?? access.program()?.path {
                        try settings.set(place: place, for: agent, agents: tidy.agents); tidy.lookAgain()
                    }
                    let agents = tidy.agents
                    request.finish(true, ["state": settings.state(agents, agents.aidaAgents, tidy: tidy.settings.agent)])
                } catch { request.fail("INVALID_MESSAGE", error.localizedDescription) }
            },
            /// MP-02 (design.md §3.16 #9): the whole file to copy; `title` / `tags` / `text` are the unsaved edits, if any.
            "memoMarkdown": .init(["name"], optional: ["title", "tags", "text"]) { request in
                let payload = request.payload
                do {
                    let markdown = try memo.store.markdown(payload["name"] as? String ?? "", title: payload["title"] as? String,
                                                              tags: payload["tags"] as? [String], text: payload["text"] as? String)
                    request.finish(true, ["markdown": markdown])
                } catch { request.fail("IO_ERROR", error.localizedDescription) }
            },
            "setMemoFeedback": .init(["enabled"]) { request in
                guard let on = request.payload["enabled"] as? Bool else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.switch.error")); return }
                memo.setFeedback(on)
                request.bridge.writeSettings(request, { $0.dictation.memoFeedback = on }) { memo.status }
            },
        ]
    }
}
