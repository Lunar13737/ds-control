// The browser's link, `dsctl`'s channel and the Agent's picking on fakes: both systems run this same code.
import DSAudio
import DSBase
import DSConfig
import PAL
import PALTesting
import PickCore
import WebWire
import XCTest
@testable import DSTesting
@testable import DSApp
@testable import DSRuntime

final class AgentPickingTests: XCTestCase {
    // MARK: The extension

    func testTheInstallOpensTheBrowserAndShowsTheFolder() {
        var opened: [String] = []
        let parts = BrowserParts.none(installed: [("Chrome", true)], folder: URL(fileURLWithPath: "/x/browser-extension"), opened: { opened.append($0) })
        XCTAssertEqual(parts.commands["webExtension"]?.required, ["action"])
        let status = parts.answer("status")
        XCTAssertEqual(status?["browser"] as? Bool, true); XCTAssertEqual(status?["connected"] as? Bool, false)
        XCTAssertNil(status?["openedBrowser"]); XCTAssertEqual(opened, [])
        let install = parts.answer("install")
        XCTAssertEqual(install?["openedBrowser"] as? Bool, true); XCTAssertEqual(install?["shownFolder"] as? Bool, true)
        XCTAssertEqual(opened, ["install", "browser-extension"])
        for refused: Any? in ["uninstall", 1, nil] { XCTAssertNil(parts.answer(refused)) }
        XCTAssertEqual(BrowserParts.none().answer("install")?["shownFolder"] as? Bool, false)
    }

    func testABrowserIsConnectedOnceTheExtensionHasSaidHello() {
        let parts = BrowserParts.none()
        XCTAssertTrue(parts.connected([]).isEmpty)
        XCTAssertTrue(parts.connected([WebLink.Peer(id: 1, browserPid: 7, appPid: 7, extensionVersion: nil)]).isEmpty)
        let two = parts.connected([WebLink.Peer(id: 2, browserPid: 9, extensionVersion: "2"), WebLink.Peer(id: 1, browserPid: 9, appPid: 7, extensionVersion: "1")])
        XCTAssertEqual(two.map(\.browser), ["Edge", "Chrome"]); XCTAssertEqual(two.map(\.version), ["1", "2"])
    }

    /// The folder's manifest is Chrome's: comments in it, and more than one key that begins with "version".
    func testABrowserWithAnOlderExtensionIsTheOneToUpdate() throws {
        let folder = try ConfigFixture.directory()
        try #"{ // DS Control\n "manifest_version": 3, "version": "2.4.2.10", "version_name": "x" }"#.write(to: folder.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        var opened: [String] = []
        let parts = BrowserParts.none(folder: folder, opened: { opened.append($0) })
        func peer(_ id: Int, _ version: String?) -> WebLink.Peer { WebLink.Peer(id: id, browserPid: 9, appPid: 7, extensionVersion: version) }
        XCTAssertEqual(parts.offered, "2.4.2.10"); XCTAssertNil(BrowserParts.none().offered)
        XCTAssertEqual(parts.outdated([peer(1, "2.4.2.10"), peer(2, nil), peer(3, "2.4.2.9")])?.peer.id, 3)
        for version in ["2.4.2.10", "2.4.3", nil] { XCTAssertNil(parts.outdated([peer(1, version)])) }
        _ = parts.openForUpdate([peer(3, "2.4.2.9")]); XCTAssertEqual(opened, ["extensions 7"])
        XCTAssertEqual(parts.answer("status")?["outdated"] as? Bool, false)
    }

    func testOnlyWebPagesAreOpened() {
        var opened: [String] = []
        let bridge = BrowserParts.none(opened: { opened.append($0) }).bridge(WebLink(server: nil))
        XCTAssertTrue(bridge.openURL("https://example.com/a", appPid: 1))
        for refused in ["file:///etc/passwd", "javascript:alert(1)", "chrome://settings", ""] { XCTAssertFalse(bridge.openURL(refused, appPid: 1), refused) }
        XCTAssertEqual(opened, ["https://example.com/a"])
    }
}

final class ToolServiceChannelTests: XCTestCase {
    /// One end of a connection: a request to read, and what was answered.
    private final class Caller: LocalConnection, @unchecked Sendable {
        let peerProcess: Int32? = 42, closed = XCTestExpectation(description: "closed")
        private var request: Data?
        private(set) var answer = Data()
        init(_ words: [String]) throws { request = try WebWire.frame(ToolWire.request(CLIRequest(words: words, agent: "Test"))) }
        func read(most: Int) -> LocalRead { defer { request = nil }; return request.map { .bytes($0) } ?? .ended }
        func write(_ data: Data) -> Bool { answer += data; return true }
        func close() { closed.fulfill() }
    }
    private final class Channel: LocalSocketServer, LocalListener, @unchecked Sendable {
        var refused: ((Int32?) -> Void)?
        private let waiting = DispatchSemaphore(value: 0), callers = Lock(initialState: [Caller]())
        func listen(_ address: String, seconds: Int) throws -> LocalListener { self }
        func call(_ caller: Caller) { callers.withLock { $0.append(caller) }; waiting.signal() }
        func accept() -> LocalConnection? { waiting.wait(); return callers.withLock { $0.isEmpty ? nil : $0.removeFirst() } }
        func close() { waiting.signal() }
    }

    /// An engine that does everything where it is asked.
    private final class AtOnce: EngineLoop {
        var isOnEngine: Bool { true }
        func post(_ work: @escaping () -> Void) { work() }
        func schedule(after: Double, repeating: Double?, tolerance: Double, _ work: @escaping () -> Void) -> Cancellation { Cancellation {} }
    }

    /// Another program has the channel at first.
    private final class Taken: LocalSocketServer, @unchecked Sendable {
        var times = 2, asked = 0
        let channel = Channel()
        func listen(_ address: String, seconds: Int) throws -> LocalListener {
            asked += 1
            if asked <= times { throw BrowserParts.NoChannel.Failure() }
            return channel
        }
    }
    func testAChannelInUseIsAskedForAgainAndSaidOnce() {
        let kept = (AppEngine.loop, AppEngine.clock), loop = VirtualLoop(); defer { (AppEngine.loop, AppEngine.clock) = kept }
        AppEngine.loop = loop; AppEngine.clock = loop
        let server = Taken(); var said = 0
        let service = ToolService(path: "nowhere", history: nil, server: server, log: { _ in said += 1 }) { _, _, _ in }
        service.startWhenFree(again: 3)
        XCTAssertEqual(server.asked, 1); loop.advance(by: 3); XCTAssertEqual(server.asked, 2); loop.advance(by: 3); XCTAssertEqual(server.asked, 3)
        loop.advance(by: 30); XCTAssertEqual(server.asked, 3, "listening: not asked again"); XCTAssertEqual(said, 1)
        service.stop()
    }

    /// Who called and what came of it is on record, someone of another user turned away too.
    func testEveryCallIsAnsweredAndRecordedWithItsProcess() throws {
        let kept = AppEngine.loop, history = FileManager.default.temporaryDirectory.appendingPathComponent("ds-tool-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        AppEngine.loop = AtOnce(); defer { AppEngine.loop = kept; try? FileManager.default.removeItem(at: history) }
        var said = 0
        let channel = Channel(), caller = try Caller(["keys"])
        let service = ToolService(path: "nowhere", history: history, server: channel, log: { _ in said += 1 }) { request, _, done in done(CLIReply(lines: request.words)) }
        try service.start()
        channel.call(caller)
        wait(for: [caller.closed], timeout: 5)
        var decoder = WebWire.Decoder()
        let answer = try WebWire.object(try XCTUnwrap(try decoder.append(caller.answer).first))
        XCTAssertEqual(answer["ok"] as? Bool, true); XCTAssertEqual(answer["v"] as? Int, ToolWire.version)
        channel.refused?(9); XCTAssertEqual(said, 1)
        service.stop()
        // The record is written after the answer: asked for again until it is there.
        var calls: [[String: Any]] = []
        for _ in 0..<200 where calls.count < 2 {
            service.flush()
            calls = ((try? String(contentsOf: ToolCalls.file(in: history), encoding: .utf8)) ?? "").split(separator: "\n")
                .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            if calls.count < 2 { Thread.sleep(forTimeInterval: 0.01) }
        }
        XCTAssertEqual(Set(calls.compactMap { $0["code"] as? String }), ["OK", "PEER_REFUSED"])
        XCTAssertEqual(Set(calls.compactMap { $0["peerPid"] as? Int }), [42, 9])
    }
}

/// A reader of windows that finds none.
final class AXSourceless: PickSourcing {
    var onRefresh: (PickSnapshot) -> Void = { _ in }, onFrontChanged: (ProcessID) -> Void = { _ in }
    var watched: [ProcessID?] = []
    func checkPickable(_ pid: ProcessID, _ done: @escaping (Bool) -> Void) { done(false) }
    func watchFront(_ pid: ProcessID?) { watched.append(pid) }
    func open(pid: ProcessID, bundle: String?, screens: [CGRect], _ done: @escaping (PickSnapshot?) -> Void) { done(nil) }
    func refresh(screens: [CGRect]?, _ done: @escaping (PickSnapshot?) -> Void) { done(nil) }
    func close() {}
    func activate(_ identity: Int, _ done: @escaping (PickOutcome) -> Void) {}
    func performAction(_ proof: Announced, _ action: PickElement.Action, identity: Int, _ done: @escaping (PickOutcome) -> Void) {}
    func enterText(_ proof: Announced, _ text: String, mode: PickTextMode, identity: Int, _ done: @escaping (PickOutcome) -> Void) {}
    func showMenu(_ identity: Int, _ done: @escaping (PickOutcome, PickSnapshot?) -> Void) {}
    func leaveMenu(_ done: @escaping (PickSnapshot?) -> Void) { done(nil) }
    func scrollPosition(_ identity: Int, _ done: @escaping (PickScroll?) -> Void) { done(nil) }
    func probe(_ identity: Int, _ done: @escaping (PickRect?) -> Void) { done(nil) }
    func probeResult(_ identity: Int, _ done: @escaping (PickProbe) -> Void) {}
    func readText(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int)?) -> Void) { done(nil) }
    func prepare(pid: ProcessID, _ done: @escaping (PickPrepareResult) -> Void) {}
    func readTextWithScroll(pid: ProcessID, screens: [CGRect], _ done: @escaping (([CLIPickTextLine], Int, Double?)?) -> Void) { done(nil) }
}

final class AgentPickingWiringTests: XCTestCase {
    /// The person's picking and the Agent's get the system's parts, and what the system tells reaches both.
    func testTheSystemsPartsReachThePersonsPickingAndTheAgents() {
        let rig = PadRig(), place = PickWebActivation.place; defer { PickWebActivation.place = place; rig.close() }
        let service = AgentPickService(), hand = WebControl(link: WebLink(server: nil))
        let still = AgentStillnessGuard(environment: .init(observe: { _ in {} }, now: { 0 }, every: { _, _ in {} }, emit: { _ in }, log: { _ in }, isAgentActive: { false }))
        service.stillnessGuard = still; service.log = { _ in }; hand.log = { _ in }
        var sources: [AXSourceless] = [], clicks: [CGPoint] = [], open = true, released = 0, cues = 0
        var front: ((AgentPickService.AppRef?) -> Void)?, person: (() -> Void)?, locked: (() -> Void)?
        hand.cue = { _, _ in cues += 1 }
        let parts = PickParts(
            apps: .init(front: { (5, "editor", "Editor") }, running: { [(5, "editor", "Editor")] }, activate: { _, _ in true }, activateHarder: .absent(because: "a test"),
                        onFront: { front = $0; return 0 }, onQuit: { _ in nil }, owner: { _ in nil }),
            input: .init(click: { clicks.append($0) }, scroll: { _, _, _ in }, escape: {}, drag: .none, chord: { _ in }, type: { _ in }, paste: { _, _, done in done() },
                         copy: { _ in true }, clipboard: { CLIPickClipboard(text: "x") }, release: { released += 1 }, held: { ["shift"] }, onPerson: { person = $0; return [] }),
            source: { sources.append(AXSourceless()); return sources.last! }, isBrowser: { _ in { $0 == "browser" } }, marks: { nil }, speech: { NoAgentSpeech() },
            scrollSettles: 0.3, screen: .init(frames: { [CGRect(x: 0, y: 0, width: 9, height: 9)] }, open: { open }, onLock: { locked = $0; return 0 }))
        let picking = AgentPicking(parts, browsers: .none(), service: service, hand: hand, session: rig.pad)
        withExtendedLifetime(picking) {
            XCTAssertEqual(sources.count, 2, "the person's reader and the Agent's have their own sessions")
            hand.realClick(CGPoint(x: 3, y: 4)); XCTAssertEqual(clicks, [CGPoint(x: 3, y: 4)])
            XCTAssertEqual(service.lastObservedFront?.pid, 5); XCTAssertEqual(hand.frontmost()?.bundle, "editor")
            XCTAssertTrue(service.isBrowser("browser")); XCTAssertTrue(hand.pick.isBrowser("browser")); XCTAssertEqual(service.timing.scrollSettleDelay, 0.3)
            XCTAssertEqual(service.heldInputs(), ["shift"]); service.releaseHeldInput(); XCTAssertEqual(released, 1)

            person?(); XCTAssertNotNil(service.person.lastInput)
            front?((6, "mail", "Mail")); XCTAssertEqual(sources[0].watched.last, 6)
            open = false; locked?(); XCTAssertTrue(service.screenLocked()); XCTAssertTrue(service.lockSeen)

            // Haptics switched on after the start are felt, and off are not.
            let live = Configuration.live; defer { Configuration.live = live }
            Configuration.live.haptics.enabled = false; hand.cue(.wall, 0); XCTAssertEqual(cues, 0)
            Configuration.live.haptics.enabled = true; hand.cue(.wall, 0); XCTAssertEqual(cues, 1)
        }
    }
}
