import Foundation
import IOKit
import IOKit.hid

/// A bounded, output-only transport for the admitted Series USB controller.
/// Apple's XboxGamepad service exposes a 13-byte Output 1. The payload is a
/// GIP rumble command (09); the IOKit selector is separate from that payload.
/// Protocol reference: SDL, src/joystick/hidapi/SDL_hidapi_xboxone.c
/// (FormatOutputPacket / HIDAPI_DriverXboxOne_UpdateRumble).
/// No exclusive access, input callback, feature report, LED or trigger output.
package final class MacXboxGrips {
    private final class Link: @unchecked Sendable {
        let device: IOHIDDevice
        // A timed-out driver call may still be running when the same device
        // is admitted again. Its final silence must precede any new start.
        private static let queue = DispatchQueue(label: "ds-control.xbox.grips", qos: .userInteractive)
        init(_ device: IOHIDDevice) { self.device = device }
        deinit { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

        private final class Ticket: @unchecked Sendable {
            let done = DispatchSemaphore(value: 0)
            var result = kIOReturnTimeout
        }
        func send(_ packet: [UInt8]) -> IOReturn {
            let result = Ticket()
            let deadline = DispatchTime.now() + .milliseconds(8)
            Self.queue.async { [self] in
                defer { result.done.signal() }
                // A backed-up queue may still stop, never start a stale cue.
                guard packet == MacXboxGrips.silence || DispatchTime.now() <= deadline else { return }
                result.result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 1, packet, packet.count)
            }
            // The command must have been accepted before it can acknowledge a
            // Return warning. Never wait for a slow driver on the input thread.
            guard result.done.wait(timeout: deadline) == .success else { return kIOReturnTimeout }
            return result.result
        }
    }

    static func matches(_ fields: [String: Any]) -> Bool {
        // Real USB endpoints may omit this property. Unknown values are
        // insufficient to establish that a compatibility mirror is absent.
        if let value = fields["GCSyntheticDevice"], value as? Bool != false { return false }
        return fields["VendorID"] as? Int == 0x045e && fields["ProductID"] as? Int == 0x0b12
        && fields["Transport"] as? String == "USB"
        && fields["PrimaryUsagePage"] as? Int == 1 && fields["PrimaryUsage"] as? Int == 5
        && fields["MaxOutputReportSize"] as? Int == 13
        && fields["CFBundleIdentifier"] as? String == "com.apple.gamecontroller.driver.XboxGamepad"
        && fields["IOUserClass"] as? String == "XboxSeriesXGamepad"
    }

    private static func open(_ id: UInt64) -> (Write?, IOReturn) {
        guard let match = IORegistryEntryIDMatching(id) else { return (nil, kIOReturnNoDevice) }
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard entry != IO_OBJECT_NULL else { return (nil, kIOReturnNoDevice) }
        defer { IOObjectRelease(entry) }
        var fields = [String: Any]()
        for key in ["VendorID", "ProductID", "Transport", "GCSyntheticDevice", "PrimaryUsagePage",
                    "PrimaryUsage", "MaxOutputReportSize", "CFBundleIdentifier", "IOUserClass"] {
            fields[key] = IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
        }
        guard matches(fields), let device = IOHIDDeviceCreate(kCFAllocatorDefault, entry) else {
            return (nil, kIOReturnUnsupported)
        }
        let status = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard status == kIOReturnSuccess else { return (nil, status) }
        let link = Link(device)
        return (link.send, status)
    }

    // Rumble command, no request for a reply, nine payload bytes. Mask 3
    // selects both handles, leaves trigger motors alone. No delay or loop.
    private static let silence: [UInt8] = [9, 0, 0, 9, 0, 3, 0, 0, 0, 0, 0, 0, 0]
    static func report(_ level: Double, _ sharpness: Double, _ seconds: Double) -> [UInt8]? {
        guard level.isFinite, level > 0, sharpness.isFinite, seconds.isFinite, seconds > 0 else { return nil }
        let gain = min(1, level) * 100, balance = max(0, min(1, sharpness))
        var packet = silence
        packet[8] = UInt8(max(1, (gain * (1 - 0.55 * balance)).rounded()))
        packet[9] = UInt8(max(1, (gain * (0.45 + 0.55 * balance)).rounded()))
        packet[10] = UInt8(max(1, ceil(min(0.25, seconds) * 100)))
        return packet
    }

    typealias Write = ([UInt8]) -> IOReturn
    typealias Open = (UInt64) -> (Write?, IOReturn)
    typealias Schedule = (Double, @escaping () -> Void) -> () -> Void
    private let connect: Open
    private let schedule: Schedule
    private var endpoint: UInt64?
    private var write: Write?
    private var cancelEnd: (() -> Void)?
    private var active = false
    private var serial = 0, accepted = 0, stops = 0, attempted = 0, stopFailures = 0
    private var lastError: IOReturn = 0
    private var stage = "idle"
    package convenience init() { self.init(connect: MacXboxGrips.open) }
    init(connect: @escaping Open, schedule: @escaping Schedule = { delay, action in
        let item = DispatchWorkItem(block: action)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }) {
        self.connect = connect
        self.schedule = schedule
    }
    deinit {
        cancelEnd?()
        if active { _ = write?(Self.silence) }
    }

    package var diagnostics: [String: Any] {
        ["attempts": attempted, "accepted": accepted, "stops": stops, "stopFailures": stopFailures, "stage": stage,
         "errorCode": UInt32(bitPattern: lastError)]
    }

    package func play(_ id: UInt64, _ level: Double, _ sharpness: Double, _ seconds: Double) -> Bool {
        precondition(Thread.isMainThread)
        if endpoint != nil, endpoint != id { detach() }
        guard let bytes = Self.report(level, sharpness, seconds) else { return false }
        if endpoint == nil {
            let before = serial
            let (writer, status) = connect(id)
            guard before == serial else { return false }
            endpoint = id
            lastError = status
            write = status == kIOReturnSuccess ? writer : nil
            if write == nil { stage = "unavailable" }
        }
        // Never keep asking after a denied or failed write. Reconnect starts
        // a fresh session, using a freshly admitted registry entry.
        guard let write else { return false }
        serial &+= 1
        let current = serial, replacing = active
        cancelEnd?()
        cancelEnd = nil
        active = true
        attempted += 1
        let result = write(bytes)
        guard serial == current else { return false }
        guard result == kIOReturnSuccess else {
            active = false
            lastError = result
            stage = "rejected"
            self.write = nil
            // The prior pulse just lost its scheduled stop. A timeout can
            // also mean this command reached the driver after its deadline.
            if replacing || result == kIOReturnTimeout { _ = silence(write) }
            return false
        }
        accepted += 1
        stage = "submitted"
        cancelEnd = schedule(min(seconds, 0.25)) { [weak self] in
            guard let self, current == serial else { return }
            stop()
        }
        return true
    }

    private func silence(_ write: Write) -> IOReturn {
        stops += 1
        let result = write(Self.silence)
        if result != kIOReturnSuccess { stopFailures += 1 }
        return result
    }

    package func stop() {
        precondition(Thread.isMainThread)
        serial &+= 1
        guard active else { return }
        active = false
        cancelEnd?()
        cancelEnd = nil
        if let write {
            let current = serial
            let result = silence(write)
            guard serial == current else { return }
            if result == kIOReturnSuccess { stage = "stopped" }
            else { stage = "stopFailed"; lastError = result; self.write = nil }
        }
    }

    package func detach() {
        stop()
        write = nil
        endpoint = nil
    }
}
