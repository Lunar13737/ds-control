import DSBase
import DSConfig
import DSRuntime
import Foundation
import XCTest
@testable import DSTesting

/// The normal suite checks the native fixtures without needing node_modules.
/// On macOS, run both halves with the Node from ui/.nvmrc on PATH:
/// DS_XBOX_PLAN_CROSS=1 swift test -j 3 --filter XboxPlanRoundTripTests
final class XboxPlanRoundTripTests: XCTestCase {
    private func seeds() throws -> [String: Configuration] {
        let stock = Configuration.shipped
        var root = stock.object()
        var base = try XCTUnwrap(root["base"] as? [String: String])
        var macros = try XCTUnwrap(root["macros"] as? [String: Any])
        var triggers = try XCTUnwrap(root["triggers"] as? [String: String])
        base["triangle"] = "binding:1"
        macros["binding:1"] = ["keyCodes": [51], "mode": "tap"] as [String: Any]
        macros["user:jump"] = ["steps": [["open": "com.openai.codex"]]]
        triggers["chord:r1+triangle"] = "user:jump"
        root["base"] = base
        root["macros"] = macros
        root["triggers"] = triggers
        root["wheel"] = ["up": ["name": "Jump", "symbol": "star", "action": "user:jump"]]
        root["editedAt"] = ["base.triangle": 123]
        root["apps"] = ["org.example.editor": ["base": ["r3": "save"]]]
        func read(_ object: [String: Any]) throws -> Configuration {
            try Configuration.validated(JSONSerialization.data(withJSONObject: object), complete: true)
        }
        let custom = try read(root)
        // An override identical to a new Global action would vanish when Swift writes sparse app layers.
        let actions = try XCTUnwrap(stock.catalogIncludingMacros["actions"] as? [[String: String]])
        let label = try XCTUnwrap(actions.first { $0["id"] == "copy" }?["label"])
        let copy = ["name": label, "symbol": "copy", "action": "copy"]
        root["apps"] = ["org.example.off": [
            "enabled": false, "base": ["r3": "cmd_grave"], "macro": ["l3": "keyboard_toggle"],
            "wheels": ["main": ["cells": ["upRight": copy]]]
        ] as [String: Any]]
        return ["stock": stock, "custom": custom, "overlap": try read(root)]
    }

    private func save(_ data: Data, over old: Configuration, in folder: URL) throws -> Configuration {
        let next = try Configuration.validated(data, complete: true)
        let path = folder.appendingPathComponent("config.json").path
        let files = ConfigurationFileSystem(trusting: folder.deletingLastPathComponent().path)
        let store = ConfigurationStore(current: old, path: path, files: files)
        let prepared = try store.prepare(next, over: old, actor: .ui).prepared
        try prepared.verify()
        try prepared.commit()
        let actual = try ConfigurationStore.Prepared(path: path, candidate: nil, reset: false,
                                                     files: files, readOnly: true).candidate
        // The file reader overlays local cards only on Global. The full page reader copies them
        // into appStart before building profiles. Compare the complete native wire form first.
        XCTAssertEqual(try actual.encoded(), try next.encoded())
        XCTAssertEqual(try Configuration.validated(actual.encoded(), complete: true), next)
        return actual
    }

    func testSyntheticPlanRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dsx-cross-\(UUID().uuidString)")
        try Files.makePrivateFolder(dir.path)
        defer { try? FileManager.default.removeItem(at: dir) }
        var original: [String: Configuration] = [:]
        for (id, seed) in try seeds() {
            original[id] = try save(seed.encoded(), over: .shipped, in: dir.appendingPathComponent(id))
            XCTAssertEqual(original[id]?.version, seed.version, id)
        }
        #if os(macOS)
        guard ProcessInfo.processInfo.environment["DS_XBOX_PLAN_CROSS"] == "1" else { return }
        let expanded = try throughPage(original, step: "expand", in: dir)
        XCTAssertNotEqual(expanded["stock"]?.version, original["stock"]?.version)
        XCTAssertNotEqual(expanded["custom"]?.version, original["custom"]?.version)
        let restored = try throughPage(expanded, step: "restore", in: dir)
        for (id, seed) in original {
            let actual = try XCTUnwrap(restored[id])
            XCTAssertEqual(actual.version, seed.version, id)
            XCTAssertEqual(try actual.encoded(), try seed.encoded(), id)
            XCTAssertEqual(actual, seed, id)
        }
        #endif
    }

    #if os(macOS)
    /// Each page pass gets the data read back from disk by Swift and starts in a fresh Vitest worker.
    private func throughPage(_ current: [String: Configuration], step: String, in dir: URL) throws -> [String: Configuration] {
        let input = current.mapValues { c -> [String: Any] in
            ["config": c.object(), "defaults": Configuration.shipped.object(), "catalog": c.catalogIncludingMacros,
             "source": "file", "revision": ["sessionID": "fixture", "counter": 1, "version": c.version] as [String: Any],
             "startupOverrides": [], "diagnostics": []]
        }
        let data = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
        try data.write(to: dir.appendingPathComponent("\(step).json"), options: .withoutOverwriting)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.currentDirectoryURL = Repository.root.appendingPathComponent("ui")
        task.arguments = ["node", "node_modules/vitest/vitest.mjs", "run", "src/setup/xboxPlanRoundTrip.test.ts"]
        task.environment = ProcessInfo.processInfo.environment.merging(
            ["DS_XBOX_PLAN_DIR": dir.path, "DS_XBOX_PLAN_STEP": step]) { _, new in new }
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationReason, .exit)
        XCTAssertEqual(task.terminationStatus, 0, "Vitest failed")
        var result: [String: Configuration] = [:]
        for (id, base) in current {
            let data = try Data(contentsOf: dir.appendingPathComponent("\(step)-\(id).json"))
            result[id] = try save(data, over: base, in: dir.appendingPathComponent(id))
        }
        return result
    }
    #endif
}
