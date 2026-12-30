import AudioToolbox
import CoreAudio
import Foundation

/// Admission and source-loss rules shared by the recorder and deterministic tests.
package struct VoicePolicy {
    package private(set) var source: String?
    package private(set) var reviewing = false
    package init() {}

    package mutating func startMemo(source: String, available: Set<String>, authorized: Bool) -> Bool {
        guard self.source == nil, !reviewing, authorized, !source.isEmpty, available.contains(source) else { return false }
        self.source = source
        return true
    }

    package mutating func validate(available: Set<String>, bound: String?) -> Bool {
        guard let source else { return false }
        guard source == bound, available.contains(source) else { cancel(); return false }
        return true
    }

    package mutating func finishMemo() -> Bool {
        guard source != nil else { return false }
        source = nil
        reviewing = true
        return true
    }

    package mutating func closeReview() -> Bool {
        guard reviewing else { return false }
        reviewing = false
        return true
    }

    package mutating func cancel() {
        source = nil
        reviewing = false
    }
}

enum VoiceDevices {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> String? {
        var property = address(key)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static var defaultInput: String? {
        var property = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return string(id, kAudioDevicePropertyDeviceUID)
    }

    static func inputs() -> [[String: String]] {
        var property = address(kAudioHardwarePropertyDevices)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &bytes) == noErr, bytes > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &bytes, &ids) == noErr else { return [] }
        return ids.compactMap { id -> [String: String]? in
            var streams = address(kAudioDevicePropertyStreams)
            streams.mScope = kAudioDevicePropertyScopeInput
            var size: UInt32 = 0
            guard id != 0, AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr,
                  size >= MemoryLayout<AudioStreamID>.stride,
                  let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return ["id": uid, "name": name]
        }
    }
}

/// An input-only, explicitly bound queue. Device changes invalidate the capture rather
/// than silently following a new default. No global audio property is ever written.
final class VoiceInput {
    static let rate = 16_000
    private let thread = DispatchQueue(label: "xbox.voice.input")
    private var queue: AudioQueueRef?
    private var timer: DispatchSourceTimer?
    private var devicesChanged: AudioObjectPropertyListenerBlock?
    private var deviceList = VoiceDevices.address(kAudioHardwarePropertyDevices)
    private var lost = false
    private var lastBuffer = DispatchTime.now()
    private(set) var source = ""
    var onChange: () -> Void = {}

    private static let changed: AudioQueuePropertyListenerProc = { context, _, _ in
        guard let context else { return }
        let input = Unmanaged<VoiceInput>.fromOpaque(context).takeUnretainedValue()
        DispatchQueue.main.async { [weak input] in input?.check() }
    }

    var bound: String? {
        guard let queue else { return nil }
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentDevice, &value, &size) == noErr else { return nil }
        return value?.takeUnretainedValue() as String?
    }

    private func check() {
        guard queue != nil else { return }
        onChange()
    }

    func healthy(requireRunning: Bool) -> Bool {
        guard let queue, !lost, bound == source else { return false }
        if !requireRunning { return true }
        var value: UInt32 = 0, size: UInt32 = 4
        return AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &value, &size) == noErr && value == 1
    }

    func start(uid: String, receive: @escaping (Data) -> Void) -> Bool {
        guard !uid.isEmpty, queue == nil else { return false }
        source = uid
        var format = AudioStreamBasicDescription(mSampleRate: Double(Self.rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var made: AudioQueueRef?
        let status = AudioQueueNewInputWithDispatchQueue(&made, &format, 0, thread) { [weak self] queue, buffer, _, _, _ in
            let bytes = Data(bytes: buffer.pointee.mAudioData, count: Int(buffer.pointee.mAudioDataByteSize))
            let accepted = AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr
            DispatchQueue.main.async { [weak self] in
                guard let self, self.queue != nil else { return }
                guard accepted, self.bound == self.source else { self.lost = true; self.check(); return }
                if !bytes.isEmpty {
                    self.lastBuffer = .now()
                    receive(bytes)
                }
            }
        }
        guard status == noErr, let made else { return false }
        queue = made
        // CurrentDevice expects a pointer to a live CFStringRef, not the
        // object's character buffer. Keep the bridged UID alive for the call.
        let selected = withUnsafePointer(to: uid as CFString) { name in
            AudioQueueSetProperty(made, kAudioQueueProperty_CurrentDevice, name, UInt32(MemoryLayout<CFString>.size))
        }
        guard selected == noErr, bound == uid else { stop(); return false }
        let token = Unmanaged.passUnretained(self).toOpaque()
        guard AudioQueueAddPropertyListener(made, kAudioQueueProperty_CurrentDevice, Self.changed, token) == noErr
            else { stop(); return false }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.check() }
        guard AudioObjectAddPropertyListenerBlock(VoiceDevices.system, &deviceList, .main, listener) == noErr
            else { stop(); return false }
        devicesChanged = listener
        for _ in 0..<4 {
            var buffer: AudioQueueBufferRef?
            guard AudioQueueAllocateBuffer(made, UInt32(Self.rate / 50 * 2), &buffer) == noErr, let buffer,
                  AudioQueueEnqueueBuffer(made, buffer, 0, nil) == noErr else { stop(); return false }
        }
        guard AudioQueueStart(made, nil) == noErr, bound == uid else { stop(); return false }
        // Monitor queue interruption even if the device stays enumerated.
        // A silent room still delivers PCM samples. A stalled queue does not.
        lastBuffer = .now()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if !self.healthy(requireRunning: true) || .now() > self.lastBuffer + .seconds(2) { self.lost = true }
            self.check()
        }
        self.timer = timer
        timer.resume()
        return true
    }

    func stop() {
        timer?.cancel()
        timer = nil
        if let listener = devicesChanged {
            AudioObjectRemovePropertyListenerBlock(VoiceDevices.system, &deviceList, .main, listener)
            devicesChanged = nil
        }
        guard let made = queue else { return }
        queue = nil
        AudioQueueRemovePropertyListener(made, kAudioQueueProperty_CurrentDevice, Self.changed, Unmanaged.passUnretained(self).toOpaque())
        AudioQueueStop(made, true)
        AudioQueueDispose(made, true)
        thread.sync {}
    }

    deinit { stop() }
}
