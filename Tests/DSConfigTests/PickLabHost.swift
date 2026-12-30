import XCTest
@testable import DSConfig

/// A stand-in App for `dsctl agent` / `dsctl pick` tests: answers with fixed snapshots and records each request.
final class PickLabHost: CLIHost, CLIPickService {
    var current: Configuration
    let history: ConfigHistory? = nil
    var callFolder: URL? { nil }
    var canWrite = true
    var runtime = CLIRuntime(running: true, controller: "usb", frontApp: "com.anthropic.claudefordesktop", uiLanguage: "zh-Hans", appVersion: "test")

    var confirmed = Configuration.Agent()
    var frontDomain: String? = nil
    var snapshot: Result<CLIPickSnapshot, CLIPickListError>
    var readResult: Result<CLIPickReadResult, CLIPickListError> = .success(CLIPickReadResult(
        source: "web", appBundle: "com.google.Chrome", appName: "Google Chrome",
        domain: "staging.tasks.example.com", pageTitle: "Weekly shop · Tasks",
        pageURL: "https://staging.tasks.example.com/tasks/1", pinnedTarget: true,
        lines: [
            CLIPickTextLine(kind: "heading", text: "购物清单 (19)", inPanel: true),
            CLIPickTextLine(kind: "item", text: "1. 买牛奶和面包 未完成", inPanel: true),
            CLIPickTextLine(kind: "item", text: "2. 订生日蛋糕 已完成", inPanel: true),
            CLIPickTextLine(kind: "text", text: "Weekly shop · Tasks", inPanel: false),
        ],
        panelLines: 3
    ))
    var targetResult: Result<CLIPickTargetInfo, CLIPickListError> = .success(CLIPickTargetInfo(
        pinned: CLIPickAppRef(pid: 42, name: "Google Chrome", bundle: "com.google.Chrome", isWebBridge: true),
        frontmost: CLIPickAppRef(pid: 77, name: "Grok Build", bundle: "com.xai.grokbuild"),
        previous: CLIPickAppRef(pid: 42, name: "Google Chrome", bundle: "com.google.Chrome", isWebBridge: true),
        running: [
            CLIPickAppRef(pid: 77, name: "Grok Build", bundle: "com.xai.grokbuild"),
            CLIPickAppRef(pid: 42, name: "Google Chrome", bundle: "com.google.Chrome", isWebBridge: true),
        ]
    ))
    var lastRefresh = false
    var lastApp: String?
    var lastTargetQuery: String?
    var lastTargetClear = false
    var lastAct: CLIPickActRequest?
    var lastScroll: CLIPickScrollRequest?
    var lastRun: CLIPickRunRequest?
    var nextOutcome: CLIPickOutcome
    var cancelResult = true

    static let newChat = CLIPickElement(id: "1:0", kind: "button", label: "New Chat", position: "top-left", rect: [80, 120, 140, 32], actions: ["press", "menu"])

    init(_ config: Configuration = .shipped) {
        current = config
        let el1 = CLIPickElement(id: "1:1", kind: "input", label: "Ask Claude", position: "bottom", rect: [80, 620, 480, 40], actions: ["focus", "press", "menu", "fill", "insert"], focused: true)
        let el2 = CLIPickElement(id: "1:2", kind: "link", label: "Docs", position: "top-right", rect: [720, 120, 90, 28], actions: ["press", "new-tab"], href: "https://docs.anthropic.com")
        snapshot = .success(CLIPickSnapshot(
            source: "app", appBundle: "com.anthropic.claudefordesktop", appName: "Claude", domain: nil,
            pageTitle: "Claude — Project", pageURL: nil, generation: 1,
            effectiveTier: .confirm, configuredTier: .confirm, ruleSource: .global, unconfirmed: false,
            elements: [Self.newChat, el1, el2]
        ))
        nextOutcome = .acted(tier: .confirm, element: Self.newChat, action: "press", text: nil, fallback: false, focused: false)
    }

    private let transaction = ConfigTransaction(history: nil)
    func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) {
        let res = transaction.commit(request, current: current) { [self] next in current = next; return true }
        completion(res)
    }
    func skillStatus() -> [String: Any] { ["targets": [Any](), "agents": [Any](), "stale": false] }

    func agentStatusSnapshot(_ done: @escaping (CLIAgentStatusSnapshot) -> Void) {
        let eff = current.agent.effective(confirmed: confirmed, bundle: runtime.frontApp, domain: frontDomain)
        done(CLIAgentStatusSnapshot(
            configured: current.agent, confirmed: confirmed, looser: current.agent.looserChanges(than: confirmed),
            frontBundle: runtime.frontApp, frontName: "Claude", frontDomain: frontDomain,
            frontEffective: eff.effective, frontSource: eff.configured.source
        ))
    }

    func pickList(refresh: Bool, app: String?, _ done: @escaping (Result<CLIPickSnapshot, CLIPickListError>) -> Void) {
        lastRefresh = refresh
        lastApp = app
        done(snapshot)
    }
    func pickRead(app: String?, _ done: @escaping (Result<CLIPickReadResult, CLIPickListError>) -> Void) {
        lastApp = app
        done(readResult)
    }
    func pickTarget(query: String?, clear: Bool, _ done: @escaping (Result<CLIPickTargetInfo, CLIPickListError>) -> Void) {
        lastTargetQuery = query
        lastTargetClear = clear
        done(targetResult)
    }
    func pickAct(_ request: CLIPickActRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        lastAct = request
        done(nextOutcome)
    }
    func pickScroll(_ request: CLIPickScrollRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        lastScroll = request
        done(nextOutcome)
    }
    func pickRun(_ request: CLIPickRunRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        lastRun = request
        done(nextOutcome)
    }
    var lastInput: CLIPickInputRequest?
    var clipboard: Result<CLIPickClipboard, CLIPickListError> = .success(CLIPickClipboard(text: nil))
    var clipboardReads = 0
    func pickInput(_ request: CLIPickInputRequest, onProgress: ((String) -> Void)?, _ done: @escaping (CLIPickOutcome) -> Void) {
        lastInput = request
        done(nextOutcome)
    }
    func pickClipboard(_ done: @escaping (Result<CLIPickClipboard, CLIPickListError>) -> Void) {
        clipboardReads += 1
        done(clipboard)
    }
    func pickCancel() -> Bool { cancelResult }
    /// What `pickPersonChanges` answers, one per ask (nil once they run out); how many times it was asked.
    var personChanges: [CLIPickPersonChanges?] = []
    var personAsks = 0
    func pickPersonChanges(_ done: @escaping (CLIPickPersonChanges?) -> Void) {
        personAsks += 1
        done(personChanges.isEmpty ? nil : personChanges.removeFirst())
    }

    /// GO-3: the status line and the screen lock (nil: the host says nothing); how many times it was asked.
    var state: CLIPickState?
    var stateAsks = 0
    func pickState(_ done: @escaping (CLIPickState?) -> Void) {
        stateAsks += 1
        let answer = state
        // The unlocked notice is said once.
        state?.unlockedSinceLastCall = false
        done(answer)
    }

    func run(_ line: String, lines: [String]? = nil) -> CLIReply {
        let req = CLIRequest(words: try! CLIWords.split(line), agent: "Claude Code", lines: lines)
        var out: CLIReply?
        CLIEngine(host: self).run(req) { out = $0 }
        return out!
    }

    /// A snapshot of `elements` with everything else fixed.
    static func snap(_ elements: [CLIPickElement], source: String = "app", bundle: String = "com.example.App", app: String = "Demo",
                     domain: String? = nil, title: String = "Demo", url: String? = nil, generation: Int = 1, tier: AgentTier = .confirm,
                     scroll: CLIPickScrollHint? = nil, notices: [String] = [], contentPending: Bool = false) -> CLIPickSnapshot {
        CLIPickSnapshot(source: source, appBundle: bundle, appName: app, domain: domain, pageTitle: title, pageURL: url,
                        generation: generation, effectiveTier: tier, configuredTier: tier, ruleSource: .global, unconfirmed: false,
                        elements: elements, scroll: scroll, notices: notices, contentPending: contentPending)
    }
}
