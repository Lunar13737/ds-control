import DSConfig
import DSProtocol
import PAL
import XCTest
@testable import DSRuntime
@testable import DSTesting

/// Constructed samples use PhysicalConfirmSupport. Replay the original controller recordings
/// even after the tests have moved from ds-padTests to DSRuntimeTests.
final class PhysicalConfirmTests: XCTestCase {
    typealias Confirm = PhysicalConfirm
    /// The default targets [2, 6] are 90° (right) for the left stick and 270° (left) for the right stick.
    private func hand(_ seed: UInt64 = 7, transport: ControllerTransport = .usb, rate: Double = 250) -> Hand {
        var hand = Hand(seed: seed); hand.transport = transport; hand.rate = rate; return hand
    }
    private func gesture(_ seed: UInt64 = 7, rate: Double = 250, hold: Double = 2.4, left: Double = 90, right: Double = 270,
                         magnitude: Double = 0.95) -> [Frame] {
        var h = hand(seed, rate: rate); return h.gesture(left: left, right: right, holdSeconds: hold, magnitude: magnitude)
    }
    private func run(_ frames: [Frame], as transport: ControllerTransport = .usb) -> ConfirmRig {
        let rig = ConfirmRig(); rig.link = transport; rig.start(); rig.feed(frames); return rig
    }
    private func assertFails(_ rig: ConfirmRig, _ check: Confirm.Check, _ detail: String, _ subject: String? = nil,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rig.failure, .init(check: check, detail: detail, subject: subject), "\(String(describing: rig.outcome))",
                       file: file, line: line)
        XCTAssertEqual(rig.emitted.last, "confirm-untrusted", file: file, line: line)
        XCTAssertEqual(rig.kept.map(\.failure), check == .source ? [] : rig.failure.map { [$0] } ?? [], "the refused hold is kept",
                       file: file, line: line)
        rig.letGo()
        XCTAssertEqual(rig.observers, 0, "the raw tap closes once the hand has let go", file: file, line: line)
        XCTAssertFalse(rig.confirm.claimsGestureInputs, file: file, line: line)
    }

    // ---- A hand confirms ----

    func testAHandConfirmsOverUSBAndBluetoothWithEveryCue() throws {
        // Bluetooth at the Mac's 7.5 ms and 15 ms links too (133 and 66 reports a second).
        for (transport, rate) in [(ControllerTransport.usb, 250.0), (.bluetooth, 250.0), (.usb, 1000.0), (.bluetooth, 125.0),
                                  (.bluetooth, 133.3), (.bluetooth, 66.7), (.bluetooth, 33.3), (.bluetooth, 20), (.bluetooth, 10.5)] {   // B10: 30 ms link, and near the floor
            let rig = ConfirmRig(); rig.link = transport
            XCTAssertNotNil(rig.start())
            XCTAssertEqual(rig.observers, 1)
            // The simulated R2 starts 6 reports after L2: at 10 Hz that is 0.6 s of the gesture, so hold a little longer there.
            rig.feed(gesture(rate: rate, hold: rate < 20 ? 3.2 : 2.6))
            let proof = try XCTUnwrap(rig.proof, "\(transport) \(rate): \(String(describing: rig.outcome))")
            XCTAssertEqual(proof.targets, .init(left: 90, right: 270))
            XCTAssertEqual(rig.emitted, ["confirm-start", "confirm-hold-1", "confirm-hold-2", "confirm-hold-3", "confirm-done"])
            XCTAssertEqual(rig.outcomes.count, 1, "answered once")
            XCTAssertTrue(rig.kept.isEmpty, "a confirmed hold is never kept")
            XCTAssertTrue(rig.confirm.claimsGestureInputs, "still held: still the confirmation's")
            XCTAssertEqual(rig.observers, 1)
            rig.letGo()
            XCTAssertEqual(rig.observers, 0); XCTAssertFalse(rig.confirm.claimsGestureInputs)
        }
    }

    /// Supervisor's change 3: a stick pressed hard against its gate sits at the end of one axis; as a 2D point it still
    /// jitters across, so a hand there passes.
    func testAStickPressedToTheRimStillPasses() throws {
        let frames = gesture(magnitude: 1.25)
        XCTAssertGreaterThan(frames.suffix(400).filter { $0.lx == 255 }.count, 200, "the left stick's x sits at the rim")
        XCTAssertNotNil(run(frames).proof)
        // The rule itself: one axis pinned, the other moving like a hand.
        var rng = SplitMix(state: 3), y = 0.0
        let values: [[Double]] = (0..<500).map { _ in y = 0.9 * y + rng.gauss(0.8); return [1.0, (y.rounded()) / 127] }
        XCTAssertNil(Confirm.Checks.jitter(values, .shipped))
    }

    func testRecordedFixturesConfirm() throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let original = here.deletingLastPathComponent().appendingPathComponent("ds-padTests")
        var files = [URL]()
        for root in [here, original] {
            let folder = root.appendingPathComponent("Fixtures/physical-confirm")
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            files += try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
        }
        guard !files.isEmpty else { throw XCTSkip("还没有真机录制：Fixtures/physical-confirm/ 为空") }
        for file in files {
            let fixture = try JSONDecoder().decode(RecordedConfirm.self, from: Data(contentsOf: file))
            let step = 360.0 / Double(Confirm.Tuning.shipped.directions)
            let rig = ConfirmRig(targets: [Int(fixture.targets.left / step), Int(fixture.targets.right / step)])
            let transport = try XCTUnwrap(ControllerTransport(rawValue: fixture.transport))
            rig.link = transport; rig.start()
            for report in fixture.reports where rig.outcome == nil {
                rig.now = report.t
                let bytes = try report.bytes()
                rig.confirm.receive(.init(report: HIDInputReport(reportID: UInt32(bytes[0]), bytes: bytes, transport: transport),
                                          transport: transport, host: report.t))
            }
            XCTAssertNotNil(rig.proof, "\(file.lastPathComponent): \(String(describing: rig.outcome))")
        }
    }

    // ---- 1: source ----

    func testOnlyThisMacsUSBOrBluetoothReportsCount() {
        let remote = ConfirmRig(); remote.start(); remote.feed(gesture(), as: .remote)
        assertFails(remote, .source, "remote")
        let other = ConfirmRig(); other.link = .remote
        XCTAssertNil(other.start())
        XCTAssertEqual(other.outcome, .unavailable(.remoteOnly))
        XCTAssertEqual(other.observers, 0, "never even listens")
    }

    // ---- 2: continuity ----

    func testEvenlySpacedTimestampsAreNotAController() {
        var frames = gesture()
        for index in frames.indices { frames[index].sensor = 1_000_000 + UInt32(index) * 12_000 }
        assertFails(run(frames), .continuity, "even")
    }
    /// Bluetooth drops a few reports now and then: a tenth of a second missing mid-hold still confirms. A longer gap
    /// starts the hold over (the hand was not seen), and the hold then runs its whole length from there.
    func testAGapInTheSensorClockRestartsTheHold() throws {
        var hiccup = gesture(rate: 133.3, hold: 2.6)
        for index in 200..<hiccup.count { hiccup[index].sensor &+= 300_000; hiccup[index].host += 0.1 }
        XCTAssertNotNil(run(hiccup).proof, "\(String(describing: run(hiccup).outcome))")

        var frames = gesture(hold: 3.8)
        for index in 350..<frames.count { frames[index].sensor &+= 1_200_000; frames[index].host += 0.4 }
        let rig = run(frames)
        XCTAssertNotNil(rig.proof, "\(String(describing: rig.outcome))")
        XCTAssertEqual(rig.emitted.filter { $0 == "confirm-restart" }.count, 1)
        XCTAssertGreaterThanOrEqual(rig.now - frames[350].host, 2, "two whole seconds after the gap")
        // The rule itself, on a window given to it whole.
        var stamps = (0..<200).map { UInt32($0) * 12_000 + UInt32($0 % 3) }
        for index in 100..<200 { stamps[index] &+= 900_000 }
        let samples = stamps.map { Confirm.Sample(sensor: $0, host: Double($0) / 3_000_000, left: .zero, right: .zero, l2: 0, r2: 0,
                                                  gyro: .zero, accel: .zero) }
        XCTAssertEqual(Confirm.Checks.continuity(samples, .shipped)?.detail, "gap")
    }
    func testContinuityRules() {
        let t = Confirm.Tuning.shipped
        /// Host time follows the sensor clock unless `host` says otherwise.
        func samples(_ stamps: [UInt32], host: ((Int) -> Double)? = nil) -> [Confirm.Sample] {
            var clock = 0.0
            return stamps.enumerated().map { index, stamp in
                if index > 0 { clock += Double(stamp &- stamps[index - 1]) / 3_000_000 }
                return .init(sensor: stamp, host: host?(index) ?? clock, left: .zero, right: .zero, l2: 0, r2: 0,
                             gyro: .zero, accel: .zero)
            }
        }
        var rng = SplitMix(state: 1)
        var stamps: [UInt32] = [UInt32.max - 60_000]
        for _ in 0..<200 { stamps.append(stamps.last! &+ UInt32(12_000 + Int(rng.gauss(100)))) }
        XCTAssertNil(Confirm.Checks.continuity(samples(stamps), t), "wraps like the counter")
        XCTAssertEqual(Confirm.Checks.continuity(samples(Array(stamps.prefix(10))), t)?.detail, "few")
        var back = stamps; back[100] = back[99] &- 5
        XCTAssertEqual(Confirm.Checks.continuity(samples(back), t)?.detail, "backwards")
        let slow = stamps.indices.map { UInt32($0) * 600_000 + UInt32(rng.gauss(50) + 1000) }   // 5 Hz
        XCTAssertEqual(Confirm.Checks.continuity(samples(slow), { var t = Confirm.Tuning.shipped; t.maximumGap = 1; return t }()), .init(check: .continuity, detail: "rate"))
        XCTAssertEqual(Confirm.Checks.continuity(samples(stamps) { Double($0) * 0.008 }, t)?.detail, "clock",
                       "sensor time 4 ms a report, host time 8 ms")
        var repeated = samples(stamps); repeated.insert(repeated[50], at: 51)
        XCTAssertNil(Confirm.Checks.continuity(repeated, t), "the same report sent twice carries nothing new")
    }

    // ---- 3: analog jitter ----

    func testAConstantStickFails() {
        var frames = gesture()
        let (x, y) = Hand.stickBytes(90, 0.85)   // in range but short of the gate: a hand there cannot hold it still
        for index in frames.indices { frames[index].lx = x; frames[index].ly = y }
        assertFails(run(frames), .analog, "constant", "left")
    }
    /// On the controller 2026-11-26: both sticks pushed hard against the gate read as one point for the whole hold, and
    /// the confirmation failed with 「摇杆没有动」 though a hand held them. Pinned at the gate, constant is fine.
    func testBothSticksPinnedAtTheGatePass() throws {
        var frames = gesture()
        let (lx, ly) = Hand.stickBytes(90, 1.0), (rx, ry) = Hand.stickBytes(270, 1.0)
        for index in frames.indices { frames[index].lx = lx; frames[index].ly = ly; frames[index].rx = rx; frames[index].ry = ry }
        XCTAssertNotNil(run(frames).proof)
        XCTAssertTrue(Confirm.Checks.atRim([[1.0, 0.0], [0.64, -0.7]], .shipped))
        XCTAssertFalse(Confirm.Checks.atRim([[1.0, 0.0], [0.85, 0.0]], .shipped))
    }
    func testATriggerRampedOnAClockFails() {
        var frames = gesture(hold: 3.2)
        for index in frames.indices { frames[index].l2 = UInt8(40 + index / 6) }
        assertFails(run(frames), .analog, "ramp", "l2")
    }
    func testAPeriodicTriggerFails() {
        var frames = gesture()
        for index in frames.indices {
            frames[index].l2 = index < 60 ? 0 : UInt8(128 + (6 * sin(2 * .pi * Double(index) / 25)).rounded())
        }
        assertFails(run(frames), .analog, "periodic", "l2")
    }
    /// Over Bluetooth two fingers squeezing together often land in the same report: that passes (off since
    /// 2026-11-30). The rule stays for a tuning that asks for it.
    func testBothTriggersEnteringOnTheSameReportPass() {
        var frames = gesture(rate: 133.3)
        for index in frames.indices { frames[index].r2 = frames[index].l2 }
        XCTAssertNotNil(run(frames, as: .bluetooth).proof)
        var strict = Confirm.Tuning.shipped; strict.triggerEntryApart = 1
        XCTAssertEqual(Confirm.Checks.analog([], entries: (l2: 40, r2: 40), strict), .init(check: .analog, detail: "simultaneous", subject: "triggers"))
    }
    /// A finger holding a trigger still reads as one count flickering to the next, or sits still with one small slide
    /// of a few counts in a row: a hand, not a constant value or a clock's ramp.
    func testAStillTriggerWithOneSmallSlideIsAHand() {
        let t = Confirm.Tuning.shipped
        var rng = SplitMix(state: 4)
        let flicker: [[Double]] = (0..<400).map { _ in [(128 + (Double.random(in: 0..<1, using: &rng) < 0.3 ? 1 : 0)) / 255] }
        XCTAssertNil(Confirm.Checks.jitter(flicker, t), "two counts")
        for slide in [3, 7, 20] {
            let values: [[Double]] = (0..<400).map { [Double(128 + min(max(0, $0 - 150), slide)) / 255] }
            XCTAssertNil(Confirm.Checks.jitter(values, t), "one slide of \(slide) counts")
        }
        XCTAssertEqual(Confirm.Checks.jitter([[Double]](repeating: [0.5], count: 400), t), "constant")
        let clock: [[Double]] = (0..<400).map { [Double(80 + $0 / 6) / 255] }
        XCTAssertEqual(Confirm.Checks.jitter(clock, t), "ramp", "a clock's ramp all through the hold")
        let stick: [[Double]] = (0..<400).map { [0.7 + Double(min(max(0, $0 - 200), 5)) / 127, -0.7] }
        XCTAssertNil(Confirm.Checks.jitter(stick, t), "a stick sliding a little along its gate")
    }
    /// Supervisor's change 4: a series that barely moves has too little variance to call periodic.
    func testALowVarianceSeriesIsNeverPeriodic() {
        let t = Confirm.Tuning.shipped
        var values = [[Double]](repeating: [0.5], count: 500)
        for index in stride(from: 40, to: 500, by: 97) { values[index] = [0.5 + Double(index % 2 + 1) / 255.0] }
        XCTAssertNil(Confirm.Checks.jitter(values, t), "an occasional count is a resting hand")
        XCTAssertFalse(Confirm.Checks.periodic([Double](repeating: 0, count: 300), t.periodic))
        let drift = (0..<400).map { sin(Double($0) / 200) }
        XCTAssertFalse(Confirm.Checks.periodic(drift, t.periodic), "a smooth drift never comes back")
        let wave = (0..<400).map { sin(2 * .pi * Double($0) / 20) }
        XCTAssertTrue(Confirm.Checks.periodic(wave, t.periodic))
        var rng = SplitMix(state: 9)
        XCTAssertFalse(Confirm.Checks.periodic((0..<400).map { _ in rng.gauss(1) }, t.periodic), "noise never rises")
    }
    func testASlowHumanDriftIsNotARamp() {
        // One count now and then, at no fixed pace.
        var rng = SplitMix(state: 5), value = 0.5
        let values: [[Double]] = (0..<500).map { _ in
            if Double.random(in: 0..<1, using: &rng) < 0.05 { value += 1 / 255.0 }
            return [value]
        }
        XCTAssertNil(Confirm.Checks.jitter(values, .shipped))
    }

    // ---- 4: tremor ----

    func testAControllerWithoutMotionDataFails() {
        var frames = gesture()
        for index in frames.indices { frames[index].gyro = .zero; frames[index].accel = .zero }
        assertFails(run(frames), .tremor, "zero")
    }
    func testAControllerLyingStillFails() {
        var frames = gesture()
        for index in frames.indices { frames[index].gyro = [1, 0, -1]; frames[index].accel = [0, 8192, 0] }
        assertFails(run(frames), .tremor, "gyro")
        for index in frames.indices { frames[index].gyro = [Int16(index % 40) - 20, 0, 0] }
        assertFails(run(frames), .tremor, "accel")
    }

    // ---- 5: single use ----

    func testAConfirmedHoldReplayedUnderNewTargetsFails() throws {
        let rig = ConfirmRig(targets: [2, 6, 3, 7])
        rig.start(); rig.feed(gesture())
        let first = try XCTUnwrap(rig.proof)
        // The same reports, re-aimed at the new targets: the same seed gives the same clock.
        rig.outcomes = []; rig.emitted = []
        rig.start()
        var replay = gesture(left: 135, right: 315)
        for index in replay.indices { replay[index].host += 30 }
        rig.feed(replay)
        assertFails(rig, .singleUse, "replay")
        XCTAssertNotEqual(first.targets, .init(left: 135, right: 315))
    }
    func testSingleUseRule() {
        func samples(_ range: Range<UInt32>) -> [Confirm.Sample] {
            range.map { .init(sensor: $0, host: 0, left: .zero, right: .zero, l2: 0, r2: 0, gyro: .zero, accel: .zero) }
        }
        let t = Confirm.Tuning.shipped
        XCTAssertNil(Confirm.Checks.singleUse(samples(0..<100), [Set(200..<300)], t))
        XCTAssertNil(Confirm.Checks.singleUse(samples(0..<100), [Set(60..<300)], t), "40 % shared")
        XCTAssertEqual(Confirm.Checks.singleUse(samples(0..<100), [Set(200..<300), Set(50..<300)], t)?.detail, "replay")
    }

    // ---- The hold ----

    /// Supervisor's change 6: the timer starts only with all four in range together, and any one leaving starts it over.
    func testTheHoldStartsOnlyWithAllFourInRangeAndRestartsWhenOneLeaves() throws {
        // Sticks right, triggers never squeezed: no progress however long.
        var noTriggers = gesture(hold: 3)
        for index in noTriggers.indices { noTriggers[index].l2 = 0; noTriggers[index].r2 = 0 }
        let idle = ConfirmRig(); idle.start(); idle.feed(noTriggers)
        XCTAssertNil(idle.outcome)
        let status = idle.confirm.status
        XCTAssertTrue(status.inRange.left && status.inRange.right)
        XCTAssertFalse(status.inRange.l2 || status.inRange.r2)
        XCTAssertEqual(status.progress, 0)
        XCTAssertEqual(idle.emitted, ["confirm-start"])
        idle.confirm.cancel()
        XCTAssertEqual(idle.outcome, .cancelled(.user)); XCTAssertEqual(idle.emitted.last, "confirm-cancel")

        // The right stick lets go for 40 ms one second into the hold: the hold starts over from its return.
        var frames = gesture(hold: 3.8)
        for index in 350..<360 { frames[index].rx = 128; frames[index].ry = 128 }
        let rig = ConfirmRig(); rig.start(); rig.feed(frames)
        XCTAssertNotNil(rig.proof)
        XCTAssertEqual(rig.emitted.filter { $0 == "confirm-restart" }.count, 1)
        XCTAssertGreaterThanOrEqual(rig.now - frames[360].host, 2, "two whole seconds after the stick came back")
        XCTAssertLessThan(rig.now - frames[360].host, 2.1)

        // A flicker at the edge shorter than restartCueAfter stays quiet.
        var flicker = gesture(hold: 2.6)
        flicker[70].rx = 128; flicker[70].ry = 128
        let quiet = ConfirmRig(); quiet.start(); quiet.feed(flicker)
        XCTAssertFalse(quiet.emitted.contains("confirm-restart"))
    }

    func testAWrongDirectionTimesOut() {
        let rig = ConfirmRig(); rig.start(timeout: 5)
        rig.feed(gesture(left: 180, right: 0))
        XCTAssertNil(rig.outcome)
        rig.now += 6; rig.confirm.tick()
        XCTAssertNil(rig.outcome, "the tick does not time it out; the one timer does")
        XCTAssertEqual(rig.timers.count, 1, "one timer for the time limit")
        rig.fire()
        XCTAssertEqual(rig.outcome, .cancelled(.timeout))
        XCTAssertEqual(rig.emitted.last, "confirm-cancel")
        rig.letGo(); XCTAssertEqual(rig.observers, 0)
    }

    func testRequestsThatCannotStart() {
        let none = ConfirmRig(); none.link = nil
        XCTAssertNil(none.start()); XCTAssertEqual(none.outcome, .unavailable(.noController))
        let forwarding = ConfirmRig(); forwarding.forwarding = true
        XCTAssertNil(forwarding.start()); XCTAssertEqual(forwarding.outcome, .unavailable(.forwarding))
        XCTAssertEqual(forwarding.confirm.unavailable, .forwarding)
        let busy = ConfirmRig(); busy.start()
        var second: Confirm.Outcome?
        XCTAssertNil(busy.confirm.request(.init(prompt: "lab.confirm.trial.title", subject: "other")) { second = $0 })
        XCTAssertEqual(second, .unavailable(.busy)); XCTAssertNil(busy.outcome, "the first one still waits")
        XCTAssertEqual(busy.observers, 1)
    }

    /// Supervisor's change 5: forwarding starting while a request waits cancels it as the controller lost.
    func testForwardingStartingMidRequestCancels() {
        let ticked = ConfirmRig(); ticked.start()
        let frames = gesture()
        ticked.feed(Array(frames.prefix(200)))
        ticked.forwarding = true; ticked.confirm.tick()
        XCTAssertEqual(ticked.outcome, .cancelled(.controllerLost))
        let received = ConfirmRig(); received.start()
        received.feed(Array(frames.prefix(200)))
        received.forwarding = true; received.feed(Array(frames.suffix(from: 200)))
        XCTAssertEqual(received.outcome, .cancelled(.controllerLost))
        let unplugged = ConfirmRig(); unplugged.start(); unplugged.link = nil; unplugged.confirm.tick()
        XCTAssertEqual(unplugged.outcome, .cancelled(.controllerLost))
    }

    func testAProofRedeemsOnceAndOnlyForItsSubject() throws {
        let rig = ConfirmRig(targets: [2, 6, 3, 7]); rig.start(subject: "agent:42"); rig.feed(gesture())
        let proof = try XCTUnwrap(rig.proof)
        XCTAssertFalse(rig.confirm.redeem(proof, subject: "agent:43"))
        XCTAssertTrue(rig.confirm.redeem(proof, subject: "agent:42"))
        XCTAssertFalse(rig.confirm.redeem(proof, subject: "agent:42"), "once")
        let other = ConfirmRig(); other.start(subject: "agent:42"); other.feed(gesture(11))
        XCTAssertFalse(other.confirm.redeem(proof, subject: "agent:42"), "another service never issued it")
    }

    func testTargetsDifferAndNeverRepeatThePreviousPair() {
        // The scripted picks: same direction twice (refused), then [2, 6]; the next request draws [2, 6] again (refused),
        // then [1, 6].
        let rig = ConfirmRig(targets: [4, 4, 2, 6, 2, 6, 1, 6])
        rig.start(); XCTAssertEqual(rig.confirm.status.targets, .init(left: 90, right: 270))
        rig.confirm.cancel(); rig.start()
        XCTAssertEqual(rig.confirm.status.targets, .init(left: 45, right: 270))
    }

    // ---- What reaches the service, and what the service holds back ----

    /// Supervisor's change 1: while a request waits, L2 / R2 and the sticks reach no binding; buttons still do.
    func testWhileARequestWaitsTheTriggersAndSticksReachNoBinding() {
        func presses(pending: Bool) -> [Int64] {
            let rig = ConfirmRig(shared: true)
            defer { rig.reset() }
            if pending { XCTAssertNotNil(rig.start()) }
            var events: [SentEvent] = []
            let keyboard = Desk.keyboard(create: { code, down in true },
                                          post: { events.append($0) })
            let c = Desk.coordinator(configuration: ConfigFixture.value(#""base":{"l2":"tab","r2":"space","cross":"escape"}"#),
                                             keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
                                             sessionAvailable: { true })
            c.begin(.init(), at: 0)
            var t = 0.0
            func send(_ s: DesktopInput.Snapshot) { t += 0.05; c.receive(s, cause: .input, at: t); c.receive(s, cause: .tick, at: t + 0.01) }
            send(.init(l2: 1)); send(.init()); send(.init(r2: 1)); send(.init())
            send(.init(l2: 0.5, r2: 0.5, leftX: 1, rightX: -1)); send(.init())
            t += 1; send(.init())
            send(.init(buttons: [.cross])); send(.init())
            t += 1; send(.init())
            return events.filter { $0.type == .keyDown }.map(KeyboardEventObservation.code)
        }
        let free = presses(pending: false)
        XCTAssertTrue(free.contains(48) && free.contains(49), "without a request L2 and R2 press their keys: \(free)")
        let held = presses(pending: true)
        XCTAssertFalse(held.contains(48) || held.contains(49), "while a request waits they press nothing: \(held)")
        XCTAssertTrue(held.contains(53), "buttons stay live")
    }

    /// Supervisor's review: the claim comes before the system gestures, so a stick-edge or full-trigger gesture never
    /// fires in the middle of a confirmation; once the request ends they fire again.
    func testWhileARequestWaitsNoStickEdgeOrFullTriggerGestureFires() {
        let rig = ConfirmRig(shared: true)
        defer { rig.reset() }
        var events: [SentEvent] = []
        let keyboard = Desk.keyboard(create: { code, down in true },
                                      post: { events.append($0) })
        let c = Desk.coordinator(configuration: ConfigFixture.value(#""triggers":{"hold:lsUp+rsDown@0.5":"tab","hold:cross+l2Full@0.5":"space"}"#),
                                         keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
                                         sessionAvailable: { true })
        c.begin(.init(), at: 0)
        var t = 0.0
        func hold(_ s: DesktopInput.Snapshot) {
            c.receive(s, cause: .input, at: t)
            for _ in 0..<120 { t += 1.0 / 120; c.receive(s, cause: .tick, at: t) }
            c.receive(.init(), cause: .input, at: t + 0.01); t += 0.5
            for _ in 0..<60 { t += 1.0 / 120; c.receive(.init(), cause: .tick, at: t) }
        }
        func gestures() -> [Int64] {
            events = []
            hold(.init(leftY: 1, rightY: -1)); hold(.init(buttons: [.cross], l2: 1))
            return events.filter { $0.type == .keyDown }.map(KeyboardEventObservation.code)
        }
        XCTAssertNotNil(rig.start())
        let pending = gestures()
        XCTAssertFalse(pending.contains(48) || pending.contains(49), "while a request waits: \(pending)")
        rig.confirm.cancel()
        let after = gestures()
        XCTAssertTrue(after.contains(48) && after.contains(49), "after the request ends both fire: \(after)")
    }

    /// Bindings, macros and the recorder cannot confirm: what they produce is `DesktopInput.Snapshot`s (and key
    /// events), and the coordinator only ever hands the service a snapshot to blank. Driving the coordinator with the
    /// whole gesture leaves the request where it was.
    func testSnapshotsThroughTheCoordinatorNeverMoveARequest() {
        let rig = ConfirmRig(shared: true)
        defer { rig.reset() }
        rig.start()
        let c = Desk.coordinator(configuration: ConfigFixture.value(#""base":{}"#), keyboard: Desk.keyboard(create: { _, _ in false }, post: { _ in }),
                                         target: { .init(pid: 1, launch: 1) }, sessionAvailable: { true })
        c.begin(.init(), at: 0)
        for index in 0..<600 {
            let t = Double(index) * 0.004
            c.receive(.init(l2: 0.5, r2: 0.5, leftX: 0.95, leftY: 0, rightX: -0.95, rightY: 0), cause: .input, at: t)
        }
        rig.now += 3
        XCTAssertNil(rig.outcome)
        XCTAssertEqual(rig.confirm.status.progress, 0)
        XCTAssertEqual(rig.confirm.status.sticks.left, .zero, "no report reached it")
    }

    /// The raw tap is read-only, after the usual receiver, and carries the endpoint's own link.
    func testTheRawTapFollowsTheReceiverWithTheEndpointsLink() {
        for (name, link) in [("USB", ControllerTransport.usb), ("Bluetooth", .bluetooth), ("Remote", .remote)] {
            let hardware = FakeHIDSystem(), clock = ConnectionClock(), hid = HIDConnection(system: hardware.system)
            hid.tasks = ConnectionTasks(clock.scheduler); hid.start(); defer { hid.stop() }
            hardware.match?(hardware.endpoint(1, transport: name)); XCTAssertTrue(hid.activate(1))
            var order: [String] = [], raws: [HIDConnection.RawReport] = []
            let cancelInput = hid.subscribeInput { _ in order.append("receive") }
            let stop = hid.observeRawReports { order.append("raw"); raws.append($0) }
            let frame = Frame(sensor: 5, host: 0)
            let bytes = link == .bluetooth ? frame.bluetooth : frame.usb
            clock.now = 12
            hardware.deliver(1, .init(reportID: UInt32(bytes[0]), bytes: bytes))
            XCTAssertEqual(order, ["receive", "raw"], name)
            XCTAssertEqual(raws.first?.transport, link, name)
            XCTAssertEqual(raws.first?.host, 12)
            XCTAssertEqual(raws.first?.report.bytes, bytes, "untouched")
            stop(); hardware.deliver(1, .init(reportID: UInt32(bytes[0]), bytes: bytes))
            XCTAssertEqual(raws.count, 1, "stopped")
            cancelInput()
        }
    }

    /// Structure: the raw tap has one reader, the service; the service takes no snapshot or input state from anyone
    /// (its only snapshot is the one it blanks); and no binding, macro, recorder, Lab, socket or page file can reach a
    /// request except the bridge commands (state, cancel, the trial).
    func testOnlyTheServiceReadsRawReportsAndOnlyRawReportsMoveIt() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        // XP-107: the tap itself is in DSRuntime's HIDConnection, so both modules are looked through; ONE-APP: DSApp wires them.
        let files = try ["ds-pad", "DSRuntime", "DSAudio", "DSApp"].flatMap {
            try FileManager.default.contentsOfDirectory(at: sources.appendingPathComponent($0), includingPropertiesForKeys: nil)
        }.filter { $0.pathExtension == "swift" }
        var tapReaders: Set<String> = [], users: Set<String> = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("observeRawReports(") { tapReaders.insert(file.lastPathComponent) }
            if text.contains("PhysicalConfirm") { users.insert(file.lastPathComponent) }
        }
        XCTAssertEqual(tapReaders, ["HIDConnection.swift", "PhysicalConfirm.swift", "AgentStillnessGuard.swift"])
        XCTAssertEqual(users, ["PhysicalConfirm.swift", "PhysicalConfirmChecks.swift", "PhysicalConfirmCues.swift", "PhysicalConfirmTuning.swift",
                               "PhysicalConfirmEvidence.swift",
                               "PageBridge+PhysicalConfirm.swift",
                               "DualSenseHID.swift",        // the service with the app's controller, for this Mac's tests
                               "ControllerWiring.swift",    // gives the service the app's controller, nothing else
                               "DesktopHosts.swift",        // hands the coordinator (DSRuntime) the claim, nothing else
                               "FactoryReset.swift",        // AC-SAFE: an owner (requests, redeems its own subject)
                               "MemoTidy.swift",            // AC-COVER B10: an owner, the same way
                               "AgentPermissions.swift",    // PICK-AGENT: an owner, the same way
                               "AgentStillnessGuard.swift"]) // PICK-GUARD: reuses PhysicalConfirm.Checks.tremor for computer-use stillness blocking
        let desktop = try String(contentsOf: sources.appendingPathComponent("DSApp/DesktopHosts.swift"), encoding: .utf8)
        XCTAssertEqual(desktop.components(separatedBy: "PhysicalConfirm").count - 1, 1)
        XCTAssertTrue(desktop.contains("confirmClaims: { PhysicalConfirm.shared.claim(&$0) }"))
        for part in ["Interface", "Gestures"] {   // the frame is blanked before the interface mode and before the gestures
            let text = try String(contentsOf: sources.appendingPathComponent("DSRuntime/InputCoordinator+\(part).swift"), encoding: .utf8)
            XCTAssertTrue(text.contains("host.confirmClaims(&input)"), part)
        }
        let service = try String(contentsOf: sources.appendingPathComponent("DSRuntime/PhysicalConfirm.swift"), encoding: .utf8)
        let takesInput = service.components(separatedBy: "\n").filter { $0.contains("func ") && ($0.contains("Snapshot") || $0.contains("InputState")) }
        XCTAssertEqual(takesInput.map { $0.trimmingCharacters(in: .whitespaces) },
                       ["package func claim(_ input: inout DesktopInput.Snapshot) {",
                        "package static func decode(_ raw: HIDConnection.RawReport) -> InputState? {"])
        let bridge = try String(contentsOf: sources.appendingPathComponent("DSRuntime/PageBridge+PhysicalConfirm.swift"), encoding: .utf8)
        XCTAssertFalse(bridge.contains(".receive("), "no page command feeds reports")
        XCTAssertFalse(bridge.contains("redeem("), "the trial's subject is never redeemed")
    }

    // ---- Registration and the page's view ----

    func testEveryCueIsRegisteredAndPlays() {
        for cue in Confirm.Cue.allCases {
            XCTAssertEqual(Names.table.events[cue.event]?.cue, cue.event)
            XCTAssertNotNil(Names.table.cues[cue.event])
            let sound = cue.render(strength: 1)
            XCTAssertGreaterThan(sound.L.count, 0); XCTAssertGreaterThan(sound.L.map(abs).max() ?? 0, 0.01, cue.event)
        }
    }

    func testThePageSeesTheRequestAndTheFailedCheck() throws {
        // A controller with no motion data: the hold runs, then check 4 fails it.
        var frames = gesture()
        for index in frames.indices { frames[index].gyro = .zero; frames[index].accel = .zero }
        let rig = ConfirmRig(); rig.start()
        rig.feed(Array(frames.prefix(200)))
        var state = PageBridge.physicalConfirmState(rig.confirm)
        XCTAssertEqual(state["active"] as? Bool, true)
        XCTAssertEqual(state["prompt"] as? String, "lab.confirm.trial.title")
        XCTAssertEqual((state["targets"] as? [String: Double])?["left"], 90)
        XCTAssertEqual((state["inRange"] as? [String: Bool])?["left"], true)
        XCTAssertGreaterThan(state["progress"] as? Double ?? 0, 0)
        XCTAssertEqual((state["gesture"] as? [String: Any])?["tolerance"] as? Double, 20)
        rig.feed(Array(frames.suffix(from: 200)))
        state = PageBridge.physicalConfirmState(rig.confirm)
        XCTAssertEqual(state["active"] as? Bool, false)
        let last = try XCTUnwrap(state["last"] as? [String: Any])
        XCTAssertEqual(last["outcome"] as? String, "untrusted")
        XCTAssertEqual(last["reason"] as? String, "tremor")
        XCTAssertNotNil(last["detail"] as? String)
    }

    // ---- After the answer: the hand lets go first (maintainer on the controller, 2026-11-30) ----

    /// The answer comes while both triggers are squeezed and both sticks pushed. Until each is let go the page sees
    /// none of it: L2 and R2 (the page keys) press nothing, and the sticks move nothing. Once let go they are the
    /// page's again, and a new pull presses.
    func testAfterTheAnswerTheHeldSticksAndTriggersStayClaimedUntilLetGo() throws {
        let rig = ConfirmRig(shared: true)
        defer { rig.reset() }
        var events: [SentEvent] = []
        let keyboard = Desk.keyboard(create: { code, down in true },
                                      post: { events.append($0) })
        let c = Desk.coordinator(configuration: ConfigFixture.value(#""base":{"l2":"tab","r2":"space"}"#),
                                         keyboard: keyboard, target: { .init(pid: 1, launch: 1) },
                                         sessionAvailable: { true })
        c.begin(.init(), at: 0)
        var t = 0.0
        func send(_ s: DesktopInput.Snapshot) { t += 0.05; c.receive(s, cause: .input, at: t); c.receive(s, cause: .tick, at: t + 0.01) }
        func presses() -> [Int64] { events.filter { $0.type == .keyDown }.map(KeyboardEventObservation.code) }
        rig.start(); rig.feed(gesture(hold: 2.6))
        _ = try XCTUnwrap(rig.proof)
        // Still squeezed after the answer, then the sticks come back, then the triggers let go.
        send(.init(l2: 0.55, r2: 0.55, leftX: 0.95, rightX: -0.95)); send(.init(l2: 0.6, r2: 0.6))
        var probe = DesktopInput.Snapshot(l2: 0.6, r2: 0.6, leftX: 0.95, rightX: -0.95)
        rig.confirm.claim(&probe)
        XCTAssertEqual([probe.l2, probe.r2, probe.leftX, probe.rightX], [0, 0, 0, 0])
        send(.init(l2: 0.05, r2: 0.05)); rig.letGo(); send(.init())
        XCTAssertEqual(presses(), [], "letting go of the gesture flips no page")
        XCTAssertFalse(rig.confirm.claimsGestureInputs)
        send(.init(l2: 1)); send(.init())
        XCTAssertEqual(presses(), [48], "a new pull is the page's")
    }

    /// Each part comes back on its own as it is let go; whatever is still held stays claimed. A refused or cancelled
    /// request holds back the same way.
    func testEachPartComesBackAsItIsLetGo() throws {
        for refused in [false, true] {
            var frames = gesture(hold: 2.6)
            if refused { for index in frames.indices { frames[index].gyro = .zero; frames[index].accel = .zero } }
            let rig = run(frames)
            XCTAssertEqual(rig.proof == nil, refused)
            XCTAssertTrue(rig.confirm.claimsGestureInputs)
            // The sticks back at centre, both triggers still in.
            var sticksBack = frames.last!; sticksBack.lx = 128; sticksBack.ly = 128; sticksBack.rx = 130; sticksBack.ry = 127
            sticksBack.sensor &+= 12_000; sticksBack.host += 0.004
            rig.confirm.receive(sticksBack.raw(.usb))
            var probe = DesktopInput.Snapshot(l2: 0.6, r2: 0.6, leftX: 0.95, rightX: -0.95)
            rig.confirm.claim(&probe)
            XCTAssertEqual([probe.l2, probe.r2, probe.leftX, probe.rightX], [0, 0, 0.95, -0.95], "refused \(refused)")
            XCTAssertEqual(rig.observers, 1)
            rig.letGo()
            XCTAssertEqual(rig.observers, 0); XCTAssertFalse(rig.confirm.claimsGestureInputs)
        }
        let cancelled = ConfirmRig(); cancelled.start(); cancelled.feed(Array(gesture().prefix(300)))
        cancelled.confirm.cancel()
        XCTAssertTrue(cancelled.confirm.claimsGestureInputs, "cancelled mid-hold: still held")
        cancelled.letGo(); XCTAssertEqual(cancelled.observers, 0)
    }

    /// A stick that never comes back under the line is handed back after `releaseLimit`; a controller that goes away
    /// hands everything back; a new request starts from nothing held.
    func testHeldPartsAreHandedBackAfterTheLimitOrWithTheController() throws {
        let limit = run(gesture(hold: 2.6))
        XCTAssertNotNil(limit.proof)
        limit.now += 5; limit.confirm.tick(); XCTAssertTrue(limit.confirm.claimsGestureInputs)
        limit.now += Confirm.Tuning.shipped.releaseLimit; limit.confirm.tick()
        XCTAssertFalse(limit.confirm.claimsGestureInputs); XCTAssertEqual(limit.observers, 0)

        let lost = run(gesture(hold: 2.6))
        lost.link = nil; lost.confirm.tick()
        XCTAssertFalse(lost.confirm.claimsGestureInputs); XCTAssertEqual(lost.observers, 0)

        let again = ConfirmRig(targets: [2, 6, 3, 7]); again.start(); again.feed(gesture(hold: 2.6))
        XCTAssertNotNil(again.proof)
        again.outcomes = []
        XCTAssertNotNil(again.start())
        XCTAssertEqual(again.observers, 1, "one tap, the new request's")
        again.confirm.cancel()
    }

    // ---- A refused hold is kept, and replays ----

    func testARefusedHoldIsKeptAsAFixtureThatReplaysToTheSameFailure() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("confirm-evidence-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for transport in [ControllerTransport.usb, .bluetooth] {
            var frames = gesture(rate: transport == .bluetooth ? 133.3 : 250)
            for index in frames.indices { frames[index].gyro = .zero; frames[index].accel = .zero }
            let rig = run(frames, as: transport)
            let failure = try XCTUnwrap(rig.failure)
            let evidence = try XCTUnwrap(rig.kept.first)
            XCTAssertEqual(evidence.transport, transport)
            XCTAssertEqual(evidence.reports.count, frames.filter { $0.host <= rig.now }.count, "every report up to the answer")
            let file = try evidence.write(to: folder, at: Date(timeIntervalSince1970: transport == .usb ? 1 : 2))
            let data = try Data(contentsOf: file)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["failure"] as? String, failure.description)
            XCTAssertEqual(Set(object.keys), ["failure", "transport", "targets", "reports"], "nothing else: no serial, name or address")
            // Replayed the way `testRecordedFixturesConfirm` replays a recording.
            let fixture = try JSONDecoder().decode(RecordedConfirm.self, from: data)
            let step = 360.0 / Double(Confirm.Tuning.shipped.directions)
            let replay = ConfirmRig(targets: [Int(fixture.targets.left / step), Int(fixture.targets.right / step)])
            replay.link = transport; replay.start()
            for report in fixture.reports where replay.outcome == nil {
                replay.now = report.t
                let bytes = try report.bytes()
                replay.confirm.receive(.init(report: HIDInputReport(reportID: UInt32(bytes[0]), bytes: bytes, transport: transport),
                                             transport: transport, host: report.t))
            }
            XCTAssertEqual(replay.failure, failure, "\(transport)")
        }
        for second in 3..<10 { try rig().write(to: folder, at: Date(timeIntervalSince1970: Double(second))) }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names.count, Confirm.Evidence.kept, "only the newest are kept")
        XCTAssertEqual(names.last, "refused-\(Self.stamp(9)).json")
        func rig() -> Confirm.Evidence {
            .init(failure: .init(check: .tremor, detail: "zero"), transport: .usb, targets: .init(left: 0, right: 90), reports: [])
        }
    }
    private static func stamp(_ second: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: Date(timeIntervalSince1970: second))
    }

    /// A confirmed hold, a cancelled one and one from another Mac leave nothing.
    func testOnlyARefusedHoldWithReportsIsKept() {
        let confirmed = run(gesture(hold: 2.6)); XCTAssertNotNil(confirmed.proof); XCTAssertTrue(confirmed.kept.isEmpty)
        let cancelled = ConfirmRig(); cancelled.start(); cancelled.feed(Array(gesture().prefix(300))); cancelled.confirm.cancel()
        XCTAssertTrue(cancelled.kept.isEmpty)
        let remote = ConfirmRig(); remote.start(); remote.feed(gesture(), as: .remote)
        XCTAssertNotNil(remote.failure); XCTAssertTrue(remote.kept.isEmpty)
        XCTAssertTrue(AppOutputFilter.whitelist.keys.contains(Confirm.Evidence.logLine), "the App log keeps the line")
    }
}

/// A recording from a real controller: its raw input reports
/// and the fixed targets the person was asked for. Nothing else is in it.
struct RecordedConfirm: Decodable {
    struct Targets: Decodable { var left: Double, right: Double }
    struct Report: Decodable {
        var t: Double
        var hex: String
        func bytes() throws -> [UInt8] {
            var bytes: [UInt8] = [], index = hex.startIndex
            while index < hex.endIndex {
                let next = hex.index(index, offsetBy: 2)
                guard let byte = UInt8(hex[index..<next], radix: 16) else { throw CocoaError(.coderInvalidValue) }
                bytes.append(byte); index = next
            }
            return bytes
        }
    }
    var transport: String
    var targets: Targets
    var reports: [Report]
}
