import AVFoundation
import Foundation
import Speech

/// Main-thread lifetime. The host invalidates the service on target changes and on
/// every controller drain. Permission callbacks never replay the initiating gesture.
package final class VoiceService {
    private let memoDirectory: URL
    package init(memoDirectory: URL) { self.memoDirectory = memoDirectory }
    package static func sources() -> [[String: String]] { VoiceDevices.inputs() }
    package var onText: (String) -> Void = { _ in }
    package var onEvent: (String) -> Void = { _ in }
    /// Optional, explicitly configured hold-to-speak binding. The host ledger owns
    /// a successful key-down and its matching release, including failed-up retries.
    package var imeHold: ((Bool) -> Bool)?
    private var ownedHold: ((Bool) -> Bool)?
    private var policy = VoicePolicy()
    private var input: VoiceInput?
    private var speech: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var epoch: UInt64 = 0
    private var pcm = Data()
    private var player: AVAudioPlayer?
    package var dictating: Bool { speech != nil || ownedHold != nil }
    package var recording: Bool { policy.source != nil }
    package var reviewing: Bool { policy.reviewing }
    package var finalizing: Bool { task != nil && speech == nil }

    private var available: Set<String> { Set(Self.sources().compactMap { $0["id"] }) }

    private func authorize(speech: Bool) -> Bool {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        guard mic == .authorized else {
            if mic == .notDetermined, Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            onEvent("micPermission")
            return false
        }
        if speech {
            let status = SFSpeechRecognizer.authorizationStatus()
            guard status == .authorized else {
                if status == .notDetermined, Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil {
                    SFSpeechRecognizer.requestAuthorization { _ in }
                }
                onEvent("speechPermission")
                return false
            }
        }
        return true
    }

    package func startDictation(locale: String = Locale.current.identifier) {
        guard !dictating, !recording, !reviewing, !finalizing else { return }
        if let hold = imeHold {
            if hold(true) { ownedHold = hold } else { onEvent("voiceUnavailable") }
            return
        }
        guard authorize(speech: true) else { return }
        guard let uid = VoiceDevices.defaultInput, available.contains(uid),
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(VoiceInput.rate),
                                         channels: 1, interleaved: false) else {
            onEvent("voiceUnavailable")
            return
        }
        epoch &+= 1
        let token = epoch
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        self.recognizer = recognizer
        speech = request
        let mic = VoiceInput()
        input = mic
        mic.onChange = { [weak self] in self?.checkSource() }
        guard mic.start(uid: uid, receive: { [weak self] bytes in
            guard let self, self.epoch == token, self.speech === request else { return }
            let count = AVAudioFrameCount(bytes.count / 2)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
                  let channel = buffer.int16ChannelData?[0] else { return }
            buffer.frameLength = count
            _ = bytes.copyBytes(to: UnsafeMutableBufferPointer(start: channel, count: Int(count)))
            request.append(buffer)
        }) else { fail("voiceUnavailable"); return }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let final = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
            guard final != nil || error != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.epoch == token else { return }
                // Only a local stop can commit text. Early service termination
                // during a hold is a cancellation, never implicit confirmation.
                guard self.finalizing, let text = final, !text.isEmpty, error == nil else {
                    self.fail("voiceUnavailable")
                    return
                }
                self.epoch &+= 1
                self.task = nil
                self.recognizer = nil
                self.onText(text)
            }
        }
    }

    private func releaseHold() {
        guard let hold = ownedHold else { return }
        ownedHold = nil
        if !hold(false) { onEvent("voiceUnavailable") }
    }

    package func stopDictation() {
        releaseHold()
        guard let request = speech else { return }
        checkSource()
        guard speech === request else { return }
        input?.stop()
        input = nil
        speech = nil
        request.endAudio()
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.epoch == token, self.finalizing else { return }
            self.fail("voiceUnavailable")
        }
    }

    private func checkSource() {
        guard let mic = input else { return }
        guard mic.healthy(requireRunning: false), AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            else { fail("sourceLost"); return }
        if recording {
            let current = available
            if !policy.validate(available: current, bound: mic.bound) { fail("sourceLost") }
        } else if mic.source != VoiceDevices.defaultInput || !available.contains(mic.source)
                    || SFSpeechRecognizer.authorizationStatus() != .authorized {
            fail("sourceLost")
        }
    }

    package func toggleMemo(source: String) {
        guard !dictating, !reviewing, !finalizing else { return }
        if recording {
            checkSource()
            if recording { finishMemo() }
            return
        }
        guard !source.isEmpty, available.contains(source) else { onEvent("chooseSource"); return }
        guard authorize(speech: false) else { return }
        guard policy.startMemo(source: source, available: available, authorized: true)
            else { onEvent("chooseSource"); return }
        pcm = Data()
        let mic = VoiceInput()
        input = mic
        mic.onChange = { [weak self] in self?.checkSource() }
        guard mic.start(uid: source, receive: { [weak self] bytes in
            guard let self, self.recording else { return }
            self.pcm.append(bytes)
            // Bound memory to ten minutes. Nothing is persisted at the cap.
            if self.pcm.count >= VoiceInput.rate * 2 * 600 {
                self.checkSource()
                if self.recording { self.finishMemo() }
            }
        }) else { fail("memoError"); return }
    }

    private func finishMemo() {
        input?.stop()
        input = nil
        guard !pcm.isEmpty, policy.finishMemo() else { fail("memoError"); return }
        onEvent("memoReview")
    }

    package func playMemo() {
        guard reviewing else { return }
        if player?.isPlaying == true { player?.stop(); return }
        player = try? AVAudioPlayer(data: Self.wav(pcm))
        if player?.play() != true { onEvent("memoError") }
    }

    package func saveMemo() {
        guard reviewing else { return }
        player?.stop()
        do {
            try writeMemo(pcm)
            closeReview()
            onEvent("memoSaved")
        } catch { onEvent("memoError") }
    }

    func writeMemo(_ samples: Data) throws {
        try FileManager.default.createDirectory(at: memoDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = memoDirectory.appendingPathComponent("Memo-\(UUID().uuidString).wav")
        try Self.wav(samples).write(to: file, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    package func discardMemo() {
        guard reviewing else { return }
        closeReview()
        onEvent("memoDiscarded")
    }

    private func closeReview() {
        player?.stop()
        player = nil
        pcm = Data()
        _ = policy.closeReview()
    }

    private func fail(_ code: String) {
        cancel()
        onEvent(code)
    }

    package func stopPlayback() { player?.stop(); player = nil }

    package func cancel() {
        epoch &+= 1
        input?.stop()
        input = nil
        speech = nil
        task?.cancel()
        task = nil
        recognizer = nil
        closeReview()
        policy.cancel()
        releaseHold()
    }

    /// Mono, signed little-endian 16-bit PCM. Review and save consume identical bytes.
    package static func wav(_ samples: Data) -> Data {
        var result = Data()
        func tag(_ value: String) { result.append(contentsOf: value.utf8) }
        func put<T: FixedWidthInteger>(_ number: T) {
            withUnsafeBytes(of: number.littleEndian) { result.append(contentsOf: $0) }
        }
        tag("RIFF")
        put(UInt32(36 + samples.count))
        tag("WAVEfmt ")
        put(UInt32(16))
        put(UInt16(1))
        put(UInt16(1))
        put(UInt32(VoiceInput.rate))
        put(UInt32(VoiceInput.rate * 2))
        put(UInt16(2))
        put(UInt16(16))
        tag("data")
        put(UInt32(samples.count))
        result.append(samples)
        return result
    }
}
