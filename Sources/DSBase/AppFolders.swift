// AppFolders (XP-202): where DS Control keeps its own files, one name for each on both systems (roadmap.md §10 D9).
//
//                     macOS                                         Windows
//   configuration     ~/.config/ds-pad                              %APPDATA%\DS Control
//   data              ~/Library/Application Support/DS Control      %LOCALAPPDATA%\DS Control
//   logs              ~/Library/Logs/DS Control                     %LOCALAPPDATA%\DS Control\Logs
//
// The configuration is the user's and may follow them to another computer (Roaming); the rest belongs to this one.
// Paths are written with forward slashes on both systems, like the rest of Paths.
import Foundation
#if os(Windows)
import WinSDK
#endif

package enum AppFolders {
    /// The local app and its bundled command line tools must always address the same
    /// configuration, history, sockets and logs, independently of an installed release.
    package static let localBundleID = "local.ds-control.unified"
    package static let localBuild = isLocalBuild(info: Bundle.main.infoDictionary, executable: Bundle.main.executableURL)

    static func isLocalBuild(info: [String: Any]?, executable: URL?) -> Bool {
        func marked(_ values: [String: Any]?) -> Bool {
            values?["DSControlLocalBuild"] as? Bool == true || values?["CFBundleIdentifier"] as? String == localBundleID
        }
        if marked(info) { return true }
        // Bundle.main can describe the command line tool itself instead of its enclosing app.
        guard let bin = executable?.deletingLastPathComponent(), bin.lastPathComponent == "MacOS" else { return false }
        let contents = bin.deletingLastPathComponent()
        guard contents.lastPathComponent == "Contents", contents.deletingLastPathComponent().pathExtension == "app",
              let bytes = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: bytes, format: nil) else { return false }
        return marked(plist as? [String: Any])
    }

    package static let name = localBuild ? "DS Control Local" : "DS Control"
    /// The home folder the user's own files are in. A test run has an empty one of its own: a test that forgets to say where
    /// must not reach the user's configuration, notes, or what was confirmed on the controller.
    package static var own: String { tests ?? Paths.home }
    private static let tests: String? = Runtime.underTest ? Paths.standardized(NSTemporaryDirectory()) + "/ds-control-tests-" + UUID().uuidString : nil

    /// `home`: another home folder (tests); nil for the user's own.
    package static func configuration(home: String? = nil) -> String {
        #if os(Windows)
        return ((home ?? tests).map { $0 + "/AppData/Roaming" } ?? roaming) + "/DS Control"
        #else
        return (home ?? own) + (localBuild ? "/.config/ds-pad-local" : "/.config/ds-pad")
        #endif
    }
    package static func data(home: String? = nil) -> String {
        #if os(Windows)
        return ((home ?? tests).map { $0 + "/AppData/Local" } ?? local) + "/DS Control"
        #else
        return (home ?? own) + "/Library/Application Support/" + name
        #endif
    }
    package static func logs(home: String? = nil) -> String {
        #if os(Windows)
        return data(home: home) + "/Logs"
        #else
        return (home ?? own) + "/Library/Logs/" + name
        #endif
    }

    /// The data folder the way a person writes it on this system, without their name: for messages.
    #if os(Windows)
    package static let dataAsShown = "%LOCALAPPDATA%/DS Control"
    #else
    package static let dataAsShown = "~/Library/Application Support/" + name
    #endif

    #if os(Windows)
    // Asked of the system: the folders can be moved, and the variables of the same names can be missing or changed.
    private static let roaming = known(GUID(Data1: 0x3EB6_85DB, Data2: 0x65F9, Data3: 0x4CF6, Data4: (0xA0, 0x3A, 0xE3, 0xEF, 0x65, 0x72, 0x9F, 0x3D)))
        ?? Paths.home + "/AppData/Roaming"
    private static let local = known(GUID(Data1: 0xF1B3_2785, Data2: 0x6FBA, Data3: 0x4FCF, Data4: (0x9D, 0x55, 0x7B, 0x8E, 0x7F, 0x15, 0x70, 0x91)))
        ?? Paths.home + "/AppData/Local"

    private static func known(_ folder: GUID) -> String? {
        var folder = folder, path: PWSTR?
        let result = SHGetKnownFolderPath(&folder, 0, nil, &path)
        defer { CoTaskMemFree(path) }
        guard result == 0, let path else { return nil }
        return String(decodingCString: path, as: UTF16.self).replacingOccurrences(of: "\\", with: "/")
    }
    #endif
}
