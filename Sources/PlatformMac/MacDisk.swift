// MacDisk.swift — a disk image opened for one piece of work, where nobody sees it (not in the Finder, not in /Volumes), and closed after it.
import Foundation

public enum MacDisk {
    public struct Refused: Error { public let status: Int32 }

    public static func with(_ image: URL, at folder: URL, _ work: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try hdiutil(["attach", image.path, "-readonly", "-nobrowse", "-noautoopen", "-quiet", "-mountpoint", folder.path])
        defer { try? hdiutil(["detach", folder.path, "-force", "-quiet"]) }
        try work()
    }
    private static func hdiutil(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); process.arguments = arguments
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Refused(status: process.terminationStatus) }
    }
}
