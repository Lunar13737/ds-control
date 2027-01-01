// DesktopFeedback.swift — what the controller answers: the light loop, a layer or the switch changing, and speaking. It was
// ds-pad's main.swift (`applyLight`, `handleDesktopFeedback`, `startLightLoop`, `voiceDidStart` …); both systems use it now.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class DesktopFeedback {
    private let output: PadOutput, desk: DesktopControl, parts: AppParts, options: LaunchOptions, say: (String) -> Void
    private weak var connection: ConnectionRuntime?
    private weak var voice: DictationInput?
    private var light = LightFeedback(), state: DesktopInput.State, looping = false
    private var shown: Float = 0, speech: UInt64 = 0
    /// The voice over Bluetooth, from the sound that is decoded for the dictation (`BluetoothCapture.listen`). The light's
    /// report goes out every 25 ms whatever it shows, so following the voice takes nothing more from the link.
    private let overBluetooth = VoiceLoudness()
    /// How loud the voice is; nil while nothing is heard: the light breathes.
    private var level: Float? {
        guard let connection, connection.device?.transport.viaPlugin == true else { return parts.voice.meter.level() }
        return connection.capture.hearing ? overBluetooth.level : nil
    }
    /// Dictation or a recording runs: the light says so.
    package private(set) var listening = false
    package func listen(_ on: Bool) { listening = on; if !on { shown = 0 }; show() }
    /// An outside program's notice being shown (`--agent-status-dir`).
    package var notice: () -> AgentKind? = { nil }
    package private(set) var testing = false

    package init(parts: AppParts, options: LaunchOptions, say: @escaping (String) -> Void) {
        output = parts.controller.output; desk = parts.controller.desk(); self.parts = parts; self.options = options; self.say = say
        let on = Configuration.live.input.desktopAtLaunch
        state = .init(enabled: on, sticksEnabled: true, layer: on ? .base : .disabled)
        let meter = parts.voice.meter
        Configuration.observeLive { [overBluetooth] in meter.configure($0.light); overBluetooth.apply($0.light) }
    }
    /// The connection is made with `handle`, so it comes after this.
    package func attach(_ connection: ConnectionRuntime, voice: DictationInput) { self.connection = connection; self.voice = voice }

    package var hasHint: Bool { light.hasHint(at: AppEngine.clock.now) }

    // MARK: The connection

    /// A controller is there and may be written to.
    package func resumed() {
        guard let connection else { return }
        state = connection.desktopEnabled ? desk.session.state : .init(enabled: false, sticksEnabled: true, layer: .disabled)
        guard connection.device?.isXbox != true else { return }
        if Configuration.live.haptics.enabled, connection.device?.transport == .usb { VoiceCoilHaptics.shared.prepareOutput() }
        listen(false)
        loop(connection)
        if options.testsFeedback { test(connection) }
    }
    package func suspended() {
        stopMeter()
        looping = false; testing = false; listening = false; shown = 0       // nothing is drawn on a controller that is gone
        light = LightFeedback()
    }

    // MARK: The light

    /// Breathing, the voice's brightness, the end of a hint, and keeping the light ours.
    private func loop(_ connection: ConnectionRuntime) {
        guard Configuration.live.light.enabled, !looping else { return }
        looping = true
        var ticks = 0
        connection.every(0.025) { [weak self] in
            guard let self, !testing else { return }
            ticks += 1
            if listening, Configuration.live.light.reactive, let level {
                shown += (level - shown) * (level > shown ? 0.95 : 0.7)
                if options.showsLevel, ticks % 10 == 0 {
                    let bars = Int(min(1, max(0, shown)) * 30)
                    say("   " + String(repeating: "█", count: bars) + String(repeating: "·", count: 30 - bars))
                }
            } else { shown = 0 }
            show()
        }
    }
    package func show() {
        guard let connection, connection.device?.isXbox != true else { return }
        let settings = Configuration.live.light, now = AppEngine.clock.now
        // Cancelling can come before `handle`: the session's state now, while `state` stays what was last announced.
        light.update(connection.accepting && connection.desktopEnabled ? desk.session.state : state, at: now)
        let level = listening && self.level != nil ? shown : nil
        let rgb = light.rgb(at: now, listening: listening, level: level, breathe: settings.breathe, reactive: settings.reactive, agent: notice())
        write(rgb.r, rgb.g, rgb.b)
    }
    private func write(_ red: Float, _ green: Float, _ blue: Float) {
        let settings = Configuration.live.light
        guard settings.enabled, settings.hid, output.ready else { return }
        func byte(_ value: Float) -> UInt8 { UInt8(max(0, min(1, value)) * 255) }
        let (r, g, b) = (byte(red), byte(green), byte(blue))
        if output.setLightbar(r: r, g: g, b: b) == HIDCode.success, options.testsFeedback {
            say(L10n.t("app.main.selfTest.lightbarWritten.status", ["r": r, "g": g, "b": b]))
        }
    }

    /// Without a button: the light and the voice coils straight away, each step said.
    private func test(_ connection: ConnectionRuntime) {
        say(L10n.t("app.main.selfTest.begin.status"))
        testing = true
        say(L10n.t("app.main.selfTest.transport.status", ["label": connection.device?.transport.label ?? L10n.t("app.main.selfTest.noTransport.name")]))
        let colors: [(String, Float, Float, Float)] = [(L10n.t("app.main.selfTest.red.name"), 1, 0, 0), (L10n.t("app.main.selfTest.green.name"), 0, 1, 0),
                                                       (L10n.t("app.main.selfTest.blue.name"), 0, 0, 1)]
        for (index, color) in colors.enumerated() {
            connection.after(1 + Double(index)) { [weak self] in
                guard let self, desk.enabled else { return }
                say(L10n.t("app.main.selfTest.lightbar.status", ["item": color.0]))
                write(color.1, color.2, color.3)
            }
        }
        connection.after(4.5) { [weak self] in
            self?.say(L10n.t("app.main.selfTest.coil.status"))
            HapticEvents.shared.emit("self-test")
        }
        connection.after(6.5) { [weak self] in
            guard let self else { return }
            testing = false; listen(false)
            say(L10n.t("app.main.selfTest.end.status"))
        }
    }

    // MARK: Layers and switches

    package func handle(_ events: [DesktopInput.Output]) {
        guard let connection, connection.accepting else { state = desk.session.state; return }
        let previous = state
        var hint: DesktopInput.Layer?, changed = false
        for event in events {
            if case .state(let next) = event { state = next; changed = true }
            if case .layer(let from, let to) = event {
                changed = true
                if to == .macro { hint = to } else if to == .base, from == .macro { hint = from }
            }
        }
        guard changed else { return }
        if connection.device?.isXbox != true {
            light.update(state, transition: hint, at: AppEngine.clock.now)
            show()                                      // switching off shows at once, before the next turn of the loop
        }
        if previous.enabled != state.enabled {
            output.haptics.setEnabled(state.enabled)
            if !state.enabled { testing = false; connection.stopVoice() }
        } else if previous.sticksEnabled != state.sticksEnabled {
            HapticEvents.shared.emit(state.sticksEnabled ? "sticks-on" : "sticks-off")
        } else if state.enabled {
            for event in events { if case .layer(_, let to) = event { output.haptics.layerEntered(to) } }
        }
    }

    // MARK: Speaking

    package func voiceStarted() {
        guard let connection else { return }
        let front = parts.controller.foreground.current, immediate = connection.immediateVoiceFeedback
        say(L10n.t("app.main.dictation.begin.status", ["mode": L10n.t(immediate ? "app.main.dictation.hold.name" : "app.main.dictation.doubleHold.name"),
                                                       "localizedName": front?.name ?? "?", "bundleIdentifier": front?.id ?? "?"]))
        listen(true)
        guard connection.accepting, desk.enabled, voice?.held == true else { return }
        // The start, the pulse in R2 while it records, and the end.
        speech = output.haptics.beginSpeech(immediate: immediate)
    }
    private func stopMeter() { parts.voice.meter.stop(); connection?.capture.listen(nil) }
    /// The microphone is open. Over Bluetooth it is the controller's own, and what it hears is not recorded twice.
    package func voiceCaptureStarted() {
        guard connection?.device?.isXbox != true else { return }
        let light = Configuration.live.light
        guard light.reactive, light.enabled else { return }
        guard let connection, connection.device?.transport.viaPlugin == true else { parts.voice.meter.start(); return }
        overBluetooth.reset()
        connection.capture.listen { [overBluetooth] in overBluetooth.take($0) }
    }
    package func voiceStopped() {
        stopMeter()
        listen(false)
        output.haptics.endSpeech(session: speech)
        say(L10n.t("app.main.dictation.end.status"))
    }
}
