// ReminderSpeaker.swift — TSK-REMIND R1/R2, REMIND-2: the reminder clips, and playing one on the controller's speaker.
//
// The clips are WAV files made offline (scripts/generate-reminder-voices.py) and shipped in
// `Contents/Resources/reminders`; a development build reads the repository's `assets/reminders`. Nothing is
// synthesised at run time. USB plays channels 1/2 of the controller's audio device, routed to the built-in speaker
// for as long as the clip lasts; Bluetooth hands the clip to `BluetoothSpeaker`. The Mac the controller drives owns
// the reminders (REMIND-2): while it is the other Mac's controller (`remote`), the clip goes to that Mac, which plays
// it here-style on its own controller (`playHere`); while this Mac forwards the controller, its own reminders are quiet.

import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import VoiceCoil

package enum ReminderVoice {
    /// 48 kHz mono clips by name (a `Reminder.voice`), and where they came from (`lines.json` "source").
    package struct Library {
        /// In the source language, which a language without the clip falls back to.
        package var clips: [String: [Float]] = [:]
        /// The other languages' clips, by language.
        package var translated: [String: [String: [Float]]] = [:]
        package var source = "missing"
        package var folder: URL?
        package init(clips: [String: [Float]] = [:], source: String = "missing", folder: URL? = nil) {
            self.clips = clips; self.source = source; self.folder = folder
        }
        package func clip(_ name: String, language: String) -> [Float]? { translated[language]?[name] ?? clips[name] }
    }

    package static func folder(resources: URL? = Bundle.main.resourceURL, executable: URL? = Bundle.main.executableURL,
                       cwd: String = Paths.currentFolder) -> URL? {
        var candidates: [URL] = []
        if let resources { candidates.append(resources.appendingPathComponent("reminders", isDirectory: true)) }
        // A development build: the repository holding .build/…/ds-pad, or the working directory.
        var up = executable?.deletingLastPathComponent()
        for _ in 0..<6 {
            guard let here = up else { break }
            candidates.append(here.appendingPathComponent("assets/reminders", isDirectory: true))
            up = here.deletingLastPathComponent()
        }
        candidates.append(URL(fileURLWithPath: cwd).appendingPathComponent("assets/reminders", isDirectory: true))
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("lines.json").path) }
    }

    package static func load(from folder: URL?) -> Library {
        guard let folder else { return Library() }
        var library = Library(folder: folder)
        if let data = try? Data(contentsOf: folder.appendingPathComponent("lines.json")),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            library.source = object["source"] as? String ?? "unknown"
        }
        // One folder of clips for each language.
        let languages = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for language in languages {
            var clips: [String: [Float]] = [:]
            for kind in ReminderKind.allCases {
                let file = folder.appendingPathComponent(language, isDirectory: true).appendingPathComponent(kind.rawValue + ".wav")
                if FileManager.default.fileExists(atPath: file.path), let clip = decode(file) { clips[kind.rawValue] = clip }
            }
            if language == L10n.sourceLanguage { library.clips = clips } else if !clips.isEmpty { library.translated[language] = clips }
        }
        if library.clips.isEmpty { library.source = "missing" }
        return library
    }

    /// Any file AVAudioFile reads, as 48 kHz mono Float (AC-CORE: the decoder is the library's, `AudioDecoding`).
    package static func decode(_ url: URL, rate: Double = 48_000) -> [Float]? { AudioDecoding.mono(url, rate: rate) }
}

/// Plays a clip on the controller this Mac drives; returns its length in seconds, 0 when nothing played.
package final class ReminderSpeaker {
    package struct Port {
        package var transport: () -> ControllerTransport?
        package var forwarding: () -> Bool
        package var usbPlay: ([Float]) -> Bool
        package var usbStop: () -> Void
        package var route: (SpeakerRoute) -> Void
        package var bluetoothPlay: ([Float]) -> Bool
        package var bluetoothStop: () -> Void
        package var after: (Double, @escaping () -> Void) -> Void
        /// Setting 「提醒音量」, 0…1, of the Mac that owns the reminder; 0 says nothing.
        package var volume: () -> Double = { 1 }
        /// The controller is on the other Mac: send the clip there.
        package var remotePlay: ([Float]) -> Bool
        package var remoteStop: () -> Void
        package init(transport: @escaping () -> ControllerTransport?, forwarding: @escaping () -> Bool, usbPlay: @escaping ([Float]) -> Bool,
                     usbStop: @escaping () -> Void, route: @escaping (SpeakerRoute) -> Void, bluetoothPlay: @escaping ([Float]) -> Bool,
                     bluetoothStop: @escaping () -> Void, after: @escaping (Double, @escaping () -> Void) -> Void, volume: @escaping () -> Double = { 1 },
                     remotePlay: @escaping ([Float]) -> Bool = { _ in false }, remoteStop: @escaping () -> Void = {}) {
            self.transport = transport; self.forwarding = forwarding; self.usbPlay = usbPlay; self.usbStop = usbStop
            self.route = route; self.bluetoothPlay = bluetoothPlay; self.bluetoothStop = bluetoothStop; self.after = after
            self.volume = volume; self.remotePlay = remotePlay; self.remoteStop = remoteStop
        }
    }
    /// The route goes back to the headphone jack this long after the clip ends.
    package static let tail = 0.25
    /// The one the App made, for clips the other Mac sends while it drives this Mac's controller.
    package private(set) weak static var current: ReminderSpeaker?
    private let port: Port
    private var token = 0, routed = false
    package var library: ReminderVoice.Library

    package init(port: Port, library: ReminderVoice.Library) { self.port = port; self.library = library; Self.current = self }

    /// CFG-REMIND: voices from `assets/` (checked ≤ 20 s by `Assets.voice`), read once and again when the file changes.
    package var assets: () -> Assets = { .shared }
    /// The language the App's window shows, asked at each reminder: the window can change it while the App runs.
    package var language: () -> String = { L10n.appLanguage }
    private var cache: [String: (modified: Date?, clip: [Float])] = [:]

    /// The clip a reminder's `voice` names: `builtin:<name>` or a bare name in the library, or an `assets/…` voice.
    package func clip(_ voice: String) -> [Float]? {
        if voice.hasPrefix("builtin:") { return library.clip(String(voice.dropFirst(8)), language: language()) }
        guard voice.hasPrefix("assets/") else { return library.clip(voice, language: language()) }
        let assets = assets()
        guard let url = try? assets.file(voice, .voice) else { return nil }
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let hit = cache[voice], hit.modified == modified { return hit.clip }
        guard let clip = try? assets.voice(voice) else { return nil }
        cache[voice] = (modified, clip)
        return clip
    }

    /// A controller without a speaker can use the host's default output, with the same language,
    /// library, per-item volume and global ceiling. Never redirect a remote computer's sound.
    package func play(_ reminder: Reminder, computer: (([Float]) -> Double)? = nil) -> Double {
        // The speaker's ceiling is fixed: the item's volume times 「提醒音量」, never above 1, every sample clamped.
        let gain = Float(min(1, max(0, port.volume())) * min(1, max(0, reminder.volume)))
        guard gain > 0, var clip = clip(reminder.voice) else { return 0 }
        clip = clip.map { max(-1, min(1, $0 * gain)) }
        if port.transport() == .remote { return port.remotePlay(clip) ? Self.seconds(clip) : 0 }
        guard !port.forwarding() else { return 0 }
        return computer?(clip) ?? playHere(clip)
    }

    /// On the controller this Mac holds, whoever drives it.
    package func playHere(_ clip: [Float]) -> Double {
        stopHere()
        let seconds = Self.seconds(clip)
        switch port.transport() {
        case .usb?:
            port.route(.speaker); routed = true
            guard port.usbPlay(clip) else { restore(); return 0 }
            token += 1
            let mine = token
            port.after(seconds + Self.tail) { [weak self] in if self?.token == mine { self?.restore() } }
            return seconds
        case .bluetooth?:
            return port.bluetoothPlay(clip) ? seconds : 0
        default:
            return 0
        }
    }

    package func stop() { if port.transport() == .remote { port.remoteStop() } else { stopHere() } }

    package func stopHere() {
        token += 1
        port.usbStop(); port.bluetoothStop()
        restore()
    }

    private static func seconds(_ clip: [Float]) -> Double { Double(clip.count) / 48_000 }
    private func restore() { if routed { routed = false; port.route(.headphones) } }
}
