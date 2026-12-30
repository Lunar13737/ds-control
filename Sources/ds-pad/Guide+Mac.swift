// Guide+Mac.swift — what the first-run guide (GuideFlow, DSAudio) needs of the Mac: its permissions and settings, and whether
// Doubao is there. Its window is DSApp's `GuidePage`.

import AppKit
import DSAudio
import DSConfig

/// Whether an input method is installed. By its bundle, as the system's own list of input sources may only be read on the
/// main thread and has one only after it was switched on.
enum VoiceInputMethods {
    static func doubao(folders: [String] = FileManager.default.urls(for: .inputMethodsDirectory, in: [.localDomainMask, .userDomainMask]).map(\.path)) -> Bool {
        folders.contains { folder in
            (try? FileManager.default.contentsOfDirectory(atPath: folder))?.contains { name in
                name.hasSuffix(".app") && name.lowercased().contains("doubao")
            } == true
        }
    }
}

extension GuideParts {
    static func thisMac(_ access: AppSystemAccess = .init()) -> GuideParts {
        GuideParts(permissions: {
            ["accessibility": access.accessibilityState(), "inputMonitoring": access.inputMonitoringState(),
             "microphone": access.microphone() == .authorized ? "authorized" : "denied"]
        }, doubao: { VoiceInputMethods.doubao() }, open: { place in
            if place == .bluetooth { _ = access.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!) }
            else { _ = access.permissionPane(place.rawValue) }
        }, driver: .absent(because: "macOS takes the keys DS Control sends; there is no driver to install"),
           document: Bundle.main.resourceURL?.appendingPathComponent("agent-setup.md").path ?? "",
           asked: .here({ AudioHelper.shared.letGo() }))
    }
}
