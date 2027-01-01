import DSConfig
import Foundation
import VoiceCoil

/// LAB-AIRDRAW: the Lab page's commands (`Lab.swift`). The page starts a capture, reads raw sensor samples every
/// animation frame, and plays the cue for each of its actions.
extension PageBridge {
    package static let labCommands: [String: Command] = [
        /// `on` true starts (or keeps) capturing with R2's feel `effect`; false ends it and lets R2 go. `touch` true also
        /// gives the page the touchpad: a finger on it moves no pointer until the capture ends.
        "labCapture": .init(["on"], optional: ["effect", "touch"]) { request in
            guard let on = request.payload["on"] as? Bool else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.switch.error")); return }
            if !on { Lab.shared.stop(); request.finish(true, ["capturing": false]); return }
            let effect = request.payload["effect"] as? String ?? "bow"
            let xbox = request.bridge.runtime.xboxActive
            guard Lab.shared.start(effect: effect, touch: request.payload["touch"] as? Bool ?? false, xbox: xbox) else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.lab.unknownFeel.error")); return }
            request.finish(true, ["capturing": true, "effects": xbox ? [] : Lab.effects.keys.sorted()])
        },
        "labRead": .init([]) { request in request.finish(true, Lab.shared.read()) },
        /// `gain` (0…1.5, default 1) scales the cue: a dice hit sounds as hard as it was. LAB-DICE, for the two hit
        /// cues: `material` (a name in the haptics library: glass, metal…) is what the hit is made of, and `pitch`
        /// scales it (0.5…2).
        "labEvent": .init(["name"], optional: ["pan", "gain", "material", "pitch"]) { request in
            guard let name = request.payload["name"] as? String, let cue = LabCue.allCases.first(where: { $0.event == name }) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.lab.unknown.error")); return
            }
            let number = { (key: String, fallback: Double, range: ClosedRange<Double>) -> Double in
                guard let value = (request.payload[key] as? NSNumber)?.doubleValue, value.isFinite else { return fallback }
                return max(range.lowerBound, min(range.upperBound, value))
            }
            let pan = number("pan", 0, -1...1), gain = number("gain", 1, 0...1.5)
            if cue.isHit, let material = request.payload["material"] as? String {
                request.finish(true, ["played": LabImpact.play(event: name, material: material, pan: pan, gain: gain, pitch: number("pitch", 1, 0.5...2), rolling: cue == .diceRoll)])
            } else {
                request.finish(true, ["played": HapticEvents.shared.emit(name, pan: pan, gain: gain)])
            }
        },
    ]
}

/// LAB-DICE: one hit of a material from the haptics library (`HapticMaterial.impact`) on the coils, or one grain of it rolling.
package enum LabImpact {
    /// Like `HapticEvents.emit` for the event `name` (its switch and gain in the configuration apply), with the hit made
    /// of `material`. True when the coils played it.
    package static func play(event name: String, material: String, pan: Double, gain: Double, pitch: Double, rolling: Bool = false, events: HapticEvents = .shared) -> Bool {
        let config = events.haptics(), setting = config.events[name]
        guard let made = config.allMaterials[material] else { return events.emit(name, pan: pan, gain: gain) }
        if setting?.enabled == false, !Configuration.Haptics.alwaysOn.contains(name) { return false }
        guard events.enabled(), !events.forwarding() else { return false }
        let level = events.feel().strength * (setting?.gain ?? 1) * gain
        // Rolling is the same material in one short, noisy grain: the page sends a stream of them.
        let grain = rolling
            ? Grain(freq: made.freq * pitch, freqEnd: made.freqEnd * pitch, duration: 0.014, attack: 0.001, decay: 0.004, amp: 0.3 * level, pan: pan, noise: min(1, made.noise + 0.35))
            : made.impact(amp: 0.6 * level, pan: pan, pitchScale: pitch)
        let coils = VoiceCoilHaptics.clipped(VoiceCoilHaptics.grainBuffer([grain], seed: 31))
        return events.playCoils(coils.L, coils.R)
    }
}
