import DSBase
import Foundation
import PlatformHost

/// The apps on this computer, for `dsctl apps`, for naming a Profile by its app, and for warning about a Profile whose
/// bundle id no app has (a typo would make a Profile that never applies). Read from the app folders' `Info.plist`
/// files once per process; tests set `provider`.
package enum InstalledApps {
    package struct App: Equatable {
        package var id: String
        package var name: String
        package var path: String
        package init(id: String, name: String, path: String) { self.id = id; self.name = name; self.path = path }
        /// Every name its settings may have it under, without `win:` (`RunningApp.names`): on Windows a program is its path or its file.
        package var names: [String] { InstalledApps.names(id) }
        /// Whether a running program with this id is this app: on Windows either may be known by its path or by its file.
        package func isCalled(_ running: String?) -> Bool {
            guard let running else { return false }
            return InstalledApps.names(running).contains { other in names.contains { $0.caseInsensitiveCompare(other) == .orderedSame } }
        }
    }
    static func names(_ id: String) -> [String] {
        guard id.hasPrefix(AppRef.winPrefix) else { return [id] }
        let name = String(id.dropFirst(AppRef.winPrefix.count))
        guard name.hasPrefix("path:"), let file = name.split(separator: "\\").last else { return [name] }
        return [name, "exe:" + file]
    }
    /// Whether `text` names the program of a Windows id: `chrome.exe`, its path, or one of `names`.
    static func isCalled(_ text: String, _ id: String) -> Bool {
        id.hasPrefix(AppRef.winPrefix) && names(id).contains { name in
            ["", "exe:", "path:"].contains { ($0 + text).caseInsensitiveCompare(name) == .orderedSame } || text.caseInsensitiveCompare(AppRef.winPrefix + name) == .orderedSame
        }
    }

    /// Tests see no apps (and so no warnings about them) unless they set one.
    package static var provider: () -> [App] = { Runtime.underTest ? [] : scanned }

    static let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                          "/System/Library/CoreServices", Paths.home + "/Applications"]

    /// Read once; the first time takes a while (most of a second on Windows), so the App does it away from the engine as it starts.
    package static func warm() {
        let thread = Thread { _ = all }
        thread.name = "ds-control.apps"
        thread.start()
    }
    private static let scanned: [App] = {
        if let installed = PlatformHost.installedApps() {
            // DS Control itself goes by its bundle id on both systems (`Configuration.selfApp`).
            return installed.filter { !isCalled("DS Control.exe", AppRef.winPrefix + $0.id) }.map { App(id: AppRef.winPrefix + $0.id, name: $0.name, path: $0.location ?? "") }
        }
        var found: [String: App] = [:]
        let manager = FileManager.default
        func look(_ folder: String, depth: Int) {
            guard let items = try? manager.contentsOfDirectory(atPath: folder) else { return }
            for item in items {
                let path = folder + "/" + item
                if item.hasSuffix(".app") {
                    if let app = read(path), found[app.id] == nil { found[app.id] = app }
                } else if depth > 0, !item.hasPrefix("."), (try? manager.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory {
                    look(path, depth: depth - 1)
                }
            }
        }
        for folder in folders { look(folder, depth: 1) }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }()

    /// The app at `path` from its `Info.plist`. One with no bundle id (seen 2026-11-28: a build tool's bundle with
    /// every field blank, listed as `''`) can't have a Profile and is left out; a blank name is shown as the file's.
    package static func read(_ path: String) -> App? {
        func text(_ key: String, _ info: NSDictionary) -> String? {
            (info[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist"), let id = text("CFBundleIdentifier", info) else { return nil }
        let file = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return App(id: id, name: text("CFBundleDisplayName", info) ?? text("CFBundleName", info) ?? file, path: path)
    }

    package static var all: [App] { provider() }
    package static func app(_ id: String) -> App? {
        let all = Self.all
        return all.first { $0.id == id } ?? all.first { AppRef.key(for: $0.names, in: [id]) != nil }
    }
    /// The one app with exactly this name, any case.
    static func named(_ text: String) -> App? {
        let found = all.filter { $0.name.caseInsensitiveCompare(text) == .orderedSame }
        return found.count == 1 ? found[0] : nil
    }
    package enum Called: Equatable { case one(App), several([String]), none }
    /// The app to start for these words: its id, its name or its program (`chrome.exe`, `chrome`), else the one whose name has them.
    package static func called(_ words: String) -> Called {
        // Known by these in any language: the Start menu has the first in the user's, and its windows go by the second.
        let isFiles = AppRef.readingSystem == .win && ["file explorer", "windows explorer"].contains(words.lowercased())   // l10n: data (a program's names)
        let text = isFiles ? "explorer.exe" : words
        let all = Self.all.filter { $0.id != Configuration.selfApp && $0.id != AppRef.winPrefix + Configuration.selfApp }
        let ways: [(App) -> Bool] = [
            { $0.id.caseInsensitiveCompare(text) == .orderedSame }, { $0.name.caseInsensitiveCompare(text) == .orderedSame },
            { isCalled(text, $0.id) || isCalled(text + ".exe", $0.id) }, { $0.name.localizedCaseInsensitiveContains(text) },
        ]
        for way in ways {
            let found = all.filter(way)
            if found.count == 1 { return .one(found[0]) }
            if !found.isEmpty { return .several(found.prefix(6).map { app in found.contains { $0.id != app.id && $0.name == app.name } ? app.name + " (" + app.id + ")" : app.name }) }
        }
        return .none
    }
    /// Whether the list could be read at all: an empty one says nothing about an id.
    package static var known: Bool { !all.isEmpty }
    /// The app's name, or the bundle id itself when no app has it.
    package static func name(_ id: String) -> String { app(id)?.name ?? id }
    /// Apps whose id or name contains `text`, any case.
    package static func matching(_ text: String) -> [App] {
        all.filter { $0.id.localizedCaseInsensitiveContains(text) || $0.name.localizedCaseInsensitiveContains(text) }
    }
}
