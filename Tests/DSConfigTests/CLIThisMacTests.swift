import XCTest
@testable import DSConfig

/// AC-COVER B8: two-Mac handoff (`dsctl handoff …`), this Mac's microphones and fallback, the browser extension, the
/// hand-back list, the return guard and the texts the type-slash and type-at actions type.
final class CLIThisMacTests: XCTestCase {
    static let chrome = "com.google.Chrome", game = "com.example.game"

    /// The App's side: handoff, the microphone lock and the extension's link, as fakes that record what they were asked.
    final class Host: CLIHost, CLIHandoffService, CLIMicrophoneService, CLIWebService {
        let lab: CLILab
        var handoff = CLIHandoffState(on: true, edge: "right", host: "", addresses: ["192.168.1.10"], version: 4)
        /// What `displays(reaching:)` answers.
        var reaching = (reaching: 1, all: 1)
        var refuse = false
        var set: [(edge: String?, host: String?)] = []
        var reconnects = 0
        var mics = CLIMicrophones(devices: [
            CLIMicrophone(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"),
            CLIMicrophone(uid: "com.lunar13737.ds-control.audio.microphone", name: "DualSense Wireless Controller", controller: true),
            CLIMicrophone(uid: "usb-1", name: "USB Audio Mic"), CLIMicrophone(uid: "usb-2", name: "USB Audio Interface"),
        ], current: "com.lunar13737.ds-control.audio.microphone")
        var fallbacks: [String?] = []
        var web = CLIWebState(connected: [], browsers: [("Google Chrome", true)], folder: "/Applications/DS Control.app/Contents/Resources/web")
        var front: (app: String, given: Bool)?

        init(_ lab: CLILab) { self.lab = lab }
        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime {
            var r = lab.runtime
            if let front { r.frontApp = front.app; r.handedBack = front.given }
            return r
        }
        var canWrite: Bool { lab.canWrite }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }

        var handoffState: CLIHandoffState { handoff }
        func displays(reaching edge: String) -> (reaching: Int, all: Int) { reaching }
        func setHandoff(edge: String?, host: String?) -> Bool {
            guard !refuse else { return false }
            set.append((edge, host))
            if let edge { handoff.edge = edge }
            if let host { handoff.host = host }
            return true
        }
        func setComputers(_ computers: [HopComputer]) -> Bool {
            guard !refuse else { return false }
            let before = handoff.computers
            handoff.computers = HopComputer.arrange(computers).map { c in .init(c, shown: c.name ?? before.first { $0.computer.key == c.key }!.shown, linked: true, here: c.isOwn) }
            return true
        }
        func reconnectHandoff() -> Bool { reconnects += 1; return handoff.on }

        var microphones: CLIMicrophones { mics }
        func setMicFallback(_ uid: String?) { fallbacks.append(uid); mics.fallback = uid }

        var webState: CLIWebState { web }

        @discardableResult
        func dsctl(_ line: String) -> CLIReply {
            let engine = CLIEngine(host: self)
            engine.humanOnly = lab.humanOnly
            engine.now = { [unowned self] in lab.clock }
            var reply: CLIReply?
            engine.run(CLIRequest(words: try! CLIWords.split(line))) { reply = $0 }
            lab.clock += 2
            return reply!
        }
    }

    /// The shipped configuration, Chrome with a Profile of its own and one app on the hand-back list.
    func lab(handBack: String = "\"com.example.game\":true") throws -> CLILab {
        CLILab(try Configuration.validated(Data(("{\"schemaVersion\":1,\"apps\":{\"com.google.Chrome\":{\"base\":{\"circle\":\"copy\"}}},"
                                                  + "\"handBack\":{" + handBack + "}}").utf8)))
    }

    // MARK: Without the App

    func testOnlyTheAppKnowsThisMac() throws {
        let lab = try lab(), before = lab.current.version
        for line in ["handoff", "handoff edge left", "handoff host 10.0.0.2", "handoff reconnect", "microphones", "web", "set mic-fallback none"] {
            let reply = lab.dsctl(line)
            XCTAssertEqual(reply.code, "NEEDS_APP", "\(line): \(reply.text)")
            XCTAssertTrue(reply.text.contains("open DS Control"), reply.text)
        }
        // Written wrong is said even without it.
        XCTAssertEqual(lab.dsctl("handoff edge diagonal").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("handoff host a/b").code, "BAD_VALUE")
        XCTAssertEqual(lab.writes, 0)
        XCTAssertEqual(lab.current.version, before)
    }

    // MARK: Handoff

    func testTurningHandoffOnIsTheUsers() throws {
        let host = Host(try lab())
        for line in ["handoff on", "handoff off", "handoff enable", "handoff disable", "handoff passphrase hunter22", "set handoff-passphrase x"] {
            XCTAssertEqual(host.dsctl(line).code, "HUMAN_ONLY", line)
        }
        XCTAssertTrue(host.set.isEmpty)
        host.handoff.on = false
        let off = host.dsctl("handoff")
        XCTAssertEqual(off.code, "OK")
        XCTAssertTrue(off.lines[0].contains("off"), off.text)
        XCTAssertTrue(off.text.contains("This computer: 192.168.1.10"), off.text)
        XCTAssertTrue(off.text.contains("the user types a passphrase"), off.text)
        XCTAssertTrue(off.text.contains("dsctl handoff host"), off.text)
        XCTAssertFalse(off.text.contains("Switch:"), "nothing goes over while it is off")
        XCTAssertEqual(off.data["on"] as? Bool, false)
        host.handoff.addresses = []
        XCTAssertTrue(host.dsctl("handoff").text.contains("no network address"))
    }

    func testHandoffSaysHowItStandsAndWhatToDoNext() throws {
        let host = Host(try lab())
        host.handoff.peer = "Studio"
        var reply = host.dsctl("handoff")
        XCTAssertEqual(reply.lines[0], "Hop: on")
        XCTAssertTrue(reply.text.contains("Other computer: found on the network"), reply.text)
        XCTAssertTrue(reply.text.contains("Linked with “Studio”"), reply.text)
        XCTAssertTrue(reply.text.contains("The controller is here"), reply.text)
        XCTAssertTrue(reply.text.contains("Passphrase: set."), reply.text)
        XCTAssertTrue(reply.text.contains("dsctl handoff reconnect"), reply.text)
        XCTAssertEqual(reply.data["peer"] as? String, "Studio")

        host.handoff.target = "remote"; host.handoff.controllerLink = "bluetooth"
        XCTAssertTrue(host.dsctl("handoff").text.contains("The controller (Bluetooth) is driving “Studio” now"))
        host.handoff.target = "controlled"; host.handoff.controllerLink = "usb"
        XCTAssertTrue(host.dsctl("handoff").text.contains("“Studio” is driving this computer now (USB)"))

        host.handoff.peer = nil; host.handoff.host = "mini.local"; host.handoff.peerVersion = 3
        reply = host.dsctl("handoff")
        XCTAssertTrue(reply.text.contains("Other computer: mini.local"), reply.text)
        XCTAssertTrue(reply.text.contains("there 3, here 4"), reply.text)
        XCTAssertTrue(reply.text.contains("install the same DS Control"), reply.text)

        host.handoff.peerVersion = nil
        for problem in ["passphrase", "refused", "unreachable", "denied", "cipher"] {
            host.handoff.problem = problem
            reply = host.dsctl("handoff")
            let at = try XCTUnwrap(reply.lines.firstIndex { $0.hasPrefix("Not linked") }, "\(problem): \(reply.text)")
            XCTAssertTrue(reply.lines[at + 1].contains("Next:"), "\(problem): each reason has a next step")
            XCTAssertEqual(reply.data["problem"] as? String, problem)
        }
        host.handoff.problem = "something-new"
        XCTAssertTrue(host.dsctl("handoff").text.contains("looking on the network"), "a reason it does not know is still looking")
        host.handoff.problem = nil; host.handoff.listening = false
        reply = host.dsctl("handoff")
        XCTAssertTrue(reply.text.contains("looking on the network"), reply.text)
        XCTAssertTrue(reply.text.contains("port is not ready"), reply.text)
    }

    func testHandoffListsEveryWayOver() throws {
        let host = Host(try lab())
        // Shipped: hop (formerly other-mac) on the L1 layer, no edge.
        host.handoff.edge = "none"
        var reply = host.dsctl("handoff")
        XCTAssertTrue(reply.text.contains("Switch: the action hop (hold l1 then triangle)"), reply.text)
        XCTAssertEqual(host.dsctl("bind l1+cross action other-mac").code, "OK", "the old spelling still reads")
        reply = host.dsctl("handoff")
        let ways = try XCTUnwrap(reply.lines.first { $0.hasPrefix("Switch:") })
        XCTAssertTrue(ways.contains("hold l1 then triangle, "), "every place: \(ways)")
        XCTAssertFalse(ways.contains("edge"), ways)
        XCTAssertEqual((reply.data["switches"] as? [String])?.count, 1)

        host.handoff.edge = "right"
        reply = host.dsctl("handoff")
        XCTAssertTrue(reply.text.contains("Switch: push the cursor through the right edge · the action hop ("), reply.text)
        XCTAssertFalse(reply.text.contains("displays reach"), "one display: nothing to say")
        XCTAssertEqual((reply.data["switches"] as? [String])?.count, 2)
        host.reaching = (1, 2)
        XCTAssertTrue(host.dsctl("handoff").text.contains("Only 1 of 2 displays reach the right edge"))
        host.reaching = (2, 2)
        XCTAssertFalse(host.dsctl("handoff").text.contains("displays reach"), "all reach it")

        host.handoff.edge = "none"
        XCTAssertEqual(host.dsctl("unbind hold l1 then triangle").code, "OK")
        XCTAssertEqual(host.dsctl("unbind l1+cross").code, "OK")
        reply = host.dsctl("handoff")
        XCTAssertTrue(reply.text.contains("Switch: nothing yet"), reply.text)
    }

    func testTheEdgeIsCheckedChangedAndPutBack() throws {
        let host = Host(try lab()), before = host.lab.current.version
        var reply = host.dsctl("handoff edge left --check")
        XCTAssertEqual(reply.code, "CHECKED", reply.text)
        XCTAssertTrue(reply.text.contains("push through the left edge to send the controller to the other computer (was: right)"), reply.text)
        XCTAssertTrue(reply.text.contains("On the other computer, use the facing edge: dsctl handoff edge right"), reply.text)
        XCTAssertTrue(host.set.isEmpty, "--check changes nothing")
        XCTAssertEqual(host.dsctl("handoff edge RIGHT").code, "UNCHANGED")
        XCTAssertEqual(host.dsctl("handoff edge diagonal").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("handoff edge").code, "USAGE")

        host.reaching = (1, 3)
        reply = host.dsctl("handoff edge top")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines[0], "Changed on this computer (not in the configuration's versions):")
        XCTAssertTrue(reply.text.contains("Only 1 of 3 displays reach the top edge"), reply.text)
        XCTAssertTrue(reply.text.contains("dsctl handoff edge bottom"), reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl handoff edge right")
        XCTAssertEqual(host.set.map(\.edge), ["top"])
        XCTAssertEqual(host.set.map(\.host), [nil], "the address is left as it is")
        XCTAssertEqual(host.lab.current.version, before, "this Mac's side is not in the configuration")
        XCTAssertEqual(host.lab.writes, 0)

        reply = host.dsctl("handoff edge none")
        XCTAssertTrue(reply.text.contains("the screen edge no longer switches (was: top)"), reply.text)
        XCTAssertFalse(reply.text.contains("facing edge"), reply.text)

        host.handoff.on = false
        reply = host.dsctl("handoff edge left")
        XCTAssertEqual(reply.code, "OK")
        XCTAssertTrue(reply.text.contains("kept for then"), reply.text)

        host.refuse = true
        XCTAssertEqual(host.dsctl("handoff edge right").code, "NOT_SAVED")
        XCTAssertEqual(host.handoff.edge, "left")
    }

    func testTheOtherMacsAddress() throws {
        let host = Host(try lab())
        var reply = host.dsctl("handoff host 192.168.1.10")
        XCTAssertEqual(reply.code, "BAD_VALUE")
        XCTAssertTrue(reply.text.contains("this computer's own address"), reply.text)
        for bad in ["a/b", "'two words'", String(repeating: "a", count: 254)] { XCTAssertEqual(host.dsctl("handoff host " + bad).code, "BAD_VALUE", bad) }
        XCTAssertEqual(host.dsctl("handoff host auto").code, "UNCHANGED", "it is found on the network already")
        XCTAssertTrue(host.set.isEmpty)

        XCTAssertEqual(host.dsctl("handoff host mini.local --check").code, "CHECKED")
        XCTAssertTrue(host.set.isEmpty)
        reply = host.dsctl("handoff host mini.local")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.text.contains("the other computers' addresses: auto (found on the network) → mini.local"), reply.text)
        XCTAssertTrue(reply.text.contains("looking on the network"), "how it stands right after: \(reply.text)")
        XCTAssertTrue(reply.text.contains("On the other computer: dsctl handoff host 192.168.1.10"), reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl handoff host auto")
        XCTAssertEqual(host.set.map(\.host), ["mini.local"])
        XCTAssertEqual(host.set.map(\.edge), [nil], "the edge is left as it is")

        reply = host.dsctl("handoff host AUTO")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl handoff host mini.local")
        XCTAssertEqual(host.handoff.host, "")
        XCTAssertFalse(reply.text.contains("On the other computer:"), "nothing to give the other Mac for auto")
    }

    /// HOP-MANY: several addresses at once, each with how it stands.
    func testSeveralComputers() throws {
        let host = Host(try lab())
        XCTAssertEqual(host.dsctl("handoff host 10.0.0.2 192.168.1.10").code, "BAD_VALUE", "one of them is this computer")
        XCTAssertEqual(host.dsctl("handoff host 10.0.0.2 auto").code, "BAD_VALUE")
        var reply = host.dsctl("handoff host 10.0.0.2 mini.local 10.0.0.2")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(host.handoff.host, "10.0.0.2,mini.local")
        reply = host.dsctl("handoff host 10.0.0.2")
        XCTAssertEqual(reply.lines.last, "Undo: dsctl handoff host 10.0.0.2 mini.local")

        host.handoff.host = "10.0.0.2,mini.local"; host.handoff.peer = "Mini"; host.handoff.peers = ["Mini", "Tower"]
        host.handoff.hosts = [.init(address: "10.0.0.2", problem: "refused"), .init(address: "mini.local", peer: "Mini")]
        reply = host.dsctl("handoff")
        XCTAssertTrue(reply.text.contains("Other computer: 10.0.0.2 mini.local"), reply.text)
        XCTAssertTrue(reply.text.contains("mini.local: Linked with “Mini”"), reply.text)
        XCTAssertTrue(reply.text.contains("  10.0.0.2: "), reply.text)
        XCTAssertTrue(reply.text.contains("Linked with “Mini, Tower”"), reply.text)
        XCTAssertEqual(reply.data["peers"] as? [String], ["Mini", "Tower"])
    }

    func testAComputersNameSymbolAndPlace() throws {
        let host = Host(try lab())
        XCTAssertEqual(host.dsctl("handoff computer Mini --name Studio").code, "NOT_FOUND")
        let all = HopComputer.arrange([.init(key: ""), .init(key: "10.0.0.2"), .init(key: "10.0.0.3")])
        host.handoff.computers = zip(all, ["MacBook", "Mini", "Tower"]).map { .init($0, shown: $1, linked: $1 != "Tower", here: $0.isOwn) }
        var reply = host.dsctl("handoff")
        XCTAssertTrue(reply.lines.contains { $0.contains("up-right") && $0.contains("‹laptop› Mini") && $0.contains("10.0.0.2") }, reply.text)
        XCTAssertTrue(reply.lines.contains { $0.contains("Tower") && $0.contains("not connected") }, reply.text)
        XCTAssertEqual(host.dsctl("handoff computer Mini").code, "USAGE")
        XCTAssertEqual(host.dsctl("handoff computer Mini --place left").code, "BAD_VALUE", "six places have no straight left")
        XCTAssertEqual(host.dsctl("handoff computer Mini --place up-right").code, "UNCHANGED")
        reply = host.dsctl("handoff computer Mini --name Studio --symbol server --place down-right")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.text.contains("traded with “Tower”"), reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl handoff computer 10.0.0.2 --name auto --symbol laptop --place up-right")
        XCTAssertEqual(host.handoff.computers.map(\.computer.key), ["", "10.0.0.3", "10.0.0.2"], "the round is clockwise")
        XCTAssertEqual(host.dsctl("handoff computer this --name Desk --check").code, "CHECKED")
    }

    func testReconnectNeedsAPassphrase() throws {
        let host = Host(try lab())
        XCTAssertEqual(host.dsctl("handoff reconnect").code, "OK")
        XCTAssertEqual(host.reconnects, 1)
        host.handoff.on = false
        let reply = host.dsctl("handoff reconnect")
        XCTAssertEqual(reply.code, "NOT_ON")
        XCTAssertTrue(reply.text.contains("the user types a passphrase"), reply.text)
        XCTAssertEqual(host.reconnects, 1, "off: not asked")
    }

    // MARK: Microphones

    func testMicrophonesAndTheirMarks() throws {
        let host = Host(try lab())
        var reply = host.dsctl("microphones")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines[0], "Microphones (4) — the system input now: DualSense Wireless Controller")
        let row = try XCTUnwrap(reply.lines.first { $0.contains("DualSense Wireless Controller") && $0.hasPrefix("  ") })
        XCTAssertTrue(row.contains("the controller's · system input"), row)
        XCTAssertTrue(reply.text.contains(host.lab.current.dictation.micLock ? "Microphone lock: on" : "Microphone lock: off"), reply.text)
        XCTAssertTrue(reply.text.contains("Fallback: none"), reply.text)
        XCTAssertEqual((reply.data["devices"] as? [[String: Any]])?.count, 4)

        host.mics.fallback = "usb-1"; host.mics.stuckSeconds = 12
        reply = host.dsctl("microphones")
        XCTAssertTrue(reply.text.contains("Fallback: USB Audio Mic"), reply.text)
        XCTAssertTrue(try XCTUnwrap(reply.lines.first { $0.contains("USB Audio Mic") && $0.hasPrefix("  ") }).contains("fallback"))
        XCTAssertTrue(reply.text.contains("has not answered for 12 s"), reply.text)
        host.mics.fallback = "gone"
        XCTAssertTrue(host.dsctl("microphones").text.contains("a microphone not connected now (gone)"))
        host.mics.loaded = false
        XCTAssertTrue(host.dsctl("microphones").text.contains("has not listed the microphones yet"))
    }

    func testTheFallbackMicrophone() throws {
        let host = Host(try lab()), before = host.lab.current.version
        var reply = host.dsctl("set mic-fallback macbook pro MICROPHONE")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.text.contains("the fallback microphone: none → MacBook Pro Microphone"), reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl set mic-fallback none")
        XCTAssertEqual(host.fallbacks, ["BuiltInMicrophoneDevice"])
        XCTAssertEqual(host.dsctl("set mic-fallback BuiltInMicrophoneDevice").code, "UNCHANGED", "by its id")

        reply = host.dsctl("set mic-fallback usb")
        XCTAssertEqual(reply.code, "SEVERAL")
        XCTAssertTrue(reply.text.contains("USB Audio Mic") && reply.text.contains("USB Audio Interface"), reply.text)
        XCTAssertFalse(reply.text.contains("MacBook"), "only the ones it could be")
        reply = host.dsctl("set mic-fallback zoom")
        XCTAssertEqual(reply.code, "NO_DEVICE")
        XCTAssertTrue(reply.text.contains("MacBook Pro Microphone") && reply.text.contains("dsctl microphones"), reply.text)
        reply = host.dsctl("set mic-fallback dualsense")
        XCTAssertEqual(reply.code, "BAD_VALUE")
        XCTAssertTrue(reply.text.contains("the controller's own microphone"), reply.text)
        XCTAssertEqual(host.dsctl("set mic-fallback").code, "USAGE")

        XCTAssertEqual(host.dsctl("set mic-fallback audio mic --check").code, "CHECKED")
        XCTAssertEqual(host.fallbacks.count, 1, "--check changes nothing")
        reply = host.dsctl("set mic-fallback 'audio mic'")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines.last, "Undo: dsctl set mic-fallback 'MacBook Pro Microphone'")
        XCTAssertEqual(host.fallbacks.last, "usb-1")

        reply = host.dsctl("set mic-fallback none")
        XCTAssertTrue(reply.text.contains("USB Audio Mic → none"), reply.text)
        XCTAssertEqual(host.fallbacks.last, .some(nil))
        XCTAssertEqual(host.lab.current.version, before, "this Mac's own: not a configuration version")

        XCTAssertEqual(host.dsctl("set mic-lock off").code, "OK")
        reply = host.dsctl("set mic-fallback usb-2 --check")
        XCTAssertTrue(reply.text.contains("The microphone lock is off"), reply.text)
        XCTAssertFalse(host.dsctl("set mic-fallback none --check").text.contains("lock is off"), "none needs no lock")
    }

    // MARK: Browser extension

    func testTheBrowserExtension() throws {
        let host = Host(try lab())
        var reply = host.dsctl("web")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(reply.lines[0], "Browser extension: not connected")
        XCTAssertTrue(reply.text.contains("Installing it is the user's"), reply.text)
        XCTAssertTrue(reply.text.contains("dsctl human-only browser-extension"), reply.text)
        XCTAssertTrue(reply.text.contains("Selection colour: " + host.lab.current.appearance.web), reply.text)
        XCTAssertFalse(reply.text.contains("folder is missing"), reply.text)
        host.web.folder = nil
        XCTAssertTrue(host.dsctl("web").text.contains("folder is missing"))

        host.web = CLIWebState(connected: [("Google Chrome", "1.2.0")], browsers: [("Google Chrome", true), ("Arc", false)], folder: nil)
        reply = host.dsctl("web")
        XCTAssertEqual(reply.lines[0], "Browser extension: connected in Google Chrome (version 1.2.0)")
        XCTAssertTrue(reply.text.contains("Browsers it works in here: Google Chrome · Arc (not ready)"), reply.text)
        XCTAssertTrue(reply.text.contains("the user restarts DS Control"), reply.text)
        // The shipped gesture opens it.
        let pick = try XCTUnwrap(reply.lines.first { $0.hasPrefix("Reach:") })
        XCTAssertFalse(pick.contains("nothing opens it"), pick)
        XCTAssertEqual(reply.data["pick"] as? [String], CLIKeys.uses(.system_webHints, in: host.lab.current).map(\.phrase))
        XCTAssertFalse(reply.text.contains("Installing it"), "connected: nothing to install")
        XCTAssertEqual((reply.data["connected"] as? [[String: Any]])?.first?["version"] as? String, "1.2.0")

        host.web = CLIWebState(connected: [], browsers: [], folder: nil)
        reply = host.dsctl("web")
        XCTAssertTrue(reply.text.contains("No Chrome"), reply.text)
        XCTAssertFalse(reply.text.contains("Installing it"), "nothing to install it in")
    }

    // MARK: Hand-back

    func testTheHandBackList() throws {
        let host = Host(try lab())
        var reply = host.dsctl("hand-back")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.text.contains("give — it gets the controller while in front"), reply.text)
        XCTAssertTrue(reply.text.contains("Other apps get it when: Steam is in front · "), reply.text)
        XCTAssertFalse(reply.text.contains("Now:"), "no front app known")
        XCTAssertEqual((reply.data["apps"] as? [String: Bool])?[Self.game], true)

        host.front = (Self.game, true)
        XCTAssertTrue(host.dsctl("hand-back").text.contains("is in front and has the controller"))
        host.front = (Self.chrome, false)
        XCTAssertTrue(host.dsctl("hand-back").text.contains("DS Control has the controller"))

        XCTAssertEqual(host.dsctl("set hand-back-steam off").code, "OK")
        XCTAssertEqual(host.dsctl("set hand-back-game-category off").code, "OK")
        reply = host.dsctl("hand-back")
        XCTAssertTrue(reply.text.contains("Off: hand-back-steam, hand-back-game-category"), reply.text)
        XCTAssertFalse(reply.text.contains("Steam is in front"), reply.text)
        XCTAssertEqual(host.dsctl("set hand-back-steam-path off").code, "OK")
        XCTAssertTrue(host.dsctl("hand-back").text.contains("Other apps: never"))
    }

    func testHandingBackOneApp() throws {
        let lab = try lab()
        var reply = lab.dsctl("hand-back set com.google.Chrome keep --check")
        XCTAssertEqual(reply.code, "CHECKED", reply.text)
        XCTAssertTrue(reply.text.contains("Global  hand back "), reply.text)
        XCTAssertTrue(reply.text.contains(": auto (the rules decide) → keep"), reply.text)
        reply = lab.dsctl("hand-back set com.google.Chrome keep")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(lab.current.handBack[Self.chrome], false)
        XCTAssertTrue(reply.text.contains("Undo: dsctl undo"), reply.text)
        XCTAssertTrue(lab.dsctl("hand-back").text.contains("keep — DS Control keeps it"))
        XCTAssertEqual(lab.dsctl("hand-back set com.google.Chrome keep").code, "UNCHANGED")
        XCTAssertTrue(lab.dsctl("hand-back set com.google.Chrome give").text.contains(": keep → give"))
        XCTAssertEqual(lab.current.handBack[Self.chrome], true)
        reply = lab.dsctl("hand-back set com.example.game AUTO")
        XCTAssertTrue(reply.text.contains(": give → auto (the rules decide)"), reply.text)
        XCTAssertNil(lab.current.handBack[Self.game])
        let undo = try XCTUnwrap(reply.lines.last?.components(separatedBy: "Undo: dsctl ").last)
        XCTAssertEqual(lab.dsctl(undo).code, "OK", undo)
        XCTAssertEqual(lab.current.handBack[Self.game], true)

        XCTAssertEqual(lab.dsctl("hand-back set global give").code, "BAD_APP")
        XCTAssertEqual(lab.dsctl("hand-back set com.lunar13737.ds-control give").code, "BAD_APP")
        XCTAssertEqual(lab.dsctl("hand-back set com.google.Chrome maybe").code, "BAD_VALUE")
        XCTAssertEqual(lab.dsctl("hand-back set com.google.Chrome").code, "USAGE")
    }

    func testTheHandBackListHoldsSixtyFour() throws {
        let many = (1...63).map { "\"com.example.app\($0)\":false" }.joined(separator: ",")
        let lab = try lab(handBack: "\"com.example.game\":true," + many)
        XCTAssertEqual(lab.current.handBack.count, 64)
        let reply = lab.dsctl("hand-back set com.google.Chrome give")
        XCTAssertEqual(reply.code, "FULL", reply.text)
        XCTAssertTrue(reply.text.contains("hand-back set <app> auto"), reply.text)
        XCTAssertEqual(lab.dsctl("hand-back set com.example.app1 give").code, "OK", "one on the list changes")
        XCTAssertEqual(lab.dsctl("hand-back set com.example.app1 auto").code, "OK")
        XCTAssertEqual(lab.dsctl("hand-back set com.google.Chrome give").code, "OK", "room again")
    }

    // MARK: Return guard, slash and at

    func testTheReturnGuard() throws {
        let lab = try lab()
        var reply = lab.dsctl("set return-guard keys cmd+return --check")
        XCTAssertEqual(reply.code, "CHECKED", reply.text)
        XCTAssertTrue(reply.text.contains("Global  return-guard: return → keys cmd+return"), reply.text)
        XCTAssertEqual(lab.dsctl("set return-guard keys cmd+return").code, "OK")
        guard case .binding(let n) = lab.current.returnGuard else { return XCTFail("\(lab.current.returnGuard)") }
        XCTAssertNotNil(lab.current.macros["binding:\(n)"])
        XCTAssertTrue(lab.dsctl("settings controller").text.contains("keys cmd+return"))

        // Other keys: the old shortcut, now unused, goes with it.
        XCTAssertEqual(lab.dsctl("set return-guard keys cmd+shift+return").code, "OK")
        XCTAssertNil(lab.current.macros["binding:\(n)"])
        guard case .binding(let m) = lab.current.returnGuard else { return XCTFail("\(lab.current.returnGuard)") }
        XCTAssertEqual(lab.dsctl("set return-guard default").code, "OK")
        XCTAssertEqual(lab.current.returnGuard, .return)
        XCTAssertNil(lab.current.macros["binding:\(m)"])

        XCTAssertEqual(lab.dsctl("set return-guard action new-line").code, "OK")
        XCTAssertEqual(lab.current.returnGuard, .shift_return)
        XCTAssertEqual(lab.dsctl("set return-guard action new-line").code, "UNCHANGED")
        XCTAssertEqual(lab.dsctl("macro add keys cmd+shift+return --name send").code, "OK")
        XCTAssertEqual(lab.dsctl("set return-guard macro send").code, "OK")
        XCTAssertEqual(lab.current.returnGuard.rawValue, "user:send")

        for refused in ["action dictation-hold", "type hi", "open Safari", "wheel main"] {
            reply = lab.dsctl("set return-guard " + refused)
            XCTAssertEqual(reply.code, "BAD_VALUE", "\(refused): \(reply.text)")
            XCTAssertTrue(reply.text.contains("Return Safety sends keys"), reply.text)
        }
        XCTAssertEqual(lab.dsctl("set return-guard").code, "USAGE")
    }

    /// The user reads the key in their input method and tells their Agent, which sets it here.
    func testTheVoiceKeys() throws {
        let lab = try lab(), windows = KeyCatalog.System.current == .win, other: KeyCatalog.System = windows ? .mac : .win
        let toggle = lab.current.macros["dictation_toggle"]!, away = lab.current.macros["dictation_toggle"]!.keys(on: other)
        let reply = lab.dsctl("set dictation-hold-key right-alt")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertTrue(reply.text.contains("dictation-hold-key: \(windows ? "auto → rightalt" : "fn → rightoption")"), reply.text)
        XCTAssertEqual(lab.current.macros["dictation"]?.keys(), [Key(name: "AltRight")!])
        XCTAssertEqual(lab.current.macros["dictation"]?.mode, .hold)
        XCTAssertEqual(lab.current.macros["dictation_toggle"], toggle, "the other one stays")
        XCTAssertTrue(lab.dsctl("settings microphone").text.contains(windows ? "rightalt" : "rightoption"))

        XCTAssertEqual(lab.dsctl("set dictation-toggle-key \(windows ? "win" : "cmd")+f5").code, "OK")
        XCTAssertEqual(lab.current.macros["dictation_toggle"]?.keys(), [windows ? .systemLeft : .primaryLeft, Key(name: "F5")!])
        XCTAssertEqual(lab.current.macros["dictation_toggle"]?.keys(on: other), away, "the other system's keys stay")

        XCTAssertEqual(lab.dsctl("set dictation-hold-key ctrl+f5").code, "BAD_VALUE", "one key is held")
        XCTAssertEqual(lab.dsctl("set dictation-toggle-key nokey").code, "NO_KEY")
        for name in ["hold", "toggle"] { XCTAssertEqual(lab.dsctl("set dictation-\(name)-key default").code, "OK") }
        XCTAssertEqual(lab.current.macros["dictation"]?.keys(on: .mac), Configuration.shipped.macros["dictation"]?.keys(on: .mac))
        XCTAssertEqual(lab.current.macros["dictation_toggle"], Configuration.shipped.macros["dictation_toggle"])
    }

    func testAnAppsOwnReturnGuard() throws {
        let lab = try lab()
        var reply = lab.dsctl("set return-guard action new-line --app com.google.Chrome --check")
        XCTAssertTrue(reply.text.contains("  return-guard: return (from Global) → new-line"), reply.text)
        XCTAssertEqual(lab.dsctl("set return-guard action new-line --app com.google.Chrome").code, "OK")
        XCTAssertEqual(lab.current.effective(for: Self.chrome).returnGuard, .shift_return)
        XCTAssertEqual(lab.current.returnGuard, .return, "Global's stays")
        XCTAssertTrue(lab.dsctl("settings controller --app com.google.Chrome").text.contains("new-line"))
        // An app with no Profile yet gets one.
        reply = lab.dsctl("set return-guard keys cmd+return --app com.example.game")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertNotNil(lab.current.apps[Self.game])
        XCTAssertEqual(lab.dsctl("set return-guard default --app com.google.Chrome").code, "OK")
        XCTAssertEqual(lab.current.effective(for: Self.chrome).returnGuard, .return)
    }

    func testSlashAndAtTexts() throws {
        let lab = try lab()
        XCTAssertEqual(lab.dsctl("set slash-text ' /'").code, "UNCHANGED", "the shipped text")
        let reply = lab.dsctl("set slash-text //")
        XCTAssertEqual(reply.code, "OK", reply.text)
        XCTAssertEqual(lab.current.slashText, "//")
        XCTAssertEqual(lab.dsctl("set at-text ' @@'").code, "OK")
        XCTAssertEqual(lab.current.atText, " @@")
        for bad in ["abcde", "中"] {
            let refused = lab.dsctl("set at-text " + bad)
            XCTAssertEqual(refused.code, "BAD_VALUE", "\(bad): \(refused.text)")
        }
        let listed = lab.dsctl("settings controller --all").text
        for name in ["return-guard", "slash-text", "at-text"] { XCTAssertTrue(listed.contains(name), name) }
    }
}
