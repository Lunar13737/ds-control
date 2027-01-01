// Localization.swift — UNIFY: every user-visible string comes from `locales/<language>.json` by key, the same
// files the page reads (ui/src/i18n). The language follows the system; a missing key falls back to Chinese, then
// to the key itself. Logs, command-line usage and developer diagnostics are not in the dictionary (docs/ui-rules.md).
import DSBase
import Foundation

package enum L10n {
    private static let xbox = Lock(initialState: false)
    package static var xboxLayout: Bool {
        get { xbox.withLock { $0 } }
        set { xbox.withLock { $0 = newValue } }
    }
    package static let sourceLanguage = "zh-Hans"

    package struct Tables {
        package var language: String
        package var current: [String: String]
        package var source: [String: String]
        /// XP-118: the system the words are for (`mac`, `win`); `key@mac` / `key@win` win over `key`.
        package var variant: String

        /// `{name}` filled from `values`; with a numeric `count`, `key#one` / `key#other` first. XP-118: in each
        /// language, `key@<system>` (and its `#form`) before `key`; the same rule as the page's `t()`.
        package func text(_ key: String, _ values: [String: Any] = [:]) -> String {
            let variantKey = "xbox.copy." + key
            let lookup = L10n.xboxLayout && source[variantKey] != nil ? variantKey : key
            let found = L10n.resolve(lookup, count: values["count"] as? Int, language: language, variant: variant, in: [current, source]) ?? key
            guard !values.isEmpty, found.contains("{") else { return found }
            return values.reduce(found) { $0.replacingOccurrences(of: "{\($1.key)}", with: "\($1.value)") }
        }
        package init(language: String, current: [String: String], source: [String: String], variant: String = KeyCatalog.System.current.rawValue) {
            self.language = language; self.current = current; self.source = source; self.variant = variant
        }
    }

    /// The app's bundled `Resources/locales`; from a source checkout (`swift run`, `swift test`) the repository's.
    package static let directory: URL = {
        if let bundled = AppBundle.resources()?.appendingPathComponent("locales"),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("\(sourceLanguage).json").path) { return bundled }
        return AppBundle.sourceFolder("locales")
    }()

    package static func available(in directory: URL = directory) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }
    package static func table(_ language: String, in directory: URL = directory) -> [String: String] {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("\(language).json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return object
    }
    /// The first preferred language that has a file: exact tag, then its base (`en-US` → `en`, `zh-CN` → `zh-Hans`).
    package static func pick(_ preferred: [String], available: [String]) -> String {
        for tag in preferred {
            if available.contains(tag) { return tag }
            let base = tag.split(separator: "-").first.map(String.init) ?? tag
            if let match = available.first(where: { $0 == base }) ?? available.first(where: { $0.split(separator: "-").first.map(String.init) == base }) { return match }
        }
        return sourceLanguage
    }
    /// XP-118: the systems a key may have its own words for: `key@mac`, `key@win` (contracts/bridge.json's variants).
    package static let variants = KeyCatalog.System.allCases.map(\.rawValue)
    /// The first of `key@variant#form`, `key@variant`, `key#form`, `key` in each table in turn.
    package static func resolve(_ key: String, count: Int?, language: String, variant: String, in tables: [[String: String]]) -> String? {
        let form = count.map { "#\(plural($0, language: language))" }
        let names = [form.map { "\(key)@\(variant)\($0)" }, "\(key)@\(variant)", form.map { key + $0 }, key].compactMap { $0 }
        for table in tables { for name in names { if let text = table[name] { return text } } }
        return nil
    }
    /// English-like plural categories are enough for the languages that have them here; Chinese has only `other`.
    package static func plural(_ count: Int, language: String) -> String {
        let base = language.split(separator: "-").first.map(String.init) ?? language
        return ["zh", "ja", "ko", "vi", "th"].contains(base) ? "other" : count == 1 ? "one" : "other"
    }
    /// A language whose file has every key of the source language. Only these are picked: a partial file would show
    /// some lines in it and the rest in Chinese (seen 2026-11-26 on a Mac whose first language is en-CN, where the
    /// confirmation and reset texts came up in English among Chinese ones). A missing key still falls back to Chinese.
    package static func isComplete(_ table: [String: String], source: [String: String]) -> Bool {
        source.keys.allSatisfy { $0.contains("#") || table[$0] != nil }
    }
    package static func load(preferred: [String], in directory: URL = directory, within prefixes: [String]? = nil) -> Tables {
        // test-slim: `using` (every `dsctl --lang` request) loads the tables again; parsing every file each time cost
        // seconds over the tests. Kept per request and per state of the files, so an edited file is read again.
        let files = available(in: directory).map { name -> String in
            let attributes = try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent("\(name).json").path)
            return "\(name):\((attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0):\(attributes?[.size] ?? 0)"
        }
        let key = [directory.path, preferred.joined(separator: ","), prefixes?.joined(separator: ",") ?? "*", files.joined(separator: ",")].joined(separator: "|")
        if let known = loaded.withLock({ $0[key] }) { return known }
        let tables = read(preferred: preferred, in: directory, within: prefixes)
        loaded.withLock { $0[key] = tables }
        return tables
    }
    private static let loaded = Lock(initialState: [String: Tables]())
    private static func read(preferred: [String], in directory: URL, within prefixes: [String]?) -> Tables {
        let source = table(sourceLanguage, in: directory)
        // AC-CLI: a request's language (`dsctl --lang`) needs only the keys the tool's replies use to be complete.
        let needed = prefixes.map { prefixes in source.filter { key, _ in prefixes.contains { key.hasPrefix($0) } } } ?? source
        let complete = available(in: directory).filter { $0 == sourceLanguage || isComplete(table($0, in: directory), source: needed) }
        let language = pick(preferred, available: complete)
        return Tables(language: language, current: table(language, in: directory), source: source)
    }

    /// AC-CLI: the tables a request asked for (`dsctl --lang`), for the code running inside `using(_:_:)` on this thread.
    private static let overrideKey = "DSConfig.L10n.override"
    /// The keys a tool reply can contain: the configuration library's own texts (validator, describer, transaction,
    /// tool). `LocalizationTests` checks every one of them exists in each language a request may ask for.
    package static let toolPrefixes = ["app.assets.", "app.bindings.", "app.config.", "app.configTransaction.", "app.configWarning.",
                                       "app.hapticCueLibrary.", "app.hapticEnvelope.", "app.hapticTrigger.", "app.list.", "app.names.",
                                       "app.reminders.", "app.safety.", "app.tool.", "app.triggerZoneEffect.", "app.triggerZoneResend.",
                                       "cli.", "combo.", "direction.", "list.comma", "reset.block.", "wheel.slot."]
    /// Runs `body` with every `t` / `of` on this thread reading `language` (the App's own language otherwise).
    package static func using<T>(_ language: String?, _ body: () throws -> T) rethrows -> T {
        guard let language, !language.isEmpty else { return try body() }
        let thread = Thread.current.threadDictionary, previous = thread[overrideKey]
        thread[overrideKey] = TablesBox(language, load(preferred: [language], within: toolPrefixes))
        defer { thread[overrideKey] = previous }
        return try body()
    }
    private final class TablesBox {
        let language: String, tables: Tables
        init(_ language: String, _ tables: Tables) { self.language = language; self.tables = tables }
    }
    /// The language `using` set on this thread, nil outside it (to carry it into a later callback).
    package static var currentOverride: String? { (Thread.current.threadDictionary[overrideKey] as? TablesBox)?.language }
    /// The language `t` reads on this thread now.
    package static var shared: Tables { (Thread.current.threadDictionary[overrideKey] as? TablesBox)?.tables ?? base }

    /// The language DS Control's own window shows, whatever `using` set on this thread.
    package static var appLanguage: String { base.language }

    /// Tests always read Chinese (their assertions are in the source language); `DS_CONTROL_LANGUAGE` pins one by hand.
    private static func readBase() -> Tables {
        if let pinned = ProcessInfo.processInfo.environment["DS_CONTROL_LANGUAGE"] { return load(preferred: [pinned]) }
        if Runtime.underTest { return load(preferred: [sourceLanguage]) }
        return load(preferred: preferred(locked: locked(), system: Locale.preferredLanguages))
    }
    private static let held = Lock<Tables?>(initialState: nil)
    private static var base: Tables {
        if let known = held.withLock({ $0 }) { return known }
        let read = readBase()
        return held.withLock { known in if let known { return known }; known = read; return read }
    }
    /// REFIT (语言原地换): the language lock changed while the App runs. Read it again, so what the App itself says (the
    /// option labels it hands the page, its menus, its notices) changes in the same moment as the page, and the window
    /// never shows two languages at once. Returns whether the language changed.
    @discardableResult package static func relock() -> Bool {
        let before = base.language, read = readBase()
        held.withLock { $0 = read }
        return read.language != before
    }

    /// TASTE-703: the language `appearance.language` locks in the configuration file (`zh-Hans`, `en`), nil for
    /// `system` or no file. Read at launch, before the configuration is loaded (its labels need the dictionary), and
    /// again when the page asks to start again in another language (`relock`).
    package static func locked(home: String? = nil) -> String? {
        guard let data = FileManager.default.contents(atPath: AppFolders.configuration(home: home) + "/config.json"),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let language = (root["appearance"] as? [String: Any])?["language"] as? String,
              language == sourceLanguage || language == "en" else { return nil }
        return language
    }
    /// The locked language first, then the Mac's: a lock to a language that is not complete falls back to the system's.
    package static func preferred(locked: String?, system: [String]) -> [String] { (locked.map { [$0] } ?? []) + system }

    package static func t(_ key: String, _ values: [String: Any] = [:]) -> String { shared.text(key, values) }
    /// A name read from the user's file. The Windows packages before 0.6.3 came without the dictionary, so a default name
    /// they wrote there (the four reminders, a wheel cell named after its action) is its key. Exactly such a key becomes
    /// its text, in the App's own language whatever `using` set; anything else is the user's and stays as it is.
    package static func restored(_ stored: String) -> String {
        guard stored.hasPrefix("app."), stored.hasSuffix(".name") || stored.hasSuffix(".label"), base.source[stored] != nil else { return stored }
        return base.text(stored)
    }
    /// The language `t` reads on this thread now (`using`'s, or the App's).
    package static var language: String { shared.language }
    /// One of a family of keys (`light.state.<id>`); an id the dictionary does not know shows as itself.
    package static func of(_ prefix: String, _ id: String, _ values: [String: Any] = [:], fallback: String? = nil) -> String {
        let key = "\(prefix).\(id)"
        return shared.current[key] != nil || shared.source[key] != nil ? shared.text(key, values) : fallback ?? id
    }
}

/// A table that holds texts from the dictionary (labels, names): `@PerLanguage package static var labels: [String: String] = [...]`.
/// It is built once for each language it is read in. A `static let` would keep the language it was first read in:
/// read first inside a `dsctl` call (`L10n.using("en")`), the App's window would show English labels for good, and
/// read first by the window, a `dsctl` reply would show Chinese ones.
@propertyWrapper
package final class PerLanguage<Value> {
    private let build: () -> Value
    private var built: [String: Value] = [:]
    private let lock = NSLock()
    package init(wrappedValue: @autoclosure @escaping () -> Value) { build = wrappedValue }
    package var wrappedValue: Value {
        let language = L10n.language + (L10n.xboxLayout ? ".xbox" : "")
        lock.lock()
        if let value = built[language] { lock.unlock(); return value }
        lock.unlock()
        let value = build()   // outside the lock: a table may read another one
        lock.lock(); defer { lock.unlock() }
        if let first = built[language] { return first }
        built[language] = value
        return value
    }
}
