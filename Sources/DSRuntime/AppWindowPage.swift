// AppWindowPage.swift — the main window and its page getting to know each other, on every system (ONE-DEV 4.3): a page is new
// with every load, it says `ready` with its own number, and only then is it told whether it is shown and listened to. Also what
// a page is told before its first script, where it may go, and how the language it is locked to outlives it.
//
// The window with its web view is an `AppWindowFrame`: ds-pad/AppWindow.swift (AppKit, WebKit), WindowsDesk/WindowsAppWindow.swift
// (WebView2). Everything here is on the engine.
import DSConfig
import Foundation

/// A window with one web view in it. It says what happens to it to `page`.
package protocol AppWindowFrame: AnyObject {
    /// Held weakly: the page holds the window.
    var page: AppWindowPage? { get set }
    /// Up and in front; then `page.opened(true)`.
    func show()
    func minimize()
    /// Ends the page that is there and loads `AppWindowPage.address` anew, with nothing stored; each of `scripts`, then the
    /// system's own, runs before the page's.
    func load(_ scripts: [String])
    /// Whether messages of the page on `dsControl` are wanted now. They are refused here too.
    func listen(_ on: Bool)
    /// Runs one JavaScript expression with `values` under their names. `done` gets its value as JSON; nil: it could not run.
    func run(_ expression: String, _ values: [(name: String, json: Data)], _ done: @escaping (Data?) -> Void)
    /// Ends the page: a line of text in its place, and a button for `page.retry()`.
    func fail(text: String, button: String)
    /// In front of everything and not minimized.
    var inFront: Bool { get }
    /// `inFront`, and nothing of the window's own (a sheet, a dialog) has the keyboard.
    var takesInput: Bool { get }
    var sight: WindowSight { get }
    /// The system runs this program with fewer rights than the user's other programs, so no page can start; loading again
    /// does not help (issue 15). False on a system that does not do this.
    var lowered: Bool { get }
    /// The computer saves power: the page then draws less (ui/src/theme/degrade.ts).
    var savesPower: Bool { get }
    /// Asked once: `changed` is called on the engine each time `savesPower` may have changed, while the window lives.
    func followPower(_ changed: @escaping () -> Void)
}

package final class AppWindowPage: AppWindowSurface {
    package static let address = "dscontrol://app/index.html"
    private let frame: AppWindowFrame, name: String, callbacks: AppWindowCallbacks
    private var view: WindowInView!
    private var pageID = "", ready = false, wanted = false
    private var pending: (active: Bool, generation: Int, done: (Bool) -> Void)?
    /// TASTE-703 (fix-language-loop): the language the page last asked to start again in. What a page stores is gone with
    /// it, so this is what carries the lock across.
    private var askedLanguage: String?
    /// REFIT: where the page was when it asked (`&at=`); handed to the next page once.
    private var askedPlace: String?

    package init(_ frame: AppWindowFrame, name: String, callbacks: AppWindowCallbacks, scheduler: ConnectionScheduler = .live) {
        self.frame = frame; self.name = name; self.callbacks = callbacks
        view = WindowInView(look: { [weak frame] in frame?.sight ?? .init(front: false, seen: false) }, scheduler: scheduler, changed: callbacks.visibility)
        frame.page = self
        frame.followPower { [weak self] in self?.powerChanged() }
    }

    // MARK: What the application asks

    package func show() { frame.show() }
    package func minimize() { frame.minimize() }
    package var inFront: Bool { frame.inFront }
    package var focused: Bool { ready && wanted && frame.takesInput }

    package func load() {
        clear()
        pageID = UUID().uuidString
        let scripts = [
            "Object.defineProperty(window, '__dsControlPageID', {value: '\(pageID)', writable: false, configurable: false});",
            "window.__dsControlPower = {low: \(frame.savesPower)};",
            AppWindowLanguage.script(asked: askedLanguage, locked: L10n.locked(), at: askedPlace),
            Self.named(name),
        ]
        askedPlace = nil
        frame.load(scripts)
    }
    package func fail() {
        clear()
        frame.fail(text: L10n.t(frame.lowered ? "app.appWindow.lowered.error" : "app.appWindow.crashed.status"), button: L10n.t("app.appWindow.reload.action"))
    }
    private func clear() { ready = false; pending = nil; messaging(false) }

    package func messaging(_ enabled: Bool) { wanted = enabled; frame.listen(ready && wanted) }

    package func activity(_ active: Bool, generation: Int, completion: @escaping (Bool) -> Void) {
        pending = (active, generation, completion)
        apply()
    }
    /// The page is told once it is ready, and has to say back what it was told; an answer to anything but the last one is not heard.
    private func apply() {
        guard ready, let (active, generation, _) = pending else { return }
        let identity = pageID
        frame.run("window.__dsControl.activity(active, generation, pageID)",
                  [("active", Data("\(active)".utf8)), ("generation", Data("\(generation)".utf8)), ("pageID", Data("\"\(identity)\"".utf8))]) { [weak self] answer in
            guard let self, self.pageID == identity, let latest = self.pending, latest.generation == generation, latest.active == active else { return }
            guard let answer else { self.pending = nil; latest.done(false); return }
            guard let ack = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any], ack["pageID"] as? String == identity,
                  ack["generation"] as? Int == generation, ack["active"] as? Bool == active, ack["applied"] as? Bool == true else { return }
            self.pending = nil; latest.done(true)
        }
    }
    package func send(_ data: Data, completion: @escaping () -> Void) {
        if view.waited, let id = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["id"] as? String { view.answer(id) }
        frame.run("window.__dsControl?.receive(message)", [("message", data)]) { _ in completion() }
    }

    // MARK: What the window says

    /// Shown, brought back; closed, minimized, hidden.
    package func opened(_ value: Bool) { view.opened(value) }
    /// What can be seen of the window may have changed.
    package func check() { view.check() }
    /// The user came to the application, maybe from the system's settings.
    package func activated() { callbacks.stale(); view.check() }
    package func failed() { callbacks.failed() }
    package func terminated() { callbacks.terminated() }
    package func retry() { callbacks.retry() }
    private func powerChanged() {
        frame.run("window.__dsControlPower?.set?.(low)", [("low", Data("\(frame.savesPower)".utf8))]) { _ in }
    }

    /// A message of the page on `channel`. The window has made sure that it is from its own page, loaded from `url`.
    package func message(_ channel: String, _ body: Any, mainFrame: Bool, url: URL) {
        guard AppResources.allowed(url), JSONSerialization.isValidJSONObject(body), let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        let fields = body as? [String: Any]
        switch channel {
        case "dsControlLifecycle":
            guard mainFrame, let fields, fields.count == 2, fields["type"] as? String == "ready", fields["pageID"] as? String == pageID, !ready else { return }
            ready = true
            messaging(wanted)
            apply()
        case "dsControl":
            guard ready, wanted else { return }
            if let id = fields?["id"] as? String { view.ask(id) }
            callbacks.message(data, mainFrame, url)
        default: break
        }
    }

    /// Where the page may go.
    package enum Start: Equatable {
        case go, refused
        /// The user asked for the same page again. It would keep the old page's number and never become active: a new one instead.
        case again
        /// The page's language lock changed: a new page that is told the lock.
        case language(String, at: String?)
    }
    /// Any thread, as the web view waits for the answer.
    package static func start(_ url: URL, reload: Bool) -> Start {
        guard AppResources.allowed(url) else { return .refused }
        if let language = AppWindowLanguage.request(url) { return .language(language, at: AppWindowLanguage.place(url)) }
        guard url.query == nil else { return .refused }          // no page is served with a query
        return reload ? .again : .go
    }
    /// Does what `start` answered instead of going there.
    package func instead(_ start: Start) {
        switch start {
        case .go, .refused: break
        case .again: callbacks.retry()
        case .language(let language, let place):
            // The application's own texts change with it, so the new page is not handed labels in the old language.
            askedLanguage = language; askedPlace = place; L10n.relock(); callbacks.retry()
        }
    }

    // MARK: Scripts

    /// The application's own name for the top bar (the page splits off 「Wireless」).
    static func named(_ name: String) -> String {
        let quoted = (try? JSONSerialization.data(withJSONObject: [name])).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return "window.__dsControlName = \(quoted)[0];"
    }
    /// `run` for a web view that takes one text and no values.
    package static func text(_ expression: String, _ values: [(name: String, json: Data)]) -> String {
        "((\(values.map(\.name).joined(separator: ", "))) => \(expression))(\(values.map { String(decoding: $0.json, as: UTF8.self) }.joined(separator: ", ")))"
    }
}
