import Foundation
import PlatformHost

/// Where an Agent's command line is usually installed on this Mac, and whether its app is.
///
/// The Skill page lists an Agent only when one of these is found, not for a folder in the home that something else may
/// have made (a `~/.copilot` with only logs in it, 2026-11-30). The memo tidying starts the command it finds.
package struct AgentCommands {
    /// The folders commands are installed in (`~` is home; `*` is one folder of any name, the newest name first).
    package static let folders = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "~/.npm-global/bin", "~/.nvm/versions/node/*/bin",
                                  "~/.bun/bin", "~/.volta/bin"]

    package var home: URL
    /// Where the user said an Agent's program is, by the Agent's id (`AgentPrograms.chosen`): asked before everything else.
    package var chosen: [String: String] = [:]
    /// Whether an executable file, or an app bundle, is at this path.
    package var found: (String) -> Bool
    /// Asked last: this system's own way to a command (PlatformHost).
    private var other: (String) -> String? = { _ in nil }

    /// `found`: tests; nil asks this system.
    package init(home: URL, found: ((String) -> Bool)? = nil) {
        self.home = home; self.found = found ?? { FileManager.default.isExecutableFile(atPath: $0) }
        if found == nil { other = { [home] in PlatformHost.command($0, home: home) } }
    }

    /// The command's path: one of `extra` (written like `folders`, with the command's name) first, then the usual
    /// folders; nil when it is in none of them.
    package func path(_ command: String, extra: [String] = []) -> String? {
        for place in extra + Self.folders.map({ $0 + "/" + command }) {
            let full = place.hasPrefix("~/") ? home.appendingPathComponent(String(place.dropFirst(2))).path : place
            if let star = full.range(of: "/*/") {
                let parent = String(full[..<star.lowerBound]), rest = String(full[star.upperBound...])
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? []).sorted().reversed()
                if let hit = names.map({ parent + "/" + $0 + "/" + rest }).first(where: found) { return hit }
            } else if found(full) { return full }
        }
        return other(command)
    }
    /// Whether the app (`Cursor.app`) is in `/Applications` or `~/Applications`.
    package func app(_ name: String) -> Bool { inApps(name) != nil }
    /// The same for a program inside an app (`ZCode.app/Contents/MacOS/ZCode`): its full path.
    package func inApps(_ name: String) -> String? {
        ["/Applications/" + name, home.appendingPathComponent("Applications/" + name).path].first(where: found)
    }
}
