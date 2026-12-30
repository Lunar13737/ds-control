import Foundation

package struct XboxSettings: Codable, Equatable {
    package var schemaVersion = 1
    package var sound = false
    package var ime = false
    package var step = 0
    package var source = ""
    package init() {}
}

/// Never share a file, inferred default or migration path with another controller family.
package struct XboxStore {
    private let directory: URL
    package init(directory: URL) { self.directory = directory }
    package static var local: XboxStore {
        XboxStore(directory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config").appendingPathComponent("ds-pad-xbox"))
    }
    private var file: URL { directory.appendingPathComponent("settings.json") }
    private func validate(_ settings: XboxSettings) throws {
        guard settings.schemaVersion == 1, (0...4).contains(settings.step), settings.source.utf8.count <= 1024
        else { throw CocoaError(.fileReadCorruptFile) }
    }
    package func load() throws -> XboxSettings {
        guard FileManager.default.fileExists(atPath: file.path) else { return XboxSettings() }
        let value = try JSONDecoder().decode(XboxSettings.self, from: Data(contentsOf: file))
        try validate(value)
        return value
    }
    package func save(_ settings: XboxSettings) throws {
        try validate(settings)
        _ = try load() // refuse to replace a newer or damaged file
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
    }
}

package enum Liveness {
    /// A GC change-only callback is never a heartbeat.
    package static func stale(lastPeriodic: Double?, now: Double) -> Bool {
        guard let lastPeriodic else { return false }
        return !now.isFinite || !lastPeriodic.isFinite || now < lastPeriodic || now - lastPeriodic > 0.250
    }
}
