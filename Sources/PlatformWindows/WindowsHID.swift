// The Windows half of PAL's controller seam (XP-203): which HID interfaces are there,
// which of them are a controller in use, and what becomes of one that goes silent, restarts or is on two links.
//
// The facts it is built on were measured in prototype D:
//  - A Bluetooth controller that is switched off leaves no trace while its handle is open: no failed read, no removal.
//    Its reports just stop. So silence is the end of it, the handle is closed, and it is looked for again.
//  - A Bluetooth controller sends full reports only after feature report 0x05 was read, and refuses that read for a
//    moment when it has just come. Short reports after full ones mean it was restarted: lights and triggers are back
//    at their defaults, so it is reported as gone and come again, and the runtime sends its whole state.
//  - A write over USB takes 3 to 4 ms, so writes have a thread of their own and never hold the engine.
//
// Threads: a watching thread looks for interfaces and owns the table of open devices; each open device has a reading and
// a writing thread. Arrival, removal and input reports are posted to the engine in order; microphone reports are
// handed over on the reading thread, as on macOS.
import DSBase
import Foundation
import PAL

/// One HID interface, as the system lists it.
struct HIDInterface: Equatable, Sendable {
    var path: String
    var vendor: Int, product: Int, usagePage: Int, usage: Int
    var inputLength: Int, outputLength: Int, featureLength: Int
    /// On Bluetooth the controller's address.
    var serial = ""
    /// The parent device's bus: "USB", "BTHENUM".
    var bus = ""

    /// From the input report's length, because that is what decides how reports are laid out.
    var bluetooth: Bool { inputLength >= 78 }
    /// The bus says the other link than the length does.
    var contradicts: Bool { bluetooth ? bus == "USB" : bus.hasPrefix("BTH") }
}

enum HIDRead: Equatable, Sendable {
    case report([UInt8])
    /// Nothing came in the time given.
    case nothing
    /// The system's error; the device is gone.
    case failed(UInt32)
}

/// One open interface. One thread reads while another writes; `close` once both are done.
protocol HIDFile: AnyObject, Sendable {
    func read(milliseconds: UInt32) -> HIDRead
    /// Waits until the system took it. The bytes are already as long as the device wants them.
    func write(_ bytes: [UInt8]) -> HIDResult
    /// `length`: the room the system wants for a feature report of this device.
    func feature(_ id: UInt8, length: Int) -> [UInt8]?
    func close()
}

/// The system calls, so that tests can stand in for them.
protocol HIDDriver: Sendable {
    func interfaces() -> [HIDInterface]
    func open(_ path: String) -> (any HIDFile)?
    /// `changed` is called on any thread when an interface comes or goes. Returns the end of it, nil when it failed.
    func watch(_ changed: @escaping @Sendable () -> Void) -> (() -> Void)?
    /// Ends the Bluetooth connection of the controller with this address (12 hexadecimal digits). False when it could not.
    func disconnect(_ address: String) -> Bool
}

public enum WindowsHID {
    /// The controllers of one vendor and its products on the given usage. Everything but microphone reports is
    /// delivered on `engine`. `isMicrophone`: which input reports of a Bluetooth device are microphone audio.
    public static func system(vendor: Int, products: [Int], usagePage: Int, usage: Int, engine: any EngineLoop,
                              isMicrophone: @escaping ([UInt8]) -> Bool) -> HIDSystem {
        HIDSystem(HIDMonitor(driver: SystemHIDDriver(vendor: vendor), wanted: {
            products.contains($0.product) && $0.usagePage == usagePage && $0.usage == usage
        }, engine: engine, isMicrophone: isMicrophone), shared: true)
    }
}

/// The times, in seconds. Tests make them short.
struct HIDTiming: Sendable {
    /// Bluetooth reports come at most 40 ms apart (measured); this long without a full one and the controller is gone.
    var silence = 2.0
    /// How long one read waits. Silence is counted in these, so the time a sleeping computer stood still counts once.
    var slice = 0.1
    /// Before an interface that could not be opened is tried again: the first time, and at most after more of them.
    var retry = 0.25, retryAtMost = 2.0
    /// How long `stop` waits for what was still to be written.
    var drain = 0.25
}

final class HIDMonitor: HIDTransport, @unchecked Sendable {
    private let driver: any HIDDriver, wanted: (HIDInterface) -> Bool, engine: any EngineLoop
    private let isMicrophone: ([UInt8]) -> Bool, timing: HIDTiming
    init(driver: any HIDDriver, wanted: @escaping (HIDInterface) -> Bool, engine: any EngineLoop, timing: HIDTiming = .init(),
         isMicrophone: @escaping ([UInt8]) -> Bool) {
        self.driver = driver; self.wanted = wanted; self.engine = engine; self.timing = timing; self.isMicrophone = isMicrophone
    }
    deinit { watcher?.stop() }

    // Engine only.
    private var watcher: Watcher?
    private var listed: [HIDEndpoint] = []

    func start(matched: @escaping (HIDEndpoint) -> Void, removed: @escaping (UInt64) -> Void) -> HIDResult {
        stop()
        let watcher = Watcher(driver: driver, wanted: wanted, timing: timing) { [weak self, engine] watcher, event in
            engine.post {
                guard let self, self.watcher === watcher else { return }
                switch event {
                case .came(let endpoint): self.listed.append(endpoint); matched(endpoint)
                case .went(let id): self.listed.removeAll { $0.id == id }; removed(id)
                }
            }
        } device: { [engine, isMicrophone, timing] interface, identity, file, ended in
            HIDDevice(interface, identity: identity, file: file, engine: engine, timing: timing, isMicrophone: isMicrophone, ended: ended)
        }
        self.watcher = watcher
        guard watcher.start() else { self.watcher = nil; return HIDCode.notReady }
        return HIDCode.success
    }
    /// What has been reported and not taken back: the watching thread looks by itself, and looking here would hold the
    /// engine for the length of several device calls.
    func scan() -> [HIDEndpoint] { listed }
    func stop() {
        listed = []
        watcher?.stop(); watcher = nil
    }
}

/// The watching thread: compares what is there with what is open, at each notification and while something that is
/// there could not be opened.
private final class Watcher: @unchecked Sendable {
    enum Event { case came(HIDEndpoint), went(UInt64) }
    typealias MakeDevice = (HIDInterface, String?, any HIDFile, @escaping @Sendable (HIDDevice) -> Void) -> HIDDevice

    private let driver: any HIDDriver, wanted: (HIDInterface) -> Bool, timing: HIDTiming
    private let report: (Watcher, Event) -> Void, make: MakeDevice
    private let condition = NSCondition()
    // Under `condition`.
    private var changed = true, stopping = false, gone: [UInt64] = [], open: [String: HIDDevice] = [:]
    /// Bluetooth links that are open but not reported: the same controller is in use over its cable, and they carry
    /// only its coil audio (`HIDEndpoint.bluetoothAudio`).
    private var companions: Set<String> = []
    // The watching thread's.
    private var waiting: [String: (tries: Int, due: Double)] = [:]
    private var contradicting: Set<String> = []
    /// How often each controller's Bluetooth was ended while it is on its cable.
    private var dropped: [String: Int] = [:]
    private var unwatch: (() -> Void)?           // set before the thread runs, taken by it at its end

    init(driver: any HIDDriver, wanted: @escaping (HIDInterface) -> Bool, timing: HIDTiming,
         report: @escaping (Watcher, Event) -> Void, device: @escaping MakeDevice) {
        self.driver = driver; self.wanted = wanted; self.timing = timing; self.report = report; make = device
    }

    func start() -> Bool {
        guard let unwatch = driver.watch({ [weak self] in self?.look() }) else { return false }
        self.unwatch = unwatch
        let thread = Thread { [self] in run() }
        thread.name = "ds-control.hid"
        thread.start()
        return true
    }

    /// Returns when what was still to be written is out, or the time for that is over. The threads end by themselves.
    func stop() {
        let devices = condition.withLock { () -> [HIDDevice] in
            stopping = true
            condition.signal()
            return Array(open.values)
        }
        for device in devices { device.end() }
        let deadline = Date(timeIntervalSinceNow: timing.drain)
        for device in devices { device.waitUntilWritten(deadline) }
    }

    private func look() { condition.withLock { changed = true; condition.signal() } }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func run() {
        while true {
            condition.lock()
            while !changed, !stopping, gone.isEmpty {
                guard let due = waiting.values.map(\.due).min() else { condition.wait(); continue }
                let left = due - now
                if left <= 0 || !condition.wait(until: Date(timeIntervalSinceNow: left)) { break }
            }
            let ending = stopping, notified = changed, ended = gone
            changed = false; gone = []
            condition.unlock()
            if ending { break }
            // Something came or went: what was refused before may be ready now.
            if notified { for path in waiting.keys { waiting[path] = (0, 0) } }
            for id in ended {
                // A Bluetooth link that fell silent is still listed: the cable, if there is one, goes first.
                let path = condition.withLock { open.first { $0.value.id == id && $0.value.bluetooth }?.key }
                retire(id)
                if let path { later(path) }
            }
            pass()
        }
        unwatch?(); unwatch = nil
        for device in condition.withLock({ Array(open.values) }) { device.end() }
    }

    private func retire(_ id: UInt64) {
        let (device, companion, promoted) = condition.withLock { () -> (HIDDevice?, Bool, HIDDevice?) in
            guard let entry = open.first(where: { $0.value.id == id }) else { return (nil, false, nil) }
            open[entry.key] = nil
            let companion = companions.remove(entry.key) != nil
            // The cable went: the controller's live Bluetooth link takes over.
            var promoted: HIDDevice?
            if !companion, !entry.value.bluetooth, let identity = entry.value.identity,
               let other = open.first(where: { companions.contains($0.key) && $0.value.identity == identity }) {
                companions.remove(other.key); promoted = other.value
            }
            return (entry.value, companion, promoted)
        }
        guard let device else { return }
        device.end()
        if !device.bluetooth, let identity = device.identity { dropped[identity] = nil }
        if !companion { report(self, .went(id)) }
        if let promoted { report(self, .came(promoted.endpoint)) }
    }

    /// The writer of the live Bluetooth link of the controller with this address, while its cable is in use.
    private func companion(_ identity: String) -> (([UInt8]) -> HIDResult)? {
        condition.withLock { open.first { companions.contains($0.key) && $0.value.identity == identity }?.value.endpoint.write }
    }

    /// On its cable the controller sends no sound of its microphone and moves no coil while its Bluetooth link lives
    /// (measured 2026-12-23 and 2026-12-21), so that link is ended. One that keeps coming back is left alone after two.
    private func drop(_ identity: String) -> Bool {
        guard dropped[identity, default: 0] < 2 else { return false }
        dropped[identity, default: 0] += 1
        return driver.disconnect(identity)
    }

    private func pass() {
        let present = driver.interfaces().filter(wanted), paths = Set(present.map(\.path))
        waiting = waiting.filter { paths.contains($0.key) }
        let openNow = condition.withLock { open }
        for (path, device) in openNow where !paths.contains(path) { retire(device.id) }
        // A controller on both links is one controller, used over its cable (steadier: the maintainer's decision,
        // 2026-12-22), and its Bluetooth link is ended (`drop`). When that cannot be done the link stays open for the
        // coil audio alone, which does not move over the cable then.
        for interface in present.sorted(by: { !$0.bluetooth && $1.bluetooth }) {
            let opened = condition.withLock { open }
            guard opened[interface.path] == nil else { continue }
            if interface.contradicts, contradicting.insert(interface.path).inserted {
                print("⚠️ HID 链路两种判断不一致：输入报告 \(interface.inputLength) 字节，总线 \(interface.bus)")
            }
            if let last = waiting[interface.path], last.due > now { continue }
            guard let file = driver.open(interface.path) else { later(interface.path); continue }
            var identity: String?
            if interface.bluetooth {
                // The controller answers, and from now on it sends full reports.
                guard file.feature(HIDDevice.calibration, length: interface.featureLength) != nil else {
                    file.close(); later(interface.path); continue
                }
                identity = address(interface.serial)
                // Being listed and opened is not being connected: only a link that speaks carries the coils.
                if let identity, opened.values.contains(where: { !$0.bluetooth && $0.identity == identity }) {
                    guard speaks(file), !drop(identity) else { file.close(); later(interface.path); continue }
                    waiting[interface.path] = nil
                    let device = make(interface, identity, file) { [weak self] device in
                        guard let self else { return }
                        self.condition.withLock { self.gone.append(device.id); self.condition.signal() }
                    }
                    let kept = condition.withLock { () -> Bool in
                        guard !stopping else { return false }
                        open[interface.path] = device; companions.insert(interface.path)
                        return true
                    }
                    guard kept else { file.close(); return }
                    device.start()
                    continue
                }
            } else if let pairing = file.feature(HIDDevice.pairing, length: interface.featureLength), pairing.count >= 7 {
                // The controller's own Bluetooth address, lowest byte first. Without it the controller is still used.
                identity = pairing[1...6].reversed().map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
            }
            waiting[interface.path] = nil
            // The cable came to a controller in use over Bluetooth: that link is kept for the coils only.
            if !interface.bluetooth, let identity {
                let demoted = condition.withLock { () -> HIDDevice? in
                    guard let entry = open.first(where: { $0.value.bluetooth && $0.value.identity == identity && !companions.contains($0.key) })
                    else { return nil }
                    companions.insert(entry.key)
                    return entry.value
                }
                if let demoted {
                    report(self, .went(demoted.id))
                    if drop(identity) { retire(demoted.id) }
                }
            }
            let device = make(interface, identity, file) { [weak self] device in
                guard let self else { return }
                self.condition.withLock { self.gone.append(device.id); self.condition.signal() }
            }
            let kept = condition.withLock { () -> Bool in
                guard !stopping else { return false }
                open[interface.path] = device
                return true
            }
            guard kept else { file.close(); return }
            if !interface.bluetooth, let identity { device.endpoint.bluetoothAudio = { [weak self] in self?.companion(identity) } }
            report(self, .came(device.endpoint))
            device.start()
        }
    }

    /// A full Bluetooth report comes.
    private func speaks(_ file: any HIDFile) -> Bool {
        for _ in 0..<4 {
            guard case .report(let bytes) = file.read(milliseconds: UInt32(max(1, timing.slice * 1000))) else { return false }
            if bytes.first != HIDDevice.short { return true }
        }
        return false
    }

    private func later(_ path: String) {
        let tries = (waiting[path]?.tries ?? 0) + 1
        waiting[path] = (tries, now + min(timing.retryAtMost, timing.retry * Double(1 << min(tries - 1, 8))))
    }

    /// Twelve hexadecimal digits, or nil for a serial number that is not an address.
    private func address(_ serial: String) -> String? {
        let digits = serial.lowercased().filter(\.isHexDigit)
        return digits.count == 12 ? digits : nil
    }
}

/// One open controller: its reading and its writing thread, and the endpoint the runtime sees.
final class HIDDevice: @unchecked Sendable {
    /// DualSense feature reports: the calibration, whose reading turns on full Bluetooth reports; and the pairing
    /// information, which begins with the controller's address.
    static let calibration: UInt8 = 0x05, pairing: UInt8 = 0x09
    /// The short report a Bluetooth controller sends until its calibration was read.
    fileprivate static let short: UInt8 = 0x01
    /// With this many reports waiting to be written the device does not keep up: a new one is refused.
    static let mostWaiting = 64
    /// DualSense Edge on a cable sends a report every millisecond. Its buttons, paddles and touch contacts are
    /// delivered at once; the continuous stick and trigger values are sampled at this interval, so a slower
    /// engine never builds a backlog of stale reports. Other controllers and Bluetooth keep their own cadence.
    private static let edgePace = 0.004
    private static let edgeProduct = 0x0DF2

    private static let nextID = Lock(initialState: UInt64(0))
    let id: UInt64, bluetooth: Bool, identity: String?, endpoint: HIDEndpoint
    private let paced: Bool
    private let file: any HIDFile, engine: any EngineLoop, timing: HIDTiming
    private let isMicrophone: ([UInt8]) -> Bool, ended: @Sendable (HIDDevice) -> Void
    private let receivers: Receivers

    private struct State {
        var queue: [[UInt8]] = [], ending = false, readerDone = false, writerDone = false, closed = false
        /// A write that failed, for the next caller: a write's own caller has long gone on.
        var failure = HIDCode.success
        var microphone: (([UInt8]) -> Void)?
    }
    private let condition = NSCondition()
    private var state = State()                  // under `condition`
    /// Held for the length of a feature read, so that the file is not closed under it.
    private let features = NSLock()

    /// Engine only.
    private final class Receivers: @unchecked Sendable {
        var all: [Int: (HIDInputReport) -> Void] = [:], next = 0
    }
    /// The endpoint may outlive the device; the device must not live by its endpoint.
    private final class WeakDevice: @unchecked Sendable { weak var device: HIDDevice? }

    init(_ interface: HIDInterface, identity: String?, file: any HIDFile, engine: any EngineLoop, timing: HIDTiming,
         isMicrophone: @escaping ([UInt8]) -> Bool, ended: @escaping @Sendable (HIDDevice) -> Void) {
        let box = WeakDevice(), receivers = Receivers(), length = interface.outputLength, featureLength = interface.featureLength
        id = Self.nextID.withLock { $0 += 1; return $0 }
        bluetooth = interface.bluetooth
        paced = interface.product == Self.edgeProduct && !interface.bluetooth
        self.identity = identity; self.file = file; self.engine = engine; self.timing = timing
        self.isMicrophone = isMicrophone; self.ended = ended; self.receivers = receivers
        endpoint = HIDEndpoint(id: id, vendor: interface.vendor, product: interface.product, transport: interface.bluetooth ? "Bluetooth" : "USB",
                               usagePage: interface.usagePage, usage: interface.usage) { bytes in
            guard !bytes.isEmpty else { return HIDCode.badArgument }
            // The system takes reports of exactly the device's length: shorter ones are filled up, longer ones cut.
            let sized = bytes.count >= length ? Array(bytes.prefix(length)) : bytes + [UInt8](repeating: 0, count: length - bytes.count)
            return box.device?.enqueue(sized) ?? HIDCode.notReady
        }
        endpoint.subscribeInput = { receive in
            receivers.next += 1
            let key = receivers.next
            receivers.all[key] = receive
            return { receivers.all[key] = nil }
        }
        if bluetooth {
            endpoint.microphoneReports = { receive in
                guard let device = box.device else { return }
                device.condition.withLock { device.state.microphone = receive }
            }
        }
        endpoint.readFeature = { id, most in box.device?.feature(id, featureLength).map { Array($0.prefix(most)) } }
        box.device = self
    }

    func start() {
        for (name, body) in [("read", read), ("write", write)] {
            let thread = Thread { body() }
            thread.name = "ds-control.hid.\(name)"
            thread.qualityOfService = .userInteractive
            thread.start()
        }
    }

    /// No more reports are taken; what waits is still written, then the threads end and the file is closed.
    func end() { condition.withLock { state.ending = true; condition.broadcast() } }

    func waitUntilWritten(_ deadline: Date) {
        condition.lock()
        while !state.writerDone, condition.wait(until: deadline) {}
        condition.unlock()
    }

    private func enqueue(_ bytes: [UInt8]) -> HIDResult {
        condition.withLock {
            guard !state.ending else { return HIDCode.notReady }
            let failed = state.failure
            state.failure = HIDCode.success
            guard failed == HIDCode.success else { return failed }
            guard state.queue.count < Self.mostWaiting else { return HIDCode.notReady }
            state.queue.append(bytes)
            condition.broadcast()
            return HIDCode.success
        }
    }

    private func feature(_ id: UInt8, _ length: Int) -> [UInt8]? {
        features.withLock {
            guard condition.withLock({ !state.closed && !state.ending }) else { return nil }
            return file.feature(id, length: length)
        }
    }

    private func write() {
        while true {
            condition.lock()
            while state.queue.isEmpty, !state.ending { condition.wait() }
            guard !state.queue.isEmpty else { condition.unlock(); break }
            let bytes = state.queue.removeFirst()
            condition.unlock()
            let result = file.write(bytes)
            guard result != HIDCode.success else { continue }
            condition.withLock {
                state.failure = result
                if state.ending { state.queue = [] }
            }
        }
        finish { $0.writerDone = true }
    }

    private func read() {
        var quiet = 0.0, full = false, last = ProcessInfo.processInfo.systemUptime, own = true
        var lastDelivered = -Double.infinity, lastDiscrete: [UInt8]?
        reading: while true {
            if condition.withLock({ state.ending }) { own = false; break }
            let read = file.read(milliseconds: UInt32(max(1, timing.slice * 1000)))
            let now = ProcessInfo.processInfo.systemUptime
            quiet += min(now - last, timing.slice); last = now
            switch read {
            case .failed: break reading
            case .nothing: break
            case .report(let bytes):
                if bluetooth, bytes.first == Self.short {
                    if full { break reading }            // restarted
                    // Not awake yet: only a full report ends the silence.
                } else {
                    full = true; quiet = 0
                    if paced {
                        let discrete = Self.discreteState(bytes)
                        if let lastDiscrete, discrete == lastDiscrete, now - lastDelivered < Self.edgePace { continue }
                        lastDelivered = now
                        lastDiscrete = discrete
                    }
                    deliver(bytes)
                }
            }
            if bluetooth, quiet >= timing.silence { break }
        }
        if own { end(); ended(self) }
        finish { $0.readerDone = true }
    }

    private func deliver(_ bytes: [UInt8]) {
        if bluetooth, isMicrophone(bytes) {
            condition.withLock { state.microphone }?(bytes)
            return
        }
        let report = HIDInputReport(reportID: UInt32(bytes.first ?? 0), bytes: bytes), receivers = receivers
        engine.post { for receive in receivers.all.values { receive(report) } }
    }

    /// What a person can change abruptly: buttons, D-pad, Edge paddles/Fn, and touch contacts.
    private static func discreteState(_ bytes: [UInt8]) -> [UInt8] {
        guard bytes.count > 10 else { return bytes }
        var state = Array(bytes[8...10])
        let touchEnd = min(bytes.count, 41)
        if bytes.count > 33 { state.append(contentsOf: bytes[33..<touchEnd]) }
        return state
    }

    /// The last of the two threads closes the file.
    private func finish(_ mark: (inout State) -> Void) {
        let last = condition.withLock { () -> Bool in
            mark(&state)
            condition.broadcast()
            return state.readerDone && state.writerDone
        }
        guard last else { return }
        features.withLock {
            condition.withLock { state.closed = true; state.microphone = nil }
            file.close()
        }
    }
}
