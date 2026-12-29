// TSK-VIMIUM: between the selection layer (`WebLayer`, inside `InputCoordinator`) and the browser
// (`WebLink`). Decides whether the layer may open, sends its commands, and plays a voice-coil cue for every answer.
// PICK-PAD: with any other app in front, the same layer picks in that app's window through AX (`PickControl`).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class WebControl {
    package static let shared = WebControl()

    package let link: WebLink
    /// PICK-PAD: picking outside the browser.
    package let pick: PickControl
    /// Off with `--no-haptics`; set by `start`.
    package var haptics = false
    package var cue: (WebCue, Double) -> Void = { HapticEvents.shared.emit($0.event, pan: $1) }
    /// UNIFY: the selection's colour in the page (`appearance.web`), sent with every command that draws it.
    package var highlight: () -> String = { Configuration.live.appearance.web }
    /// KEY-ICONS: the bar's keys follow the confirm / back swap.
    package var swapConfirm: () -> Bool = { Configuration.live.parameters.swapConfirm }
    /// stdout reaches the terminal of a dev build only (the app's runtime.log keeps a fixed whitelist); the key log on
    /// the 诊断 page shows these lines too while it is on.
    package var log: (String) -> Void = { print($0); KeyLog.shared.record($0) }
    /// D1: the real click at a page's `realClick` point (the Agent path clicks through the same `PickWebActivation`).
    package var realClick: (CGPoint) -> Void = { _ in }
    package var frontmost: () -> (pid: ProcessID, bundle: String?)? = { nil }
    /// The connection the open layer talks to, fixed when it opened.
    package private(set) var peer: Int?
    /// Where the open layer's commands go: the page (through the extension) or another app (through AX).
    package enum Route: Equatable { case web, app }
    package private(set) var route: Route?
    /// The person asked for the layer in a browser whose extension is not connected.
    package var onMissingExtension: () -> Void = {}
    /// A browser came or went, or its extension said hello.
    package var onPeers: () -> Void = {}
    private var scrolled = ScrollRatchet(), atEdge = false
    private weak var coordinator: InputCoordinator?
    /// PICK-AGENT: notified when the user's own selection layer closes so a queued Agent pick can proceed.
    package var onUserLayerClosed: () -> Void = {}
    /// PICK-EGO collaboration: the person used the selection layer (any command: an Agent action waits for them), and
    /// what they did with it (recorded for the Agent's next reply). Set by the Agent pick service.
    package var onPersonInput: () -> Void = {}
    package var onPersonDid: (PickPersonDid) -> Void = { _ in }

    package init(link: WebLink = WebLink(server: nil), pick: PickControl = PickControl()) {
        self.link = link; self.pick = pick
        pick.play = { [weak self] cue, pan in self?.play(cue, pan: pan) }
        pick.log = { [weak self] in self?.log($0) }
        pick.highlight = { [weak self] in self?.highlight() ?? Configuration.live.appearance.web }
        pick.drop = { [weak self] in self?.drop() }
        pick.did = { [weak self] in self?.onPersonDid($0) }
    }

    /// At startup: listens for the extension and takes over the coordinator's web hooks.
    package func connect(haptics: Bool, coordinator: InputCoordinator) {
        self.haptics = haptics
        attach(coordinator)
        link.log = { [weak self] in self?.log($0) }
        link.onEvent = { [weak self] peer, event, data in self?.event(peer, event, data) }
        link.onPeersChanged = { [weak self] in self?.peersChanged() }
        do { try link.start() } catch { log("🌐 网页选择：通道没有起来（\(error)）") }
    }

    package func attach(_ coordinator: InputCoordinator) {
        self.coordinator = coordinator
        // `refusal()` answers nil for "may open": keep it, don't let `self?.` flatten it into the fallback.
        coordinator.webRefusal = { [weak self] in guard let self else { return .notPickable }; return self.refusal() }
        coordinator.webSurface = { [weak self] in self?.surface ?? .web }
        coordinator.onWeb = { [weak self] commands, refused in self?.perform(commands, refused: refused) }
    }

    /// One answer for both sides: what is a page here is not picked as a window there.
    private func isBrowser(_ bundle: String?) -> Bool { pick.isBrowser(bundle) }

    /// nil: the layer may open. A browser in front: its extension must be connected (`peer`), as before — no AX
    /// fallback. Any other app: an AX window there to read (cached, never asked from here). DS Control itself: no.
    package func refusal() -> WebLayer.Refusal? {
        guard let app = frontmost() else { return .notPickable }
        if isBrowser(app.bundle) {
            if route == .app { return .notPickable }   // picking in an app, and a browser came to the front
            return link.peer(forApp: app.pid) != nil ? nil : .notConnected
        }
        if route == .web { return .notPickable }       // the browser left the front: close, as before
        return pick.isPickable(app.pid) ? nil : .notPickable
    }

    /// What the open layer picks in, for the coordinator to give the layer before each sample.
    package var surface: WebLayer.Surface { route == .app ? pick.surface : .web }

    package func perform(_ commands: [WebLayer.Command], refused: WebLayer.Refusal?) {
        if !commands.isEmpty { onPersonInput() }
        if let refused {
            play(.deny)
            if refused == .notConnected { onMissingExtension() }
            log(refused == .notConnected ? "🌐 网页选择：浏览器扩展没有连上（检查扩展是否已装好、已开启）" : "🎯 选择：前台的 App 没有可读的窗口（或没有辅助功能权限）")
        }
        if commands.contains(.open) { route = isBrowser(frontmost()?.bundle) ? .web : .app }
        if route == .app {
            pick.perform(commands)
            if commands.contains(.close) { route = nil; onUserLayerClosed() }
            return
        }
        // A click or a step back closes the page's markers by itself: no close request, and no close cue over its own.
        let finished = commands.contains { $0 == .activate(newTab: false) || $0 == .back }
        for command in commands {
            if finished, command == .close { peer = nil; route = nil; onUserLayerClosed(); continue }
            send(command)
        }
    }

    /// The page's hint bar: roles and what they do there, each role sent as the controller key that does it now
    /// (`cross`, `square`…), which the extension draws as that key's icon (KEY-ICONS).
    package func bar() -> [String: Any] {
        let hints: [(PadRole, String)] = [(.confirm, "app.pick.open.action"), (.newTab, "app.pick.newTab.action"),
                                          (.historyBack, "app.pick.back.action"), (.back, "app.pick.exit.action")]
        return ["title": L10n.t("app.pick.bar.title"),
                "hints": hints.map { [PadKeys.keys(for: $0.0, swapConfirm: swapConfirm()).first ?? "", L10n.t($0.1)] }]
    }

    private func send(_ command: WebLayer.Command) {
        switch command {
        case .open:
            guard let app = frontmost(), let peer = link.peer(forApp: app.pid) else { drop(); play(.deny); return }
            self.peer = peer; scrolled.reset(); atEdge = false
            request("hints.open", ["color": highlight(), "bar": bar()]) { [weak self] result in
                guard let self else { return }
                if (result["count"] as? Int ?? 0) == 0 { self.play(.deny); self.log("🌐 网页选择：这一页没有可选的元素"); self.closeQuietly() }
                else { self.play(.open, pan: Self.pan(result)) }
            }
        case .close:
            if peer != nil { request("hints.close") { _ in } }
            play(.close)
            peer = nil; route = nil
            onUserLayerClosed()
        case .move(let direction):
            request("hints.move", ["direction": direction.rawValue]) { [weak self] result in
                guard let self else { return }
                if result["moved"] as? Bool == true { self.play(.select, pan: Self.pan(result)) }
                else { self.play(.wall, pan: ["left": -0.8, "right": 0.8][direction.rawValue] ?? 0) }
            }
        case .activate(let newTab):
            request("hints.activate", ["newTab": newTab]) { [weak self] result in
                // D1: the page only checked the element; the click is a real one at its `realClick` point.
                guard let self else { return }
                if !newTab { PickWebActivation(result).click(using: self.realClick) }
                let focused = result["focused"] as? Bool == true
                self.onPersonDid(PickPersonDid(kind: focused ? "focus" : (newTab ? "new-tab" : "press"), label: Self.selectedLabel(result)))
                self.play(focused ? .focus : .activate, pan: Self.pan(result))
            }
        case .scroll(let dx, let dy):
            onPersonDid(PickPersonDid(kind: "scroll", label: nil))
            request("page.scroll", ["dx": dx, "dy": dy]) { [weak self] result in
                guard let self else { return }
                let moved = abs((result["dx"] as? Double) ?? 0) + abs((result["dy"] as? Double) ?? 0)
                if moved == 0 { if !self.atEdge { self.atEdge = true; self.play(.edge) }; return }
                self.atEdge = false
                if let delay = self.scrolled.moved(moved) { ScrollRatchet.play(after: delay) { [weak self] in self?.play(.ratchet) } }
            }
        case .tab(let offset):
            onPersonDid(PickPersonDid(kind: "tab", label: nil))
            request("tab.select", ["offset": offset, "color": highlight()]) { [weak self] result in
                self?.play((result["count"] as? Int ?? 0) > 0 ? .select : .wall, pan: Double(offset) * 0.8)
            }
        case .back:
            onPersonDid(PickPersonDid(kind: "back", label: nil))
            request("history.go", ["delta": -1]) { [weak self] _ in self?.play(.activate) }
        case .menu, .escape:
            break   // another app's (PickControl)
        }
    }

    /// Failures: the page may have navigated or closed under the layer. Anything but a timeout closes it.
    private func request(_ command: String, _ args: [String: Any] = [:], _ done: @escaping ([String: Any]) -> Void) {
        guard let peer else { return }
        link.request(peer, command, args) { [weak self] reply in
            switch reply {
            case .success(let result): done(result)
            case .failure(let failure):
                guard let self else { return }
                self.log("🌐 网页选择：\(command) 失败（\(failure)）")
                if failure != .timeout, self.coordinator?.webOpen == true { self.play(.deny); self.closeQuietly() }
            }
        }
    }

    package var onWebEvent: ((_ peer: Int, _ event: String, _ data: [String: Any]) -> Void)?

    private func event(_ peer: Int, _ name: String, _ data: [String: Any]) {
        onWebEvent?(peer, name, data)
        guard peer == self.peer else { return }
        switch name {
        case "hints.refreshed":
            if data["snapped"] as? Bool == true { play(.snap, pan: Self.pan(data)) }
        case "hints.closed":   // the page went away or hid the markers itself
            closeQuietly()
        default: break
        }
    }

    private func peersChanged() {
        if let peer, link.peers[peer] == nil { closeQuietly() }
        onPeers()
    }

    /// Closes the layer without sending anything more to the page.
    private func closeQuietly() { peer = nil; drop() }
    private func drop() {
        let wasOpen = route != nil || coordinator?.webOpen == true
        route = nil
        coordinator?.dropWeb()
        if wasOpen { onUserLayerClosed() }
    }

    private func play(_ cue: WebCue, pan: Double = 0) { if haptics { self.cue(cue, pan) } }

    /// The name of the element the page's answer says is selected.
    package static func selectedLabel(_ result: [String: Any]) -> String? {
        ((result["selected"] as? [String: Any])?["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    package static func pan(_ result: [String: Any]) -> Double { PickWebPan.of(result) }
}
