// AppSettings.swift — the configuration at launch: read, joined to what lies beside it, and said when it cannot be used.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

/// The passphrase of Hop in a system's own store of secrets. A secret it did not take is said, or it is only missed after the next start.
package final class SecretSettings: SettingsDefaults {
    private let store: any SecretStore, say: (String) -> Void
    package init(_ store: any SecretStore, say: @escaping (String) -> Void) { self.store = store; self.say = say }
    package func data(forKey key: String) -> Data? { store.read(key) }
    package func string(forKey key: String) -> String? { store.read(key).flatMap { String(data: $0, encoding: .utf8) } }
    package func object(forKey key: String) -> Any? { string(forKey: key) }
    package func bool(forKey key: String) -> Bool { false }
    package func set(_ value: Any?, forKey key: String) {
        let text = value as? String ?? ""
        if !store.write(key, text.isEmpty ? nil : Data(text.utf8)) { say(L10n.t("app.main.secret.notKept.status")) }
    }
}

package struct AppSettings {
    package let store: ConfigurationStore
    /// Nothing was kept here, or only the language picked in the installer: DS Control has not run on this computer.
    package let fresh: Bool
    /// The file could not be used, and the built-in configuration runs: a line for the menu.
    package let problem: String?

    /// `move`: brings in what an older version kept elsewhere, through the transaction, and answers the configuration after it.
    package static func open(_ found: Configuration.Resolution, arguments: [String], writer: String, local: LocalStore, secrets: any SettingsDefaults,
                             move: Part<(_ path: String, _ transaction: ConfigTransaction) -> Configuration>, say: @escaping (String) -> Void) -> AppSettings {
        let named = arguments.firstIndex(of: "--config").flatMap { arguments.dropFirst($0 + 1).first }
        let asked = Paths.expandingTilde(named ?? found.path ?? AppFolders.configuration() + "/config.json")
        let path = Paths.isAbsolute(asked) ? asked : URL(fileURLWithPath: asked).path
        // assets/, local.json and the history lie beside the file, wherever that is.
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        func kept(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) }
        let picked = found.path.map(onlyLanguage) ?? false && !kept("history")
        let fresh = (found.path == nil || picked) && !kept(Configuration.localFile) && !kept("history")
        Assets.shared = Assets(root: folder)
        ConfigurationStore.writer = writer
        local.log = say
        local.secrets = secrets
        local.use(directory: folder.path)
        // AC-CORE: every write goes through the transaction, into history/ beside the file; what is moved in too.
        let transaction = ConfigTransaction(history: ConfigHistory(directory: folder.appendingPathComponent("history", isDirectory: true)))
        let moved = picked ? begin(found.configuration, path: path, transaction: transaction, say: say) : move.value?(path, transaction) ?? found.configuration
        let configuration = found.path != nil && found.diagnostics.isEmpty ? aidaShortcut(moved, path: path, transaction: transaction, local: local, say: say) : moved
        // CFG-CORE: what is in effect has this launch's command line over it, which is never written back.
        Configuration.live = configuration.applyingLaunch(arguments)
        found.diagnostics.forEach(say)
        return AppSettings(store: ConfigurationStore(current: configuration, path: path, source: found.path == nil ? "builtIn" : "file", transaction: transaction),
                           fresh: fresh, problem: found.diagnostics.isEmpty ? nil : L10n.t("app.main.overrideInvalid.status"))
    }

    /// The file as the Windows installer writes it (scripts/win/setup/Setup.cs), before DS Control has run.
    private static func onlyLanguage(_ path: String) -> Bool {
        guard let root = FileManager.default.contents(atPath: path).flatMap(StrictRead.object), let look = root["appearance"] as? [String: Any] else { return false }
        return Set(root.keys) == ["schemaVersion", "appearance"] && Set(look.keys) == ["language"]
    }

    /// The shipped configuration in the language that was picked. A file is read as differences from the built-in one, so all of
    /// it is saved now; when that fails, the next launch tries again.
    private static func begin(_ read: Configuration, path: String, transaction: ConfigTransaction, say: (String) -> Void) -> Configuration {
        var next = Configuration.shipped
        next.appearance.language = read.appearance.language
        do {
            // Read back, so that every app's layer has the language too: the store compares what it writes.
            next = try Configuration.validated(next.encoded(differencesOnly: true))
            try ConfigurationStore.commitAtLaunch(next, over: read, path: path, actor: .import, transaction: transaction)
        } catch { say("\(error)") }
        return next
    }

    /// Once for each computer: a configuration from before AIDA gets L1 + R1 (`addingAidaShortcut`). Deleted later, it stays
    /// deleted. When it cannot be saved, the next launch tries again.
    private static func aidaShortcut(_ now: Configuration, path: String, transaction: ConfigTransaction, local: LocalStore, say: (String) -> Void) -> Configuration {
        guard local.value(LocalStore.given, "aidaShortcut") == nil else { return now }
        let history = transaction.history
        let past = Set((history?.all ?? []).flatMap { [$0.parent, $0.after] }).compactMap { history?.version($0) }
        var next = now
        if let added = now.addingAidaShortcut(past: past) {
            do { try ConfigurationStore.commitAtLaunch(added, over: now, path: path, actor: .import, transaction: transaction) }
            catch { say("L1 + R1 → AIDA: \(error)"); return now }
            next = added
        }
        local.set(LocalStore.given, "aidaShortcut", true)
        return next
    }
}
