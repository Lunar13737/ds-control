// PlatformHost on macOS, the system's services (XP-116): PlatformMac's shell, archive and restart under the name
// shared code imports. The tool runner is not here yet: on macOS the App still starts tools itself (MemoTidy.swift,
// IssueTrackers.swift), through the login shell.
//
import Foundation
import PAL
import PlatformMac

extension PlatformHost {
    public static let shell: any ShellServices = MacShell.shared
    public static let archive: any Archive = MacArchive.shared
    public static let relaunch: any Relaunch = MacRelaunch.shared
}

/// For ds-pad only: Windows ends through its message loop.
extension PlatformHost {
    public static func quit() { MacQuit.quit() }
    public static func endWithin(_ seconds: TimeInterval) { MacQuit.endWithin(seconds) }
}

/// The App's own update (MAC-INSTALL), for ds-pad only: Windows has its installer.
extension PlatformHost {
    public static func isSignedAsThisApp(_ app: URL) -> Bool { MacUpdate.isSignedAsThisApp(app) }
    public static func fetch(_ address: URL, to file: URL, progress: @escaping (Int64, Int64) -> Bool) -> Bool { MacFetch.file(address, to: file, progress: progress) }
    public static func signed(_ data: Data, _ signature: Data, by key: Data) -> Bool { MacFetch.signed(data, signature, by: key) }
    /// A disk image, open for `work` alone, at `folder` and nowhere else.
    public static func withDisk(_ image: URL, at folder: URL, _ work: () throws -> Void) throws { try MacDisk.with(image, at: folder, work) }
    public static func disks() -> [URL] { MacUpdate.disks() }
    public static func eject(_ disk: URL) { MacUpdate.eject(disk) }
    public static func onDisk(_ opened: @escaping (URL) -> Void) { MacUpdate.onDisk(opened) }
    public static func ask(_ title: String, _ text: String, _ action: String, _ later: String?, _ answer: @escaping (Bool) -> Void) {
        MacUpdate.ask(title, text, action, later, answer)
    }
}
