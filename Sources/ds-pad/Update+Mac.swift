// Update+Mac.swift — what a newer version (UpdateFlow, DSAudio) needs of the Mac: its disk image is opened where nobody sees it, and
// from there it is the same as a disk opened by hand (`AppUpdate.replace`): checked against this App's own certificate, then swapped.
import DSApp
import DSBase
import Foundation
import PlatformHost

extension UpdateParts {
    static let thisMac: UpdateParts = {
        let app = Bundle.main.bundleURL, folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-control-update", isDirectory: true)
        return UpdateParts(current: app.pathExtension == "app" ? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String : nil,
                           ending: ".dmg", folder: folder, fetch: { PlatformHost.fetch($0, to: $1, progress: $2) }, signed: { PlatformHost.signed($0, $1, by: $2) }, replace: { image in
            // Not named as the disk of a download is, which `AppUpdate.watch` would ask about.
            let disk = folder.appendingPathComponent("image", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
                try hdiutil(["attach", image.path, "-readonly", "-nobrowse", "-noautoopen", "-quiet", "-mountpoint", disk.path])
                defer { try? hdiutil(["detach", disk.path, "-force", "-quiet"]) }
                try AppUpdate.replace(app, with: disk.appendingPathComponent("DS Control.app"))   // l10n: data (the bundle's name on the disk)
            } catch { print("⬆️ 没能换成新版：\(error)"); return false }
            AppEngine.loop.post { _ = AppSystemAccess().relaunch() }
            return true
        })
    }()

    private struct Refused: Error { let status: Int32 }
    private static func hdiutil(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); process.arguments = arguments
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Refused(status: process.terminationStatus) }
    }
}
