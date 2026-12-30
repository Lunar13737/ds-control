import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore
import WebWire

final class FakeAgentSpeech: AgentSpeechPlaying {
    var spoken: [(text: String, language: String)] = []
    var stops = 0
    var isSpeaking = false
    func speak(_ text: String, language: String) {
        spoken.append((text, language))
        isSpeaking = true
    }
    func stop() {
        stops += 1
        isSpeaking = false
    }
}

final class FakeWebBridge: AgentPickService.WebBridge {
    var activePeer: Int? = 7
    var url = "https://gist.github.com/user/abc"
    var title = "My Gist"
    var generation = 1
    var items: [[String: Any]] = [
        ["id": "1:0", "kind": "button", "label": "Edit", "rect": ["left": 100.0, "top": 80.0, "width": 60.0, "height": 28.0]],
        ["id": "1:1", "kind": "link", "label": "Fork", "href": "https://gist.github.com/fork", "rect": ["left": 240.0, "top": 80.0, "width": 60.0, "height": 28.0]],
    ]
    var openedURLs: [String] = []
    var sentCommands: [(String, [String: Any])] = []
    var scrollMoves = true
    /// `page.scroll` answers this many steps, then fails (a page that stops answering part way).
    var scrollFailAfter: Int?
    /// A fixed answer for a command (before the built-in ones).
    var commandReplies: [String: [String: Any]] = [:]
    var scrollsAnswered = 0
    var tabId = 12
    var failCommands: Set<String> = []
    /// D1 / PROTOCOL error codes answered by the extension for a command.
    var remoteFailures: [String: WebLink.Failure] = [:]
    var holdNextStatus = false
    var heldCallbacks: [() -> Void] = []
    var readLines: [[String: Any]] = [
        ["kind": "heading", "text": "购物清单 (2)", "inPanel": true],
        ["kind": "item", "text": "1. 买牛奶和面包 未完成", "inPanel": true],
        ["kind": "text", "text": "Weekly shop · Tasks", "inPanel": false],
    ]
    var readPanelLines = 2
    var notices: [String] = []
    var domMutating = false
    var inputReplyExtra: [String: Any] = [:]
    var onListRefresh: (() -> Void)? = nil
    /// `elements.list` / `page.read` `scrollAreas` (ids as given).
    var scrollAreas: [[String: Any]] = []
    var peerByPid: [ProcessID: Int]? = nil

    func peer(forApp pid: ProcessID) -> Int? {
        if let peerByPid { return peerByPid[pid] }
        return activePeer
    }
    func openURL(_ url: String, appPid: ProcessID) -> Bool {
        openedURLs.append(url)
        return true
    }
    func request(_ peer: Int, _ command: String, _ args: [String: Any], _ done: @escaping (Result<[String: Any], Error>) -> Void) {
        sentCommands.append((command, args))
        if failCommands.contains(command) {
            struct FakeWebErr: LocalizedError { let errorDescription: String? }
            done(.failure(FakeWebErr(errorDescription: "forced-\(command)-failure")))
            return
        }
        if let failure = remoteFailures[command] {
            done(.failure(failure))
            return
        }
        if let canned = commandReplies[command] {
            done(.success(canned))
            return
        }
        switch command {
        case "page.status":
            let deliver = { [self] in
                done(.success([
                    "url": url,
                    "title": title,
                    "tabId": tabId,
                    "open": false,
                    "viewport": ["width": 1000, "height": 800, "window": ["left": 100, "width": 1000], "screen": ["left": 0, "width": 1440]],
                    "frame": ["screenX": 100, "screenY": 40, "outerWidth": 1000, "outerHeight": 880, "innerWidth": 1000, "innerHeight": 800],
                ]))
            }
            if holdNextStatus {
                holdNextStatus = false
                heldCallbacks.append(deliver)
            } else {
                deliver()
            }
        case "elements.list":
            if args["refresh"] as? Bool == true {
                generation += 1
                onListRefresh?()
            }
            let mapped: [[String: Any]] = items.enumerated().map { idx, raw in
                var copy = raw
                copy["id"] = "\(generation):\(idx)"
                return copy
            }
            done(.success([
                "items": mapped,
                "scrollAreas": scrollAreas,
                "generation": generation,
                "tabId": tabId,
                "notices": notices,
                "domMutating": domMutating,
                "viewport": ["width": 1000, "height": 800, "window": ["left": 100, "width": 1000], "screen": ["left": 0, "width": 1440]],
                "frame": ["screenX": 100, "screenY": 40, "outerWidth": 1000, "outerHeight": 880, "innerWidth": 1000, "innerHeight": 800],
                "open": false,
            ]))
        case "page.read":
            done(.success([
                "url": url,
                "title": title,
                "tabId": tabId,
                "lines": readLines,
                "scrollAreas": scrollAreas,
                "totalLines": readLines.count,
                "panelLines": readPanelLines,
            ]))
        case "hints.open", "hints.select", "hints.close":
            done(.success(["ok": true]))
        case "hints.activate":
            done(.success(["activated": items[0], "focused": false, "realClick": ["x": 250, "y": 214]]))
        case "element.input":
            var out: [String: Any] = ["activated": items[0], "focused": true, "enteredLength": (args["text"] as? String)?.count ?? 0]
            for (k, v) in inputReplyExtra { out[k] = v }
            done(.success(out))
        case "page.scroll":
            if let limit = scrollFailAfter, scrollsAnswered >= limit {
                struct FakeWebErr: LocalizedError { let errorDescription: String? }
                done(.failure(FakeWebErr(errorDescription: "forced-page.scroll-failure")))
                return
            }
            scrollsAnswered += 1
            let dx = (args["dx"] as? NSNumber)?.doubleValue ?? 0
            let dy = (args["dy"] as? NSNumber)?.doubleValue ?? 0
            done(.success(["dx": scrollMoves ? dx : 0, "dy": scrollMoves ? dy : 0]))
        default:
            done(.success([:]))
        }
    }
}

/// `AgentPickService` with nothing of a system behind it: a fake window, a fake browser, a fake screen, and what it did.
final class AgentPickHarness {
    let dir: URL
    let rig = ConfirmRig(targets: [2, 6])
    let confirmed: ConfirmedValues
    let ax = PickFakeSource()
    let web = FakeWebBridge()
    let canvas = PickFakeCanvas()
    let speech = FakeAgentSpeech()
    var permissions: AgentPermissions!
    let service = AgentPickService()

    var configured = Configuration.Agent()
    var front: (pid: ProcessID, bundle: String?, name: String?)? = (42, "com.anthropic.claudefordesktop", "Claude")
    var userLayerOpen = false
    var speechSwitch = false
    var cues: [(AgentPickCue, Double)] = []
    var webCues: [(WebCue, Double)] = []
    var logs: [String] = []
    var nativeScrolls: [(dx: Double, dy: Double, point: CGPoint)] = []
    var realClicks: [CGPoint] = []
    var cueWorks = true
    var announcements: [PickAnnouncement] = []
    var takeoverCancels = 0
    var timers: [(Double, () -> Void)] = []
    var clock = Date(timeIntervalSince1970: 1_760_000_000)

    init() throws {
        dir = try ConfigFixture.directory()
        confirmed = ConfirmedValues(file: dir.appendingPathComponent("confirmed.json"))
        permissions = AgentPermissions(environment: .init(
            confirm: { [unowned self] in self.rig.confirm },
            read: { [unowned self] in self.configured },
            confirmed: confirmed,
            cueUnconfirmed: {},
            now: { [unowned self] in self.clock },
            log: { _ in }
        ))

        let rects = [
            CGRect(x: 80, y: 120, width: 140, height: 32),
            CGRect(x: 320, y: 120, width: 140, height: 32),
            CGRect(x: 680, y: 540, width: 140, height: 32),
        ]
        ax.openAnswer = pickSnapshot(rects, labels: ["Session A", "Session B", "Settings"])

        service.axSource = ax
        service.webBridge = web
        service.overlay = PickOverlay(canvas: canvas)
        service.permissions = permissions
        service.speech = speech
        service.frontmost = { [unowned self] in self.front }
        service.ownPid = 999
        service.isBrowser = { $0 == "com.google.Chrome" }
        service.isUserLayerOpen = { [unowned self] in self.userLayerOpen }
        service.onTakeover = { [unowned self] in self.takeoverCancels += 1 }
        service.screens = { [CGRect(x: 0, y: 0, width: 1440, height: 900)] }
        service.highlightColor = { "#4b6bfb" }
        service.swapConfirm = { false }
        service.speechEnabled = { [unowned self] in self.speechSwitch }
        service.uiLanguage = { "zh-Hans" }
        service.nativeScroll = { [unowned self] _, dx, dy, pt in self.nativeScrolls.append((dx, dy, pt)) }
        service.realClick = { [unowned self] _, point in self.realClicks.append(point) }
        service.onAnnounce = { [unowned self] in self.announcements.append($0) }
        service.emitCue = { [unowned self] c, p in self.cues.append((c, p)); return self.cueWorks }
        service.emitWebCue = { [unowned self] c, p in self.webCues.append((c, p)) }
        service.now = { [unowned self] in self.clock }
        service.onMain = { $0() }
        service.after = { [unowned self] delay, work in self.timers.append((delay, work)) }
        service.log = { [unowned self] in self.logs.append($0) }
        service.timing.postActSettleDelay = 0
        service.timing.scriptStepGap = 0
    }

    deinit {
        try? FileManager.default.removeItem(at: dir)
    }

    func setConfirmed(_ agent: Configuration.Agent) {
        configured = agent
        confirmed.set(AgentPermissions.confirmedKey, AgentPermissions.encode(agent))
    }

    func runTimers(maxDelay: Double = .infinity) {
        var remaining: [(Double, () -> Void)] = []
        let batch = timers
        timers = []
        for (d, w) in batch {
            if d <= maxDelay { w() } else { remaining.append((d, w)) }
        }
        timers = remaining + timers
    }

    func feed(_ snap: DesktopInput.Snapshot) -> DesktopInput.Snapshot {
        var copy = snap
        service.receive(&copy, at: 1.0, enabled: true)
        return copy
    }
}
