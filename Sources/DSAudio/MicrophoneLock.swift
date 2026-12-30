// MicrophoneLock.swift — design VOICE R1: keeps the system input on the controller's microphone, or on a chosen device.
//
// Off by default. While on, every change of the default input or of the device list is checked at once,
// and the system input is set back when something else (e.g. Bluetooth earphones) took it.
//
// Every CoreAudio call runs on the lock's own queue, never on the main thread: after an install or update restarts
// coreaudiod, every audio client on the Mac reconnects and coreaudiod answers nobody for a minute or two (hardware
// 2026-11-19: 105 s at 86 % CPU, once stuck for many minutes). The status the page polls and the dictation check read
// the last answer instead. `busy` holds from the first call slower than `busyAfter` until one answers quickly again, so
// the page's notice does not flicker between calls; `stuckFor` says since when. While busy the lock sets nothing (a
// set waits ~30 s and only adds load) and looks again every `recheck` seconds.
//
// XP-110: the lock itself is shared (DSAudio); the system calls are PAL's `DefaultInputPin` (macOS: PlatformMac's
// MacDefaultInputPin, the Core Audio calls this file made before). The App's `shared` lock, its settings store and
// its controller are wired in Sources/ds-pad/MicrophoneLock+App.swift.

import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class MicrophoneLock {
    package typealias Device = AudioInputDevice
    package static let bluetoothUID = "com.lunar13737.ds-control.audio.microphone"
    package static let busyAfter = 1.5, recheck = 5.0

    /// The system side, replaceable in tests. Ids are the platform's (`AudioDeviceID` on macOS), statuses its own
    /// (0 is success).
    package struct Audio {
        package var devices: () -> [Device]
        package var defaultInput: () -> UInt32?
        package var setDefaultInput: (UInt32) -> Int32
        package var listen: (DispatchQueue, @escaping () -> Void) -> Void
        /// Who records now, and from what.
        package var uses: () -> [AudioInputUse]
        package var now: () -> Double = { AppEngine.clock.now }
        package init(devices: @escaping () -> [Device], defaultInput: @escaping () -> UInt32?, setDefaultInput: @escaping (UInt32) -> Int32,
                     listen: @escaping (DispatchQueue, @escaping () -> Void) -> Void, uses: @escaping () -> [AudioInputUse] = { [] },
                     now: @escaping () -> Double = { AppEngine.clock.now }) {
            self.uses = uses; self.devices = devices; self.defaultInput = defaultInput; self.setDefaultInput = setDefaultInput; self.listen = listen; self.now = now
        }
        /// Over PAL's pin.
        package init(pin: any DefaultInputPin) {
            self.init(devices: { pin.inputDevices() }, defaultInput: { pin.defaultInput() },
                      setDefaultInput: { pin.setDefaultInput($0) }, listen: { pin.watch(on: $0, $1) }, uses: { pin.inputUses() })
        }
    }

    package static func allowsDictation(transport: ControllerTransport?, defaultUID: String?) -> Bool {
        !(transport?.viaPlugin ?? false) || defaultUID == bluetoothUID
    }

    /// Whether dictation may start with the controller on `transport`; logs why not. (`canStartDictation(_:)` asks
    /// the App's shared lock.)
    package func allowsDictationNow(_ transport: ControllerTransport?) -> Bool {
        guard transport?.viaPlugin == true else { return true }
        let seen = snapshot
        let allowed = Self.allowsDictation(transport: transport, defaultUID: seen.current.flatMap { id in seen.devices.first { $0.id == id }?.uid })
        if !allowed {
            log(busy || !seen.loaded ? "蓝牙语音未启动：系统音频服务还在加载，稍后再试"
                                     : L10n.t("app.microphoneLock.notStarted.status"))
        }
        return allowed
    }

    /// The device the system input should be on: the controller's microphone, else the chosen one, else none.
    /// `isOwn`: DS Control's own microphone device, which carries the sound over Bluetooth, and with `ownOverCable` over
    /// the cable too: without it the controller's own comes first there.
    package static func target(_ devices: [Device], fallback: String?, transport: ControllerTransport? = nil, ownOverCable: Bool = false,
                               isOwn: (Device) -> Bool = { $0.uid == bluetoothUID }) -> Device? {
        if transport?.viaPlugin == true { return devices.first(where: isOwn) }
        let wired = cable(devices, isOwn: isOwn), own = devices.first(where: isOwn)
        return (ownOverCable ? own ?? wired : wired ?? own) ?? devices.first { $0.uid == fallback }
    }
    /// The controller's own USB microphone, not DS Control's device of a like name (silent over a Mac's cable).
    private static func cable(_ devices: [Device], isOwn: (Device) -> Bool) -> Device? {
        devices.first { !isOwn($0) && $0.name.localizedCaseInsensitiveContains("DualSense") }
    }
    /// The controller's USB microphone as last seen.
    package var cableInput: Device? { Self.cable(devices, isOwn: isOwn) }
    /// Main thread: the microphone the lock holds, nil while it is off or has none. What DS Control records itself opens
    /// this one by name: the system input can be on Bluetooth earphones for a moment before the lock moves it back, and
    /// opening it then puts them in their call mode.
    package var lockedInput: Device? {
        guard enabled else { return nil }
        guard controllerHasMicrophone() else {
            // Xbox recordings use the chosen local device. An absent choice means the current
            // system input, never a stale controller device left by a previous connection.
            return devices.first { $0.uid == fallback && !isOwn($0) }
        }
        return Self.target(devices, fallback: fallback, transport: transport(), ownOverCable: ownOverCable, isOwn: isOwn)
    }

    private struct Snapshot { var loaded = false; var devices: [Device] = []; var current: UInt32? }
    private let audio: Audio
    private let queue = DispatchQueue(label: "ds-control.microphone-lock")
    private let guardLock = NSLock()
    private var seen = Snapshot(), waitingSince: Double?, slowSince: Double?, pending = false
    private var latest: (Bool, String?, ControllerTransport?) = (false, nil, nil)
    package private(set) var enabled = false, fallback: String?
    /// Where the two settings are kept (the App: its local settings); nil keeps them nowhere.
    private var remember: ((Bool, String?) -> Void)?, listening = false
    package var log: (String) -> Void = { _ in }
    /// Main-thread state the queue needs; read on the main thread before each check. (The App: its controller.)
    package var transport: () -> ControllerTransport? = { nil }
    package var controllerHasMicrophone: () -> Bool = { true }
    /// A side-by-side build can select a recording device without taking over the system input.
    package var localInputOnly = false

    /// The plug-in's device on a Mac; on Windows an endpoint has no fixed id, and it goes by its name.
    package let isOwn: (Device) -> Bool
    /// DS Control's device carries the controller's sound over the cable too (Windows). A Mac's is silent then: there it is the controller's own.
    package let ownOverCable: Bool
    package init(audio: Audio, ownOverCable: Bool = false, isOwn: @escaping (Device) -> Bool = { $0.uid == bluetoothUID }) {
        self.audio = audio; self.ownOverCable = ownOverCable; self.isOwn = isOwn
    }

    /// The microphone to choose in an input method, by the name the system lists it under (empty: there is none), and
    /// whether the system input is on it.
    package func named(_ transport: ControllerTransport?) -> (name: String, listening: Bool) {
        if !controllerHasMicrophone() {
            // The input method listens to the system device, even when the app records on another.
            let seen = snapshot
            guard let current = seen.devices.first(where: { $0.id == seen.current && !isOwn($0) }) else { return ("", false) }
            return (current.name, true)
        }
        guard let device = hearing(transport) else { return ("", false) }
        return (device.name, snapshot.current == device.id)
    }
    /// The microphone that hears the controller connected that way.
    package func hearing(_ transport: ControllerTransport?) -> Device? {
        guard controllerHasMicrophone() else { return nil }
        let devices = snapshot.devices, own = devices.first(where: isOwn), cable = Self.cable(devices, isOwn: isOwn)
        return transport == .usb && !ownOverCable ? cable ?? own : own ?? cable
    }
    /// Which programs record now, and from what. `done` on the engine; nil: the system's audio is too slow to say.
    package func uses(_ done: @escaping ([AudioInputUse]?) -> Void) {
        guard !busy else { done(nil); return }
        queue.async { [audio] in
            let uses = audio.uses()
            AppEngine.loop.post { done(uses) }
        }
    }

    private var snapshot: Snapshot { guardLock.lock(); defer { guardLock.unlock() }; return seen }
    package var devices: [Device] { snapshot.devices }
    /// Seconds since CoreAudio stopped answering quickly, or nil while it answers.
    package var stuckFor: Double? {
        guardLock.lock(); defer { guardLock.unlock() }
        let now = audio.now()
        if let slowSince { return now - slowSince }
        return waitingSince.flatMap { now - $0 > Self.busyAfter ? now - $0 : nil }
    }
    package var busy: Bool { stuckFor != nil }

    package var status: [String: Any] {
        let seen = snapshot
        return ["enabled": enabled, "fallback": fallback as Any? ?? NSNull(),
                "current": seen.current.flatMap { id in seen.devices.first { $0.id == id }?.uid } as Any? ?? NSNull(),
                "devices": seen.devices.map { ["uid": $0.uid, "name": $0.name] }, "busy": busy, "loaded": seen.loaded,
                "stuckSeconds": stuckFor.map { Int($0) } as Any? ?? NSNull()]
    }

    /// Starts from the kept settings and keeps every later change with `remember`.
    package func restore(enabled: Bool, fallback: String?, remember: @escaping (Bool, String?) -> Void) {
        self.remember = remember
        configure(enabled: enabled, fallback: fallback)
    }
    package func configure(enabled: Bool, fallback: String?) {
        self.enabled = enabled; self.fallback = fallback
        remember?(enabled, fallback)
        if !listening {
            listening = true
            audio.listen(queue) { [weak self] in AppEngine.loop.post { self?.check() } }
        }
        check()
    }

    /// Main thread: the controller came, perhaps the other way (Bluetooth, then the cable). The device list may have
    /// changed before that was known, and nothing else would look again.
    package func controllerChanged() { if listening { check() } }

    /// Called on the main thread; the CoreAudio work happens on the queue. Changes that come while one check is
    /// queued or running are folded into one more check after it.
    private func check() {
        let wanted = (enabled && !localInputOnly && controllerHasMicrophone(), fallback, transport())
        guardLock.lock(); let queued = pending; pending = true; latest = wanted; guardLock.unlock()
        guard !queued else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.guardLock.lock(); self.pending = false; let (enabled, fallback, transport) = self.latest; self.guardLock.unlock()
            self.work(enabled: enabled, fallback: fallback, transport: transport)
        }
    }
    /// Runs one CoreAudio call, keeping `busy` up to date. True when it answered within `busyAfter`.
    private func timed<T>(_ call: () -> T) -> (T, Bool) {
        let start = audio.now()
        guardLock.lock(); waitingSince = start; guardLock.unlock()
        let value = call()
        let quick = audio.now() - start <= Self.busyAfter
        guardLock.lock(); waitingSince = nil; slowSince = quick ? nil : slowSince ?? start; guardLock.unlock()
        return (value, quick)
    }
    private func work(enabled: Bool, fallback: String?, transport: ControllerTransport?) {
        let ((devices, current), quick) = timed { (audio.devices(), audio.defaultInput()) }
        guardLock.lock(); seen = Snapshot(loaded: true, devices: devices, current: current); guardLock.unlock()
        guard quick else {
            queue.asyncAfter(deadline: .now() + Self.recheck) { AppEngine.loop.post { [weak self] in self?.check() } }
            return
        }
        guard enabled, let target = Self.target(devices, fallback: fallback, transport: transport, ownOverCable: ownOverCable, isOwn: isOwn), current != target.id else { return }
        let ((status, now), _) = timed { (audio.setDefaultInput(target.id), audio.defaultInput()) }
        guardLock.lock(); seen.current = now; guardLock.unlock()
        let message = status == 0 ? L10n.t("app.microphoneLock.restored.status", ["name": target.name]) : L10n.t("app.microphoneLock.restoreFailed.status", ["name": target.name, "status": status])
        AppEngine.loop.post { [weak self] in self?.log(message) }
    }
}
