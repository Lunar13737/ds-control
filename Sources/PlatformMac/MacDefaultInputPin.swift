// XP-110: PAL's `DefaultInputPin` on macOS — the Core Audio calls `MicrophoneLock.Audio.live` and
// `VoiceLevel.inputDevices` / `deviceUID` made in Sources/ds-pad, unchanged.
import CoreAudio
import Foundation
import PAL

public final class MacDefaultInputPin: DefaultInputPin {
    public init() {}

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func devices() -> [AudioDeviceID] { objects(Self.system, kAudioHardwarePropertyDevices) }
    private static func objects(_ of: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var where_ = address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(of, &where_, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(of, &where_, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
    private static func number(_ of: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var where_ = address(selector), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(of, &where_, 0, nil, &size, &value) == noErr ? value : nil
    }

    public func inputUses() -> [AudioInputUse] {
        var found: Set<AudioInputUse> = []
        for process in Self.objects(Self.system, kAudioHardwarePropertyProcessObjectList) where Self.number(process, kAudioProcessPropertyIsRunningInput) == 1 {
            guard let program = Self.number(process, kAudioProcessPropertyPID) else { continue }
            for device in Self.objects(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput) {
                // AVAudioEngine records through an aggregate of its own: the microphone is the part of it that hears.
                let parts = Self.objects(device, kAudioAggregateDevicePropertyActiveSubDeviceList)
                for one in parts.isEmpty ? [device] : parts where Self.channels(one, kAudioDevicePropertyScopeInput) > 0 {
                    found.insert(AudioInputUse(program: Int32(bitPattern: program), device: one))
                }
            }
        }
        return Array(found)
    }

    public func inputDevices() -> [AudioInputDevice] {
        Self.devices().compactMap { id in
            guard Self.channels(id, kAudioDevicePropertyScopeInput) > 0, let name = Self.string(id, kAudioObjectPropertyName),
                  let uid = Self.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return AudioInputDevice(id: id, uid: uid, name: name)
        }
    }

    public func defaultInput() -> UInt32? {
        var where_ = Self.address(kAudioHardwarePropertyDefaultInputDevice), id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(Self.system, &where_, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }

    public func setDefaultInput(_ device: UInt32) -> Int32 {
        var where_ = Self.address(kAudioHardwarePropertyDefaultInputDevice), id = AudioDeviceID(device)
        return AudioObjectSetPropertyData(Self.system, &where_, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    public func watch(on queue: DispatchQueue, _ changed: @escaping () -> Void) {
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            var where_ = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(Self.system, &where_, queue) { _, _ in changed() }
        }
    }

    static func channels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var where_ = address(kAudioDevicePropertyStreamConfiguration, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &where_, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &where_, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var where_ = address(selector), ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &where_, 0, nil, &size, &ref) == noErr, let ref else { return nil }
        return ref.takeRetainedValue() as String
    }
}
