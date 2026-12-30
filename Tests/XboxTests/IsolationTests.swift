import Foundation
import PAL
@testable import PlatformXboxMac
import XboxCore
import XCTest

final class IsolationTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The production target must never be able to construct any Sony writer.
    /// Check the dependency closure down through PAL and DSBase, then guard
    /// against direct platform calls which could bypass Swift module isolation.
    func testT2NoSonyDependencyOrOutOfBandWriters() throws {
        let manifest = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        let graph: [String: Set<String>] = [
            "XboxDesk": ["PAL", "PlatformXboxMac", "XboxCore"],
            "XboxCore": ["PAL"], "PlatformXboxMac": ["PAL"], "PAL": ["DSBase"], "DSBase": []
        ]
        for (target, dependencies) in graph {
            let pattern = #"\.\w*[Tt]arget\(\s*name:\s*""# + target + #""([^\)]*)\)"#
            let re = try NSRegularExpression(pattern: pattern)
            let matches = re.matches(in: manifest, range: NSRange(manifest.startIndex..., in: manifest))
            XCTAssertEqual(matches.count, 1, target)
            let definition = (manifest as NSString).substring(with: try XCTUnwrap(matches.first).range(at: 1))
            let fields = definition.components(separatedBy: "dependencies:")
            if dependencies.isEmpty { XCTAssertEqual(fields.count, 1, target); continue }
            XCTAssertEqual(fields.count, 2, target)
            let list = try XCTUnwrap(fields.last?.split(separator: "]").first)
            let names = list.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "[\" ").union(.whitespacesAndNewlines)) }
            XCTAssertEqual(Set(names), dependencies, target)
        }
        for name in ["PlatformXboxMac", "XboxCore", "XboxDesk"] {
            let folder = root.appendingPathComponent("Sources/\(name)")
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "swift" }
            XCTAssertFalse(files.isEmpty)
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8)
                for symbol in ["IOHIDDeviceSetReport", "IOHIDDeviceGetReport", "HIDConnection", "PadOutput",
                               "VoiceCoil", "AudioHelper", "MicrophoneLock", "MacDefaultInputPin", "wallReceipt",
                               "AudioObjectSetPropertyData", "AudioHardwareSetProperty", "DSProtocol", "HandoffProtocol"] {
                    XCTAssertFalse(text.contains(symbol), "\(file.lastPathComponent) references \(symbol)")
                }
            }
        }
    }

    func testT2RuntimeReleaseAndForeignInputTrap() {
        let engine = FusionEngine()
        let output = OwnershipLedger()
        var sent = [Intent]()
        func trap(_ event: Intent) -> Bool {
            switch event {
            case .down("mouseLeft"), .up("mouseLeft"): sent.append(event); return true
            default: XCTFail("Forbidden sink \(event)"); return false
            }
        }
        for i in 0..<3 {
            let now = Double(i)
            _ = engine.step(.init(), now: now, context: .init())
            let down = engine.step(.init(buttons: ["a"]), now: now + 0.01, context: .init())
            for intent in down { output.submit(intent, now: now, send: trap) }
            for intent in engine.reset() { output.submit(intent, now: now, send: trap) }
            output.drain(now: now, send: trap)
            XCTAssertTrue(output.held.isEmpty)
            XCTAssertFalse(ApprovalGate().request("direct", actions: [240], target: "test", session: "remote",
                                                  generation: i, now: now, trusted: false))
        }
        XCTAssertEqual(sent, Array(repeating: [Intent.down("mouseLeft"), .up("mouseLeft")], count: 3).flatMap { $0 })
    }

    func testT3DisplayOnlySonySessionsAndNoFeedbackDependency() {
        var inventory = ControllerInventory()
        inventory.observe(vendor: 0x054c, product: 0x0ce6, transport: "USB", synthetic: false, id: 1)
        XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: false))
        inventory.observe(vendor: 0x045e, product: 0x0b13, transport: "BLE", synthetic: false, id: 2)
        let caps = ControllerDescriptor(family: "xbox", state: "connected", link: "ble").capabilities
        XCTAssertTrue(caps.hapticLocalities.isEmpty)
        XCTAssertFalse(caps.hasVoiceCoil || caps.hasAdaptiveTriggers || caps.hasLightbar)
        XCTAssertTrue(inventory.accepts(xboxCount: 1, isSnapshot: false))
        inventory.observe(vendor: 0x054c, product: 0x0df2, transport: "Bluetooth", synthetic: false, id: 3)
        XCTAssertFalse(inventory.accepts(xboxCount: 0, isSnapshot: false))
    }

    func testT4PeriodicDeadlineDoesNotApplyToChangeOnlyGC() {
        XCTAssertFalse(Liveness.stale(lastPeriodic: nil, now: 10_000))
        XCTAssertFalse(Liveness.stale(lastPeriodic: 0, now: 0.249))
        XCTAssertFalse(Liveness.stale(lastPeriodic: 0, now: 0.250))
        XCTAssertTrue(Liveness.stale(lastPeriodic: 0, now: 0.251))
        XCTAssertTrue(Liveness.stale(lastPeriodic: 1, now: 0))
        XCTAssertTrue(Liveness.stale(lastPeriodic: 0, now: .nan))
    }

    func testT11DamagedAndFutureFilesStayUntouched() throws {
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sony = sandbox.appendingPathComponent("ds-pad")
        let xbox = sandbox.appendingPathComponent("ds-pad-xbox")
        try fm.createDirectory(at: sony, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sandbox) }
        let original = Data(#"{"custom":42}"#.utf8)
        let reference = sony.appendingPathComponent("settings.json")
        try original.write(to: reference)
        let store = XboxStore(directory: xbox)
        XCTAssertEqual(try store.load(), XboxSettings())
        XCTAssertFalse(fm.fileExists(atPath: xbox.path))
        var value = XboxSettings()
        value.step = 4
        value.sound = true
        try store.save(value)
        XCTAssertEqual(try store.load(), value)
        let config = xbox.appendingPathComponent("settings.json")
        // Legacy settings lack the optional language. Switching language keeps the page.
        XCTAssertEqual(try store.load().displayLanguage, "zh-Hans")
        value.language = "en"
        try store.save(value)
        XCTAssertEqual(try store.load().displayLanguage, "en")
        XCTAssertEqual(try store.load().step, 4)
        var invalid = value
        invalid.language = "invalid"
        XCTAssertThrowsError(try store.save(invalid))
        XCTAssertEqual(try store.load(), value)
        var future = value
        future.schemaVersion += 1
        XCTAssertThrowsError(try store.save(future))
        for bytes in [try JSONEncoder().encode(future), Data("{".utf8)] {
            try bytes.write(to: config)
            XCTAssertThrowsError(try store.load())
            XCTAssertThrowsError(try store.save(value))
            XCTAssertEqual(try Data(contentsOf: config), bytes)
        }
        XCTAssertEqual(try Data(contentsOf: reference), original)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: sony.path), ["settings.json"])
    }

    func testFusionSettingsAndRecordingsStayWithTheirOwnInstallation() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let local = XboxStore.installation(localBuild: true, home: home)
        let release = XboxStore.installation(localBuild: false, home: home)
        XCTAssertEqual(local.memoDirectory.path, home.appendingPathComponent(".config/ds-pad-xbox/memos").path)
        XCTAssertEqual(release.memoDirectory.path, home.appendingPathComponent(".config/ds-pad-xbox-release/memos").path)

        var original = XboxSettings()
        original.step = 3
        try local.save(original)
        let samples = Data([1, 0, 2, 0])
        try VoiceService(memoDirectory: local.memoDirectory).writeMemo(samples)
        XCTAssertEqual(try release.load(), XboxSettings())
        XCTAssertFalse(fm.fileExists(atPath: release.memoDirectory.deletingLastPathComponent().path))
        try release.save(XboxSettings())
        let other = Data([3, 0])
        try VoiceService(memoDirectory: release.memoDirectory).writeMemo(other)
        XCTAssertEqual(try local.load(), original)
        for (store, expected) in [(local, samples), (release, other)] {
            let files = try fm.contentsOfDirectory(at: store.memoDirectory, includingPropertiesForKeys: nil)
            XCTAssertEqual(files.count, 1)
            let file = try XCTUnwrap(files.first)
            XCTAssertEqual(try Data(contentsOf: file), VoiceService.wav(expected))
            XCTAssertEqual(try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        }
    }

    func testT12UnsupportedFieldsAreAbsentAndCapabilitiesStayConservative() {
        let legacy = ControllerBridge.payload(family: "", session: "", state: "", link: "", sample: .init())
        XCTAssertNil(legacy["controller"])
        let descriptor = ControllerDescriptor(family: "xbox", state: "connected", link: "ble")
        XCTAssertFalse(descriptor.capabilities.hasIMU)
        XCTAssertFalse(descriptor.capabilities.hasBuiltinMic)
        XCTAssertFalse(descriptor.capabilities.hasTouchpad)
    }

    func testT13IMEHoldIsOwnedAndReleasedOnce() {
        let voice = VoiceService(memoDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var calls = [Bool]()
        voice.imeHold = { calls.append($0); return true }
        voice.startDictation()
        voice.startDictation()
        XCTAssertTrue(voice.dictating)
        voice.cancel()
        voice.cancel()
        XCTAssertFalse(voice.dictating)
        XCTAssertEqual(calls, [true, false])
        voice.imeHold = { calls.append($0); return false }
        voice.startDictation()
        voice.cancel()
        XCTAssertEqual(calls, [true, false, true])
    }
}
