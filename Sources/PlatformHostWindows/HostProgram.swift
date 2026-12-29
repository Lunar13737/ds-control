// What this program brings with it, beside it in its folder (scripts/win/build-app.ps1).
import Foundation
import PAL
import PlatformWindows

extension PlatformHost {
    public static var programVersion: String? { WindowsProgram.version }
    public static var programResources: URL? { URL(fileURLWithPath: WindowsProgram.path).deletingLastPathComponent() }
    /// With `/`, which every shell here reads too.
    public static var programDsctl: String { WindowsProgram.path.split(separator: "\\").dropLast().joined(separator: "/") + "/dsctl.exe" }
    /// A program here has its ending in its name, and installers put their folder on the PATH.
    public static func command(_ name: String, home: URL) -> String? {
        processRunner.locate(name, searchFirst: [".local/bin", "AppData/Roaming/npm"].map { home.appendingPathComponent($0).path }, asInTerminal: true)
    }
    /// The Start menu's applications. Takes most of a second.
    public static func installedApps() -> [InstalledApp]? { WindowsApps.startMenu().map(\.0) }
    /// The Skill is written for a Mac: what is called or done otherwise here, the longer ones first.
    public static let skillWords = [
        ("run `open -a`", "bring the app forward"),
        ("`~/.config/ds-pad/config.json`", "`%APPDATA%\\DS Control\\config.json`"), (", never `defaults write` for DS Control,", ", never its registry entries,"),
        ("and Accessibility is already granted", "and nothing has to be granted"), ("via macOS Accessibility", "via UI Automation"),
        ("(System Settings, Finder, Notes, Slack, Xcode, etc.,", "(Settings, File Explorer, Notepad, Slack, etc.,"),
        ("AppleScript", "a PowerShell script"),
        ("(`cmd+space`, `cmd+tab`, `ctrl+arrows`, lock, force quit, `fn` combinations)", "(the Windows key, `option+tab`, `ctrl+option+delete`)"),
        ("(`cmd` `shift` `option` `ctrl`)", "(`cmd` is Ctrl here and `option` is Alt; `shift`)"),
        ("two-Mac handoff", "handoff between two computers"), ("this Mac", "this computer"), ("This Mac", "This Computer"),
        ("the other Mac", "the other computer"), ("the Mac", "the computer"), ("another Mac", "another computer"), ("both Macs", "both computers"),
        ("macOS app", "Windows app"), ("macOS", "Windows"), ("Chrome/Chromium", "Chrome or Edge"),
    ]
}
