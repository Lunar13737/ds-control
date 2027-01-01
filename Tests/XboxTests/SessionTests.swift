import Foundation
import PAL
import PlatformXboxMac
import XboxCore
import XCTest

/// No test here asks GameController for the machine's devices or posts native input.
final class SessionTests: XCTestCase {
    func testT1PhysicalInventoryAndStaleCallbacks() {
        var inventory = ControllerInventory()
        inventory.observe(vendor: 0x045e, product: 0x028e, transport: "USB", synthetic: true, id: 1)
        inventory.observe(vendor: 0x045e, product: 0x0b13, transport: "Bluetooth Low Energy", synthetic: true, id: 2)
        XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: false))
        for _ in 0..<2 {
            inventory.observe(vendor: 0x045e, product: 0x0b13, transport: "Bluetooth Low Energy", synthetic: false, id: 3)
        }
        XCTAssertTrue(inventory.accepts(xboxCount: 1, isSnapshot: false))
        XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: true))
        XCTAssertFalse(inventory.accepts(xboxCount: 2, isSnapshot: false))
        inventory.observe(vendor: 0x045e, product: 0x0b13, transport: "Bluetooth Low Energy", synthetic: false, id: 4)
        XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: false))

        var epoch = ControllerEpoch()
        let first = epoch.advance()
        XCTAssertTrue(epoch.accepts(first))
        let next = epoch.advance()
        XCTAssertFalse(epoch.accepts(first))
        XCTAssertTrue(epoch.accepts(next))
    }

    func testT4BackgroundLeaseRestoresExactlyOnce() {
        for initial in [false, true] {
            var value = initial
            var writes: [Bool] = []
            let lease = ControllerBackgroundLease(read: { value }, write: { value = $0; writes.append($0) })
            lease.acquire()
            lease.acquire()
            XCTAssertTrue(value)
            lease.release()
            XCTAssertTrue(value)
            lease.release()
            XCTAssertEqual(initial, value)
            let end = writes
            lease.release()
            XCTAssertEqual(writes, end)
            if !initial { XCTAssertEqual(writes, [true, false]) }
        }
    }

    func testT6AllChannelsMustRearmTogether() {
        var gate = NeutralGate()
        for s: ControllerSample in [
            .init(buttons: ["a", "r3"], lx: 1, ry: 1, lt: 1, rt: 1),
            .init(buttons: ["r3"], ry: 1, lt: 1, rt: 1),
            .init(lt: 0.2), .init(rt: 0.2), .init(lx: 0.101), .init(ly: -0.101),
            .init(rx: 0.121), .init(ry: -0.121), .init(lx: 0.08, ly: 0.08),
            .init(buttons: ["a"])
        ] {
            XCTAssertFalse(gate.admit(s), "leaked held input \(s)")
        }
        _ = gate.admit(.init(lx: 0.099, ry: -0.119, lt: 0.199, rt: 0.199))
        XCTAssertTrue(gate.admit(.init(buttons: ["a"])))
        gate.reset()
        XCTAssertFalse(gate.admit(.init(buttons: ["a"])))
    }

    func testT7RetryUnresolvedOnlyAndPreserveOwnership() {
        let ledger = OwnershipLedger()
        var attempts: [Intent] = []
        var failed = false
        func send(_ intent: Intent) -> Bool {
            attempts.append(intent)
            if intent == .up("mouseLeft") && !failed { failed = true; return false }
            return intent != .down("rejected")
        }
        for key in ["mouseLeft", "cmd", "shift", "ctrl", "alt"] {
            XCTAssertTrue(ledger.submit(.down(key), now: 0, send: send))
        }
        XCTAssertFalse(ledger.submit(.down("rejected"), now: 0, send: send))
        ledger.drain(now: 0, send: send)
        XCTAssertEqual(ledger.held, ["mouseLeft"])
        XCTAssertFalse(ledger.submit(.down("a"), now: 0.01, send: send))
        ledger.tick(now: 0.049, send: send)
        XCTAssertEqual(attempts.filter { $0 == .up("mouseLeft") }.count, 1)
        ledger.tick(now: 0.050, send: send)
        XCTAssertTrue(ledger.held.isEmpty)
        ledger.drain(now: 0.051, send: send)
        ledger.tick(now: 0.5, send: send)
        XCTAssertFalse(ledger.faulted)
        XCTAssertEqual(attempts.filter { $0 == .up("mouseLeft") }.count, 2)
        XCTAssertFalse(attempts.contains(.up("rejected")))
        XCTAssertFalse(attempts.contains(.down("a")))
        for key in ["cmd", "shift", "ctrl", "alt"] {
            XCTAssertEqual(attempts.filter { $0 == .up(key) }.count, 1)
        }
    }

    func testT7InterruptedSwitcherTapReleasesModifiersAndRetriesOnlyTab() {
        let ledger = OwnershipLedger()
        var attempts: [Intent] = []
        var failTabUp = true
        func send(_ intent: Intent) -> Bool {
            attempts.append(intent)
            if intent == .up("tab") && failTabUp {
                failTabUp = false
                return false
            }
            return true
        }
        XCTAssertTrue(ledger.submit(.down("cmd"), now: 0, send: send))
        XCTAssertFalse(ledger.submit(.tap("cmd+shift+tab"), now: 0, send: send))
        let expected: [Intent] = [
            .down("cmd"), .down("shift"), .down("tab"), .up("tab"), .up("shift"), .up("cmd")
        ]
        XCTAssertEqual(attempts, expected)
        XCTAssertTrue(ledger.draining)
        XCTAssertEqual(ledger.held, ["tab"])
        XCTAssertFalse(ledger.submit(.tap("a"), now: 0.010, send: send))
        ledger.drain(now: 0.020, send: send)
        ledger.tick(now: 0.049, send: send)
        XCTAssertEqual(attempts, expected)
        ledger.tick(now: 0.050, send: send)
        XCTAssertEqual(attempts, expected + [.up("tab")])
        XCTAssertFalse(ledger.draining)
        XCTAssertTrue(ledger.held.isEmpty)
        ledger.drain(now: 0.150, send: send)
        ledger.tick(now: 0.500, send: send)
        XCTAssertEqual(attempts, expected + [.up("tab")])
    }

    func testT7PermanentFailureFreezesAndExhaustsSchedule() {
        let ledger = OwnershipLedger()
        var releases = 0
        func refuse(_ intent: Intent) -> Bool {
            if case .up = intent { releases += 1; return false }
            return true
        }
        XCTAssertTrue(ledger.submit(.down("cmd"), now: 0, send: refuse))
        ledger.drain(now: 0, send: refuse)
        for (time, count) in [(0.049, 1), (0.050, 2), (0.149, 2), (0.150, 3), (0.499, 3), (0.500, 4), (2.0, 4)] {
            ledger.tick(now: time, send: refuse)
            XCTAssertEqual(releases, count, "at \(time)")
        }
        XCTAssertTrue(ledger.faulted)
        XCTAssertFalse(ledger.submit(.tap("a"), now: 3, send: refuse))
    }

    func testT7GameHandoffDeadlineAndRearm() {
        var state = GameHandoff()
        XCTAssertEqual(state.update(game: false, busy: true, now: 0), .desktop)
        XCTAssertEqual(state.update(game: true, busy: true, now: 0), .drain)
        XCTAssertEqual(state.update(game: true, busy: true, now: 0.249), .waiting)
        for i in 1...5 { XCTAssertEqual(state.update(game: true, busy: true, now: Double(i) / 4), .drain) }
        XCTAssertEqual(state.update(game: true, busy: true, now: 1.499), .waiting)
        XCTAssertEqual(state.update(game: true, busy: true, now: 1.500), .force)
        XCTAssertEqual(state.update(game: true, busy: false, now: 1.600), .handedBack)
        XCTAssertEqual(state.update(game: false, busy: false, now: 1.7), .rearm)
        XCTAssertEqual(state.update(game: false, busy: false, now: 1.8), .desktop)
    }

    func testT14ExplicitSourceReviewAndNoFallback() {
        var audio = VoicePolicy()
        let sources: Set<String> = ["selected", "default"]
        XCTAssertFalse(audio.startMemo(source: "", available: sources, authorized: true))
        XCTAssertFalse(audio.startMemo(source: "missing", available: sources, authorized: true))
        XCTAssertFalse(audio.startMemo(source: "selected", available: sources, authorized: false))
        for bound: String? in [nil, "default", "selected"] {
            XCTAssertTrue(audio.startMemo(source: "selected", available: sources, authorized: true))
            XCTAssertTrue(audio.validate(available: sources, bound: "selected"))
            XCTAssertFalse(audio.validate(available: bound == "selected" ? ["default"] : sources, bound: bound))
            XCTAssertNil(audio.source)
            XCTAssertFalse(audio.finishMemo())
            XCTAssertFalse(audio.closeReview())
        }
        XCTAssertTrue(audio.startMemo(source: "selected", available: sources, authorized: true))
        XCTAssertTrue(audio.finishMemo())
        XCTAssertTrue(audio.reviewing)
        XCTAssertNil(audio.source)
        XCTAssertTrue(audio.closeReview())
        XCTAssertFalse(audio.closeReview())
        XCTAssertTrue(audio.startMemo(source: "selected", available: sources, authorized: true))
        audio.cancel()
        XCTAssertFalse(audio.finishMemo())
        XCTAssertFalse(audio.closeReview())
    }
}
