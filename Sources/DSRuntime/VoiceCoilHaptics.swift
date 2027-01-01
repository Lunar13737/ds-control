// VoiceCoilHaptics.swift — design COIL: every motor preset plays on the DualSense voice coils as audio.
//
// Over USB the controller is a 4-channel, 48 kHz audio device; channels 3/4 drive the left / right voice coils
// (docs/voice-coil/README.md). A resident synth plays each preset as a pre-rendered buffer on those channels. The preset
// table stays in HapticPresets.swift; HapticPlayback keeps the priorities and timing and only calls `play` / `stop` here.
// Over Bluetooth the same stereo waveform is streamed directly to the coils over HID.
//
// The feel is chosen in settings (COIL 返工三): a material from the lab (each motor pulse becomes one impact of it, as
// loud as the pulse was strong, so start / stop / toggle keep their rhythm), or "motor" (the pulses as 55 / 150 Hz tones).

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package final class VoiceCoilHaptics {
    package static let shared = VoiceCoilHaptics()
    package static let feels = CoilFeel.feels   // AC-CORE: in the library
    /// CFG-HAPTIC: the feels the configuration in effect offers (the built-in ones and the user's own materials).
    package static var allFeels: [String] { Configuration.live.haptics.feels }
    package static let strengths = CoilFeel.strengths
    package var log: (String) -> Void = { print($0) }
    package private(set) var feel = "rubber", strength = 1.0
    private let synth = HapticSynth()
    /// The USB output as seen here; a fake in tests.
    package struct Output {
        package var start: () throws -> Void
        package var running: () -> Bool
        /// Where the sounds go when the synth that plays them is not in this process (a Mac's `MacCoilHelper`); never waits.
        package var send: ((SynthCommand) -> Void)?
        package init(start: @escaping () throws -> Void, running: @escaping () -> Bool, send: ((SynthCommand) -> Void)? = nil) {
            self.start = start; self.running = running; self.send = send
        }
    }
    private var output: Output
    /// The controller held now, for the coils over Bluetooth (nil: none).
    package var connection: () -> HIDConnection? = { nil }
    /// A controller without voice coils. It owns the channel even when it
    /// cannot play a particular cue, so neither Sony output is used instead.
    package var rumble: () -> HapticRumble? = { nil }
    /// Whether another computer drives the controller: its cues play, this one's stay silent.
    package var forwarding: () -> Bool = { false }
    /// AUDIO-FREEZE: every Core Audio call of the output happens here. Starting it waits for coreaudiod, which can be
    /// stuck for minutes (hang report 2026-11-20: the input callback waited 227 s on the main thread).
    private let audio = DispatchQueue(label: "ds-control.voice-coil.output")
    /// Written on `audio`, read anywhere: whether the output last looked running, and whether a start is queued.
    private let state = Lock(initialState: (running: false, starting: false))
    private var problem: String?   // on `audio`

    /// Without an output there is no USB sound; the app gives `shared` its own at startup (`use`).
    package init(output: Output = .init(start: { throw NoOutput() }, running: { false })) { self.output = output }
    package struct NoOutput: Error {}
    /// The USB output that plays `synth`. Before the first sound, on the main thread.
    package func use(_ make: (HapticSynth) -> Output) { output = make(synth) }

    private func send(_ command: SynthCommand) { if let send = output.send { send(command) } else { synth.send(command) } }

    package var status: [String: Any] { ["feel": feel, "strength": strength, "feels": Self.allFeels] }
    /// Settings: the feel and the strength (0.1–1.5; above 1 the sound is pushed into saturation). CFG-CORE: they are
    /// `haptics.feel` / `haptics.strength` in the configuration; main applies every published value here.
    @discardableResult package func configure(feel: String, strength: Double) -> Bool {
        guard Self.feels.contains(feel) || Configuration.live.haptics.materials[feel] != nil, Self.strengths.contains(strength) else { return false }
        self.feel = feel; self.strength = strength
        return true
    }

    package var outputRunning: Bool { state.withLock { $0.running } }
    /// (Re)opens the controller's output on its own queue, on every connection and before every play: another program,
    /// or the controller's microphone starting, can reconfigure the device and stop the engine. Returns at once; at most
    /// one start is queued, so a stuck coreaudiod never piles them up. A play finds the output running from then on.
    /// Not on `AVAudioEngineConfigurationChange`: starting an engine posts that notification itself, so restarting on
    /// it looped forever and starved the main thread (cursor and attitude view under 20 fps, design COIL).
    /// Says once when it is missing and once when it is back.
    package func prepareOutput() {
        guard state.withLock({ s -> Bool in defer { s.starting = true }; return !s.starting }) else { return }
        audio.async { [self] in
            let running = output.running() || open()
            state.withLock { $0 = (running, false) }
        }
    }
    private func open() -> Bool {
        do {
            try output.start()
            if problem != nil { log("🎮 音圈输出已恢复") }
            problem = nil
            return true
        } catch {
            let text = "\(error)"
            if text != problem { log("🎮 音圈输出未就绪（需 USB 连接）：\(text)") }
            problem = text
            return false
        }
    }

    /// A player for HapticPlayback; `gain` is the `--rumble-strength` scale (0…1). The feel and strength are read at
    /// each play, so a change in settings applies to the next vibration.
    package func player(gain: @escaping @autoclosure () -> Double) -> HapticMotorPlayer {
        HapticMotorPlayer(play: { [self] preset in
            // CFG-HAPTIC: the event table may give this play another cue, a strength, or none (HapticCueRouting).
            guard let sound = HapticCueRouting.sound(for: preset, feel: feel, strength: strength * gain()) else { return nil }
            // While the other Mac drives the controller, its cues play and this Mac's stay silent.
            if forwarding() { return sound.ms }
            if let motor = rumble() {
                guard motor.play(sound.L, sound.R, preset: true) else { return nil }
                return max(sound.ms, motor.playbackMS)
            }
            return playOnController(left: sound.L, right: sound.R) ? sound.ms : nil
        }, stop: { [self] in
            guard !forwarding() else { return }
            if let motor = rumble() { motor.stopPreset() } else { stopOnController() }
        })
    }
    /// 48 kHz PCM to the coils of the controller this Mac holds: USB audio, or the sender (Bluetooth, and a controller
    /// on another Mac, which forwards it there). Also plays the other Mac's cues while this Mac forwards to it.
    package func playOnController(left: [Float], right: [Float]) -> Bool {
        if let motor = rumble() { return motor.play(left, right) }
        if let pad = connection(), pad.transport?.viaPlugin == true || pad.coilsThroughReports {
            return pad.playCoils(left: left, right: right) { result in
                self.log("蓝牙音圈写入失败：\(result)，未回落到普通震动")
            }
        }
        prepareOutput()
        guard outputRunning else { return false }
        send(.play(id: "feedback", L: left, R: right, loop: false, .haptic))
        return true
    }
    /// TSK-WHEEL R8: one light impact of the current feel, panned to where the picked droplet sits (-1 left … +1 right).
    /// Kept stereo, unlike `render`, so the side is felt. Silent while another Mac drives the controller.
    @discardableResult package func tick(pan: Double) -> Bool {
        if forwarding() { return false }
        let sound = Self.tick(feel: feel, strength: strength, pan: pan)
        return playOnController(left: sound.L, right: sound.R)
    }
    /// TSK-INPUT R6: the app was summoned. Silent while another Mac drives the controller.
    @discardableResult package func summon() -> Bool {
        if forwarding() { return false }
        let sound = Self.summon(strength: strength)
        return playOnController(left: sound.L, right: sound.R)
    }
    /// TSK-PAD-NATIVE: the app was put away (long-press PS with it in front): the summon turned around, sinking.
    @discardableResult package func dismiss() -> Bool {
        if forwarding() { return false }
        let sound = Self.dismiss(strength: strength)
        return playOnController(left: sound.L, right: sound.R)
    }
    /// The grains rendered into one buffer per coil, long enough by default for the last one to finish.
    package static func grainBuffer(_ grains: [Grain], seed: UInt32, count: Int? = nil) -> (L: [Float], R: [Float]) {
        let count = count ?? max(1, grains.map { Int((($0.delay ?? 0) + $0.duration) * defaultSampleRate) + 1 }.max() ?? 0)
        var left = [Float](repeating: 0, count: count), right = left, rng = Rng(seed: seed)
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
            for grain in grains { GrainVoice(grain).render(l.baseAddress!, r.baseAddress!, offset: 0, count: count, rng: &rng) }
        } }
        return (left, right)
    }
    package static func clipped(_ buffer: (L: [Float], R: [Float])) -> (L: [Float], R: [Float]) {
        (buffer.L.map(softClip), buffer.R.map(softClip))
    }
    /// A short tap, then a swell gliding down in pitch as it sinks away.
    package static func dismiss(strength: Double) -> (L: [Float], R: [Float]) { grainBuffer(dismissGrains(strength: strength), seed: 8) }
    package static func dismissGrains(strength: Double) -> [Grain] {
        [Grain(freq: 260, duration: 0.04, attack: 0.002, decay: 0.012, amp: 0.3 * strength, pan: 0),
         Grain(freq: 240, freqEnd: 60, duration: 0.28, attack: 0.03, decay: 0.6, amp: 0.55 * strength, pan: 0, delay: 0.03)]
    }
    /// 「哇哦」一下冒出来、往上浮：a slow swell gliding up in pitch, and a short bright pop as it reaches the surface.
    /// Its own shape, so it does not follow the material; strength scales it. Tune on the controller here.
    package static func summon(strength: Double) -> (L: [Float], R: [Float]) { clipped(grainBuffer(summonGrains(strength: strength), seed: 7)) }
    package static func summonGrains(strength: Double) -> [Grain] {
        [Grain(freq: 60, freqEnd: 240, duration: 0.32, attack: 0.12, decay: 0.5, amp: 0.6 * strength, pan: 0),
         Grain(freq: 260, duration: 0.05, attack: 0.002, decay: 0.015, amp: 0.35 * strength, pan: 0, delay: 0.26)]
    }
    package static func tick(feel: String, strength: Double, pan: Double) -> (L: [Float], R: [Float]) {
        let materials = Configuration.live.haptics.allMaterials
        let grain = (materials[feel] ?? materials["rubber"] ?? HapticMaterial(.rubber)).impact(amp: 0.55 * strength, pan: max(-1, min(1, pan)))
        return clipped(grainBuffer([grain], seed: 7, count: max(1, Int((grain.duration * defaultSampleRate).rounded(.up)))))
    }
    /// TSK-REMIND R1: 48 kHz mono to channels 1/2 of the USB controller (the caller routes them to the speaker first).
    /// False when the USB output is not running.
    package func playSpeaker(_ samples: [Float]) -> Bool {
        prepareOutput()
        guard outputRunning else { return false }
        send(.play(id: "speaker", L: samples, R: samples, loop: false, .audio))
        return true
    }
    package func stopSpeaker() { send(.stop(id: "speaker")) }
    package func stopOnController() {
        if let motor = rumble() { motor.stop(); return }
        connection()?.stopCoils(); send(.stop(id: "feedback"))
    }

    /// The preset as a buffer for both coils, and how long it lasts in milliseconds (never shorter than its timeline,
    /// so HapticPlayback's timing does not change with the feel).
    package static func render(_ preset: HapticPreset, feel: String, strength: Double) -> (L: [Float], R: [Float], ms: Double) {
        let haptics = Configuration.live.haptics
        return render(preset, feel: feel, strength: strength, materials: haptics.allMaterials, voicing: haptics.voicing)
    }
    /// CFG-HAPTIC: with the materials and the motor feel's `Voicing` of a configuration (the built-in ones by default).
    package static func render(_ preset: HapticPreset, feel: String, strength: Double, materials: [String: HapticMaterial],
                       voicing motor: FeedbackCatalog.Voicing) -> (L: [Float], R: [Float], ms: Double) {
        let pulses = preset.pulses.map { MotorPulse(atMS: $0.atMS, durationMS: $0.durationMS, strong: $0.strong, weak: $0.weak) }
        let feedback = VoiceCoil.Feedback(name: preset.name, feel: preset.feel, purpose: preset.purpose, pulses: pulses)
        guard let material = materials[feel] else {
            // Lower than the library's 80 / 220 Hz: on the coils those felt buzzy (COIL 返工二). The default is
            // `Configuration.Haptics.defaultVoicing` (55 / 150 Hz); `haptics.voicing` changes it.
            var voicing = motor
            voicing.gain = strength
            let buffer = FeedbackCatalog.render(feedback, voicing: voicing)
            return (buffer.L, buffer.R, feedback.endMS + voicing.releaseMS)
        }
        let grains = pulses.map { pulse -> Grain in
            var grain = material.impact(amp: Double(max(pulse.strong, pulse.weak)) / 255 * strength, pan: 0)
            grain.delay = pulse.atMS / 1000
            return grain
        }
        let seconds = max(feedback.endMS / 1000, grains.map { ($0.delay ?? 0) + $0.duration }.max() ?? 0)
        let (left, right) = grainBuffer(grains, seed: 1, count: max(1, Int((seconds * defaultSampleRate).rounded(.up))))
        // A centred grain is -3 dB on each side; both coils get the full sum, soft-clipped.
        let mono = zip(left, right).map { softClip(($0 + $1) * 0.7071) }
        return (mono, mono, seconds * 1000)
    }
}
