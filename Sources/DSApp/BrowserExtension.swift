// BrowserExtension.swift — the browser extension's link, its guided install, and what `dsctl web` says of it, for both
// systems. A browser lets no program install an unpacked extension: the App opens the browser, shows the extension's
// folder, and the page walks the user through the rest (`ui/src/web/WebExtensionCard.tsx`).
import DSAudio
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore

package struct BrowserParts {
    /// The local channel only this user can open.
    package let server: any LocalSocketServer
    /// The process a browser's windows belong to, from one it started.
    package let owner: (ProcessID) -> ProcessID?
    /// What the browser with this process is called.
    package let name: (ProcessID) -> String?
    /// The browsers here that can take the extension; `ready` when they know where DS Control's host is.
    package let installed: () -> [(name: String, ready: Bool)]
    /// Tells the browsers where the host is, and logs what it wrote or could not.
    package let register: (_ log: @escaping (String) -> Void) -> Void
    /// The unpacked extension to load.
    package let folder: () -> URL?
    /// Opens the browser with this process, or the first one here, at its extensions page where a program may.
    package let openExtensions: (ProcessID?) -> Bool
    package let reveal: (URL) -> Bool
    /// Opens a web page in the browser with this process, or in the usual one.
    package let open: (URL, ProcessID) -> Bool
    /// Where a point of a page of this size is on the screen, when the page itself cannot tell.
    package let place: Part<(CGPoint, CGSize) -> CGPoint?>
    package init(server: any LocalSocketServer, owner: @escaping (ProcessID) -> ProcessID?, name: @escaping (ProcessID) -> String?,
                 installed: @escaping () -> [(name: String, ready: Bool)], register: @escaping (@escaping (String) -> Void) -> Void, folder: @escaping () -> URL?,
                 openExtensions: @escaping (ProcessID?) -> Bool, reveal: @escaping (URL) -> Bool, open: @escaping (URL, ProcessID) -> Bool,
                 place: Part<(CGPoint, CGSize) -> CGPoint?>) {
        self.server = server; self.owner = owner; self.name = name; self.installed = installed; self.register = register; self.folder = folder
        self.openExtensions = openExtensions; self.reveal = reveal; self.open = open; self.place = place
    }

    /// The browsers the extension is connected from, with its version.
    package func connected(_ peers: [WebLink.Peer] = Array(WebControl.shared.link.peers.values)) -> [(browser: String, version: String)] {
        peers.sorted { $0.id < $1.id }.compactMap { peer in
            peer.extensionVersion.map { ((peer.appPid ?? peer.browserPid).flatMap(name) ?? "Chrome", $0) }   // l10n: data (a browser's name when the system gives none)
        }
    }
    /// Whether it is connected from any browser: asked four times a second by the guide, so no names are looked up.
    package var linked: Bool { WebControl.shared.link.peers.values.contains { $0.extensionVersion != nil } }
    /// The version in the extension's folder: what a browser has once it loads the extension again. Read as text, as Chrome
    /// takes comments in a manifest and JSON does not.
    package var offered: String? {
        guard let text = folder().flatMap({ try? String(contentsOf: $0.appendingPathComponent("manifest.json"), encoding: .utf8) }),
              let found = text.range(of: #""version"\s*:\s*"[0-9.]+""#, options: .regularExpression) else { return nil }
        return text[found].split(separator: "\"").last.map(String.init)
    }
    /// The first browser that still runs an older extension than the folder holds: an update put a new one there, and the
    /// browser goes on with the old one until it is loaded again. One that is newer is somebody's own and is left alone.
    package func outdated(_ peers: [WebLink.Peer] = Array(WebControl.shared.link.peers.values)) -> (peer: WebLink.Peer, offered: String)? {
        let running = peers.filter { $0.extensionVersion != nil }
        guard !running.isEmpty, let offered else { return nil }
        return running.sorted { $0.id < $1.id }.first { $0.extensionVersion?.compare(offered, options: .numeric) == .orderedAscending }.map { ($0, offered) }
    }
    package func openForUpdate(_ peers: [WebLink.Peer] = Array(WebControl.shared.link.peers.values)) -> Bool {
        openExtensions(outdated(peers).flatMap { $0.peer.appPid ?? $0.peer.browserPid })
    }
    package var state: CLIWebState { CLIWebState(connected: connected(), browsers: installed(), folder: folder()?.path) }

    /// The page's `webExtension`.
    package var commands: [String: PageBridge.Command] {
        ["webExtension": .init(["action"]) { request in
            guard let answer = answer(request.payload["action"]) else { request.fail("INVALID_MESSAGE", L10n.t("app.webExtension.action.error")); return }
            request.finish(true, answer)
        }]
    }
    /// `status`; `install` and `update`, which also say what could be opened; nil for anything else.
    package func answer(_ action: Any?) -> [String: Any]? {
        guard let action = action as? String, ["status", "install", "update"].contains(action) else { return nil }
        let version = connected().first?.version, folder = folder()
        var answer: [String: Any] = ["connected": version != nil, "version": version ?? NSNull(), "outdated": outdated() != nil, "browser": !installed().isEmpty, "folder": folder?.path ?? NSNull()]
        if action == "install" { answer["openedBrowser"] = openExtensions(nil); answer["shownFolder"] = folder.map(reveal) ?? false }
        if action == "update" { answer["openedBrowser"] = openForUpdate() }
        return answer
    }

    package func bridge(_ link: WebLink) -> AgentPickService.WebBridge { Bridge(link: link, open: open) }
    private final class Bridge: AgentPickService.WebBridge {
        private let link: WebLink, open: (URL, ProcessID) -> Bool
        init(link: WebLink, open: @escaping (URL, ProcessID) -> Bool) { self.link = link; self.open = open }
        func peer(forApp pid: ProcessID) -> Int? { link.peer(forApp: pid) }
        func openURL(_ url: String, appPid: ProcessID) -> Bool {
            guard let page = URL(string: url), ["http", "https"].contains(page.scheme?.lowercased()) else { return false }
            return open(page, appPid)
        }
        func request(_ peer: Int, _ command: String, _ args: [String: Any], _ done: @escaping (Result<[String: Any], Error>) -> Void) {
            link.request(peer, command, args) { done($0.mapError { $0 }) }
        }
    }
}
