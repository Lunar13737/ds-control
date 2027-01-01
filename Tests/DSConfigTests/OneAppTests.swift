import Foundation
import XCTest

/// A feature is made once and both systems have it. What the application does is in DSApp; a
/// system hands over parts, and one it leaves out does not compile there. These read the source of both systems, on either
/// computer, for the ways around that: a closure of shared code given on one system beside the parts, a part or a protocol
/// with a default nobody notices, and a missing part without its reason.
final class OneAppTests: XCTestCase {
    static let shared = ["DSConfig", "DSRuntime", "DSAudio", "DSApp", "PickCore", "PAL"]
    static let mac = ["ds-pad", "PlatformMac", "PlatformHostMac"], windows = ["WindowsDesk", "ds-control-windows", "PlatformWindows", "PlatformHostWindows"]

    /// Closures of shared code both systems give by name, not through a part: each makes the object itself.
    static let both: Set<String> = [
        "appIdentity", "chromium", "click", "clickAsync", "enterText", "enterTextAsync",   // AXSource, one reader of other programs' windows
        "permitted", "crossed",                                                            // PointerOutput
        "subscribeInput", "microphoneReports", "bluetoothAudio",                           // an endpoint of the controller
    ]
    /// Given on one system only, and why.
    static let onlyMac = [
        "onSample": "XboxControllerBackend receives physical GameController edge samples only on macOS",
        "onStatus": "GameController reconciles a single physical Bluetooth endpoint with the Mac inventory",
        "onXboxStop": "the Mac menu and WebKit panel share the controller emergency latch",
        "xboxOutputAllowed": "checks AX trust, event posting and the active Mac login session",
        "xboxPulse": "Core Haptics on the selected GameController endpoint",
        "xboxStopPulse": "stops the Core Haptics player before releasing the Mac controller",
        "xboxResumeRequested": "only the Mac host can request Accessibility and return from Fusion",
        "location": "PointerOutput asks macOS where the pointer is; the injector of Windows knows",
        "exclusive": "Windows shares every HID device, there is no seize",
        "stop": "the counters of the Mac's own session reads (HIDStats.diagnostics)",
        "summary": "the counters of the Mac's own session reads (HIDStats.diagnostics)",
        "notice": "--agent-status-dir, a development argument of the Mac app",
        "onAgentEnded": "--agent-status-dir, a development argument of the Mac app",
        "onStatusContext": "--agent-status-dir, a development argument of the Mac app",
        "log": "AudioHelper's own, the Mac's audio plug-in",
        "transport": "the lock of the bare command line and of the Mac's tests; AppWork gives the App's",
    ]
    static let onlyWindows = [
        "unitsPerPoint": "Windows counts in pixels, macOS in points",
        "readFeature": "macOS reads a feature report through the device itself",
        "usable": "which files are programs is said by their name on Windows, by a permission on macOS",
        "state": "VoiceDriver, the keyboard driver only Windows needs", "keys": "VoiceDriver, the keyboard driver only Windows needs",
        "install": "VoiceDriver, the keyboard driver only Windows needs", "restart": "VoiceDriver, the keyboard driver only Windows needs",
        "streaming": "the controller's microphone as a USB one, only Windows needs it", "trace": "the controller's microphone as a USB one, only Windows needs it",
        "failed": "the web view's own callback has the same name as one of MemoTidyRunner",
    ]
    /// Members of a shared protocol with a default, which only one system has of its own. `gap:` begins what is still missing.
    static let defaults = [
        "MicrophoneFeed.firstSoundLimit": "only Windows hands over the controller's own microphone over Bluetooth, which may take five tries, a second apart, to sound; the Mac's feeds record an input the system has already",
        "LocalListener.refused": "a pipe of Windows lets no other user in, so there is nobody to refuse",
    ]
    /// Parts a system hands over empty, `label: { }`, `{ nil }` or `[:]`: it compiles and does nothing, so it needs its reason too.
    /// `gap:` begins what is still missing.
    static let emptyOnMac = [
        "letGo": "stopping the connection ends DesktopControl, which lets go of keys and buttons",
        "show": "the menu is built when it is opened, there is nothing to keep up to date",
    ]
    static let emptyOnWindows = [
        "starting": "the session's events are subscribed to in main.swift, before anything is made",
        "unavailable": "a build in a build folder has no login item, and the menu then has no line for it",
        "reported": "audio.virtualMic and input.elevatedTargets depend on a driver and a helper that may not be installed",
    ]

    /// Fields of the parts Windows says `.absent(because:)` to: the launch questions, the audio plug-in, the menu's extra lines.
    static let absentOnWindows = ["choose", "lines", "quietRadio", "refresh", "restart", "see"]

    /// What only the Mac's package carries, and why.
    static let onlyInMacPackage = [
        "AppIcon.icns": "the program of Windows has its icon inside",
        "input-icons": "an old folder the script removes",
    ]
    /// The dictionary was in the Mac's package only: menus of Windows showed raw names (`app.….action`) on every computer without
    /// the source folder, which the programs fall back to (2026-12-27).
    func testBothPackagesCarryTheSame() throws {
        func script(_ name: String) throws -> String { try String(contentsOf: PickStructureTests.root.appendingPathComponent("scripts/" + name), encoding: .utf8) }
        let mac = Set(try Self.matches(#"\$app/Contents/Resources/([\w.@-]+)"#, try script("package-app.sh")).map { $0[1] })
        XCTAssertTrue(mac.isSuperset(of: ["locales", "reminders", "agent-skill", "ui"]), "the pattern no longer finds what is copied")
        let windows = try script("win/build-app.ps1").split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") && ($0.contains("$app") || $0.contains("$licenses")) }.joined(separator: "\n")
        XCTAssertEqual(mac.filter { !windows.contains($0) }.sorted(), Self.onlyInMacPackage.keys.sorted(),
                       "copy it in scripts/win/build-app.ps1 too, or register it here with its reason")
    }

    /// The floating windows (loadout, keyboard, marks, Snap Memo, AIDA, the guide) come to the front by one piece of code: `PageFront`
    /// says when, for both systems, and one file of each system says how (Luna, 2026-12-27: no forks).
    func testFloatingWindowsComeToTheFrontInOnePlace() throws {
        func files(_ folders: [String], with pattern: String) throws -> [String] {
            let wanted = try NSRegularExpression(pattern: pattern)
            var found: [String] = []
            for folder in folders {
                let base = PickStructureTests.root.appendingPathComponent("Sources/" + folder)
                for file in (FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []) where file.pathExtension == "swift" {
                    let text = try String(contentsOf: file, encoding: .utf8)
                    if wanted.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { found.append(file.lastPathComponent) }
                }
            }
            return found.sorted()
        }
        XCTAssertEqual(try files(Self.shared, with: #"\.(appear|rise|vanish)\(\)"#), ["PageFront.swift"], "say show() and hide()")
        XCTAssertEqual(try files(Self.windows, with: #"WS_EX_TOPMOST|HWND_TOPMOST|HWND\(bitPattern: -1\)"#), ["WindowsFront.swift"], "use WindowsFront.lift and .style")
        XCTAssertEqual(try files(Self.mac, with: #"orderFrontRegardless|\.canJoinAllSpaces|\.level\s*=\s*[.N]"#), ["OverlayLevel.swift"], "use OverlayLevel.wear and .lift")
    }

    /// Foundation's `Process` opens an empty Terminal window for every console tool a windowed program of Windows starts (gh when the
    /// guide opened, 2026-12-27).
    func testWindowsStartsProgramsWithoutAConsoleWindow() throws {
        XCTAssertEqual(try Self.matches(#"(?<![A-Za-z])Process\(\)|CreateProcessW\("#, try Self.source(Self.windows)).count, 2,
                       "use WindowsChild.start; only it and the key watch (this program again, without a window) call CreateProcess")
    }

    func testASystemGivesNothingBesideItsParts() throws {
        // A closure with a default, or an optional one.
        let seam = #"(?m)^\s*(?:package|public) (?:static )?(?:lazy )?var (\w+) ?: ?(?:\(\(.*->.*\)\?|\(?@?.*->.*= ?\{)"#
        let names = Set(try Self.matches(seam, try Self.source(Self.shared)).map { $0[1] })
        XCTAssertGreaterThan(names.count, 150, "the pattern no longer finds the closures")
        func given(_ folders: [String]) throws -> Set<String> {
            Set(try Self.matches(#"(\w+)\.(\w+)\s*=\s*\{"#, try Self.source(folders)).filter { $0[1] != "self" }.map { $0[2] }).intersection(names)
        }
        let say = "make it a part (Sources/DSApp), which the other system then has to give too, or register it here with its reason"
        XCTAssertEqual(try given(Self.mac).sorted(), Self.both.union(Self.onlyMac.keys).sorted(), say)
        XCTAssertEqual(try given(Self.windows).sorted(), Self.both.union(Self.onlyWindows.keys).sorted(), say)
    }

    func testAPartHasNoDefault() throws {
        let text = try Self.source(["DSApp"])
        let parts = try Self.matches(#"(?m)^\s*package struct (\w*Parts?|MoreLines)\b"#, text)
        XCTAssertGreaterThan(parts.count, 20, "the pattern no longer finds the parts")
        for part in parts {
            let body = Self.body(text, after: part[0])
            XCTAssertEqual(try Self.withDefaults(body), [], "\(part[1]): a part with a default is one a system can forget")
        }
        XCTAssertEqual(try Self.withDefaults("package let a: () -> Void = {}\n").count, 1)
        XCTAssertEqual(try Self.withDefaults("package var a: () -> Void\n").count, 1)
        XCTAssertEqual(try Self.withDefaults("package init(a: Int,\n b: @escaping () -> Void = {}) {\n}").count, 1)
        XCTAssertEqual(try Self.withDefaults("package let a: () -> Void\npackage init(a: @escaping () -> Void) {\nself.a = a }\npackage var b: Int { 1 }\n"), [])
    }

    func testAMissingPartSaysWhy() throws {
        for folders in [Self.mac, Self.windows] {
            let text = try Self.source(folders)
            let reasons = try Self.matches(#"\.absent\(because: ?"([^"]*)"\)"#, text)
            XCTAssertEqual(reasons.count, text.components(separatedBy: ".absent(").count - 1, "the reason is written where the part is handed over")
            for reason in reasons { XCTAssertGreaterThan(reason[1].split(separator: " ").count, 4, "not a reason: \(reason[1])") }
        }
    }

    func testAnEmptyPartIsKnown() throws {
        let fields = try Self.fields()
        func empty(_ folders: [String]) throws -> Set<String> {
            Set(try Self.matches(#"\b(\w+) ?: ?(?:\{ ?(?:\[:?\]|nil|true|false|\(\)|(?:_, ?)*_ in)? ?\}|\[:\])"#, try Self.source(folders)).map { $0[1] }).intersection(fields)
        }
        let say = "a part that does nothing: do it, make it a `Part` that is `.absent(because:)`, or register it here with its reason"
        XCTAssertEqual(try empty(Self.mac).sorted(), Self.emptyOnMac.keys.sorted(), say)
        XCTAssertEqual(try empty(Self.windows).sorted(), Self.emptyOnWindows.keys.sorted(), say)
    }

    /// Whoever has only Windows never compiles the Mac's main.swift, so what can be read there is.
    func testTheMacsGlobalsSayTheirType() throws {
        let main = try String(contentsOf: PickStructureTests.root.appendingPathComponent("Sources/ds-pad/main.swift"), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        XCTAssertEqual(try Self.matches(#"(?m)^(?:let|var) (\w+) ?="#, main).map { $0[1] }, [], "write `let name: Type = …`: without it the files that read it may not compile on a Mac")
    }

    /// Every field of a part is a label somewhere in each system's source. By its name alone: one that another part has too is
    /// not missed here, only by the compiler of that system.
    func testAPartIsNamedOnBothSystems() throws {
        for (folders, name, known) in [(Self.mac, "Mac", []), (Self.windows, "Windows", Self.absentOnWindows)] {
            let labels = Set(try Self.matches(#"\b(\w+): ?"#, try Self.source(folders)).map { $0[1] })
            XCTAssertEqual(try Self.fields().subtracting(labels).sorted(), known.sorted(), "\(name) does not hand these over, so it does not compile there")
        }
    }

    func testAProtocolIsTheSameOnBothSystems() throws {
        let text = try Self.source(Self.shared)
        var members: [String: Set<String>] = [:], defaults: [String: Set<String>] = [:]
        for item in try Self.matches(#"(?m)^(?:package |public )?protocol (\w+)"#, text) { members[item[1]] = try Self.declared(Self.body(text, after: item[0])) }
        for item in try Self.matches(#"(?m)^(?:package |public )?extension (\w+)[^{\n]*\{"#, text) {
            guard let wanted = members[item[1]] else { continue }
            defaults[item[1], default: []].formUnion(try Self.declared(Self.body(text, after: item[0])).intersection(wanted))
        }
        let sides = try [Self.mac, Self.windows].map { try Self.files($0) }
        var whole = 0, missing: [String] = [], found: [String] = []
        for (name, wanted) in members {
            // The files of each system with a type that conforms to it.
            let own = try sides.map { try $0.filter { try $0.contains(name) && !Self.matches(#"(?m)(?:class|struct|enum|extension) \w+[^{\n]*[:,&] ?(?:any )?"# + name + #"\b"#, $0).isEmpty } }
            let given = defaults[name] ?? []
            for (files, system) in zip(own, ["Mac", "Windows"]) {
                // `extension Type: Name {}`: what it asks for is with the type, wherever that is.
                guard !files.isEmpty, try files.allSatisfy({ try Self.matches(#"extension \w+: \w+ \{\}"#, $0).allSatisfy { !$0[0].contains(name) } }) else { continue }
                whole += 1
                let has = try files.reduce(into: Set<String>()) { all, file in all.formUnion(try Self.matches(#"\b(?:func|var|let) (\w+)"#, file).map { $0[1] }) }
                missing += wanted.subtracting(given).subtracting(has).map { "\(system): \(name).\($0)" }
            }
            guard !given.isEmpty, own.allSatisfy({ !$0.isEmpty }) else { continue }      // only one system has the thing at all: that is a part's question
            let has = try own.map { try $0.reduce(into: Set<String>()) { try $0.formUnion(Self.declared($1)) } }
            for one in given where has[0].contains(one) != has[1].contains(one) { found.append(name + "." + one) }
        }
        XCTAssertGreaterThan(whole, 20, "the pattern no longer finds the protocols")
        XCTAssertEqual(missing.sorted(), [], "that system does not compile until its type has it too")
        XCTAssertEqual(found.sorted(), Self.defaults.keys.sorted(), "one system has its own and the other the empty default: write it there too, or register it here with its reason")
    }

    // MARK: Reading

    /// The names of what the systems hand over, of all parts.
    private static func fields() throws -> Set<String> {
        let shared = try source(["DSApp"])
        let fields = try matches(#"(?m)^\s*package struct (\w*Parts?|MoreLines)\b"#, shared).reduce(into: Set<String>()) { all, part in
            for line in try matches(#"(?m)^\s*package let ([^\n]*)"#, body(shared, after: part[0])) {
                try all.formUnion(matches(#"(?<!_ )\b(\w+): "#, line[1]).map { $0[1] })
            }
        }
        XCTAssertGreaterThan(fields.count, 60, "the pattern no longer finds the fields of the parts")
        return fields
    }

    private static func withDefaults(_ body: String) throws -> [String] {
        try matches(#"(?m)^\s*package var [^{\n]*$"#, body).map { $0[0] }
            + matches(#"(?m)^\s*package let \w+ ?:[^=\n]*=(?!=)[^\n]*"#, body).map { $0[0] }
            + matches(#"package init\(([^{}]*?(?:\{[^{}]*\}[^{}]*?)*?)\) \{"#, body).map { $0[1] }.filter { try !matches(#"[^=!<>]=[^=>]"#, $0).isEmpty }
    }
    private static func declared(_ text: String) throws -> Set<String> {
        Set(try matches(#"(?m)^\s*(?:package |public |private\(set\) |override )*(?:static )?(?:func|var) (\w+)"#, text).map { $0[1] })
    }
    /// What is between the braces that open after `start`.
    private static func body(_ text: String, after start: String) -> String {
        guard let from = text.range(of: start) else { return "" }
        let open = start.hasSuffix("{") ? text.index(before: from.upperBound) : text[from.upperBound...].firstIndex(of: "{") ?? text.endIndex
        var depth = 0, end = open
        while end < text.endIndex {
            if text[end] == "{" { depth += 1 } else if text[end] == "}" { depth -= 1; if depth == 0 { break } }
            end = text.index(after: end)
        }
        return end < text.endIndex ? String(text[text.index(after: open)..<end]) : ""
    }
    private static func matches(_ pattern: String, _ text: String) throws -> [[String]] {
        try NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
    }
    private static func source(_ folders: [String]) throws -> String { try files(folders).joined(separator: "\n") }
    /// Without the lines that are comments.
    private static func files(_ folders: [String]) throws -> [String] {
        let root = PickStructureTests.root.appendingPathComponent("Sources")
        return try folders.flatMap { folder in
            FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        }.map { try String(contentsOf: $0, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.drop { $0 == " " }.hasPrefix("//") }.joined(separator: "\n") }
    }
}
