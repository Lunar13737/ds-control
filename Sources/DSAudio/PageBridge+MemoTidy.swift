import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B10: 录完自动整理 for the page. Turning on (or choosing another Agent) only asks the controller to confirm
/// and answers `{started}` at once; the page then shows `memo.tidy.asking` / `last` from the notes' status and the
/// confirmation's own state (`physicalConfirmState`). Nothing here can say yes.
extension PageBridge {
    package static let memoTidyCommands: [String: Command] = [
        /// `enabled` false: off at once. True: asks for `agent` (or the one in the file) on the controller.
        "setMemoTidy": .init(["enabled"], optional: ["agent"]) { request in
            guard let tidy = MemoSession.shared.tidy, let enabled = request.payload["enabled"] as? Bool else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            guard enabled else { tidy.turnOff(); request.finish(true, ["state": MemoSession.shared.tidyStatus]); return }
            guard let agent = request.payload["agent"] as? String ?? tidy.settings.agent else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            request.finish(true, ["started": tidy.start(agent: agent), "state": MemoSession.shared.tidyStatus])
        },
        "setMemoTidyOptions": .init([], optional: ["model", "effort", "forAgent"]) { request in
            guard let tidy = MemoSession.shared.tidy else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            let forAgent = request.payload["forAgent"] as? String
            do {
                if request.payload.keys.contains("model") {
                    let model: String?
                    if request.payload["model"] is NSNull { model = nil }
                    else if let s = request.payload["model"] as? String { model = s }
                    else { request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return }
                    try tidy.setModel(model, forAgent: forAgent)
                }
                if request.payload.keys.contains("effort") {
                    let effort: String?
                    if request.payload["effort"] is NSNull { effort = nil }
                    else if let s = request.payload["effort"] as? String { effort = s }
                    else { request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return }
                    try tidy.setEffort(effort, forAgent: forAgent)
                }
                request.finish(true, ["state": MemoSession.shared.tidyStatus])
            } catch {
                request.fail("INVALID_MESSAGE", error.localizedDescription)
            }
        },
        /// HARNESS: 设置 › Agent. Without anything: the state. `agent`: AIDA's from now on; `model` / `effort` (null: the
        /// Agent's own default) are for `forAgent`, else the one AIDA is. No confirmation: AIDA does nothing by itself.
        "aidaOptions": .init([], optional: ["agent", "model", "effort", "forAgent"]) { request in
            guard let tidy = MemoSession.shared.tidy else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            let settings = AidaSettings(), agents = tidy.agents.aidaAgents, other = tidy.settings.agent, payload = request.payload
            let text = { (key: String) in payload[key] as? String }
            guard payload.allSatisfy({ $0.value is String || $0.value is NSNull }),
                  [text("agent"), text("forAgent")].compactMap({ $0 }).allSatisfy(Configuration.memoTidyAgents.contains) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            if let agent = text("agent") { settings.set(agent: agent) }
            if payload["model"] != nil || payload["effort"] != nil {
                let usable = agents.filter(\.available).map(\.id)
                guard let agent = text("forAgent") ?? text("agent") ?? settings.agent(among: usable, tidy: other) else {
                    request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
                }
                var next = settings.options(agent)
                if payload["model"] != nil { next.model = text("model").flatMap { $0.isEmpty ? nil : $0 } }
                if payload["effort"] != nil { next.effort = text("effort").flatMap { $0.isEmpty ? nil : $0 } }
                do { try settings.set(next, for: agent, agents: agents) }
                catch { request.fail("INVALID_MESSAGE", error.localizedDescription); return }
            }
            request.finish(true, ["state": settings.state(tidy.agents, agents, tidy: other)])
        },
        "setMemoTidyInstructions": .init(["text"]) { request in
            guard let tidy = MemoSession.shared.tidy, let text = request.payload["text"] as? String else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            do { try tidy.setInstructions(text); request.finish(true, ["state": MemoSession.shared.tidyStatus]) }
            catch { request.fail("INVALID_MESSAGE", error.localizedDescription) }
        },
        "retryMemoTidy": .init([]) { request in
            request.finish(true, ["retrying": MemoSession.shared.tidyRunner?.retry() ?? []])
        },
        /// A note whose tidying failed and that was to be raised: `raise` true raises its text as it is now.
        "resolveMemoTidy": .init(["id", "raise"]) { request in
            guard let id = request.payload["id"] as? String, let raise = request.payload["raise"] as? Bool else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            request.finish(true, ["resolved": MemoSession.shared.tidyRunner?.resolve(id, raise: raise) ?? false])
        },
        /// What the note said before `dsctl` first changed it (its version 1): for a tidied note, the recording's text.
        "memoOriginal": .init(["name"]) { request in
            do {
                let session = MemoSession.shared, note = try session.store.read(request.payload["name"] as? String ?? "")
                guard let id = note.parsed.id, let first = session.versions.list(id).first, first.number == 1 else {
                    request.finish(true, ["original": NSNull()]); return
                }
                let old = MemoNote.parse(first.file)
                request.finish(true, ["original": ["title": old.title, "text": old.text, "tags": old.tags, "saved": first.saved.timeIntervalSince1970 * 1000]])
            } catch { request.fail("IO_ERROR", error.localizedDescription) }
        },
        /// Writes version 1 back (what it says now is kept as a version first, so this can be taken back too).
        "restoreMemoOriginal": .init(["name", "modified"]) { request in
            guard let name = request.payload["name"] as? String, let modified = request.payload["modified"] as? Double else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.payload.error")); return
            }
            do {
                let session = MemoSession.shared, note = try session.store.read(name)
                guard let id = note.parsed.id, let first = session.versions.list(id).first, first.number == 1 else {
                    request.fail("IO_ERROR", L10n.t("app.memo.noOriginal.error")); return
                }
                let old = MemoNote.parse(first.file)
                let saved = try session.write(name, title: old.title, tags: old.tags, text: old.text, modified: modified)
                request.finish(true, ["name": saved.name, "modified": saved.modified])
            } catch let conflict as MemoStore.Conflict { request.fail("CONFLICT", conflict.localizedDescription) }
            catch { request.fail("IO_ERROR", error.localizedDescription) }
        },
    ]
}
