// Exercise the actual window bridge and connection on the shared fake engine. No HID or OS events.
import DSApp
import DSRuntime
import PAL
import XCTest
@testable import DSTesting

final class XboxPageTests: XCTestCase {
    func testCableShowsUSBAndChangingLinksReleasesBeforeRearming() throws {
        let rig = try PageRig()
        defer { rig.close() }
        let runtime = rig.pad.pad.connection
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        let before = runtime.xboxSessionID
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertEqual(rig.pad.injector.heldButtons, .left)
        runtime.xboxConnected(true, transport: .usb)
        XCTAssertTrue(rig.pad.injector.nothingHeld)
        XCTAssertNotEqual(before, runtime.xboxSessionID)
        XCTAssertEqual(runtime.device?.transport, .usb)
        runtime.xboxInput(.init(buttons: ["a"]))
        XCTAssertTrue(runtime.xboxAwaitingNeutral)
        XCTAssertTrue(rig.pad.injector.nothingHeld)
        runtime.xboxInput(.init())
        let live = try XCTUnwrap(PageStatus.liveInput(runtime))
        XCTAssertEqual((live["controller"] as? [String: String])?["link"], "usb")
        rig.page.window.show()
        rig.window.visibility(true)
        try rig.ask("getSnapshot")
        let status = try XCTUnwrap(rig.answer("getSnapshot")?["result"] as? [String: Any])
        XCTAssertEqual((status["connection"] as? [String: Any])?["transport"] as? String, "usb")
        XCTAssertEqual((status["controller"] as? [String: String])?["link"], "usb")
        runtime.xboxInput(.init(buttons: ["view", "menu"]))
        runtime.xboxConnected(false)
        runtime.xboxConnected(true, transport: .bluetooth)
        runtime.xboxInput(.init())
        XCTAssertTrue(runtime.xboxIsPaused)
        XCTAssertEqual(runtime.device?.transport, .bluetooth)
    }

    func testLiveAndStatusAgreeWhilePausedAndReturnToHID() throws {
        let rig = try PageRig()
        defer { rig.close() }
        let runtime = rig.pad.pad.connection
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        runtime.xboxPaused(true)
        rig.page.window.show()
        rig.window.visibility(true)
        func snapshot() throws -> [String: Any] {
            try rig.ask("getSnapshot")
            return try XCTUnwrap(rig.answer("getSnapshot")?["result"] as? [String: Any])
        }
        let status = try snapshot()
        let connection = try XCTUnwrap(status["connection"] as? [String: Any])
        XCTAssertEqual(connection["deviceName"] as? String, "Xbox")
        XCTAssertEqual(connection["state"] as? String, "connected")
        XCTAssertEqual(connection["transport"] as? String, "bluetooth")
        let identity = try XCTUnwrap(status["controller"] as? [String: String])
        XCTAssertEqual(identity["family"], "xbox")
        XCTAssertFalse(try XCTUnwrap(identity["session"]).isEmpty)
        XCTAssertEqual(status["desktopEnabled"] as? Bool, false)
        XCTAssertTrue(status["battery"] is NSNull)
        XCTAssertTrue(status["audioHelper"] is NSNull)
        XCTAssertEqual(rig.refreshed, 0)

        runtime.xboxInput(.init(buttons: ["a", "lb", "share"], lx: 0.4, ly: -0.8, rt: 0.73))
        let live = try XCTUnwrap(PageStatus.liveInput(runtime))
        XCTAssertEqual(live["controller"] as? [String: String], identity)
        XCTAssertEqual(Set(try XCTUnwrap(live["buttons"] as? [String])), ["cross", "l1", "touchpad"])
        XCTAssertNil(live["motion"])
        XCTAssertEqual((live["sticks"] as? [String: [String: Double]])?["left"], ["x": 0.4, "y": -0.8])
        XCTAssertEqual((live["triggers"] as? [String: Double])?["r2"], 0.73)

        runtime.xboxConnected(false)
        XCTAssertNil(try snapshot()["controller"])
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        XCTAssertNotEqual((try snapshot()["controller"] as? [String: String])?["session"], identity["session"])
        runtime.xboxConnected(false)
        rig.pad.plugIn()
        let restored = try snapshot()
        XCTAssertNil(restored["controller"])
        XCTAssertEqual((restored["connection"] as? [String: Any])?["deviceName"] as? String, "DualSense")
        XCTAssertNil(PageStatus.liveInput(runtime)?["controller"])
    }

    func testPageMustRequestExplicitResumeAndCannotRunMacroWhileStopped() throws {
        let rig = try PageRig()
        defer { rig.close() }
        let runtime = rig.pad.pad.connection
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        runtime.xboxPaused(true)
        var count = 0
        runtime.xboxResumeRequested = { count += 1 }
        rig.page.window.show()
        rig.window.visibility(true)
        try rig.ask("getSnapshot")
        try rig.ask("padText", ["action": "begin"])
        XCTAssertEqual(rig.answer("padText")?["ok"] as? Bool, false)
        XCTAssertTrue(rig.pad.toggled.isEmpty)
        try rig.ask("testMacro", ["macro": []])
        XCTAssertEqual((rig.answer("testMacro")?["error"] as? [String: Any])?["code"] as? String, "UNAVAILABLE")
        XCTAssertEqual(count, 0)
        try rig.ask("enableDesktop")
        XCTAssertEqual(count, 1)
        XCTAssertEqual(rig.answer("enableDesktop")?["ok"] as? Bool, false)
        XCTAssertTrue(runtime.xboxIsPaused)
        runtime.xboxResumeRequested = { [weak runtime] in runtime?.xboxPaused(false) }
        try rig.ask("enableDesktop")
        XCTAssertEqual(rig.answer("enableDesktop")?["ok"] as? Bool, true)
        XCTAssertFalse(runtime.xboxIsPaused)
    }

    func testPageRefusesAResumeThatCrossedAnAttachmentBoundary() throws {
        let rig = try PageRig()
        defer { rig.close() }
        let runtime = rig.pad.pad.connection
        runtime.xboxConnected(true)
        runtime.xboxInput(.init())
        runtime.xboxPaused(true)
        runtime.xboxResumeRequested = { [weak runtime] in
            runtime?.xboxConnected(false)
            runtime?.xboxConnected(true)
            runtime?.xboxInput(.init())
        }
        rig.page.window.show()
        rig.window.visibility(true)
        try rig.ask("enableDesktop")
        XCTAssertEqual(rig.answer("enableDesktop")?["ok"] as? Bool, false)
        XCTAssertTrue(runtime.xboxIsPaused)
    }

    func testPageDoesNotAdvertiseAdaptiveTriggerEffectsForXboxLab() throws {
        let rig = try PageRig()
        defer { Lab.shared.stop(); rig.close() }
        rig.pad.pad.connection.xboxConnected(true)
        rig.page.window.show()
        rig.window.visibility(true)
        try rig.ask("labCapture", ["on": true, "touch": true, "effect": "bow"])
        let response = try XCTUnwrap(rig.answer("labCapture")?["result"] as? [String: Any])
        XCTAssertEqual(response["capturing"] as? Bool, true)
        XCTAssertEqual(response["effects"] as? [String], [])
        XCTAssertFalse(Lab.shared.touchClaimed)
        XCTAssertEqual(Lab.shared.effect, "off")
    }
}
