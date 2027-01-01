@testable import PlatformXboxMac
import XCTest

/// Deterministic engine and player doubles. No device discovery, hardware
/// output, timers, audio sessions or system preferences are involved.
final class XboxPulseTests: XCTestCase {
    private final class Motors {
        var time = 0.0
        lazy var pulses = ControllerPulses(now: { [unowned self] in time })
        var localities = ["default", "leftHandle", "rightHandle", "leftTrigger", "rightTrigger"]
        var actions = [String](), effects = [ControllerPulses.Effect]()
        var fail = [String: String]()
        var interruptions = [(ControllerPulses.Interruption) -> Void]()
        var completions = [(Int?) -> Void]()
        func count(_ name: String) -> Int { pulses.diagnostics[name] as? Int ?? -1 }
        func value(_ name: String) -> String? { pulses.diagnostics[name] as? String }
        func attempt(_ action: String, _ key: String) throws {
            actions.append(action + " " + key)
            if fail[key] == action { throw NSError(domain: "test-only", code: 41) }
        }
        func play(_ key: String = "default", usb: Bool = true, intensity: Double = 0.8,
                  sharpness: Double = 0.5, duration: Double = 0.1) -> Bool {
            pulses.play(key, intensity: intensity, sharpness: sharpness, duration: duration, wired: usb, supported: localities) {
                [unowned self] key, event in
                actions.append("open " + key)
                guard fail[key] != "create" else { return nil }
                interruptions.append(event)
                return .init(start: { [unowned self] in try attempt("engineStart", key) },
                             stop: { [unowned self] in actions.append("stop " + key) },
                             make: { [unowned self] effect in
                    try attempt("makePlayer", key)
                    if fail[key] == "muted" { return nil }
                    effects.append(effect)
                    return .init(start: { [unowned self] in
                        try attempt("playerStart", key)
                        completions.append($0)
                    }, stop: { [unowned self] in try attempt("playerStop", key) })
                })
            }
        }
    }

    func testUSBPreparesBothHandlesBeforeEitherStartsAndReusesEngines() {
        let m = Motors()
        XCTAssertTrue(m.play())
        XCTAssertEqual(m.actions, ["open leftHandle", "engineStart leftHandle", "makePlayer leftHandle",
                                   "open rightHandle", "engineStart rightHandle", "makePlayer rightHandle",
                                   "playerStart leftHandle", "playerStart rightHandle"])
        XCTAssertEqual(m.value("lastLocality"), "leftHandle+rightHandle")
        XCTAssertEqual(m.count("accepted"), 1)
        m.time = 0.1
        m.completions.forEach { $0(nil) }
        XCTAssertEqual(m.value("stage"), "finished")
        XCTAssertTrue(m.play())
        XCTAssertEqual(m.count("engineStarts"), 2)
        XCTAssertEqual(m.count("stops"), 0)
        m.time = 0.11
        m.pulses.stop(); m.pulses.stop()
        XCTAssertEqual(m.count("earlyStops"), 1)
        XCTAssertEqual(m.actions.filter { $0.hasPrefix("playerStop") }.count, 2)
        m.pulses.disconnect()
        XCTAssertEqual(m.count("engineStops"), 2)
    }

    func testWirelessPrefersDefaultWiredPrefersSeparateHandlesAndDirectProbesStayExact() {
        let m = Motors()
        m.localities += ["all", "handles"]
        XCTAssertTrue(m.play(usb: false))
        XCTAssertEqual(m.value("lastLocality"), "default")
        XCTAssertTrue(m.play())
        XCTAssertEqual(m.value("lastLocality"), "leftHandle+rightHandle")
        XCTAssertTrue(m.play("leftHandle", intensity: 1.8, sharpness: -0.1, duration: 3))
        XCTAssertEqual(m.value("lastLocality"), "leftHandle")
        XCTAssertEqual(m.effects.last?.intensity, 1)
        XCTAssertEqual(m.effects.last?.sharpness, 0)
        XCTAssertEqual(m.effects.last?.duration, 0.25)
        XCTAssertEqual(m.count("lastDurationMS"), 250)
        m.fail["rightHandle"] = "playerStart"
        XCTAssertFalse(m.play("rightHandle"))
        XCTAssertEqual(m.count("fallbacks"), 0)
        XCTAssertEqual(m.value("lastFailure"), "playerStart")
        XCTAssertEqual(m.count("errorCode"), 41)
    }

    func testGroupedHandlesAreUsedIfBothIndividualPlayersRejectTheEffect() {
        let m = Motors()
        m.localities += ["all", "handles"]
        m.fail = ["leftHandle": "playerStart", "rightHandle": "playerStart"]
        XCTAssertTrue(m.play())
        XCTAssertEqual(m.value("lastLocality"), "handles")
        XCTAssertEqual(m.count("fallbacks"), 1)
        XCTAssertEqual(m.count("accepted"), 1)
    }

    func testOnlyAdvertisedLocalitiesCanPlayAndFailedHandlesFallBackOnce() {
        let m = Motors()
        m.localities = ["leftTrigger", "rightTrigger"]
        XCTAssertFalse(m.play())
        XCTAssertFalse(m.play("leftHandle"))
        XCTAssertTrue(m.actions.isEmpty)
        m.localities += ["default", "leftHandle", "rightHandle"]
        m.fail = ["leftHandle": "create", "rightHandle": "engineStart"]
        XCTAssertTrue(m.play())
        XCTAssertEqual(m.value("lastLocality"), "default")
        XCTAssertEqual(m.count("fallbacks"), 1)
        XCTAssertEqual(m.count("engineFailures"), 2)
        XCTAssertEqual(m.count("failures"), 2)
        XCTAssertEqual(m.count("requests"), 3)
        XCTAssertEqual(m.count("accepted"), 1)
        XCTAssertFalse(m.actions.contains { $0.contains("Trigger") })
        m.fail = ["leftHandle": "makePlayer"]
        XCTAssertTrue(m.play())
        XCTAssertEqual(m.value("lastLocality"), "rightHandle")
        XCTAssertEqual(m.count("fallbacks"), 1, "Do not double a partially accepted cue")
    }

    func testInvalidAndRejectedRequestsNeverReportAcceptedOrExposeErrorText() throws {
        let m = Motors()
        XCTAssertFalse(m.play(intensity: .nan))
        XCTAssertFalse(m.play(sharpness: .infinity))
        XCTAssertFalse(m.play(duration: -1))
        XCTAssertFalse(m.play(intensity: 0))
        XCTAssertTrue(m.actions.isEmpty)
        for stage in ["create", "engineStart", "muted", "makePlayer", "playerStart"] {
            m.fail["leftHandle"] = stage
            XCTAssertFalse(m.play("leftHandle"))
            XCTAssertEqual(m.value("lastFailure"), stage)
        }
        XCTAssertEqual(m.count("accepted"), 0)
        XCTAssertEqual(m.count("failures"), 9)
        let data = try JSONSerialization.data(withJSONObject: m.pulses.diagnostics)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("test-only"))
    }

    func testStaleCallbacksCannotCancelNewPlayersOrReopenAfterDisconnect() {
        let m = Motors()
        XCTAssertTrue(m.play("rightHandle"))
        XCTAssertTrue(m.play("rightHandle"))
        m.completions[0](41)
        XCTAssertEqual(m.value("stage"), "accepted")
        m.interruptions[0](.reset)
        XCTAssertEqual(m.count("engineResets"), 1)
        XCTAssertTrue(m.play("rightHandle"))
        m.interruptions[0](.stopped(6))
        m.completions[1](nil)
        XCTAssertEqual(m.value("stage"), "accepted")
        m.interruptions[1](.stopped(3))
        XCTAssertEqual(m.count("stopReason"), 3)
        XCTAssertTrue(m.play("rightHandle"))
        XCTAssertEqual(m.count("engineStarts"), 3)
        m.pulses.disconnect()
        let actions = m.actions
        m.interruptions.forEach { $0(.reset) }
        m.completions.forEach { $0(41) }
        XCTAssertEqual(m.actions, actions)
        XCTAssertEqual(m.count("engineResets"), 1)
        XCTAssertEqual(m.count("engineFailures"), 0)
    }

    func testAsynchronousErrorsAndFailedStopsRetireOnlyThatEngine() {
        let m = Motors()
        XCTAssertTrue(m.play())
        m.completions[0](76)
        XCTAssertEqual(m.value("lastFailure"), "playback")
        XCTAssertEqual(m.count("errorCode"), 76)
        m.fail["rightHandle"] = "playerStop"
        m.pulses.stop()
        XCTAssertEqual(m.value("lastFailure"), "playerStop")
        XCTAssertEqual(m.count("engineStops"), 2)
        XCTAssertTrue(m.play())
        XCTAssertEqual(m.count("engineStarts"), 4)
    }
}
