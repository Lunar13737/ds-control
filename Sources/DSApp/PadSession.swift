// PadSession.swift — the controller at work: speaking, the connection, what is felt and shown on it, and lending it to another
// computer. It was the middle of ds-pad's main.swift and all of the Windows desk's; both systems use it now.
import DSAudio
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PickCore

package final class PadSession {
    package let controller: ControllerParts
    package let voice: DictationInput
    package let connection: ConnectionRuntime
    package let feedback: DesktopFeedback
    /// Ends every pending press when the program quits.
    package let lifecycle = UsageInputLifecycle()
    /// The connection or the desktop's switch changed. On the engine.
    package var onStatus: () -> Void = {}
    private let otherMicrophone: OtherMicrophone

    /// After `ControllerParts.wire`. `configuration`: as the file has it, without this launch's overrides.
    package init(parts: AppParts, options: LaunchOptions, configuration: Configuration, say: @escaping (String) -> Void) {
        let hid = parts.controller.hid(), output = parts.controller.output, desk = parts.controller.desk(), coordinator = desk.coordinator
        let live = Configuration.live, coils = VoiceCoilHaptics.shared
        if options.app { coordinator.useConfiguration { [unowned desk] in desk.session.configuration } }      // the front app's effective layer
        coordinator.postDictation = parts.voice.toggle
        coordinator.playFeel = { BindingFeel.play($0, action: $1, app: $2) }       // PROFILE-VIEW §18: each function's feel
        coordinator.onPadDrawer = { output.haptics.padDrawer($0) }
        let routed = options.routesInput(desktopAtLaunch: live.input.desktopAtLaunch)
        if routed, !live.input.desktopAtLaunch { desk.startOff() }

        coils.log = say
        // Each connection has its own: the controller may have been replugged. Over USB the coils are an audio device, and
        // the microphone opening makes the system set that up again, which cuts a short cue off: the start waits for it,
        // and the end for the dictation program to finish.
        output.makeHaptics = { scheduler in
            let live = Configuration.live, delay = Double(live.dictation.hapticDelayMs)
            func strength() -> Double { Double(Configuration.live.haptics.rumbleStrength) / 255 }
            let playback = HapticPlayback(scheduler: scheduler, gapMS: Double(options.gap), sendDelayMS: Double(live.dictation.sendDelayMs), startDelayMS: delay,
                                          stopDelayMS: delay + 50, motorPlayer: coils.player(gain: strength()), rumbleScale: strength(),
                                          write: { output.commitHaptics($0) })
            playback.setHapticsEnabled(live.haptics.enabled)
            return playback
        }

        let voice = DictationInput(coordinator: coordinator, lifecycle: lifecycle, gap: options.gap, sendDelay: live.dictation.sendDelayMs,
                                   configured: parts.voice.holdable, postFn: parts.voice.hold)
        voice.tail = parts.voice.tail
        let feedback = DesktopFeedback(parts: parts, options: options, say: say)
        var changed: () -> Void = {}
        let connection = ConnectionRuntime(
            host: .init(desk: desk, feedback: output, foreground: parts.controller.foreground, decoder: { PadMicDecoder() }, encoder: { PadSpeakerEncoder() },
                        inputTimer: { HIDStats.enabled ? { HIDStats.shared.record(input: $0) } : nil }),
            hid: hid, voice: voice, voiceButtonName: options.voiceButton, autoSend: live.dictation.autoSend, desktop: routed,
            useHIDLight: live.light.enabled && live.light.hid,
            onFeedback: {
                feedback.handle($0)
                if $0.contains(where: { if case .state = $0 { true } else { false } }) { changed() }
            }, notice: say, configuration: configuration, audio: parts.voice.bluetooth)
        feedback.attach(connection, voice: voice)
        // Every cue still uses the shared renderer, settings and priorities.
        // While the Xbox owns input, never open the Sony audio/HID outputs.
        let motor = HapticRumble(allowed: { [weak connection] in
            guard let connection else { return false }
            return connection.accepting && connection.device?.isXbox == true && !connection.xboxIsPaused
                && Configuration.live.haptics.enabled
        }, pulse: { [weak connection] in connection?.xboxPulse($0, $1, $2) == true },
           stop: { [weak connection] in connection?.xboxStopPulse() })
        coils.rumble = { [weak connection] in
            guard let connection else { return nil }
            // A controller being retired still owns its own stop command.
            return (connection.device?.isXbox ?? connection.xboxActive) ? motor : nil
        }
        controller = parts.controller
        self.voice = voice; self.feedback = feedback; self.connection = connection
        otherMicrophone = OtherMicrophone(transport: { hid.transport }, bluetooth: { [weak connection] in connection?.capture.remoteLease($0) },
                                          usb: parts.voice.usbMicrophone, log: say)
        changed = { [weak self] in self?.onStatus() }

        RecordingStops.shared.log = say
        connection.frontAppDetails = parts.controller.details
        connection.onVoiceStarted = { feedback.voiceStarted() }
        connection.onVoiceCaptureStarted = { feedback.voiceCaptureStarted() }
        connection.onVoiceStopped = { feedback.voiceStopped() }
        // REC-LEVEL (F1): the controller dropped in the middle of dictation. Its coils are gone with it; the line remains.
        connection.onVoiceLost = { RecordingStops.shared.report(.dictation, .controllerLost) }
        connection.onVoicePhysical = { controller, began in
            UsageRuntime.physical(controller)
            if began { UsageRuntime.voice(controller, button: options.voiceButton) }
        }
        connection.onTouchpadSpace = { UsageRuntime.space($0) }
        connection.onTouchpadAction = { UsageRuntime.touchpadAction($0, $1) }
        connection.onStatusContext = changed
        connection.onResume = { controller in
            if controller.isXbox {
                output.prepare(scheduler: .live)
                output.haptics.resumeRumble(motor, enabled: desk.enabled)
                feedback.resumed()
                say(L10n.t("app.xbox.state.status", ["state": L10n.t("xbox.state.connected")]))
                changed()
                return
            }
            feedback.resumed()
            let button = options.voiceButton
            say(L10n.t("app.main.resumed.status", ["name": controller.name, "label": controller.transport.label, "buttonName": button == "touchpad"
                ? L10n.t("app.main.resumed.touchpad.status") : L10n.t("app.main.resumed.button.status", ["button": button])]))
            changed()
        }
        connection.onSuspend = {
            motor.stop()
            Reminders.shared.disconnected()
            feedback.suspended()
            changed()
        }
        var haptics: Bool?
        Configuration.observeLive { [weak connection] live in
            coils.configure(feel: live.haptics.feel, strength: live.haptics.strength)
            if haptics != live.haptics.enabled {
                haptics = live.haptics.enabled
                output.haptics.setHapticsEnabled(live.haptics.enabled)
                WebControl.shared.haptics = live.haptics.enabled
            }
            connection?.autoSend = live.dictation.autoSend
            voice.sendDelay = live.dictation.sendDelayMs
        }
        if options.app { carrySound(parts.voice.helper); lend() }
    }

    /// The controller's sound over Bluetooth, for this computer's programs.
    private func carrySound(_ helper: Part<AudioHelperParts>) {
        guard let helper = helper.value else {
            connection.capture.lease(true)         // only this program records from it: the capture opens whenever it does
            return
        }
        connection.onBluetoothPresence = helper.presence
        Handoff.shared.onQuietRadio = helper.quietRadio
        helper.start { [weak connection] in connection?.audioLease(mic: $0, speaker: $1) }
    }
    /// Leaving for the other computer, coming home and a refused switch each feel different in the hand.
    private func lend() {
        let handoff = Handoff.shared
        handoff.onSwitch = { away in HapticEvents.shared.emit(away == true ? "handoff-away" : away == false ? "handoff-home" : "handoff-refused") }
        handoff.onForwarding = { [weak connection] in connection?.forwardingChanged($0) }
        handoff.owner.microphone = { [otherMicrophone] in otherMicrophone.set($0) }
        connection.forward = { handoff.forward($0) }
        connection.forwardMicrophone = { handoff.forwardMicrophone(packet: $0) }
        handoff.restore(from: LocalStore.shared)
    }
}

/// The owner's side of the microphone while the other computer drives the controller (multi-mac-forwarding.md §2).
/// Bluetooth: a second lease on this computer's one capture, so a dictation here and one there never close the microphone
/// under each other; the reports also go over as they came (`ConnectionRuntime.forwardMicrophone`). USB: the controller's
/// own USB microphone, 48 kHz mono, in pieces of 20 ms.
package final class OtherMicrophone {
    package static let piece = 960
    private let transport: () -> ControllerTransport?, bluetooth: (Bool) -> Void, usb: (@escaping ([Float]) -> Void) throws -> Cancellation
    private let send: ([Float]) -> Void, log: (String) -> Void
    private var leased = false, open: Cancellation?

    package init(transport: @escaping () -> ControllerTransport?, bluetooth: @escaping (Bool) -> Void, usb: @escaping (@escaping ([Float]) -> Void) throws -> Cancellation,
                 log: @escaping (String) -> Void, send: @escaping ([Float]) -> Void = { Handoff.shared.forwardMicrophone(pcm: $0) }) {
        self.transport = transport; self.bluetooth = bluetooth; self.usb = usb; self.log = log; self.send = send
    }
    package func set(_ on: Bool) {
        guard on else {
            if leased { leased = false; bluetooth(false) }
            open?.cancel(); open = nil
            return
        }
        switch transport() {
        case .bluetooth: leased = true; bluetooth(true)
        case .usb:
            guard open == nil else { return }
            let pending = Lock(initialState: [Float]()), send = send
            do {
                open = try usb { samples in
                    let pieces = pending.withLock { waiting -> [[Float]] in
                        waiting += samples
                        var ready: [[Float]] = []
                        while waiting.count >= Self.piece { ready.append(Array(waiting.prefix(Self.piece))); waiting.removeFirst(Self.piece) }
                        return ready
                    }
                    for piece in pieces { AppEngine.loop.post { send(piece) } }
                }
            } catch { log("🎙 另一台电脑的收音未开始：\(error)") }
        default: break
        }
    }
}
