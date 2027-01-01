// XP-110: the microphone lock, Workshop's audio and the helper's self-check rules (DSAudio), on every system.
import DSProtocol
import DSRuntime
import Foundation
import PAL
import XCTest
@testable import DSAudio

final class MicrophoneLockRulesTests: XCTestCase {
    let mac = AudioInputDevice(id: 1, uid: "mac", name: "MacBook Pro Microphone")
    let pad = AudioInputDevice(id: 3, uid: "pad", name: "DualSense Wireless Controller")
    let wireless = AudioInputDevice(id: 4, uid: MicrophoneLock.bluetoothUID, name: "DualSense Microphone")

    func testTheTargetAndDictationRules() {
        XCTAssertEqual(MicrophoneLock.target([mac, pad], fallback: "mac"), pad)
        XCTAssertEqual(MicrophoneLock.target([mac], fallback: "mac"), mac)
        XCTAssertNil(MicrophoneLock.target([mac, pad], fallback: "mac", transport: .bluetooth))
        XCTAssertEqual(MicrophoneLock.target([mac, pad, wireless], fallback: "mac", transport: .bluetooth), wireless)
        XCTAssertFalse(MicrophoneLock.allowsDictation(transport: .bluetooth, defaultUID: "mac"))
        XCTAssertTrue(MicrophoneLock.allowsDictation(transport: .bluetooth, defaultUID: wireless.uid))
        XCTAssertTrue(MicrophoneLock.allowsDictation(transport: .usb, defaultUID: nil))
    }

    func testXboxUsesSelectedRecorderWithoutClaimingTheSystemOrTheControllerMicrophone() {
        let headset = AudioInputDevice(id: 9, uid: "headset", name: "Headset")
        let pin = FakeInputPin()
        pin.devices = [pad, wireless, mac, headset]
        pin.current = mac.id
        let lock = MicrophoneLock(audio: .init(pin: pin))
        lock.controllerHasMicrophone = { false }
        lock.configure(enabled: true, fallback: headset.uid)
        wait { lock.status["loaded"] as? Bool == true }
        XCTAssertEqual(lock.lockedInput, headset)
        XCTAssertNil(lock.hearing(.bluetooth))
        XCTAssertEqual(lock.named(.bluetooth).name, mac.name)
        XCTAssertTrue(lock.named(.bluetooth).listening)
        lock.configure(enabled: true, fallback: nil)
        XCTAssertNil(lock.lockedInput)
        lock.configure(enabled: true, fallback: wireless.uid)
        XCTAssertNil(lock.lockedInput)
        lock.localInputOnly = true
        lock.controllerHasMicrophone = { true }
        lock.controllerChanged()
        // Queue a read behind all checks. Neither Xbox nor the local build may pin a device.
        let drained = expectation(description: "microphone queue")
        lock.uses { _ in drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(pin.current, mac.id)
        XCTAssertTrue(pin.sets.isEmpty)
        XCTAssertEqual(lock.lockedInput, pad)
    }

    /// The lock over PAL's pin puts the system input back on the controller, and keeps its settings where it is told.
    func testTheLockOverAPinMovesTheInputBackAndRemembersItsSettings() {
        let pin = FakeInputPin()
        pin.devices = [mac, pad]; pin.current = 1
        let lock = MicrophoneLock(audio: .init(pin: pin))
        var kept: [(Bool, String?)] = []
        lock.restore(enabled: true, fallback: "mac") { kept.append(($0, $1)) }
        wait { pin.current == 3 }
        XCTAssertEqual(pin.sets, [3]); XCTAssertEqual(lock.status["current"] as? String, "pad")
        XCTAssertEqual(kept.map(\.0), [true]); XCTAssertEqual(kept.map(\.1), ["mac"])
        pin.take(1)
        wait { pin.sets == [3, 3] }
        lock.configure(enabled: false, fallback: nil)
        XCTAssertEqual(kept.map(\.0), [true, false])
        pin.take(1)
        Thread.sleep(forTimeInterval: 0.1); drain()
        XCTAssertEqual(pin.sets, [3, 3], "off: the input is left where it is")
    }

    /// Luna 2026-12-30: with the controller on the cable and AirPods as the system input, DS Control must open the
    /// controller's microphone by name, never the AirPods; and a controller that changes from Bluetooth to the cable is
    /// noticed even when the device list changed before it was known.
    func testOverTheCableTheLockHoldsTheControllersOwnMicrophone() {
        let pods = AudioInputDevice(id: 2, uid: "pods", name: "AirPods Pro"), pin = FakeInputPin()
        XCTAssertEqual(MicrophoneLock.target([pods, wireless, pad], fallback: nil, transport: .usb), pad, "the plug-in's is silent over the cable")
        XCTAssertEqual(MicrophoneLock.target([pods, pad, wireless], fallback: nil, transport: .usb, ownOverCable: true), wireless, "Windows' own is not")
        pin.devices = [pods, pad]; pin.current = 2; pin.refuse = -1
        let lock = MicrophoneLock(audio: .init(pin: pin))
        var transport = ControllerTransport.bluetooth
        lock.transport = { transport }
        lock.configure(enabled: true, fallback: nil)
        wait { lock.status["loaded"] as? Bool == true }
        XCTAssertNil(lock.lockedInput); XCTAssertEqual(pin.sets, [])
        transport = .usb; lock.controllerChanged()
        wait { !pin.sets.isEmpty }
        XCTAssertEqual(lock.status["current"] as? String, "pods", "the system still says AirPods")
        XCTAssertEqual(lock.lockedInput, pad); XCTAssertEqual(lock.cableInput, pad)
        lock.configure(enabled: false, fallback: nil)
        XCTAssertNil(lock.lockedInput, "off: the system input is the user's choice")
    }

    func testDictationOverTheVirtualMicrophoneWaitsForTheSystemInput() {
        let pin = FakeInputPin()
        pin.devices = [mac, wireless]; pin.current = 1; pin.refuse = -1
        let lock = MicrophoneLock(audio: .init(pin: pin))
        var said: [String] = []
        lock.log = { said.append($0) }
        lock.configure(enabled: false, fallback: nil)
        wait { lock.status["loaded"] as? Bool == true }
        XCTAssertTrue(lock.allowsDictationNow(.usb))
        XCTAssertFalse(lock.allowsDictationNow(.bluetooth)); XCTAssertEqual(said.count, 1)
    }

    /// The first-run guide says which microphone to choose: over the cable a Mac's plug-in is silent, Windows' own is not.
    func testTheMicrophoneToChooseIsTheOneThatHearsTheController() {
        let pin = FakeInputPin()
        pin.devices = [mac, pad, wireless]; pin.current = 3
        for (windows, transport, name, listening) in [(false, ControllerTransport.bluetooth, wireless.name, false), (false, .usb, pad.name, true), (true, .usb, wireless.name, false)] {
            let lock = MicrophoneLock(audio: .init(pin: pin), ownOverCable: windows)
            XCTAssertEqual(lock.named(transport).name, "")
            lock.configure(enabled: false, fallback: nil)
            wait { lock.status["loaded"] as? Bool == true }
            XCTAssertEqual(lock.named(transport).name, name); XCTAssertEqual(lock.named(transport).listening, listening)
        }
    }

    private func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    private func wait(_ ok: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !ok() && Date() < end { drain() }
        XCTAssertTrue(ok())
    }
}

final class WorkshopAudioTests: XCTestCase {
    func testSummaryRenderAndSeconds() {
        let tone = (0..<960).map { _ in Float(0.5) }
        let summary = WorkshopAudio.summary(tone)
        XCTAssertEqual(summary.peak, [64, 64]); XCTAssertEqual(summary.rms, [-60, -60])
        XCTAssertEqual(WorkshopAudio.summary(WorkshopAudio.silence(0.01)).rms, [WorkshopAudio.floor])
        let sources = ["a": tone]
        let segments = [WorkshopAudio.Segment(source: "a", start: 0, end: 0.01), .init(source: "a", start: 0.01, end: 1)]
        let out = try! WorkshopAudio.render(segments, sources: sources)
        XCTAssertEqual(out.count, 960); XCTAssertEqual(out[0], 0); XCTAssertEqual(out[240], 0.5)
        XCTAssertEqual(WorkshopAudio.seconds(segments, sources: sources), 0.02, accuracy: 1e-9)
        XCTAssertThrowsError(try WorkshopAudio.render([.init(source: "b", start: 0, end: 1)], sources: sources))
    }

    /// A clip written by `wav` reads back through the system's decoder (Windows: PlatformHost's WAV reader), within
    /// the import limits.
    func testAWrittenClipDecodesBackWithinTheLimits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("clip.wav")
        let clip = (0..<4800).map { Float(sin(Double($0) * 0.05) * 0.5) }
        try WorkshopAudio.wav(clip).write(to: url)
        let back = try WorkshopAudio.decode(url)
        XCTAssertEqual(back.count, clip.count)
        XCTAssertEqual(back[100], clip[100], accuracy: 1.0 / 16_000)
        XCTAssertThrowsError(try WorkshopAudio.decode(url, maxSeconds: 0.05), "longer than allowed")
        XCTAssertThrowsError(try WorkshopAudio.decode(url, maxBytes: 100), "larger than allowed")
        try Data("not audio".utf8).write(to: url)
        XCTAssertThrowsError(try WorkshopAudio.decode(url), "unreadable")
    }
}

final class HelperServiceTests: XCTestCase {
    func testAFailureCountsWhenSeenTwiceAndAsksForTheRepairOnce() {
        var state = HelperService()
        XCTAssertEqual(state.settle(files: .ok, answering: true), .none); XCTAssertEqual(state.service, .installed)
        XCTAssertEqual(state.permission(connected: true), "authorized"); XCTAssertEqual(state.serviceState, "enabled")
        XCTAssertEqual(state.settle(files: .helperDiffers, answering: true), .recheck, "right after an update")
        XCTAssertEqual(state.service, .installed)
        XCTAssertEqual(state.settle(files: .helperDiffers, answering: true), .broken(.helperDiffers, install: true))
        XCTAssertEqual(state.service, .needsRepair(.helperDiffers)); XCTAssertEqual(state.permission(connected: true), "needsRepair")
        XCTAssertEqual(state.settle(files: .pluginMissing, answering: true), .recheck)
        XCTAssertEqual(state.settle(files: .pluginMissing, answering: true), .none, "already asking for the repair")
        XCTAssertEqual(state.service, .needsRepair(.pluginMissing))
        state.service = .installed
        XCTAssertEqual(state.settle(files: .pluginDiffers, answering: true), .recheck)
        XCTAssertEqual(state.settle(files: .pluginDiffers, answering: true), .broken(.pluginDiffers, install: false), "once per launch")
    }

    func testFilesInPlaceButNoAnswerIsNotAnswering() {
        var state = HelperService()
        _ = state.settle(files: .ok, answering: false)
        XCTAssertEqual(state.lastCheck, .notAnswering); XCTAssertEqual(state.suspect, .notAnswering)
    }

    func testADeclinedInstallIsNotAskedForAgainAndInstallingWaits() {
        var state = HelperService()
        state.service = .declined
        XCTAssertEqual(state.settle(files: .missing, answering: false), .none); XCTAssertEqual(state.service, .declined)
        XCTAssertEqual(state.settle(files: .helperDiffers, answering: true), .recheck)
        XCTAssertEqual(state.settle(files: .helperDiffers, answering: true), .none); XCTAssertEqual(state.service, .declined)
        XCTAssertEqual(state.permission(connected: false), "denied")
        state.service = .installing
        XCTAssertEqual(state.settle(files: .ok, answering: true), .none); XCTAssertEqual(state.service, .installing)
        XCTAssertEqual(state.serviceState, "notRegistered")
    }
}
