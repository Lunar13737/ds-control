import Foundation

package struct XboxSettings: Codable, Equatable {
    package var schemaVersion = 1
    package var sound = false
    package var ime = false
    package var step = 0
    package var source = ""
    // Optional for existing v1 settings. The local trial starts in Chinese.
    package var language: String?
    package var displayLanguage: String { language == "en" ? "en" : "zh-Hans" }

    /// A skipped lesson advances only the saved page. It cannot confer stop evidence.
    package mutating func navigate(to page: Int, skip: Bool, tested: Bool) -> Bool {
        guard (0...4).contains(page), page <= step + 1 else { return false }
        if skip {
            guard step == 1, page == 2 else { return false }
        } else if step == 1 && page == 2 && !tested { return false }
        step = page
        return true
    }
    package init() {}
}

/// Never share a file, inferred default or migration path with another controller family.
package struct XboxStore {
    private let directory: URL
    package init(directory: URL) { self.directory = directory }
    package static var local: XboxStore { installation(localBuild: true) }
    /// Keep the original trial's file in place. A release never reads or migrates it.
    package static func installation(localBuild: Bool, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> XboxStore {
        XboxStore(directory: home
            .appendingPathComponent(".config")
            .appendingPathComponent(localBuild ? "ds-pad-xbox" : "ds-pad-xbox-release", isDirectory: true))
    }
    package var memoDirectory: URL { directory.appendingPathComponent("memos", isDirectory: true) }
    private var file: URL { directory.appendingPathComponent("settings.json") }
    private func validate(_ settings: XboxSettings) throws {
        guard settings.schemaVersion == 1, (0...4).contains(settings.step), settings.source.utf8.count <= 1024,
              settings.language.map({ ["zh-Hans", "en"].contains($0) }) ?? true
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
