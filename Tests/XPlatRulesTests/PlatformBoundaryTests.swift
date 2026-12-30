import Foundation
import XCTest

/// Where system code may live.
///
/// DS Control runs on two systems from one body of shared code. Shared code names no system framework, does not branch
/// on the system, does not reach for the main queue or the system clock, and stays off the parts of Foundation that
/// behave differently on Windows. Each rule below says what it looks for and what to use instead.
///
/// What the code does today that breaks a rule is listed in `Fixtures/platform-boundary-exceptions.json` as
/// `"rule | path": count`. That list only shrinks (it is the work list of P1, and is empty when P1 is done):
/// - a new break, or a higher count, fails: follow the rule instead;
/// - a lower count, or a break that is gone, also fails until the list is lowered to match, so the gain is kept.
///
/// To rewrite the list after a migration step, run with `PLATFORM_BOUNDARY_RECORD=1`, then check that the diff of the
/// list only goes down.
///
/// This target depends on nothing, so it builds and runs on every system the package builds on.
final class PlatformBoundaryTests: XCTestCase {
    /// The repository: the nearest folder above this file that holds the package manifest and `Sources`.
    static let root: URL = {
        var folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let fm = FileManager.default
        for _ in 0..<12 {
            if fm.fileExists(atPath: folder.appendingPathComponent("Package.swift").path),
               fm.fileExists(atPath: folder.appendingPathComponent("Sources").path) { return folder }
            folder = folder.deletingLastPathComponent()
        }
        fatalError("no Package.swift with Sources above \(#filePath)")
    }()
    static let exceptionsPath = "Tests/XPlatRulesTests/Fixtures/platform-boundary-exceptions.json"

    // MARK: One file, as the rules see it

    struct Source {
        /// Comments blanked out (same length, same lines); string literals kept, because a path or a format is text
        /// inside quotes.
        let code: String
        /// Comments and the inside of string literals blanked out: the names of calls and types only. Code inside a
        /// string's `\( )` counts as the string's text here, so a call written there is not seen.
        let bare: String

        init(_ text: String) {
            let source = Array(text.utf8), n = source.count
            var code = source, bare = source
            let slash = UInt8(ascii: "/"), star = UInt8(ascii: "*"), quote = UInt8(ascii: "\""), hash = UInt8(ascii: "#")
            let backslash = UInt8(ascii: "\\"), newline = UInt8(ascii: "\n"), space = UInt8(ascii: " ")
            func at(_ index: Int) -> UInt8 { index < n ? source[index] : 0 }
            func blank(_ index: Int) { if index < n, source[index] != newline { code[index] = space; bare[index] = space } }
            var i = 0
            while i < n {
                let c = source[i]
                if c == slash, at(i + 1) == slash {
                    while i < n, source[i] != newline { blank(i); i += 1 }
                } else if c == slash, at(i + 1) == star {
                    // Block comments nest in Swift.
                    var depth = 0
                    repeat {
                        if source[i] == slash, at(i + 1) == star { depth += 1; blank(i); blank(i + 1); i += 2 }
                        else if source[i] == star, at(i + 1) == slash { depth -= 1; blank(i); blank(i + 1); i += 2 }
                        else { blank(i); i += 1 }
                    } while depth > 0 && i < n
                } else if c == quote || c == hash {
                    // "…", """…""", #"…"# and #"""…"""#. `#if` and `#filePath` are not strings.
                    var j = i, hashes = 0
                    while at(j) == hash { hashes += 1; j += 1 }
                    guard at(j) == quote else { i += 1; continue }
                    let lines = at(j + 1) == quote && at(j + 2) == quote
                    j += lines ? 3 : 1
                    let start = j
                    var end = n, after = n
                    while j < n {
                        if source[j] == backslash, hashes == 0 { j += 2; continue }
                        // A one-line string left open ends at the line break.
                        if !lines, source[j] == newline { end = j; after = j; break }
                        if source[j] == quote, !lines || (at(j + 1) == quote && at(j + 2) == quote) {
                            let close = j + (lines ? 3 : 1)
                            var matched = 0
                            while matched < hashes, at(close + matched) == hash { matched += 1 }
                            if matched == hashes { end = j; after = close + hashes; break }
                        }
                        j += 1
                    }
                    for k in start..<min(end, n) where source[k] != newline { bare[k] = space }
                    i = after
                } else {
                    i += 1
                }
            }
            self.code = String(decoding: code, as: UTF8.self)
            self.bare = String(decoding: bare, as: UTF8.self)
        }
    }

    struct Rule {
        let name: String
        /// Why, and what to use instead; shown when the rule fails.
        let fix: String
        let covers: (String) -> Bool
        /// Count of breaks in one file; the second argument is the file's path from the repository's root.
        let breaks: (Source, String) -> Int
    }

    static func count(_ pattern: String) -> (String) -> Int {
        let regex = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        return { text in regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) }
    }

    // MARK: Which files

    /// Code written for one system on purpose. A program that is decided to stay on one system is added here with the
    /// reason, the way the platform modules are.
    static let oneSystemOnly: [String: String] = [
        "Sources/PlatformXboxMac/": "Apple GameController and Core Audio adapter for Xbox on macOS",
        "Sources/XboxDesk/": "the Xbox panel hosted inside the macOS app using AppKit and WebKit",
        "Sources/ds-pad/XboxIntegration.swift": "connects the macOS delegate to the Xbox WebKit session and local launch diagnostics",
        "Sources/PlatformMac/": "the macOS implementation of the platform interfaces",
        "Sources/PlatformWindows/": "the Windows implementation of the platform interfaces",
        // XP-103: PlatformHost, one module name with one folder for each system (Package.swift picks the folder).
        "Sources/PlatformHostMac/": "PlatformHost on macOS: the macOS platform under the name shared targets import",
        "Sources/PlatformHostWindows/": "PlatformHost elsewhere: the Windows platform under the name shared targets import",
        "Sources/ds-control-windows/": "the App's composition root on Windows (design.md §1); ds-pad is the one on macOS",
        "Sources/WindowsDesk/": "the runtime put onto Windows, for ds-control-windows",
        "Sources/ds-control-coils/": "the macOS program that plays the USB voice coils apart from the app (AirPods, see its main.swift)",
        "Sources/ds-control-audiod/": "the macOS root helper for the Bluetooth audio plug-in (design.md §1: built on macOS only)",
    ]
    /// Everything else under `Sources` is shared, or will be: what is not there yet is on the exceptions list.
    static func shared(_ path: String) -> Bool {
        path.hasPrefix("Sources/") && path.hasSuffix(".swift") && !oneSystemOnly.keys.contains { path.hasPrefix($0) }
    }

    // MARK: Patterns

    /// What shared code may import: Foundation, Dispatch and the package's shared modules. A new shared module is added
    /// here when it is made (and to scripts/xplat/portable-targets.json once it builds and passes on Windows).
    static let portableModules: Set<String> = [
        "XboxCore",
        "Foundation", "Dispatch",
        "DSBase", "PAL", "PALTesting", "DSProtocol", "DSRuntime", "DSConfig",
        "VoiceCoil", "AHAPConversion", "PadCodec", "COpus", "WebWire", "PadAudioShared", "AudioHelperCore",
        "HandoffProtocol", // XP-115
        "PickCore", // XP-113
        "DSAudio", // XP-110
        "DSApp", // ONE-APP
        "DSTesting", // ONE-DEV: what the tests put the shared targets on
        // XP-103: built on every system under this name, from the folder of the system being built (Package.swift). It
        // is how a shared target that no composition root hands a platform reaches its system's: DSConfig's audio
        // decoder, dsctl's local socket.
        "PlatformHost",
    ]
    /// Sources/DSBase is where the calls into the system that every part needs are kept (files, locks; design.md §1).
    /// On macOS Foundation brings POSIX with it. On Windows the same calls need the system's module named, so DSBase
    /// alone may import it. The other way round for CoreGraphics: on Windows Foundation has the whole of CGPoint, CGSize
    /// and CGRect, on macOS their conformances are in CoreGraphics; DSBase/Geometry.swift passes on those three types.
    static let baseModule = "Sources/DSBase/"
    static let systemInterfaces: Set<String> = ["WinSDK", "CoreGraphics"]
    static let importLine = try! NSRegularExpression(
        pattern: #"^[ \t]*(?:@\w+(?:\([^)\n]*\))?[ \t]+)*import[ \t]+(?:(?:struct|class|enum|protocol|func|var|let|typealias)[ \t]+)?(\w+)"#,
        options: [.anchorsMatchLines])
    static func imports(_ text: String) -> [String] {
        importLine.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    static let systemBranch = #"^[ \t]*#(?:if|elseif)\b[^\n]*\b(?:os|canImport|targetEnvironment)\("#
    /// The main queue, timers and run loops, and every way of reading the system's clock.
    static let mainThreadAndClock = [
        #"\bDispatchQueue\.main\b"#, #"\bTimer\.scheduledTimer\b"#, #"\bTimer\("#, #"\bRunLoop\.(?:main|current)\b"#, #"\bCFRunLoop\w*"#,
        #"\bDispatchSource\.makeTimerSource\b"#, #"\bCACurrentMediaTime\("#, #"\bmach_absolute_time\("#, #"\bCFAbsoluteTimeGetCurrent\("#,
        #"\bDispatchTime\.now\("#, #"\bsystemUptime\b"#, #"\bDate\(\)"#, #"\bDate\.now\b"#, #"\bContinuousClock\b"#, #"\bSuspendingClock\b"#,
    ].joined(separator: "|")
    /// Names (looked for outside string literals). Each was measured to differ between the two systems.
    static let unsafeNames = [
        #"\bNSClassFromString\("#,                                                             // 1: no short Objective-C class names
        #"\bCF[A-Z][A-Za-z0-9]+\b"#,                                                           // 3: no CoreFoundation
        #"\bposixPermissions\b"#,                                                              // 4: only the read-only bit is kept
        #"\bcreateSymbolicLink\b"#,                                                            // 5: needs a privilege
        #"\bO_[A-Z]{4,}\b"#, #"\bS_I[A-Z]{3,}\b"#,                                             // 6: POSIX, which Foundation re-exports on macOS only
        #"\b(?:lstat|fstat|getuid|geteuid|getpid|fcntl|ioctl|flock|umask|dup2|posix_spawn\w*|sigaction|usleep|nanosleep|mmap|munmap|shm_open|shm_unlink|mkfifo|getpwuid|sysctl\w*|mach_\w+|pthread_\w+)\("#,
        #"\bexpandingTildeInPath\b"#, #"\babbreviatingWithTildeInPath\b"#, #"\bNSHomeDirectory\("#, #"\bcurrentDirectoryPath\b"#,   // 7: mixed separators
        #"as NSString\)\.\w*[Pp]ath\w*"#,                                                      // 8: NSString path calls stop in the wrong place at a root
        #"\bLocale\.(?:preferredLanguages|current)\b"#,                                        // 14: not the user's list
    ].joined(separator: "|")
    /// Text inside quotes: a path judged by how it starts, a folder of macOS written out, `%ld` (32 bits on Windows; row 9).
    static let unsafeLiterals = [
        #"hasPrefix\("[/~]"#,
        #""(?:~|/(?:usr|bin|sbin|Library|System|Applications|tmp|private|Users|var|etc|opt|dev))/"#,
        #"%l[duxi]"#,
    ].joined(separator: "|")

    // MARK: Rules

    static let rules: [Rule] = {
        let branch = count(systemBranch), thread = count(mainThreadAndClock), names = count(unsafeNames), literals = count(unsafeLiterals)
        return [
            Rule(name: "platform-import",
                 fix: "Shared code imports Foundation, Dispatch and the package's shared modules only. What needs a system framework goes behind a PAL protocol, and its macOS half into Sources/PlatformMac (design.md §1, §3).",
                 covers: shared,
                 breaks: { source, path in
                     imports(source.bare).filter { !portableModules.contains($0) && !(path.hasPrefix(baseModule) && systemInterfaces.contains($0)) }.count
                 }),
            Rule(name: "os-branch",
                 fix: "No #if os(...), #if canImport(...) or #if targetEnvironment(...) in shared code: a difference between the systems is a PAL protocol with one implementation each. Only Sources/DSBase and the platform modules branch on the system (design.md §1).",
                 covers: { shared($0) && !$0.hasPrefix(baseModule) },
                 breaks: { source, _ in branch(source.bare) }),
            Rule(name: "engine-thread",
                 fix: "The runtime's state belongs to the engine executor (design.md §2): post and schedule through EngineLoop and read the time from EngineClock, not the main queue, Timer, RunLoop or the system's clock. Both interfaces arrive with XP-106.",
                 covers: shared,
                 breaks: { source, _ in thread(source.bare) }),
            Rule(name: "foundation-unsafe",
                 fix: "Foundation differs between macOS and Windows here. Paths, the home folder and private files go through DSBase (Paths and its file calls, XP-103); the user's languages come from the platform; numbers are formatted by interpolation, not %ld.",
                 covers: { shared($0) && !$0.hasPrefix(baseModule) },
                 breaks: { source, _ in names(source.bare) + literals(source.code) }),
        ]
    }()

    // MARK: Test

    static func scan() throws -> [String: Int] {
        var found: [String: Int] = [:]
        let sources = root.appendingPathComponent("Sources")
        for sub in (FileManager.default.subpaths(atPath: sources.path) ?? []).sorted() {
            let path = "Sources/" + sub.replacingOccurrences(of: "\\", with: "/")
            let applicable = rules.filter { $0.covers(path) }
            guard !applicable.isEmpty else { continue }
            let source = Source(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8))
            for rule in applicable {
                let n = rule.breaks(source, path)
                if n > 0 { found[rule.name + " | " + path] = n }
            }
        }
        return found
    }

    func testPlatformBoundaryOnlyImproves() throws {
        let found = try Self.scan()
        let url = Self.root.appendingPathComponent(Self.exceptionsPath)
        if ProcessInfo.processInfo.environment["PLATFORM_BOUNDARY_RECORD"] == "1" {
            let data = try JSONSerialization.data(withJSONObject: found, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try (String(decoding: data, as: UTF8.self) + "\n").write(to: url, atomically: true, encoding: .utf8)
            return
        }
        let listed = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Int]
        let fixes = Dictionary(uniqueKeysWithValues: Self.rules.map { ($0.name, $0.fix) })
        for (key, n) in found.sorted(by: { $0.key < $1.key }) {
            let rule = String(key.split(separator: "|")[0]).trimmingCharacters(in: .whitespaces)
            let allowed = listed[key] ?? 0
            XCTAssertLessThanOrEqual(n, allowed, "\(key): \(n) break(s), \(allowed) known. \(fixes[rule] ?? "")")
        }
        for (key, allowed) in listed.sorted(by: { $0.key < $1.key }) {
            let n = found[key] ?? 0
            XCTAssertFalse(n < allowed, "\(key): now \(n), list says \(allowed). Lower the list (it only shrinks): PLATFORM_BOUNDARY_RECORD=1 swift test --filter PlatformBoundaryTests")
        }
    }

    /// The rules catch what they say: each pattern finds a known sample, so a broken regex cannot pass silently.
    func testRulesFindTheirSamples() {
        let rule = { (name: String) in Self.rules.first { $0.name == name }! }
        let breaks = { (name: String, text: String) in rule(name).breaks(Source(text), "Sources/DSConfig/Sample.swift") }
        for sample in ["import AppKit", "    import CoreGraphics", "@preconcurrency import AVFoundation", "@testable import IOKit",
                       "import struct Darwin.stat", "import WinSDK", "import CryptoKit", "import os"] {
            XCTAssertEqual(breaks("platform-import", sample), 1, sample)
        }
        for sample in ["#if os(macOS)", "  #elseif os(Windows)", "#if canImport(AppKit)", "#if !os(Windows) && DEBUG", "#if targetEnvironment(simulator)"] {
            XCTAssertEqual(breaks("os-branch", sample), 1, sample)
        }
        for sample in ["DispatchQueue.main.async { tick() }", "Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in }",
                       "let timer = Timer(timeInterval: 1, repeats: false) { _ in }", "RunLoop.main.add(timer, forMode: .common)",
                       "CFRunLoopGetMain()", "DispatchSource.makeTimerSource(queue: queue)", "let now = CACurrentMediaTime()",
                       "mach_absolute_time()", "CFAbsoluteTimeGetCurrent()", "DispatchTime.now() + 1", "ProcessInfo.processInfo.systemUptime",
                       "let started = Date()", "Date.now", "ContinuousClock().now"] {
            XCTAssertGreaterThan(breaks("engine-thread", sample), 0, sample)
        }
        for sample in [#"NSClassFromString("XCTestCase")"#, "CFGetTypeID(value) == CFBooleanGetTypeID()", "[.posixPermissions: 0o600]",
                       "try fm.createSymbolicLink(at: a, withDestinationURL: b)", "open(path, O_RDONLY | O_NOFOLLOW)", "(info.st_mode & S_IFMT) == S_IFREG",
                       "lstat(path, &info)", "getuid()", #"("~/x" as NSString).expandingTildeInPath"#, "NSHomeDirectory()",
                       "FileManager.default.currentDirectoryPath", "(path as NSString).deletingLastPathComponent", "(name as NSString).pathExtension",
                       "Locale.preferredLanguages.first", "Locale.current", #"path.hasPrefix("/")"#, #"path.hasPrefix("~")"#,
                       #"let tool = "/usr/bin/osascript""#, #"URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL")"#, #""~/Library/Logs""#,
                       #"String(format: "%ld", count)"#] {
            XCTAssertGreaterThan(breaks("foundation-unsafe", sample), 0, sample)
        }

        // What the rules allow stays allowed.
        for sample in ["import Foundation", "import Dispatch", "import DSConfig", "@testable import DSBase", "import VoiceCoil",
                       "let important = true", "// import AppKit", #"let line = "import AppKit""#] {
            XCTAssertEqual(breaks("platform-import", sample), 0, sample)
        }
        for sample in ["#if DEBUG", "#if swift(>=6.0)", "// #if os(macOS)", ##"let text = "#if os(macOS)""##, "#if arch(arm64)"] {
            XCTAssertEqual(breaks("os-branch", sample), 0, sample)
        }
        for sample in ["DispatchQueue(label: \"work\").async { }", "let date = Date(timeIntervalSince1970: 0)", "struct Timeline { var timer: Int }",
                       "loop.schedule(after: 0.2) { }", "// DispatchQueue.main is not for shared code", "let updated = record.date"] {
            XCTAssertEqual(breaks("engine-thread", sample), 0, sample)
        }
        for sample in ["url.deletingLastPathComponent()", "url.appendingPathComponent(name)", "let path = url.path", #"key.hasPrefix("app.")"#,
                       #"let route = "/state/keys""#, #"String(format: "%02x %d %.1f", byte, count, ratio)"#, #"let key = "CFBundleShortVersionString""#,
                       "let config = CFG.shared", "JSONSerialization.data(withJSONObject: value)", "try data.write(to: url, options: .atomic)",
                       "// lstat(path, &info)", "file.close()", "stream.read(into: &buffer)"] {
            XCTAssertEqual(breaks("foundation-unsafe", sample), 0, sample)
        }
    }

    /// Comments are not code, strings are not names, and neither hides what follows it.
    func testSourceBlanksCommentsAndStrings() {
        let text = [
            "let a = 1 // import AppKit",
            "/* outer /* inner */ still a comment: DispatchQueue.main */ let b = Date()",
            #"let url = "https://example.com/a//b" + NSHomeDirectory()"#,
            ##"let raw = #"a "quoted" \ part"# ; let c = getuid()"##,
            "let many = \"\"\"",
            "  import Carbon",
            "  \"\"\" ; let d = CFRunLoopGetMain()",
            #"let open = "never closed"#,
            "let e = lstat(path, &info)",
        ].joined(separator: "\n")
        let source = Source(text)
        XCTAssertEqual(source.code.count, text.count)
        XCTAssertEqual(source.bare.split(separator: "\n", omittingEmptySubsequences: false).count, 9)
        XCTAssertFalse(source.code.contains("import AppKit"))
        XCTAssertFalse(source.code.contains("DispatchQueue.main"))
        XCTAssertTrue(source.code.contains("https://example.com/a//b"), "a // inside a string is not a comment")
        XCTAssertFalse(source.bare.contains("example.com"))
        XCTAssertFalse(source.bare.contains("import Carbon"), "the inside of a multi-line string is text")
        XCTAssertFalse(source.bare.contains("quoted"))
        for name in ["Date()", "NSHomeDirectory()", "getuid()", "CFRunLoopGetMain()", "lstat(path, &info)"] {
            XCTAssertTrue(source.bare.contains(name), "\(name) comes after a comment or a string and is still code")
        }
        XCTAssertEqual(Self.imports(source.bare), [])
    }

    /// The file sets are what the rules say: shared code is everything under Sources but the code for one system.
    func testWhichFilesAreShared() {
        XCTAssertTrue(Self.shared("Sources/ds-pad/main.swift"))
        XCTAssertTrue(Self.shared("Sources/DSConfig/Configuration.swift"))
        XCTAssertTrue(Self.shared("Sources/DSBase/Paths.swift"))
        XCTAssertFalse(Self.shared("Sources/PlatformMac/MacHID.swift"))
        XCTAssertFalse(Self.shared("Sources/PlatformWindows/WinHID.swift"))
        XCTAssertFalse(Self.shared("Sources/ds-control-audiod/main.swift"))
        XCTAssertFalse(Self.shared("Sources/CWinShim/shim.c"))
        XCTAssertFalse(Self.shared("Tests/DSConfigTests/ConfigurationTests.swift"))
        let branch = Self.rules.first { $0.name == "os-branch" }!
        XCTAssertFalse(branch.covers("Sources/DSBase/Files.swift"), "DSBase is where the two systems' file calls meet")
        XCTAssertTrue(branch.covers("Sources/DSConfig/Configuration.swift"))
        // The base module holds the calls the rest may not make: the POSIX names and, on Windows, the system's module.
        let unsafe = Self.rules.first { $0.name == "foundation-unsafe" }!, imports = Self.rules.first { $0.name == "platform-import" }!
        XCTAssertFalse(unsafe.covers("Sources/DSBase/FilesPOSIX.swift"))
        XCTAssertTrue(unsafe.covers("Sources/DSConfig/Assets.swift"))
        XCTAssertTrue(imports.covers("Sources/DSBase/FilesWindows.swift"), "the base module's imports are still looked at")
        XCTAssertEqual(imports.breaks(Source("import Foundation\nimport WinSDK"), "Sources/DSBase/FilesWindows.swift"), 0)
        XCTAssertEqual(imports.breaks(Source("import WinSDK\nimport AppKit\nimport CryptoKit"), "Sources/DSBase/FilesWindows.swift"), 2)
        XCTAssertEqual(imports.breaks(Source("import WinSDK"), "Sources/DSRuntime/Engine.swift"), 1)
        XCTAssertEqual(Self.rules.map(\.name), ["platform-import", "os-branch", "engine-thread", "foundation-unsafe"])
    }
}
