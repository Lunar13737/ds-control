import IOKit
import XCTest
@testable import PlatformMac

/// Synthetic endpoints only. No device is opened, even when a controller is present.
final class MacXboxGripsTests: XCTestCase {
    /// Fire even a cancelled callback to model an expiry already on its way.
    private final class Deadlines {
        var delays = [Double](), tasks = [() -> Void](), cancelled = [Int]()
        func after(_ delay: Double, _ task: @escaping () -> Void) -> () -> Void {
            let index = tasks.count
            delays.append(delay)
            tasks.append(task)
            return { [weak self] in self?.cancelled.append(index) }
        }
    }

    func testOnlyKnownPhysicalWiredGamepadMatches() {
        let fields: [String: Any] = [
            "VendorID": 0x045e, "ProductID": 0x0b12, "Transport": "USB",
            "PrimaryUsagePage": 1, "PrimaryUsage": 5, "MaxOutputReportSize": 13,
            "CFBundleIdentifier": "com.apple.gamecontroller.driver.XboxGamepad", "IOUserClass": "XboxSeriesXGamepad"
        ]
        XCTAssertTrue(MacXboxGrips.matches(fields))
        var real = fields
        real["GCSyntheticDevice"] = false
        XCTAssertTrue(MacXboxGrips.matches(real))
        real["GCSyntheticDevice"] = "unknown"
        XCTAssertFalse(MacXboxGrips.matches(real))
        for key in fields.keys {
            var missing = fields
            missing[key] = nil
            XCTAssertFalse(MacXboxGrips.matches(missing), key)
        }
        let wrong: [String: Any] = ["VendorID": 0x054c, "ProductID": 0x0b13, "Transport": "Bluetooth",
                                    "PrimaryUsage": 6, "GCSyntheticDevice": true, "MaxOutputReportSize": 12,
                                    "PrimaryUsagePage": 2, "CFBundleIdentifier": "other", "IOUserClass": "XboxOneSGamepad"]
        for (key, value) in wrong {
            var changed = fields
            changed[key] = value
            XCTAssertFalse(MacXboxGrips.matches(changed), key)
        }
    }

    func testFiniteGripOnlyPayload() throws {
        XCTAssertNil(MacXboxGrips.report(.nan, 0, 0.1))
        XCTAssertNil(MacXboxGrips.report(1, .nan, 0.1))
        XCTAssertNil(MacXboxGrips.report(1, 1, .infinity))
        XCTAssertNil(MacXboxGrips.report(0, 0, 0.1))
        XCTAssertNil(MacXboxGrips.report(1, 0, -1))
        XCTAssertEqual(MacXboxGrips.report(2, -1, 4), [9, 0, 0, 9, 0, 3, 0, 0, 100, 45, 25, 0, 0])
        let test = try XCTUnwrap(MacXboxGrips.report(0.9, 0.45, 0.24))
        XCTAssertEqual(test.count, 13)
        XCTAssertEqual(test[10], 24)
        XCTAssertEqual(test[11...], [0, 0])
        XCTAssertTrue((60...90).contains(test[8]) && (60...90).contains(test[9]))
    }

    func testStopAndReplacementNeverWriteToANewController() {
        var events: [(UInt64, UInt8)] = []
        let motor = MacXboxGrips(connect: { id in
            ({ bytes in events.append((id, bytes[8])); return kIOReturnSuccess }, kIOReturnSuccess)
        })
        XCTAssertTrue(motor.play(1, 0.5, 0, 0.1))
        XCTAssertTrue(motor.play(1, 1, 0, 0.1))
        XCTAssertTrue(motor.play(2, 0.3, 0, 0.1))
        motor.stop(); motor.stop(); motor.detach()
        XCTAssertEqual(events.map { $0.0 }, [1, 1, 1, 2, 2])
        XCTAssertEqual(events.map { $0.1 }, [50, 100, 0, 30, 0])
    }

    func testNoRetryOnDeniedConnectionOrFailedWriteUntilReadmission() {
        var opens = 0, writes = 0
        let motor = MacXboxGrips(connect: { _ in
            opens += 1
            if opens == 1 { return (nil, kIOReturnNotPermitted) }
            return ({ _ in writes += 1; return kIOReturnAborted }, kIOReturnSuccess)
        })
        for _ in 0..<3 { XCTAssertFalse(motor.play(1, 1, 1, 0.1)) }
        XCTAssertEqual(opens, 1)
        XCTAssertEqual(writes, 0)
        motor.detach()
        for _ in 0..<3 { XCTAssertFalse(motor.play(1, 1, 1, 0.1)) }
        XCTAssertEqual(opens, 2)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(motor.diagnostics["accepted"] as? Int, 0)
    }

    func testOnlyLatestGenerationCanStopEvenAcrossReadmissionOfSameEndpoint() {
        let deadlines = Deadlines()
        var events = [UInt8]()
        let motor = MacXboxGrips(connect: { _ in
            ({ events.append($0[8]); return kIOReturnSuccess }, kIOReturnSuccess)
        }, schedule: deadlines.after)
        XCTAssertTrue(motor.play(1, 0.5, 0, 0.05))
        XCTAssertTrue(motor.play(1, 0.6, 0, 4))
        XCTAssertEqual(deadlines.delays, [0.05, 0.25])
        XCTAssertEqual(deadlines.cancelled, [0])
        deadlines.tasks[0]()
        XCTAssertEqual(events, [50, 60])
        motor.detach()
        XCTAssertTrue(motor.play(1, 0.8, 0, 0.1))
        deadlines.tasks[1]()
        XCTAssertEqual(events, [50, 60, 0, 80])
        deadlines.tasks[2](); deadlines.tasks[2](); motor.stop()
        XCTAssertEqual(events, [50, 60, 0, 80, 0])
        XCTAssertEqual(motor.diagnostics["stops"] as? Int, 2)
    }

    func testTimeoutAlwaysQueuesOneSilenceAndDoesNotAcknowledgeOrRetry() {
        let deadlines = Deadlines()
        var reports = [[UInt8]](), opens = 0
        let motor = MacXboxGrips(connect: { _ in
            opens += 1
            return ({ bytes in
                reports.append(bytes)
                return kIOReturnTimeout
            }, kIOReturnSuccess)
        }, schedule: deadlines.after)
        XCTAssertFalse(motor.play(1, 1, 0, 0.16))
        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(reports.last, [9, 0, 0, 9, 0, 3, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertTrue(deadlines.tasks.isEmpty)
        XCTAssertFalse(motor.play(1, 1, 0, 0.16))
        motor.stop(); motor.detach()
        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(opens, 1)
        XCTAssertEqual(motor.diagnostics["stage"] as? String, "rejected")
        XCTAssertEqual(motor.diagnostics["errorCode"] as? UInt32, UInt32(bitPattern: kIOReturnTimeout))
        XCTAssertEqual(motor.diagnostics["stopFailures"] as? Int, 1)
        XCTAssertEqual(motor.diagnostics["accepted"] as? Int, 0)
    }

    func testFailedReplacementStillStopsTheEarlierPulseWithoutAnExtraTimer() {
        let deadlines = Deadlines()
        var events = [UInt8]()
        let motor = MacXboxGrips(connect: { _ in
            ({ bytes in
                events.append(bytes[8])
                return events.count == 2 ? kIOReturnAborted : kIOReturnSuccess
            }, kIOReturnSuccess)
        }, schedule: deadlines.after)
        XCTAssertTrue(motor.play(1, 0.8, 0, 0.24))
        XCTAssertFalse(motor.play(1, 0.7, 0, 0.16))
        XCTAssertEqual(events, [80, 70, 0])
        XCTAssertFalse(motor.play(1, 0.4, 0, 0.16))
        XCTAssertEqual(deadlines.tasks.count, 1)
        deadlines.tasks[0](); motor.stop(); motor.detach()
        XCTAssertEqual(events, [80, 70, 0])
        XCTAssertEqual(motor.diagnostics["stage"] as? String, "rejected")
        XCTAssertEqual(motor.diagnostics["accepted"] as? Int, 1)
        XCTAssertEqual(motor.diagnostics["stops"] as? Int, 1)
    }

    func testFailedStopDisablesStartsUntilDetachAndFreshAdmission() {
        let deadlines = Deadlines()
        var events = [UInt8](), opens = 0
        let motor = MacXboxGrips(connect: { _ in
            opens += 1
            return ({ bytes in
                events.append(bytes[8])
                return opens == 1 && bytes[8] == 0 ? kIOReturnNoDevice : kIOReturnSuccess
            }, kIOReturnSuccess)
        }, schedule: deadlines.after)
        XCTAssertTrue(motor.play(1, 0.8, 0, 0.24))
        motor.stop()
        XCTAssertFalse(motor.play(1, 0.7, 0, 0.24))
        XCTAssertEqual(motor.diagnostics["stage"] as? String, "stopFailed")
        XCTAssertEqual(motor.diagnostics["stopFailures"] as? Int, 1)
        motor.detach()
        XCTAssertTrue(motor.play(1, 0.6, 0, 0.24))
        deadlines.tasks[0](); motor.stop()
        XCTAssertEqual(opens, 2)
        XCTAssertEqual(events, [80, 0, 60, 0])
    }

    func testRevocationDuringSubmissionCannotScheduleOrAcknowledgePlayback() {
        let deadlines = Deadlines()
        var events = [UInt8]()
        weak var current: MacXboxGrips?
        let motor = MacXboxGrips(connect: { _ in
            ({ bytes in
                events.append(bytes[8])
                if bytes[8] > 0 { current?.detach() }
                return kIOReturnSuccess
            }, kIOReturnSuccess)
        }, schedule: deadlines.after)
        current = motor
        XCTAssertFalse(motor.play(1, 0.9, 0, 0.16))
        XCTAssertEqual(events, [90, 0])
        XCTAssertTrue(deadlines.tasks.isEmpty)
        XCTAssertEqual(motor.diagnostics["accepted"] as? Int, 0)
    }

    func testDiscardingActiveTransportCancelsDeadlineAndStopsOnce() {
        let deadlines = Deadlines()
        var events = [UInt8]()
        var motor: MacXboxGrips? = MacXboxGrips(connect: { _ in
            ({ events.append($0[8]); return kIOReturnSuccess }, kIOReturnSuccess)
        }, schedule: deadlines.after)
        XCTAssertTrue(motor?.play(1, 0.5, 0, 0.1) == true)
        motor = nil
        XCTAssertEqual(events, [50, 0])
        XCTAssertEqual(deadlines.cancelled, [0])
        deadlines.tasks[0]()
        XCTAssertEqual(events, [50, 0])
    }
}
