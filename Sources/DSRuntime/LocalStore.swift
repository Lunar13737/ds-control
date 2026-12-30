import DSBase
import DSConfig
import Foundation

/// What the memo session, the microphone lock and handoff keep between launches, read and written by key as they did
/// with `UserDefaults` (which still conforms, so tests and old callers are unchanged).
package protocol SettingsDefaults: AnyObject {
    func string(forKey key: String) -> String?
    func bool(forKey key: String) -> Bool
    func data(forKey key: String) -> Data?
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

/// CFG-CORE · Local: this Mac's own settings, in `local.json` beside `config.json` — never in the shareable file.
///
/// | old UserDefaults key     | now                          |
/// |--------------------------|------------------------------|
/// | `memoFolder`             | `local.json` memo.folder      |
/// | `memoRepositories`       | `local.json` memo.repositories |
/// | `micLockFallback`        | `local.json` microphone.fallback |
/// | `handoffEdge`, `handoffHost` | `local.json` handoff.edge / .host (`handoffComputers`: .computers, HOP-WHEEL) |
/// | `aidaPlace`              | `local.json` aida.place (`aida.agent`, `aida.options`, `aida.programs`: `AidaSettings`) |
/// | `guidePlace` (Windows)   | `local.json` guide.place (`guide.step`, `guide.state`: `GuideFlow`) |
/// | `micLockEnabled`         | `config.json` dictation.micLock (read from `Configuration.live`; written by the page) |
/// | `memoFeedbackRepository` | `config.json` dictation.memoFeedback (same) |
/// | `handoffPassphrase`      | stays in UserDefaults (`secrets`): never in any configuration file |
///
/// Without a file (`use(directory:)` not called, as in tests) everything stays in memory.
package final class LocalStore: SettingsDefaults {
    package static let shared = LocalStore()
    /// Old key → (section, field).
    package static let places: [String: (section: String, field: String)] = [
        "memoFolder": ("memo", "folder"), "memoRepositories": ("memo", "repositories"),
        "micLockFallback": ("microphone", "fallback"),
        "handoffEdge": ("handoff", "edge"), "handoffHost": ("handoff", "host"), "handoffComputers": ("handoff", "computers"),
        "aidaPlace": ("aida", "place"),   // "x,y": the top left corner of its window
        "guidePlace": ("guide", "place"),
    ]
    /// Old key → where the configuration keeps it now.
    package static let configured: [String: (Configuration) -> Any] = [
        "micLockEnabled": { $0.dictation.micLock },
        "memoFeedbackRepository": { $0.dictation.memoFeedback },
    ]
    /// What an update has added to the user's configuration once (`AppSettings`), so that it is never added again.
    package static let given = "given"
    /// The sections this store reads and writes: the old keys' and CFG-TRIGGER's travel calibration
    /// (`TriggerCalibration`, reached by section and field only).
    package static let ownedSections: Set<String> = Set(places.values.map(\.section)).union([TriggerCalibration.section, given])
    /// Kept where it always was; this store only passes it through.
    package static let secretKeys: Set<String> = ["handoffPassphrase"]

    package var secrets: (any SettingsDefaults)?
    package private(set) var sections: [String: [String: Any]] = [:] {
        didSet { if self === Self.shared { let now = sections["aida"]?["programs"] as? [String: String] ?? [:]; Self.programs.withLock { $0 = now } } }
    }
    /// `aida.programs` of the shared store, for any thread: the Agents are looked for beside the engine.
    package static let programs = Lock(initialState: [String: String]())
    private var location: (directory: String, files: ConfigurationFileSystem)?
    /// The file as last read or written (AC-COVER B10): one that changed since (edited by hand) is read again before
    /// anything is read from or written to it, so a write never puts back what was there before the edit.
    private var stamp: FileStamp?
    package var log: (String) -> Void = { _ in }

    package init(secrets: (any SettingsDefaults)? = nil) { self.secrets = secrets }

    /// Reads and from now on writes `local.json` in this folder (the configuration file's).
    package func use(directory: String, files: ConfigurationFileSystem = .init()) {
        location = (directory, files)
        stamp = nil
        reread(force: true)
    }
    /// Reads the file again when it is not the one last read or written (`force`: whatever it is). A file that does
    /// not pass the checks leaves what was read before.
    private func reread(force: Bool = false) {
        guard let (directory, files) = location else { return }
        do {
            let folder = try files.folder(directory, create: false)
            let now = try folder.stamp(Configuration.localFile, most: Configuration.maxBytes)
            guard force || now != stamp else { return }
            let read = try folder.read(Configuration.localFile, most: Configuration.maxBytes)
            let root = try Configuration.localRoot(read?.1)
            sections = [:]
            for (name, value) in root where Self.ownedSections.contains(name) {
                sections[name] = Self.plain(value) as? [String: Any]
            }
            stamp = read?.0
        } catch {
            // No folder yet (first launch): nothing to read.
            if force { log("⚠️ local.json 读取失败：\(error)") }
        }
    }

    package func value(_ section: String, _ field: String) -> Any? { reread(); return sections[section]?[field] }
    /// Sets one field (nil removes it) and writes the file.
    package func set(_ section: String, _ field: String, _ value: Any?) {
        reread()
        sections[section, default: [:]][field] = value
        if sections[section]?.isEmpty == true { sections[section] = nil }
        write()
    }

    // MARK: SettingsDefaults

    package func object(forKey key: String) -> Any? {
        if Self.secretKeys.contains(key) { return secrets?.object(forKey: key) }
        if let read = Self.configured[key] { return read(Configuration.live) }
        guard let place = Self.places[key] else { return nil }
        let stored = value(place.section, place.field)
        if key == "memoRepositories", let stored { return try? JSONSerialization.data(withJSONObject: stored) }
        return stored
    }
    package func string(forKey key: String) -> String? { object(forKey: key) as? String }
    package func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    package func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    package func set(_ value: Any?, forKey key: String) {
        if Self.secretKeys.contains(key) { secrets?.set(value, forKey: key); return }
        // The configuration's own settings are written through the configuration (the page).
        guard let place = Self.places[key] else { return }
        var stored = value
        if key == "memoRepositories", let data = value as? Data { stored = try? JSONSerialization.jsonObject(with: data) }
        set(place.section, place.field, stored)
    }

    // MARK: file

    /// Writes the sections this store owns, keeping every other section of the file (the cards) as it is.
    private func write() {
        guard let (directory, files) = location else { return }
        do {
            let folder = try files.folder(directory, create: true)
            let old = try folder.read(Configuration.localFile, most: Configuration.maxBytes)?.1
            _ = try Configuration.localRoot(old)
            var root = (old.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            for name in Self.ownedSections { root[name] = sections[name] }
            root["schemaVersion"] = 1
            let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted])
            _ = try Configuration.localRoot(data)
            let staged = try folder.stage(data)
            guard folder.rename(staged, to: Configuration.localFile) else {
                _ = folder.remove(staged); throw ConfigurationStore.Failure.io
            }
            stamp = try? folder.stamp(Configuration.localFile, most: Configuration.maxBytes)
        } catch { log("⚠️ local.json 写入失败：\(error)") }
    }
    private static func plain(_ value: Configuration.JSON) -> Any {
        switch value {
        case .object(let fields): fields.mapValues(plain)
        case .array(let items): items.map(plain)
        case .string(let text): text
        case .number(let literal): Double(literal) ?? 0
        case .bool(let b): b
        case .null: NSNull()
        }
    }
}
