// The first-run guide: a small window with AIDA's body in it that teaches the controller step
// by step. Every line in it is written beforehand (`guide.*` in the dictionaries) and the steps are the page's (`guide.html`,
// ui/src/guide/steps.ts). Here is what both systems share: what is true of this computer now, sent to the page as it
// changes, what the page may ask for, and how far the user got. Its window: DSApp's `GuidePage`.
// Everything here is on the engine.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

/// The window with the page in it.
package protocol GuideSurface: AnyObject {
    /// Over the app in front, with the keyboard in it.
    func show()
    func hide()
    /// The keyboard back in it: a step before had another window take it.
    func focus()
    /// The keyboard is in it.
    var keyboard: Bool { get }
    /// The user chose a language: the page starts over when it speaks another one.
    func relock()
    /// Calls a function of the page with one argument, a JSON value; nil calls it without.
    func call(_ function: String, _ argument: Any?)
}

package final class GuideFlow {
    /// What is true now: cheap, read four times a second while the guide is in view.
    package struct Facts: Equatable {
        /// The controller is connected.
        package var pad = false, xbox = false
        /// Empty when the controller is free to move and click the pointer.
        package var pointerBlock = ""
        /// Each permission this system asks for, as the status names it (`authorized`, `denied`, `needsRestart`…).
        package var permissions: [String: String] = [:]
        /// DS Control's window is in front; a note is being recorded; the floating keyboard is open; the real AIDA is open.
        package var app = false, recording = false, keyboard = false, aida = false
        /// Reach is open over the app in front; the guide's own window has the keyboard (`read` sets it).
        package var picking = false, front = false
        /// The microphone an input method is to be set to, as this computer lists it (`MicrophoneLock.named`), and whether the system listens to it.
        package var microphone = "", listening = false
        /// The browser extension Reach needs in a web page is connected.
        package var linked = false
        /// The browser whose extension is older than the one in the folder (empty: none), and the version in the folder.
        package var outdated = "", offered = ""
        /// The keys that hold and switch voice input now, as `dsctl` writes them.
        package var holdKey = "", toggleKey = ""
        /// The keyboard driver of Windows (`VoiceDriver`): its state, and how the last install ended.
        package var driver = "notNeeded", driverResult = ""
        /// A newer version of DS Control, and what is being done about it.
        package var update = UpdateFlow.State()
        package init() {}
        var object: [String: Any] {
            var result: [String: Any] = ["pad": pad, "xbox": xbox, "permissions": permissions, "app": app, "recording": recording, "keyboard": keyboard, "aida": aida,
             "picking": picking, "front": front, "microphone": microphone, "listening": listening, "linked": linked, "outdated": outdated,
             "holdKey": holdKey, "toggleKey": toggleKey, "driver": driver, "driverResult": driverResult, "update": update.object]
            if !pointerBlock.isEmpty { result["pointerBlock"] = pointerBlock }
            return result
        }
    }
    /// What takes files to find out: read off the engine, and again and again only in the steps that wait for it.
    package struct Found: Equatable {
        package var doubao: Bool, agents: [String]
        /// The browser here that can take the extension, and the extension's folder; both empty unless both are there.
        package var browser = "", folder = ""
        package init(doubao: Bool = false, agents: [String] = [], browser: String = "", folder: String = "") {
            self.doubao = doubao; self.agents = agents
            if !browser.isEmpty, !folder.isEmpty { self.browser = browser; self.folder = folder }
        }
    }
    /// A page of the system the guide opens.
    package enum Place: String, CaseIterable { case accessibility, inputMonitoring, microphone, bluetooth }
    /// The web pages the guide opens; the page sends only the name.
    package static let links = [
        "doubao": "https://shurufa.doubao.com/pc", "codex": "https://chatgpt.com/codex",
        "claude": "https://code.claude.com/docs/en/setup", "deepseek": "https://www.deepseek.com/en/download/",
        "release": UpdateFlow.releases + "/latest",
        "githubAccount": "https://github.com/signup", "githubTool": "https://cli.github.com",
    ]
    package struct Port {
        package var facts: () -> Facts
        /// The keys held now, by the names of the page's live input (`PageStatus.held`).
        package var held: () -> [String] = { [] }
        /// Not called on the engine.
        package var look: () -> Found
        /// Whether GitHub's command line is there and signed in; answers on the engine.
        package var github: (@escaping (IssueAccess) -> Void) -> Void = { $0(.failed) }
        package var open: (Place) -> Void
        /// The language was chosen before (`appearance.language`): in the settings, or in the installer.
        package var languageChosen: () -> Bool = { true }
        /// Keeps a language for all of DS Control, which speaks it from then on; false when it could not be saved.
        package var choose: (_ language: String, _ done: @escaping (Bool) -> Void) -> Void = { $1(false) }
        /// The question for the language is over, answered or put away: what waited for it may come.
        package var asked: () -> Void = {}
        package var link: (URL) -> Void
        /// `install` or `restart` of the keyboard driver (Windows).
        package var driver: (String) -> Void = { _ in }
        /// Opens the browser and shows the extension's folder; false when either could not be done.
        package var installExtension: () -> Bool = { false }
        /// Opens the browser that runs the old extension, at its extensions page where that can be done.
        package var updateExtension: () -> Bool = { false }
        /// Quits and opens the app again; false when it cannot (Input Monitoring given after launch, macOS).
        package var relaunch: () -> Bool = { false }
        /// What the person said to a newer version (`UpdateFlow.answer`).
        package var update: (String) -> Bool = { _ in false }
        /// The page's `padCue`; answers why not, or nil (`PadRequests.handle`).
        package var pad: (_ type: String, _ payload: [String: Any]) -> String? = { _, _ in nil }
        package var cue: (String) -> Void = { HapticEvents.shared.emit($0) }
        package var shell: () -> String = { Configuration.live.appearance.shell }
        /// The setup guide for Agents that came with this app (docs/agent-setup.md), as a path on this computer.
        package var document = ""
        package init(facts: @escaping () -> Facts, look: @escaping () -> Found, open: @escaping (Place) -> Void, link: @escaping (URL) -> Void) {
            self.facts = facts; self.look = look; self.open = open; self.link = link
        }
    }
    /// In `local.json`, `guide {step, state}`. `state`: `on` until it is finished (`done`) or put away (`away`); nothing: never begun.
    package static let section = "guide"
    /// The steps that wait for something `look` finds.
    static let looking: Set<String> = ["doubao", "agent", "github", "chrome"]
    /// The steps in which the controller stays the mouse: they teach the pointer.
    static let pointing: Set<String> = ["move", "right"]
    /// The step that asks for one key after another: none of them does anything else meanwhile.
    static let practising = "parts"
    /// Replayable controller exercises. Setup and sign-in stay in the first-run guide.
    private static let lessons: Set<String> = [
        "parts", "move", "right", "speak", "send", "edit", "apps", "zoom", "memo", "keyboard", "reach", "call",
    ]

    /// The first question of all, before anything is said: only on a computer new to DS Control, and only until it is answered.
    static let language = "language"
    package static let languages: Set<String> = [L10n.sourceLanguage, "en"]

    /// How long an extension that is there may take to say so after its browser has started.
    package var linkTime = 2.0

    private let port: Port, local: LocalStore
    private let surface: GuideSurface
    package private(set) var visible = false
    /// A pointer lesson needs the desktop even if another DS Control window can
    /// still take navigation. It never enables the desktop or grants access.
    package private(set) var practisingPointer = false
    package var onPointerChanged: () -> Void = {}
    package var onChapters: () -> Void = {}
    /// One request can go through several exercises. Replaying the same one
    /// explicitly must also restart it in a page that is already loaded.
    private var practice: (start: String, step: String)?
    private var practiceEpoch = 0
    /// Put away by L1 + R1 in the step that teaches it.
    private var tucked = false
    private var ready = false, pagePad = false, held: [String] = [], hold: Cancellation?, facts = Facts(), found = Found(), watch: Cancellation?, search: Cancellation?, searching = false
    /// One step by itself, out of turn: how far the guide has got stays as it is.
    private var aside: String?, told = false, linking: Cancellation?
    /// The version of the extension the step was last brought up for, and whether it is up for that now.
    private var renewed = "", renewing = false, renewal: Cancellation?
    private var offering: Cancellation?
    /// Empty until it is known, so that the step is not passed over or begun on a guess.
    private var github = "", asking = false
    /// The language is still to be chosen.
    private var asks = false

    package init(port: Port, surface: GuideSurface, local: LocalStore = .shared) { self.port = port; self.surface = surface; self.local = local }

    // MARK: How far

    private var step: String { practice?.step ?? aside ?? local.value(Self.section, "step") as? String ?? "" }
    private var state: String { local.value(Self.section, "state") as? String ?? "" }
    /// The step without what the page keeps behind it (`doubao+`: the user knows the controller).
    private var at: String { String(step.prefix { $0 != "+" }) }

    /// At launch. `fresh`: this computer has not run DS Control before. One that was left in the middle goes on.
    @discardableResult package func launch(fresh: Bool) -> Bool {
        guard state == "on" || fresh && state.isEmpty else { return false }
        asks = fresh && state.isEmpty && !port.languageChosen()
        open(); return true
    }
    /// From the settings: from where it was put away, or, once finished, from the beginning.
    package func open() {
        practice = nil; aside = nil
        if state == "done" { local.set(Self.section, "step", nil) }
        local.set(Self.section, "state", "on")
        tucked = false
        // Put away, or the app closed, over the question: it is asked again.
        if at == Self.language { asks = !port.languageChosen() }
        show()
    }
    /// Bring back the current lesson without restarting the first-run guide.
    package func focus() { if visible { surface.focus() } }
    /// A temporary lesson never writes the first-run position, even when
    /// requested while the original guide is still in progress.
    @discardableResult package func practise(_ step: String) -> Bool {
        guard Self.lessons.contains(step), aside == nil else { return false }
        practiceEpoch += 1
        practice = (step, step)
        tucked = false
        show()
        return true
    }
    /// Reach was asked for in a browser without its extension: the step that installs it, by itself. Once in a run of the
    /// app, and never again once the user has said so; the browser may only just have started, so it is looked at again first.
    package func missingExtension() {
        guard !visible, !tucked, !told, local.value(Self.section, "extension") as? String != "no" else { return }
        told = true
        linking = AppEngine.loop.schedule(after: linkTime) { [weak self] in
            guard let self, !visible, !tucked else { return }
            if port.facts().linked { told = false; return }
            aside = "chrome"; renewing = false; show()
        }
    }
    /// A browser goes on with the extension it had before an update: the same step, which then says how to load it again.
    /// Once for a version in a run of the app, and never again for that version once the user has said so. It waits until
    /// the user is through with what is open, as the guide takes the keyboard.
    package func outdatedExtension() {
        guard renewal == nil, !port.facts().outdated.isEmpty else { return }
        renewal = AppEngine.loop.schedule(after: linkTime, repeating: linkTime) { [weak self] in
            guard let self else { return }
            let now = port.facts()
            let over = now.outdated.isEmpty || now.offered == renewed || local.value(Self.section, "extensionUpdate") as? String == now.offered
            if !over, visible || tucked || now.recording || now.picking || now.keyboard || now.aida { return }
            renewal?.cancel(); renewal = nil
            if over { return }
            renewed = now.offered; aside = "chrome"; renewing = true; show()
        }
    }
    /// There is a newer version, or one that did not go in: the step that says so, by itself. It waits until the controller has been
    /// used, or the window is in front, since DS Control often starts with the computer and nobody has sat down yet; and until the
    /// user is through with what is open and has let go of the keys, as the guide takes the keyboard.
    package func offerUpdate() {
        guard offering == nil else { return }
        var used = false
        offering = AppEngine.loop.schedule(after: 0.25, repeating: 0.25) { [weak self] in
            guard let self else { return }
            let now = port.facts(), keys = !port.held().isEmpty
            let over = now.update.phase == .none || visible && at == Self.newer
            used = used || keys || now.app
            if !over, !used || keys || visible || tucked || now.recording || now.picking || now.keyboard || now.aida { return }
            offering?.cancel(); offering = nil
            if over { return }
            aside = Self.newer; renewing = false; show()
        }
    }
    static let newer = "update"
    private func show() {
        visible = true
        surface.show()
        facts = truth()
        updatePointer()
        push()
        watch?.cancel(); watch = AppEngine.loop.schedule(after: 0.25, repeating: 0.25) { [weak self] in self?.read() }
        search?.cancel(); search = AppEngine.loop.schedule(after: 2, repeating: 2) { [weak self] in
            if let self, visible, Self.looking.contains(at) { lookInStep() }
        }
        hold?.cancel(); hold = AppEngine.loop.schedule(after: 0.03, repeating: 0.03) { [weak self] in self?.observeInput() }
        if practice == nil { look(); askGitHub() }
    }
    private func hide() {
        visible = false
        hold?.cancel(); hold = nil
        surface.hide()
        updatePointer()
        reportHeld([])
        push()
        search?.cancel(); search = nil
        if !tucked { watch?.cancel(); watch = nil }
    }
    private func end(_ state: String) {
        guard visible || tucked else { return }
        tucked = false
        if practice != nil { putAway(); return }
        let alone = aside != nil
        // Put away while it loads: it was not to be, then.
        if aside == Self.newer { _ = port.update("closed") }
        aside = nil
        if !alone { local.set(Self.section, "state", state) }
        port.cue(state == "done" ? "page-tutorial-clear" : "aida-close")
        hide()
        port.asked()
    }
    /// Returning to the chapter list leaves even an unfinished language
    /// question untouched. Hide before handing the keyboard to another window.
    private func putAway() {
        port.cue("aida-close")
        hide()
        practice = nil
    }
    /// Esc, the window's own close button.
    package func close() { end("away") }

    /// L1 + R1: in its step the guide goes and comes back as AIDA does. False: it is AIDA's, as always.
    package func toggle() -> Bool {
        guard visible || tucked, at == "call" else { return false }
        if tucked { tucked = false; port.cue("aida-open"); show() } else { tucked = true; port.cue("aida-close"); hide() }
        return true
    }

    // MARK: The controller

    private func updatePointer(completed: Bool = false) {
        let needed = visible && ready && !completed && Self.pointing.contains(at)
        guard needed != practisingPointer else { return }
        practisingPointer = needed
        onPointerChanged()
    }

    /// What of the controller is the page's now (`InputCoordinator.aidaReach`): its choices are made with it, as in AIDA's chat.
    package var reach: AidaKeys.Reach {
        guard visible, ready, pagePad, surface.keyboard, !practisingPointer else { return .away }
        return at == Self.practising ? .all : .page
    }
    package func pad(_ message: PadMessage) { if ready { surface.call("window.__dsControl?.receive", message.object) } }
    /// GameController can deliver a down and an up in the same queue drain.
    /// Observe each physical change, retaining the timer for HID and disconnects.
    package func observeInput() {
        guard visible, ready else { return }
        reportHeld(port.held())
    }
    private func reportHeld(_ now: [String]) {
        guard ready, now != held else { return }
        held = now
        surface.call("window.__dsGuide?.held", now)
    }

    // MARK: What is true

    private func truth() -> Facts {
        var now = port.facts()
        now.front = surface.keyboard
        if now.xbox {
            // Only the Sony HID and microphone paths need these. Re-read
            // the original values when another controller becomes active.
            now.permissions.removeValue(forKey: "inputMonitoring")
            now.permissions.removeValue(forKey: "bluetoothAudio")
        }
        return now
    }
    private func read() {
        let now = truth()
        guard now != facts else { return }
        facts = now; push()
    }
    private func lookInStep() { if at == "github" { askGitHub() } else { look() } }
    /// When the guide opens, and again and again in its own step. Signed out, the tool answers without the network.
    private func askGitHub() {
        guard !asking, github != IssueAccess.ready.rawValue else { return }
        asking = true
        port.github { [weak self] now in
            guard let self else { return }
            asking = false
            if now.rawValue != github { github = now.rawValue; push() }
        }
    }
    private func look() {
        guard !searching else { return }
        searching = true
        let look = port.look
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let now = look()
            AppEngine.loop.post { [weak self] in
                guard let self else { return }
                searching = false
                if now != found { found = now; push() }
            }
        }
    }

    // MARK: The page

    /// The page started over.
    package func reloaded() {
        ready = false; pagePad = false; held = []
        updatePointer()
    }
    package func receive(_ message: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        let text = message["text"] as? String ?? ""
        switch message["type"] as? String {
        case "ready":
            if !ready { ready = true; updatePointer() }
            push()
        case "step":
            guard visible, (1...24).contains(text.count), text.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "+") }) else { reply(nil, "bad message"); return }
            if practice != nil {
                let id = text.hasSuffix("+") ? String(text.dropLast()) : text
                guard Self.lessons.contains(id) else { reply(nil, "bad message"); return }
                practice?.step = text
            } else if aside == nil, text != step {
                local.set(Self.section, "step", text)
            }
            updatePointer() // Includes an explicit retry of the same target.
            if Self.looking.contains(at) { lookInStep() }
        case "focus": focus()
        case "chapters":
            guard visible, aside == nil else { reply(nil, "bad message"); return }
            putAway(); onChapters()
        case "close", "cancel": close()
        case "done": end("done")
        case "open":
            if let place = Place(rawValue: text) { port.open(place) }
            else if practice == nil, let link = Self.links[text].flatMap(URL.init(string:)) { port.link(link) }
            else { reply(nil, "bad message"); return }
        case "language":
            guard practice == nil, asks, Self.languages.contains(text) else { reply(nil, "bad message"); return }
            port.choose(text) { [weak self] kept in
                guard let self, kept else { reply(nil, "cannot"); return }
                asks = false
                // A page that starts over goes on behind the question.
                local.set(Self.section, "step", nil)
                reply(nil, nil)
                surface.relock(); push()
                port.asked()
            }
            return
        case "driver":
            guard practice == nil, ["install", "restart"].contains(text) else { reply(nil, "bad message"); return }
            port.driver(text); read()
        case "extension":
            guard practice == nil else { reply(nil, "bad message"); return }
            if text == "no" { if renewing { local.set(Self.section, "extensionUpdate", renewed) } else { local.set(Self.section, "extension", "no") }; close() }
            else if !["install", "update"].contains(text) { reply(nil, "bad message"); return }
            else if !(text == "update" ? port.updateExtension() : port.installExtension()) { reply(nil, "cannot"); return }
        case "update":
            guard aside == Self.newer, ["install", "later", "skip"].contains(text) else { reply(nil, "bad message"); return }
            guard port.update(text) else { reply(nil, "cannot"); return }
            if text == "install" { read() } else { close() }
        case "agent":
            guard practice == nil, found.agents.contains(text) else { reply(nil, "bad message"); return }
            AidaSettings(local: local).set(agent: text)
        case "relaunch": guard practice == nil, port.relaunch() else { reply(nil, "cannot"); return }
        // `PageBridge.pageHaptics`: a step begins, is done, did not work; the guide is over.
        case "cue":
            guard PageBridge.pageHaptics.contains(text) else { reply(nil, "bad message"); return }
            // Only the page can tell whether the click actually landed on
            // its target. A physical A or B edge alone must never pass.
            if practisingPointer && text == "tutorial-success" { updatePointer(completed: true) }
            port.cue("page-" + text)
        case "padCue":
            guard let payload = message["payload"] as? [String: Any], Set(payload.keys) == PadRequests.types["padCue"] else { reply(nil, "bad message"); return }
            if let reason = port.pad("padCue", payload) { reply(nil, reason); return }
        case "padReady":
            guard let payload = message["payload"] as? [String: Any], Set(payload.keys) == PadRequests.types["padReady"] else { reply(nil, "bad message"); return }
            pagePad = payload["ready"] as? Bool ?? false
        case "padFocus": break   // nothing in it is edited in the engine's way
        default: reply(nil, "bad message"); return
        }
        reply(nil, nil)
    }
    private func push() {
        guard ready else { return }
        var state = facts.object
        state.merge(["open": visible, "step": step, "system": KeyCatalog.System.current == .win ? "win" : "mac",
                     "shell": port.shell(), "document": port.document, "doubao": found.doubao, "agents": found.agents, "github": github,
                     "browser": found.browser, "folder": found.folder, "alone": aside != nil, "asks": practice == nil && asks] as [String: Any]) { $1 }
        if let practice {
            state["practice"] = practice.start
            state["practiceEpoch"] = practiceEpoch
        }
        surface.call("window.__dsGuide?.update", state)
    }

    /// The keys of a voice action as this system's names (`rightoption`).
    package static func keys(_ macro: String) -> String {
        (Configuration.live.macros[macro]?.keys() ?? []).map { $0.macCode.map(KeyNames.name) ?? $0.name }.joined(separator: "+")
    }
}
