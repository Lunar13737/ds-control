import Foundation
import IOKit
import PAL

/// IOKit supplies inventory only. No IOHIDManager, device handles or reports.
/// A real controller and a compatibility mirror may have the same vendor ID.
/// See Apple's "Understanding game controller backward compatibility".
package struct ControllerInventory {
    private var targetIDs = Set<UInt64>()
    private var wired = Set<UInt64>()
    private(set) var sonyFamily: String?
    private(set) var sonyLink = "unknown"
    private(set) var microsoftIDs = Set<UInt64>()

    package init() {}

    package mutating func observe(vendor: Int, product: Int, transport: String,
                                  synthetic: Bool, id: UInt64) {
        guard !synthetic else { return }
        let normalized = transport.lowercased().filter(\.isLetter)
        let wireless = ["bluetooth", "bluetoothlowenergy", "ble", "bluetoothle"].contains(normalized)
        switch vendor {
        case 0x045e:
            microsoftIDs.insert(id)
            if product == 0x0b13 && wireless { targetIDs.insert(id) }
            // The same Series controller enumerates with a different PID
            // on the cable. The compatibility gamepad is filtered above.
            if product == 0x0b12 && normalized == "usb" {
                targetIDs.insert(id)
                wired.insert(id)
            }
        case 0x054c where product == 0x0ce6 || product == 0x0df2:
            sonyFamily = product == 0x0df2 ? "edge" : "dualsense"
            sonyLink = wireless ? "ble" : normalized == "usb" ? "usb" : "unknown"
        default:
            break
        }
    }

    package func accepts(xboxCount: Int, isSnapshot: Bool) -> Bool {
        xboxCount == 1 && !isSnapshot && targetIDs.count == 1 && microsoftIDs.count == 1
    }

    var target: UInt64? { targetIDs.count == 1 ? targetIDs.first : nil }
    package var xboxLink: String {
        guard let target, microsoftIDs.count == 1 else { return "unknown" }
        return wired.contains(target) ? "usb" : "ble"
    }

    /// Registry IDs stay in memory only. A different endpoint invalidates the
    /// session even if GameController did not publish a disconnect notification.
    static func current() -> ControllerInventory {
        var result = ControllerInventory()
        guard let services = IOServiceMatching("IOHIDDevice") as? [String: Any] else { return result }
        var match = services
        // A genuine USB node can omit GCSyntheticDevice altogether. Filter
        // declared mirrors in observe(), not by requiring this property.
        // Avoid enumerating unrelated keyboards and mice from these vendors.
        match[kIOPropertyMatchKey] = [
            ["VendorID": 0x045e, "ProductID": 0x0b13],
            ["VendorID": 0x045e, "ProductID": 0x0b12],
            ["VendorID": 0x045e, "PrimaryUsagePage": 1, "PrimaryUsage": 5],
            ["VendorID": 0x045e, "PrimaryUsagePage": 1, "PrimaryUsage": 4],
            ["VendorID": 0x054c, "ProductID": 0x0ce6],
            ["VendorID": 0x054c, "ProductID": 0x0df2]
        ]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match as CFDictionary,
                                           &iterator) == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(iterator) }
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }
            func value(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
            }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS,
                  let vendor = value("VendorID") as? Int,
                  let product = value("ProductID") as? Int else { continue }
            result.observe(vendor: vendor, product: product,
                           transport: value("Transport") as? String ?? "",
                           synthetic: value("GCSyntheticDevice") as? Bool == true,
                           id: id)
        }
        return IOIteratorIsValid(iterator) != 0 ? result : ControllerInventory()
    }
}

/// All lease holders and observers run on the main thread. The last release
/// restores the exact preexisting process value, including an existing true.
package final class ControllerBackgroundLease {
    private let read: () -> Bool
    private let write: (Bool) -> Void
    private var previous = false
    private var depth = 0

    package init(read: @escaping () -> Bool, write: @escaping (Bool) -> Void) {
        self.read = read
        self.write = write
    }

    package func acquire() {
        depth += 1
        if depth == 1 {
            previous = read()
            write(true)
        }
    }

    package func release() {
        guard depth > 0 else { return }
        depth -= 1
        if depth == 0 { write(previous) }
    }
}

package struct ControllerEpoch {
    private var current: UInt64 = 0
    package init() {}
    @discardableResult package mutating func advance() -> UInt64 {
        current &+= 1
        return current
    }
    package func accepts(_ value: UInt64) -> Bool { current != 0 && value == current }
}

/// A cached state alone provides no evidence of link health. It can still
/// contradict the delivered edges. Give an in-flight callback one turn to
/// catch up, then cancel the entire session instead of inferring missing taps.
package struct DeliveryCheck {
    private var sequence: UInt64 = 0
    private var mismatch: UInt64?
    private var delivered: ControllerSample?
    package init() {}

    package mutating func received(_ sample: ControllerSample) {
        sequence &+= 1
        delivered = sample
        mismatch = nil
    }

    package mutating func consistent(with captured: ControllerSample?) -> Bool {
        guard let captured, let delivered else { return false }
        guard captured != delivered else { mismatch = nil; return true }
        if mismatch == sequence { return false }
        mismatch = sequence
        return true
    }
}
