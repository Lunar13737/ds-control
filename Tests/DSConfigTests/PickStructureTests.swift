import Foundation
import XCTest

/// Structure rules for the `pick` business module.
///
/// Each rule names the files it covers and a pattern those files must not contain (or a fact that must hold). What the
/// code does today that breaks a rule is listed in `Fixtures/pick-structure-exceptions.json` as `"rule | path": count`.
/// That list only shrinks:
/// - a new break, or a higher count, fails: follow the rule instead;
/// - a lower count, or a break that is gone, also fails until the list is lowered to match, so the gain is kept.
///
/// To rewrite the list after a migration step, run with `PICK_STRUCTURE_RECORD=1`, then check that the diff of the
/// list only goes down.
final class PickStructureTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let exceptionsPath = "Tests/DSConfigTests/Fixtures/pick-structure-exceptions.json"

    struct Rule {
        let name: String
        /// Why, and what to do instead; shown when the rule fails.
        let fix: String
        let covers: (String) -> Bool
        /// Count of breaks in one file's text.
        let breaks: (String) -> Int
    }

    // MARK: Which files

    /// XP-113: PickCore holds the shared part (the reader, its results, the direction rules), in the same layout.
    static let agentInterface = ["Sources/DSConfig/AgentInterface/", "Sources/ds-pad/AgentInterface/", "Sources/PickCore/AgentInterface/"]
    /// Pick files not yet moved into `AgentInterface/`. Every file listed must exist (`testLegacyFilesExist`): a moved
    /// file is taken off this list, so the list cannot hide a gap.
    static let legacyPickFiles: Set<String> = []
    static let extensionPickFiles: Set<String> = [
        "browser-extension/content_scripts/ds_gamepad.js", "browser-extension/background_scripts/ds_bridge.js",
        "browser-extension/content_scripts/ds_page_hook.js",
    ]

    static func isPickSwift(_ path: String) -> Bool {
        path.hasSuffix(".swift") && (legacyPickFiles.contains(path) || agentInterface.contains { path.hasPrefix($0) })
    }
    static func isPickJS(_ path: String) -> Bool {
        extensionPickFiles.contains(path) || (path.hasPrefix("browser-extension/") && path.contains("/ds_pick_"))
    }
    static func under(_ path: String, _ folders: [String]) -> Bool {
        agentInterface.contains { base in folders.contains { path.hasPrefix(base + $0) } }
    }

    static func count(_ pattern: String, options: NSRegularExpression.Options = []) -> (String) -> Int {
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        return { text in regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) }
    }

    // MARK: Patterns

    /// Any use of a system API the Agent reaches the Mac through.
    static let systemAPI = #"\bNSWorkspace\.shared\b|\bCGEvent\b|\bAXUIElement\w*|\bAXObserver\w*|\bNSPasteboard\b|\bactivate\((options|from):|\bweb(Bridge\??)?\.request\("#
    /// The live adapters (and their entry points) only wiring/ may choose.
    static let liveAdapters = #"\b(LiveAX|LiveWebBridge|PickLive|PickInput|liveActivateProcess)\b"#

    // MARK: Rules

    static let rules: [Rule] = [
        Rule(name: "system-api-outside-adapters",
             fix: "Only state/adapters/ talks to the system (AX, CGEvent, NSWorkspace, NSPasteboard, app activation, the browser extension).",
             covers: { isPickSwift($0) && !under($0, ["state/adapters/"]) },
             breaks: count(systemAPI)),
        Rule(name: "perform-outside-run",
             fix: "Every Agent action goes through state/PickRun.swift (check → announce → perform → read back); call the adapter's perform functions and the injected action closures only there.",
             covers: { isPickSwift($0) && !$0.hasSuffix("/state/PickRun.swift") && !under($0, ["state/adapters/"]) },
             breaks: count(#"\.(performAction|enterText|sendClick|sendText)\(|"(hints\.activate|element\.input|page\.scroll)"|\bPickInput\.(click|scroll)\(|\b(nativeScroll|realClick|activateApp|webScrollStep)\s*\("#)),
        Rule(name: "live-adapter-outside-wiring",
             fix: "Only wiring/ picks the live adapters and injects them (AX source, page bridge, real input, activation, presence windows); everything else gets them through the service's injected properties.",
             covers: { isPickSwift($0) && !under($0, ["state/adapters/", "wiring/"]) },
             breaks: count(liveAdapters)),
        Rule(name: "pure-layer-reaches-state",
             fix: "registry/, contracts/, vocabulary/, domain/ and describer/ are data and pure functions; they must not name state, checker or adapter types.",
             covers: { under($0, ["registry/", "contracts/", "vocabulary/", "domain/", "describer/"]) },
             breaks: count(#"\b(AgentPickService|PickSession|PickRun|PickPreflight|PickSnapshotStore|PickTarget|AXSource|AXReader|WebBridge|LiveWebBridge|ToolService)\b"#)),
        Rule(name: "checker-reaches-adapters",
             fix: "The checker reads the candidate snapshot and rules only; it never calls an adapter.",
             covers: { under($0, ["checker/"]) },
             breaks: count(#"\b(AXSource|AXReader|WebBridge|LiveWebBridge|RealInput|PickInput)\b"#)),
        Rule(name: "checker-not-pure",
             fix: "checker/ holds free pure functions or value types that take values: no `extension AgentPickService`, no class, no reach into the service's adapters or session (`axSource`, `webBridge`, `active`).",
             covers: { under($0, ["checker/"]) },
             breaks: count(#"\bextension\s+AgentPickService\b|\bclass\s+\w+|\b(axSource|webBridge|overlay)\b|\bactive\s*=[^=]|\bself\.(active|cached|queued)\b"#)),
        Rule(name: "library-specific-selector",
             fix: "No code for one site or component library: use W3C / WAI-ARIA / CSSOM only (work.md hard rule).",
             covers: { isPickJS($0) || isPickSwift($0) },
             breaks: count(#"data-state|data-radix|radix|shadcn|feishu|lark"#, options: [.caseInsensitive])),
        Rule(name: "silent-catch",
             fix: "No silent fallback: an empty catch must report what failed (reply `Fallback used:` / error), or be removed.",
             covers: { isPickJS($0) },
             breaks: count(#"catch\s*(\(\s*\w*\s*\))?\s*\{\s*\}|\.catch\(\s*\(\s*\w*\s*\)\s*=>\s*\{\s*\}\s*\)"#)),
        Rule(name: "page-synthesized-click",
             fix: "D1: web clicks are real input from the App (CGEvent) after a single actionability check; the page does not synthesize pointer or mouse events.",
             covers: { isPickJS($0) },
             breaks: count(#"\b(PointerEvent|MouseEvent)\b"#)),
        Rule(name: "read-not-split",
             fix: "Reading lives in content_scripts/ds_pick_read.js and never scrolls, focuses, dispatches events or writes attributes or values.",
             covers: { $0 == "browser-extension/content_scripts/ds_gamepad.js" },
             breaks: { _ in FileManager.default.fileExists(atPath: root.appendingPathComponent("browser-extension/content_scripts/ds_pick_read.js").path) ? 0 : 1 }),
        Rule(name: "read-mutates",
             fix: "Reading never changes the page: no scrollBy/scrollTo/scrollIntoView, focus(), dispatchEvent, setAttribute or value writes.",
             covers: { $0.hasSuffix("/ds_pick_read.js") },
             breaks: count(#"\.(scrollBy|scrollTo|scrollIntoView|focus|dispatchEvent|setAttribute|removeAttribute)\(|\.(value|textContent|scrollTop|scrollLeft)\s*=[^=]"#)),
        Rule(name: "pick-file-outside-agent-interface",
             fix: "Pick code lives in AgentInterface/<architecture module>/; move the file and lower this count.",
             covers: { legacyPickFiles.contains($0) },
             breaks: { _ in 1 }),
        Rule(name: "cli-module-outside-agent-interface",
             fix: "Other dsctl business modules are migrated after PICK-EGO; listed here so the list shows what is left.",
             covers: { $0.hasPrefix("Sources/DSConfig/") && !$0.contains("/AgentInterface/") && !legacyPickFiles.contains($0)
                 && ($0.hasPrefix("Sources/DSConfig/CLI") || $0.hasPrefix("Sources/DSConfig/Tool")) && $0.hasSuffix(".swift") },
             breaks: { _ in 1 }),
    ]

    // MARK: Test

    static func scan() throws -> [String: Int] {
        var found: [String: Int] = [:]
        let fm = FileManager.default
        for folder in ["Sources/DSConfig", "Sources/dsctl", "Sources/ds-pad", "Sources/PickCore", "browser-extension"] {
            for sub in fm.subpaths(atPath: root.appendingPathComponent(folder).path) ?? [] {
                let path = folder + "/" + sub
                guard path.hasSuffix(".swift") || path.hasSuffix(".js") else { continue }
                let applicable = rules.filter { $0.covers(path) }
                guard !applicable.isEmpty else { continue }
                let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
                for rule in applicable {
                    let n = rule.breaks(text)
                    if n > 0 { found[rule.name + " | " + path] = n }
                }
            }
        }
        return found
    }

    func testPickStructureOnlyImproves() throws {
        let found = try Self.scan()
        let url = Self.root.appendingPathComponent(Self.exceptionsPath)
        if ProcessInfo.processInfo.environment["PICK_STRUCTURE_RECORD"] == "1" {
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
            XCTAssertFalse(n < allowed, "\(key): now \(n), list says \(allowed). Lower the list (it only shrinks): PICK_STRUCTURE_RECORD=1 swift test --filter PickStructureTests")
        }
    }

    /// The rules catch what they say: each pattern finds a known sample (so a broken regex cannot pass silently).
    func testRulesFindTheirSamples() {
        let samples: [String: String] = [
            "system-api-outside-adapters": "let e = AXUIElementCreateApplication(pid)",
            "perform-outside-run": "source.performAction(id, \"AXPress\")",
            "pure-layer-reaches-state": "let s: AgentPickService",
            "checker-reaches-adapters": "let a: AXSource",
            "checker-not-pure": "extension AgentPickService { func check() { axSource?.performAction(id, \"AXPress\") } }",
            "live-adapter-outside-wiring": "var nativeScroll = PickInput.liveScroll",
            "library-specific-selector": "el.closest('[data-radix-popper-content-wrapper]')",
            "silent-catch": "try { x() } catch (e) {}",
            "page-synthesized-click": "el.dispatchEvent(new PointerEvent('pointerdown', o))",
            "read-mutates": "el.scrollBy(0, 1)",
        ]
        for rule in Self.rules where samples[rule.name] != nil {
            XCTAssertGreaterThan(rule.breaks(samples[rule.name]!), 0, rule.name)
        }
        // Each pattern a rule names, one sample apiece.
        let rule = { (name: String) in Self.rules.first { $0.name == name }! }
        for sample in ["NSWorkspace.shared.frontmostApplication", "NSWorkspace.shared.runningApplications", "CGEvent(source: nil)",
                       "CGEvent.post(tap: .cghidEventTap)", "AXObserverCreate(pid, cb, &o)", "NSPasteboard.general.string(forType: .string)",
                       "app.activate(options: [])", "app.activate(from: other, options: [])", "AXUIElementCopyAttributeValue(e, a, &v)"] {
            XCTAssertGreaterThan(rule("system-api-outside-adapters").breaks(sample), 0, sample)
        }
        for sample in ["nativeScroll(0, -120, point)", "realClick(point)", "activateApp(pid)", "webScrollStep(snapshot, 0, 1) { _ in }"] {
            XCTAssertGreaterThan(rule("perform-outside-run").breaks(sample), 0, sample)
        }
        for sample in ["axSource = PickLive.source()", "LiveWebBridge(link: l)", "PickInput.postedJustNow(type)", "liveActivateProcess(p, pid)"] {
            XCTAssertGreaterThan(rule("live-adapter-outside-wiring").breaks(sample), 0, sample)
        }
        for sample in ["extension AgentPickService {", "final class Checker {", "webBridge?.act(x)", "active = nil", "self.cached"] {
            XCTAssertGreaterThan(rule("checker-not-pure").breaks(sample), 0, sample)
        }
        // What the rules allow stays allowed.
        XCTAssertEqual(rule("checker-not-pure").breaks("enum PickPreflight { static func check(_ s: Snapshot) -> Bool { s.active == nil } }"), 0)
        XCTAssertEqual(rule("system-api-outside-adapters").breaks("let activated = true; state.activate()"), 0)
        XCTAssertTrue(rule("live-adapter-outside-wiring").covers("Sources/PickCore/AgentInterface/state/PickRun.swift"))
        XCTAssertFalse(rule("live-adapter-outside-wiring").covers("Sources/ds-pad/AgentInterface/wiring/PickWiring.swift"))
        XCTAssertFalse(rule("live-adapter-outside-wiring").covers("Sources/ds-pad/AgentInterface/state/adapters/input/PickInput.swift"))
    }

    /// A legacy file on the list that no longer exists would let its rule pass for nothing: the list must be lowered.
    func testLegacyFilesExist() {
        for path in Self.legacyPickFiles.sorted() {
            XCTAssertTrue(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(path).path),
                          "\(path) is listed in legacyPickFiles but is gone: take it off the list")
        }
        for path in Self.extensionPickFiles.sorted() {
            XCTAssertTrue(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(path).path),
                          "\(path) is listed in extensionPickFiles but is gone: take it off the list")
        }
    }
}
