import XCTest
@testable import DSBase

/// XP-202: where the app keeps its files, on each system.
final class AppFoldersTests: XCTestCase {
    func testLocalAppAndBundledHelpersUseOneIsolatedStore() throws {
        let local: [String: Any] = ["CFBundleIdentifier": AppFolders.localBundleID, "DSControlLocalBuild": true]
        let release: [String: Any] = ["CFBundleIdentifier": "com.lunar13737.ds-control"]
        XCTAssertTrue(AppFolders.isLocalBuild(info: local, executable: nil))
        XCTAssertTrue(AppFolders.isLocalBuild(info: ["DSControlLocalBuild": true], executable: nil))
        XCTAssertTrue(AppFolders.isLocalBuild(info: ["CFBundleIdentifier": AppFolders.localBundleID], executable: nil))
        XCTAssertFalse(AppFolders.isLocalBuild(info: release, executable: nil))
        XCTAssertFalse(AppFolders.isLocalBuild(info: nil, executable: nil))

        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let contents = root.appendingPathComponent("DS Control.app/Contents")
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = contents.appendingPathComponent("Info.plist")
        for (info, expected) in [(local, true), (release, false)] {
            try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: plist)
            for program in ["DS Control", "dsctl", "ds-control-web-host"] {
                let executable = contents.appendingPathComponent("MacOS/" + program)
                XCTAssertEqual(AppFolders.isLocalBuild(info: nil, executable: executable), expected, program)
            }
            XCTAssertFalse(AppFolders.isLocalBuild(info: nil, executable: contents.appendingPathComponent("Resources/dsctl")))
        }
    }

    func testUnderAnotherHome() {
        #if os(Windows)
        XCTAssertEqual(AppFolders.configuration(home: "C:/用户/a b"), "C:/用户/a b/AppData/Roaming/DS Control")
        XCTAssertEqual(AppFolders.data(home: "C:/用户/a b"), "C:/用户/a b/AppData/Local/DS Control")
        XCTAssertEqual(AppFolders.logs(home: "C:/用户/a b"), "C:/用户/a b/AppData/Local/DS Control/Logs")
        #else
        XCTAssertEqual(AppFolders.configuration(home: "/Users/a b"), "/Users/a b/.config/ds-pad")
        XCTAssertEqual(AppFolders.data(home: "/Users/a b"), "/Users/a b/Library/Application Support/DS Control")
        XCTAssertEqual(AppFolders.logs(home: "/Users/a b"), "/Users/a b/Library/Logs/DS Control")
        #endif
    }

    /// Without a home a test run gets folders of its own, never the user's.
    func testATestRunNeverGetsTheUsersOwn() {
        for path in [AppFolders.configuration(), AppFolders.data(), AppFolders.logs()] {
            XCTAssertTrue(Paths.isAbsolute(path), path)
            XCTAssertFalse(path.contains("\\"), path)
            XCTAssertTrue(path.contains("/ds-control-tests-"), path)
        }
        #if !os(Windows)
        // What the App and dsctl have always used, under the user's home.
        XCTAssertEqual(AppFolders.configuration(), AppFolders.own + "/.config/ds-pad")
        XCTAssertEqual(AppFolders.data(), AppFolders.own + "/Library/Application Support/DS Control")
        #endif
    }
}
