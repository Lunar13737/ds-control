import AppKit
import PAL
import XboxCore
import PlatformXboxMac
import XCTest
@testable import XboxDesk

final class XboxHostTests: XCTestCase {
    func testOnlyTheMainApplicationOwnsXbox() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        XCTAssertNotNil(manifest.range(of: #"\.target\(\s*name:\s*"XboxDesk""#, options: .regularExpression))
        XCTAssertNotNil(manifest.range(of: #"\.executableTarget\(\s*name:\s*"ds-pad",\s*dependencies:\s*\[[^\]]*"XboxDesk""#,
                                       options: .regularExpression))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/XboxDesk/main.swift").path))
    }

    func testBlockedHostReportsOnlyStatusAndNeverArmsFromAConnection() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("xbox.html")
        try Data("<!doctype html>".utf8).write(to: page)
        let dashboard = Dashboard(page: page)
        let host = ControllerWiring(dashboard, store: XboxStore(directory: folder))
        defer { host.finish(); dashboard.finish() }
        // Feed the backend callbacks directly. Don't start an actual controller,
        // capture any input, request permissions, send events or open a window.
        var blocked = true
        host.outputBlocked = { blocked }
        host.backend.onStatus("xbox", "connected", "ble")
        host.backend.onSample(ControllerSample())
        let snapshot = host.diagnostics
        XCTAssertEqual(snapshot["connected"] as? Bool, true)
        XCTAssertEqual(snapshot["link"] as? String, "ble")
        XCTAssertEqual(snapshot["blocked"] as? Bool, true)
        XCTAssertEqual(snapshot["admission"] as? String, "paused")
        XCTAssertEqual(snapshot["enabled"] as? Bool, false)
        XCTAssertEqual(snapshot["active"] as? Bool, false)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(snapshot))
        XCTAssertEqual(Set(snapshot.keys), ["connected", "link", "trusted", "posting", "tested", "enabled",
                                            "active", "status", "blocked", "admission"])
        blocked = false
        host.backend.onSample(ControllerSample(buttons: ["a"]))
        XCTAssertEqual(host.diagnostics["blocked"] as? Bool, false)
        XCTAssertEqual(host.diagnostics["enabled"] as? Bool, false)
        XCTAssertEqual(host.diagnostics["active"] as? Bool, false)
    }
}
