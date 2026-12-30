import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// CFG-CORE · 音圈 (HAPTIC): the built-in cues and the app's events, and `HapticEvents`, which plays an event.
///
/// Event → cue → play. A call site names what happened (`HapticEvents.shared.emit("handoff-away")`); which cue that is,
/// and how the cue sounds, is decided here. A new event is one line in `events`; a new cue one line in `cues`.
extension Names {
    package static let haptics = Names(
        cues: HapticPresets.builtIn.names.map(Cue.preset) + [
            .grains("tick") { VoiceCoilHaptics.tick(feel: $0.feel, strength: $0.strength, pan: $0.pan) },
            .grains("summon") { VoiceCoilHaptics.summon(strength: $0.strength) },
            .grains("dismiss") { VoiceCoilHaptics.dismiss(strength: $0.strength) },
        ] + HapticEditorCue.allCases.map { cue in .grains(cue.event) { cue.render(strength: $0.strength) } },
        events: [
            // Desktop control and the stick lock switched (the voice-coil part of `HapticPlayback.setEnabled`).
            .init(name: "desktop-on", cue: "toggle-on", priority: .toggle),
            .init(name: "desktop-off", cue: "toggle-off", priority: .toggle),
            .init(name: "sticks-on", cue: "toggle-on", priority: .toggle),
            .init(name: "sticks-off", cue: "toggle-off", priority: .toggle),
            .init(name: "self-test", cue: "toggle-on", priority: .toggle),
            // Dictation (played by `HapticPlayback` in its own timing).
            .init(name: "speech-enter", cue: "speech-enter", priority: .speechEnter),
            .init(name: "speech-release", cue: "speech-release", priority: .release),
            .init(name: "speech-estimated", cue: "speech-estimated", priority: .estimated),
            .init(name: "macro-layer", cue: "macro-texture", priority: .layer),
            // The Return guard armed (an optional hint; never queued).
            .init(name: "return-armed", cue: "click", priority: .layer),
            // Handoff: leaving for the other Mac, coming home, a refused switch.
            .init(name: "handoff-away", cue: "toggle-on", priority: .toggle),
            .init(name: "handoff-home", cue: "toggle-off", priority: .toggle),
            .init(name: "handoff-refused", cue: "tutorial-fail", priority: .toggle),
            // Memo recording (design VOICE R2: feels like the handoff toggle).
            .init(name: "memo-recording-on", cue: "toggle-on", priority: .toggle),
            .init(name: "memo-recording-off", cue: "toggle-off", priority: .toggle),
            .init(name: "memo-failed", cue: "tutorial-fail", priority: .toggle),
            // AIDA: the chat opened, put away, a line sent, a copy, answered (also while put away), failed. Cues already measured.
            .init(name: "aida-open", cue: "web-open"),
            .init(name: "aida-close", cue: "web-close"),
            .init(name: "aida-dive", cue: "agent-pick-drag-drop"),   // after `aida-close`: the body dives off the screen
            .init(name: "aida-move", cue: "keyboard-move"),          // L2 + the right stick: as the floating keyboard
            .init(name: "aida-edge", cue: "web-edge"),
            .init(name: "aida-sent", cue: "web-activate"),
            .init(name: "aida-copied", cue: "web-ratchet"),
            .init(name: "aida-answered", cue: "agent-pick-target-on", priority: .agent),   // two quick taps; `agent-done` repeats three times over 2.3 s
            .init(name: "aida-failed", cue: "agent-error", priority: .agent),
            // REC-LEVEL (F1): a recording or a recognition stopped on its own (`RecordingStops`).
            .init(name: "recording-lost", cue: "tutorial-fail", priority: .toggle),
            // The dictation held on the controller records from another microphone; the reminder of it turned off (`MicrophoneNotice`).
            .init(name: "other-microphone", cue: "web-edge"),
            .init(name: "other-microphone-quiet", cue: "web-ratchet"),
            // The Bluetooth audio component failed its self-check / was repaired (BT-REPAIR, `AudioHelper`).
            .init(name: "audio-helper-broken", cue: "tutorial-fail", priority: .toggle),
            .init(name: "audio-helper-repaired", cue: "tutorial-success", priority: .toggle),
            // Long-press PS: the app window came to the front, or was put away.
            .init(name: "app-summon", cue: "summon"),
            .init(name: "app-dismiss", cue: "dismiss"),
            // An external script's notice (`AgentStatus`).
            .init(name: "agent-done", cue: "agent-done", priority: .agent),
            .init(name: "agent-approval", cue: "agent-approval", priority: .agent),
            .init(name: "agent-error", cue: "agent-error", priority: .agent),
            // The page's own cues (`playHaptic`): the tutorial, and the dictation end it demonstrates.
            .init(name: "page-tutorial-tick", cue: "tutorial-tick"),
            .init(name: "page-tutorial-success", cue: "tutorial-success"),
            .init(name: "page-tutorial-fail", cue: "tutorial-fail"),
            .init(name: "page-tutorial-clear", cue: "tutorial-clear"),
            .init(name: "page-speech-release", cue: "speech-release"),
        ] + HapticEditorCue.allCases.map { .init(name: $0.event, cue: $0.event) })
}

/// Plays an event: finds its cue, and plays it the way that kind of cue is played.
/// - A preset goes through `HapticPlayback` (its priorities; off with the haptics switch there).
/// - Grains are rendered with the current feel and strength and sent to the controller's coils (USB audio or the
///   Bluetooth sender); silent while `haptics.enabled` is off or another Mac drives the controller.
package final class HapticEvents {
    /// Silent until the app says where a sound goes (`playPreset`, `playCoils`, `forwarding`).
    package static let shared = HapticEvents()
    package init() {}
    package var table = Names.table
    package var enabled: () -> Bool = { Configuration.live.haptics.enabled }
    package var forwarding: () -> Bool = { false }
    package var feel: () -> (feel: String, strength: Double) = { (VoiceCoilHaptics.shared.feel, VoiceCoilHaptics.shared.strength) }
    package var playPreset: (String, HapticPlayback.Priority) -> Bool = { _, _ in false }
    package var playCoils: ([Float], [Float]) -> Bool = { VoiceCoilHaptics.shared.playOnController(left: $0, right: $1) }
    package var log: (String) -> Void = { print($0) }
    /// CFG-HAPTIC: the block whose event table, cues and materials apply.
    package var haptics: () -> Configuration.Haptics = { Configuration.live.haptics }

    /// The cue an event plays (the name itself when it is a cue and not an event).
    package func cue(for event: String) -> String? { table.events[event]?.cue ?? (table.cues[event] != nil ? event : nil) }

    /// `gain` scales a grains cue for this one emission (a hit as hard as it was); a preset keeps its own level.
    @discardableResult package func emit(_ name: String, pan: Double = 0, gain: Double = 1) -> Bool { emitTimed(name, pan: pan, gain: gain) != nil }
    /// Like `emit`; the sound's length in seconds for grains (0 for a preset, whose timing `HapticPlayback` keeps),
    /// nil when nothing played.
    ///
    /// CFG-HAPTIC (design 2.2): the path follows the event, the sound follows the configuration. An event whose own cue
    /// is a preset still goes through `HapticPlayback` (its priorities and timing); the player asks `HapticCueRouting`
    /// what to sound. An event whose own cue is grains is rendered here, with the cue the event table gives it.
    package func emitTimed(_ name: String, pan: Double = 0, gain: Double = 1) -> Double? {
        guard let event = table.events[name], let cue = table.cues[event.cue] else {
            log("⚠️ 未知的音圈事件：\(name)")
            return nil
        }
        let config = haptics()
        let setting = config.events[name]
        if setting?.enabled == false, !Configuration.Haptics.alwaysOn.contains(name) { return nil }
        switch cue.kind {
        case .preset:
            return HapticCueRouting.playing(event: name, preset: cue.name) { playPreset(cue.name, event.priority) } ? 0 : nil
        case .grains(let render):
            guard enabled(), !forwarding() else { return nil }
            let (feel, strength) = feel()
            let chosen = setting?.cue ?? event.cue
            let level = strength * (setting?.gain ?? 1) * gain
            let sound: (L: [Float], R: [Float])
            if chosen == event.cue {
                sound = render(.init(feel: feel, strength: level, pan: pan))
            } else {
                do { sound = try HapticCueRouting.render(cue: chosen, feel: feel, strength: level, pan: pan, haptics: config, table: table) }
                catch { log("⚠️ 音圈提示 \(chosen) 放不出来：\(error)"); return nil }
            }
            return playCoils(sound.L, sound.R) ? Double(sound.L.count) / 48_000 : nil
        }
    }
}

/// CFG-HAPTIC (design 2.2): what a motor preset played by `HapticPlayback` actually sounds like. The event that asked
/// for the preset is known for the length of the call (`playing`); `HapticPlayback`'s own plays (dictation, desktop on
/// / off, macro layer, agent notices) are named by their preset. The event's setting may give it another cue, another
/// strength, or none; with no setting the preset renders exactly as before.
package enum HapticCueRouting {
    private static let key = "HapticCueRouting.event"
    /// The events `HapticPlayback` plays on its own, by the preset it plays.
    package static let ownPlays: [String: String] = [
        "toggle-on": "desktop-on", "toggle-off": "desktop-off",
        "speech-enter": "speech-enter", "speech-release": "speech-release", "speech-estimated": "speech-estimated",
        "macro-texture": "macro-layer",
        "agent-done": "agent-done", "agent-approval": "agent-approval", "agent-error": "agent-error",
    ]
    package static var haptics: () -> Configuration.Haptics = { Configuration.live.haptics }

    /// Runs `body` (which plays `preset`) with `event` as the one asking. Kept per thread: `HapticPlayback` calls the
    /// player before `play` returns.
    package static func playing<T>(event: String, preset: String, _ body: () throws -> T) rethrows -> T {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[key]
        dictionary[key] = [preset, event]
        defer { dictionary[key] = previous }
        return try body()
    }

    /// The event that is playing `preset` now.
    package static func event(playing preset: String) -> String? {
        if let pair = Thread.current.threadDictionary[key] as? [String], pair.count == 2, pair[0] == preset { return pair[1] }
        return ownPlays[preset]
    }

    /// The motor player's sound for a preset; nil when its event is switched off.
    package static func sound(for preset: HapticPreset, feel: String, strength: Double) -> (L: [Float], R: [Float], ms: Double)? {
        let config = haptics()
        let original = { VoiceCoilHaptics.render(preset, feel: feel, strength: $0, materials: config.allMaterials, voicing: config.voicing) }
        guard let event = event(playing: preset.name) else { return original(strength) }
        let setting = config.events[event]
        if setting?.enabled == false, !Configuration.Haptics.alwaysOn.contains(event) { return nil }
        let level = strength * (setting?.gain ?? 1)
        guard let cue = setting?.cue, cue != preset.name else { return original(level) }
        do {
            let sound = try render(cue: cue, feel: feel, strength: level, pan: 0, haptics: config)
            return (sound.L, sound.R, Double(sound.L.count) / 48)
        } catch {
            print("⚠️ 音圈提示 \(cue) 放不出来，改放原来的：\(error)")
            return original(level)
        }
    }

    /// Any cue by name: a built-in one as the app plays it, or one of the block's.
    package static func render(cue name: String, feel: String, strength: Double, pan: Double, haptics config: Configuration.Haptics,
                       table: Names.Table = Names.table) throws -> (L: [Float], R: [Float]) {
        if let cue = config.cues[name] {
            return try HapticCueRenderer(materials: config.allMaterials, voicing: config.voicing, feel: feel, strength: strength, pan: pan).render(cue)
        }
        guard let builtIn = table.cues[name] else { throw HapticError(L10n.t("app.hapticCues.unknown.error", ["name": name])) }
        switch builtIn.kind {
        case .grains(let render):
            return render(.init(feel: feel, strength: strength, pan: pan))
        case .preset:
            let preset = try HapticPresets.builtIn.preset(named: name)
            guard !preset.pulses.isEmpty else { throw HapticError(L10n.t("app.hapticCues.noCoil.error", ["name": name])) }
            let sound = VoiceCoilHaptics.render(preset, feel: feel, strength: strength, materials: config.allMaterials, voicing: config.voicing)
            return (sound.L, sound.R)
        }
    }

    /// The cues an event may play: every built-in cue with a voice-coil sound (not the trigger-only presets).
    package static var builtInCoilCues: [String] {
        Names.table.cues.values.filter { cue in
            if case .preset = cue.kind { return !((try? HapticPresets.builtIn.preset(named: cue.name))?.pulses.isEmpty ?? true) }
            return true
        }.map(\.name).sorted()
    }
}

/// CFG-HAPTIC: the built-in cues that can be copied into the library as data (design 2.3). Each copy plays what the
/// original plays: the presets as a motor timeline, the web layer's, the wheel's tick and the summon as the grains they
/// are made of, with the same seed. The dismiss is soft-clipped in a copy (the original is not).
package enum HapticBuiltInCues {
    package static func definition(_ name: String) -> HapticCueDefinition? {
        if let preset = try? HapticPresets.builtIn.preset(named: name), Names.table.cues[name] != nil {
            return preset.pulses.isEmpty ? nil : .init(label: nil, layers: [.init(content: .pulses(preset.pulses))])
        }
        if let web = WebCue.allCases.first(where: { $0.event == name }) {
            guard let grains = VoiceCoilHaptics.webGrains(web, strength: 1, pan: 0) else { return definition("tick") }
            return .init(label: nil, layers: [.init(content: .grains(grains), followPan: VoiceCoilHaptics.webFollowsPan.contains(web), seed: 11)])
        }
        switch name {
        case "tick":
            return .init(label: nil, layers: [.init(content: .hits([.init(kind: .impact, material: "feel", amp: 0.55, pan: 0)]), followPan: true, seed: 7)])
        case "summon": return .init(label: nil, layers: [.init(content: .grains(VoiceCoilHaptics.summonGrains(strength: 1)), seed: 7)])
        case "dismiss": return .init(label: nil, layers: [.init(content: .grains(VoiceCoilHaptics.dismissGrains(strength: 1)), seed: 8)])
        default:
            if let cue = HapticEditorCue.allCases.first(where: { $0.event == name }) {
                return .init(label: nil, layers: [.init(content: .grains(cue.grains(strength: 1)), seed: 19)])
            }
            if let cue = AgentPickCue.allCases.first(where: { $0.event == name }) {
                return .init(label: nil, layers: [.init(content: .grains(cue.grains(strength: 1, pan: 0)), followPan: AgentPickCue.followsPan.contains(cue), seed: Int(AgentPickCue.seed))])
            }
            return nil
        }
    }
}

/// CFG-HAPTIC: the editor page's own cues (every action has one; the generic ones — select, remove, undo, save, play,
/// stop — are Workshop's). First-pass shapes for tuning on the controller.
package enum HapticEditorCue: String, CaseIterable {
    case bind           // an event was given another cue, or switched on / off
    case nudge          // a parameter moved one step
    case layer          // a layer added
    case copy           // a built-in cue copied into the library
    case importFile = "import", export
    case tooLong = "too-long"   // the cue would run past 3 s

    package var event: String { "haptic-" + rawValue }

    package func grains(strength s: Double) -> [Grain] {
        func after(_ g: Grain, _ t: Double) -> Grain { var g = g; g.delay = t; return g }
        switch self {
        case .bind:       return [Grain.tap(amp: 0.35 * s, pan: 0, freq: 260), after(Grain.tap(amp: 0.4 * s, pan: 0, freq: 330), 0.06)]
        case .nudge:      return [Grain.tap(amp: 0.18 * s, pan: 0, freq: 210)]
        case .layer:      return [Grain(freq: 120, freqEnd: 260, duration: 0.07, attack: 0.01, decay: 0.04, amp: 0.35 * s, pan: 0)]
        case .copy:       return [Grain.tap(amp: 0.3 * s, pan: -0.4, freq: 240), after(Grain.tap(amp: 0.3 * s, pan: 0.4, freq: 240), 0.05)]
        case .importFile: return [Grain(freq: 80, freqEnd: 200, duration: 0.12, attack: 0.02, decay: 0.07, amp: 0.45 * s, pan: 0)]
        case .export:     return [Grain(freq: 220, freqEnd: 100, duration: 0.1, attack: 0.005, decay: 0.06, amp: 0.4 * s, pan: 0)]
        case .tooLong:    return (0..<2).map { after(Grain.thump(amp: 0.5 * s, pan: 0, freq: 75), Double($0) * 0.1) }
        }
    }
    package func render(strength: Double) -> (L: [Float], R: [Float]) {
        VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer(grains(strength: strength), seed: 19))
    }
}

extension HapticPlayback {
    /// An event played on this playback (for the places that hold their own playback).
    @discardableResult package func play(event name: String) throws -> Bool {
        let event = Names.table.events[name]
        let preset = event?.cue ?? name
        return try HapticCueRouting.playing(event: name, preset: preset) { try play(named: preset, priority: event?.priority ?? .layer) }
    }
}
