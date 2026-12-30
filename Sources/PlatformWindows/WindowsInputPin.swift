// PAL's `DefaultInputPin` on Windows: the default recording device, read and set as Sound settings does
// (CWinShim/inputpin.c). The lock (DSAudio's MicrophoneLock) calls it on its own queue.
//
// The lock speaks of devices by a number; Windows by an endpoint id. Each id gets a number the first time it is seen
// and keeps it while the program runs.
import CWinShim
import DSBase
import Foundation
import PAL

public final class WindowsInputPin: DefaultInputPin {
    private struct Numbers { var of: [String: UInt32] = [:], ids: [String] = [] }
    private let numbers = Lock(initialState: Numbers())
    private let watchers = Lock(initialState: [(DispatchQueue, () -> Void)]())

    public init() {}

    private func number(_ id: String) -> UInt32 {
        numbers.withLock { n in
            if let known = n.of[id] { return known }
            n.ids.append(id); n.of[id] = UInt32(n.ids.count); return UInt32(n.ids.count)
        }
    }
    private func id(_ number: UInt32) -> String? {
        numbers.withLock { n in number >= 1 && Int(number) <= n.ids.count ? n.ids[Int(number) - 1] : nil }
    }

    private final class Found { var devices: [(id: String, name: String)] = [] }
    public func inputDevices() -> [AudioInputDevice] {
        let found = Found()
        _ = ds5_inputs({ context, id, name in
            guard let context, let id, let name else { return }
            Unmanaged<Found>.fromOpaque(context).takeUnretainedValue().devices
                .append((String(decodingCString: id, as: UTF16.self), String(decodingCString: name, as: UTF16.self)))
        }, Unmanaged.passUnretained(found).toOpaque())
        return withExtendedLifetime(found) { found.devices.map { AudioInputDevice(id: number($0.id), uid: $0.id, name: $0.name) } }
    }

    private final class Uses { var all: [(id: String, program: UInt32)] = [] }
    public func inputUses() -> [AudioInputUse] {
        let uses = Uses()
        _ = ds5_input_uses({ context, id, program in
            guard let context, let id else { return }
            Unmanaged<Uses>.fromOpaque(context).takeUnretainedValue().all.append((String(decodingCString: id, as: UTF16.self), program))
        }, Unmanaged.passUnretained(uses).toOpaque())
        return withExtendedLifetime(uses) { uses.all.map { AudioInputUse(program: Int32(bitPattern: $0.program), device: number($0.id)) } }
    }

    public func defaultInput() -> UInt32? {
        var buffer = [UInt16](repeating: 0, count: 512)
        guard ds5_input_default(&buffer, UInt32(buffer.count)) == 0 else { return nil }
        return number(String(decodingCString: buffer, as: UTF16.self))
    }

    public func setDefaultInput(_ device: UInt32) -> Int32 {
        guard let id = id(device) else { return Int32(bitPattern: 0x8007_0490) }   // E_NOTFOUND
        return Array(id.utf16 + [0]).withUnsafeBufferPointer { ds5_input_set($0.baseAddress) }
    }

    public func watch(on queue: DispatchQueue, _ changed: @escaping () -> Void) {
        let first = watchers.withLock { all in all.append((queue, changed)); return all.count == 1 }
        guard first else { return }
        _ = ds5_input_watch({ context in
            guard let context else { return }
            let pin = Unmanaged<WindowsInputPin>.fromOpaque(context).takeUnretainedValue()
            for (queue, changed) in pin.watchers.withLock({ $0 }) { queue.async(execute: changed) }
        }, Unmanaged.passRetained(self).toOpaque())   // the watch lasts as long as the program
    }
}
