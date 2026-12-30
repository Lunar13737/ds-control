// What the page is told and what it can ask for on Windows (XP-207): the shared status and commands, and the few that need
// this system. A part that is not made here yet leaves its field out or its command unknown, and the page shows it as
// not there.
import DSApp
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PlatformHost
import PlatformWindows
import WinSDK

package enum WindowsPage {
    private static func read(_ files: [URL]) throws -> [(data: Data, name: String)] {
        try files.compactMap { try MemoAccess.file(at: $0) { ["tif", "tiff", "bmp", "heic", "heif", "avif", "jxr", "ico"].contains($1) ? WindowsMedia.png($0) : nil } }
    }
    /// An application as the picker names it, or a program's own path. The check at the end keeps two with one name apart.
    static func app(_ target: String, in apps: any AppCatalog) -> WheelImages.App? {
        guard let target = WindowsDesk.item(target) else { return nil }
        let known = ["aumid:", "path:", "exe:"].contains { target.hasPrefix($0) }
        guard known || target.lowercased().hasSuffix(".exe"), let png = apps.icon(of: known ? target : "path:" + target, size: 128) else { return nil }
        let check = target.lowercased().utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        let short = WheelImages.name(String(target.split { "\\/:!".contains($0) }.last { $0 != "App" } ?? "")).prefix(26)
        return .init(name: short + "-" + String(check, radix: 16)) { png }
    }

    package static let microphoneLock = MicrophoneLock(audio: .init(pin: PlatformHost.defaultInputPin), ownOverCable: true, isOwn: { $0.name.contains(USBIPMicrophone.name) })

    /// `panels`: file panels that belong to the window in front.
    package static func page(version: String, apps: any AppCatalog & Sendable, run: WindowsRun, clipboard: WindowsClipboard, panels: WindowsPanels,
                             relaunch: @escaping () -> Bool) -> PageParts {
        PageParts(
            // Windows asks nothing to read the controller or send input; the microphone has its switches in Settings, for every program at once.
            permissions: { ["accessibility": "authorized", "inputMonitoring": "authorized", "microphone": WindowsPrivacy.microphone] },
            permissionPane: { $0 == "microphone" ? ["opened": WindowsPanels.openMicrophoneSettings()] : nil },
            firstRun: .absent(because: "there are no permission questions to lead through"), version: version,
            // Listing takes a good half second.
            applications: { apps.installed().map { ["id": AppRef.winPrefix + $0.id, "name": $0.name, "path": $0.location ?? ""] } },
            openFile: { Self.small(panels.show(.open, types: "*.json").first) },
            saveFile: { data, name in panels.show(.save, name: name, types: "*.json").first.map { (try? data.write(to: $0, options: .atomic)) != nil } ?? false },
            openLogs: { WindowsPanels.reveal(run.logs.appendingPathComponent("runtime.log")) || WindowsPanels.reveal(run.logs) },
            copyDiagnostics: { clipboard.write(run.report(version: version)) }, relaunch: relaunch,
            notes: .init(dropped: { try Self.read(WindowsDrop.files) }, chosen: { try Self.read(panels.show(.openMany, button: L10n.t("app.appMenu.insertFiles.action"))) },
                         folder: { panels.show(.folder, button: L10n.t("app.appMenu.chooseFolder.action")).first },
                         program: { panels.show(.open, types: "*.exe", button: L10n.t("app.appMenu.chooseProgram.action")).first },
                         reveal: { WindowsPanels.reveal($0) }, open: { WindowsPanels.open($0) }),
            microphoneLock: Self.microphoneLock, audioHelper: .absent(because: "Windows has no audio plug-in, and nothing here may restart its audio service"),
            firewall: .here({ WindowsHandoff.firewall() }), browsers: .thisComputer, reported: [:])
    }
    package static func work(apps: any AppCatalog, panels: WindowsPanels) -> WorkParts {
        var clip: WindowsPlayer?
        return WorkParts(
            notes: .init(microphone: { ControllerMicrophone.shared.feed(rate: $0, take: $1) }, player: { WindowsNotePlayer() }, transcriber: { WindowsTranscriber() }, encoder: .here(WindowsNoteEncoder.m4a),
                         tracker: IssueTracker.runOnWindows, agents: { WindowsTidy.agents() },
                         launch: { WindowsTidy.launch(WindowsTidy.agents(), $0, prompt: $1, model: $2, effort: $3) },
                         start: { try WindowsTidy.start($0, directory: $1, log: $2, exit: $3) }),
            clips: .init(pick: { panels.show(.openMany, types: "*.wav;*.mp3;*.m4a;*.aac;*.flac;*.wma", button: L10n.t("app.workshop.import.action")) }, dropped: { WindowsDrop.files },
                         outputs: WindowsAudioOutputs.devices, play: { samples, device in
                             let player = WindowsPlayer(samples: samples, rate: WorkshopAudio.rate, device: device)
                             clip = player
                             do { try player.play(); return player.duration } catch { return 0 }
                         }, stop: { clip?.stop(); clip = nil }, microphone: { ControllerMicrophone.shared.fractions(rate: $0, take: $1) }),
            coilSounds: .init(decode: WindowsSoundFile.stereo, pick: { panels.show(.open, types: "*.wav;*.ahap", button: L10n.t("app.hapticStudio.import.action")).first },
                              saveTo: { panels.show(.save, name: $0, types: "*.wav", button: L10n.t("app.hapticStudio.export.action")).first }),
            wheelPictures: .init(pick: { panels.show(.open, types: "*.png;*.svg", button: L10n.t("app.bridge.wheel.chooseIcon.action")).first }, app: { Self.app($0, in: apps) }),
            setup: .init(save: { panels.show(.save, name: $0 + ($1 ? ".dscsetup.zip" : ".dscsetup"), types: $1 ? "*.zip" : nil).first }, open: {
                // The panel shows files only: a package that is a folder is chosen by the list inside it.
                let chosen = panels.show(.open, types: "*.zip;" + SetupPackage.manifestName, button: L10n.t("app.bridge.setup.inspect.action")).first
                return chosen?.lastPathComponent == SetupPackage.manifestName ? chosen?.deletingLastPathComponent() : chosen
            }), microphoneLock: Self.microphoneLock, reminderVoices: { Self.reminderVoices() })
    }

    /// Beside the program (scripts/win/build-app.ps1), or in the repository it was built in.
    private static func reminderVoices() -> URL? {
        let program = URL(fileURLWithPath: WindowsProgram.path)
        return ReminderVoice.folder(resources: program.deletingLastPathComponent(), executable: program)
    }
    /// A Profile file: small, or it is not one.
    private static func small(_ url: URL?) -> Data? {
        guard let url, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 262_144 else { return nil }
        return try? Data(contentsOf: url)
    }
}
