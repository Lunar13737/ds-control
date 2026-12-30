import PAL
import XboxCore
import XCTest

final class AuthorityTests: XCTestCase {
    private let gate = ApprovalGate()

    @discardableResult private func ask(_ mode: String = "confirm", _ actions: [Int] = [240],
                                        trusted: Bool = true) -> Bool {
        gate.request(mode, actions: actions, target: "editor", session: "one", generation: 7, now: 10, trusted: trusted)
    }

    private func decide(_ buttons: Set<String>, target: String = "editor", session: String = "one",
                        generation: Int = 7, now: Double = 11, visible: Bool = true, trusted: Bool = true) -> Int? {
        gate.decide(buttons, target: target, session: session, generation: generation, now: now,
                    visible: visible, trusted: trusted)
    }

    func testT16NoPhysicalEvidenceNoDelegationNoAutomaticGrants() {
        for mode in ["direct", "auto", "unattended", "script", "motion", "unknown", ""] {
            XCTAssertFalse(ask(mode))
            XCTAssertFalse(gate.pending)
        }
        XCTAssertFalse(ask(trusted: false))
        for params in [[], [0], [241], [240, 240], [240, -240]] {
            XCTAssertFalse(ask("confirm", params))
        }
        XCTAssertFalse(ask("guide", [240, 240]))
        XCTAssertTrue(ask())
        XCTAssertNil(decide([]))
        XCTAssertFalse(ask("confirm", [-240]), "a second action must invalidate the first")
        XCTAssertFalse(gate.pending)
        XCTAssertNil(decide(["a"]))
        XCTAssertTrue(ask())
        XCTAssertNil(decide([]))
        XCTAssertNil(decide(["a"], trusted: false))
        XCTAssertFalse(gate.pending)
    }

    func testT17BindEachChoiceToOneFreshVisibleEdge() {
        XCTAssertTrue(ask())
        XCTAssertNil(decide(["a"]), "pre-held A must never approve")
        XCTAssertTrue(ask())
        XCTAssertNil(decide([], now: 10))
        XCTAssertEqual(decide(["a"], now: 69.999), 240)
        XCTAssertFalse(gate.pending)
        XCTAssertNil(decide(["a"], now: 69.999))
        XCTAssertTrue(ask("guide", [240, -240]))
        XCTAssertNil(gate.choice)
        gate.choose(1)
        XCTAssertEqual(gate.choice, 240)
        XCTAssertNil(decide([]))
        gate.choose(1)
        XCTAssertEqual(gate.choice, -240)
        XCTAssertNil(decide(["a"]), "a selection change consumes prior readiness")
        XCTAssertTrue(ask("guide", [240, -240]))
        gate.choose(-1)
        XCTAssertNil(decide([]))
        XCTAssertEqual(decide(["a"]), -240)
        XCTAssertNil(decide(["a"]))
    }

    func testT17EveryInvalidationBurnsTheRequest() {
        let invalidations: [() -> Int?] = [
            { self.decide(["a"], target: "other") }, { self.decide(["a"], session: "two") },
            { self.decide(["a"], generation: 8) }, { self.decide(["a"], now: 70) },
            { self.decide(["a"], now: 70.001) }, { self.decide(["a"], visible: false) },
            { self.decide(["b"]) }, { self.decide(["b", "a"]) }, { self.decide(["view", "menu", "a"]) },
            { self.gate.cancel(); return nil }
        ]
        for (i, invalidate) in invalidations.enumerated() {
            XCTAssertTrue(ask())
            XCTAssertNil(decide([]))
            XCTAssertNil(invalidate(), "case \(i)")
            XCTAssertFalse(gate.pending, "case \(i)")
            XCTAssertNil(decide(["a"]))
        }
    }

    func testT18HidingIsNotCancellationAndLateCompletionsAreIgnored() throws {
        let run = AssistantRun()
        run.show()
        let first = try XCTUnwrap(run.begin())
        XCTAssertNil(run.begin())
        run.hide()
        XCTAssertFalse(run.visible)
        XCTAssertTrue(run.busy)
        XCTAssertTrue(run.finish(first))
        XCTAssertFalse(run.finish(first))
        run.show()
        let second = try XCTUnwrap(run.begin())
        run.stop()
        run.stop()
        XCTAssertTrue(run.visible)
        XCTAssertFalse(run.busy)
        let third = try XCTUnwrap(run.begin())
        XCTAssertFalse(run.finish(second))
        XCTAssertTrue(run.busy)
        XCTAssertTrue(run.finish(third))
    }

    func testT18EmergencyBeatsSimultaneousApprovalInBothOrders() {
        for first in ["view", "menu"] {
            let engine = FusionEngine()
            var context = FusionContext()
            context.prompt = true
            _ = engine.step(.init(), now: 0, context: context)
            _ = engine.step(.init(buttons: [first]), now: 0.01, context: context)
            let sample = ControllerSample(buttons: ["view", "menu", "a"])
            let effects = engine.step(sample, now: 10, context: context)
            XCTAssertEqual(effects.first, .stop)
            XCTAssertFalse(effects.contains(.action("approve")))
            XCTAssertTrue(engine.step(sample, now: 10.001, context: context).isEmpty)
        }
    }
}
