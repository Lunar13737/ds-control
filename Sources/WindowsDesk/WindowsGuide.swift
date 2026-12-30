// What the first-run guide (GuideFlow, DSAudio) needs of Windows. Its window is DSApp's `GuidePage`.
import DSApp
import DSAudio
import DSBase
import DSRuntime
import Foundation
import PlatformWindows

extension GuideParts {
    package static let thisComputer: GuideParts = GuideParts(
        permissions: { ["microphone": WindowsPrivacy.microphone] }, doubao: { WindowsDoubao.installed() != nil }, open: {
            switch $0 {
            case .bluetooth: WindowsPanels.openBluetoothSettings()
            case .microphone: WindowsPanels.openMicrophoneSettings()
            case .accessibility, .inputMonitoring: break   // Windows asks for neither
            }
        }, driver: .here(.shared), document: document,
        asked: .absent(because: "nothing here asks the person for anything at launch"))

    /// A copy in a folder with nothing else in it. To let an Agent read it, people make its folder the Agent's workspace, and
    /// DeepSeek Harness marks everything in a workspace low: in the program's folder, that is the program (issue 15).
    private static var document: String {
        let own = (WindowsProgram.path as NSString).deletingLastPathComponent + "\\agent-setup.md"
        let folder = AppFolders.data() + "/Agent guide", copy = folder + "/agent-setup.md"
        do {
            let text = try Data(contentsOf: URL(fileURLWithPath: own))
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            if (try? Data(contentsOf: URL(fileURLWithPath: copy))) != text { try text.write(to: URL(fileURLWithPath: copy)) }
            return copy.replacingOccurrences(of: "/", with: "\\")
        } catch { return own }
    }
}
