// UpdateFlow.swift — finding a newer DS Control, and putting it in when the person says so. AIDA asks in the guide's window
// (`GuideFlow.offerUpdate`); what only a system can do (the network, the signature's arithmetic, the installing) is `Port`.
//
// The one thing DS Control asks the internet by itself: two small files of the latest release on GitHub, and a third, what is new,
// when there is a newer one. They say which version that is and what the SHA-256 of its files are, and they count only with a signature by the key whose other half is `keys`. So
// whatever stands between here and GitHub can at most keep an update away. Nothing is downloaded before the person says yes.
import DSBase
import DSRuntime
import Foundation
import PAL

/// One system's package of a release, as `SHA256SUMS.txt` has it.
package struct AppRelease: Equatable {
    package let version: String, file: String, sha256: String

    /// The line whose file ends in `ending` (`DS-Control-0.6.8-windows-x64.exe`). Nil when there is none, or anything about it is not as it should be.
    package init?(sums: Data, ending: String) {
        let lines = String(decoding: sums, as: UTF8.self).split(whereSeparator: \.isNewline).map { $0.split(separator: " ", omittingEmptySubsequences: true) }
        let found = lines.filter { $0.count == 2 && $0[1].hasSuffix(ending) }
        guard found.count == 1 else { return nil }
        let hash = String(found[0][0]), name = String(found[0][1]), stem = name.dropLast(ending.count)
        // The name becomes part of an address and of a path.
        guard hash.count == 64, hash.allSatisfy({ "0123456789abcdef".contains($0) }), name.hasPrefix("DS-Control-"),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }),
              let last = stem.split(separator: "-").last, Self.numbers(String(last)) != nil else { return nil }
        version = String(last); file = name; sha256 = hash
    }
    /// `a.b.c`, and nothing else.
    static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { $0.count <= 6 && !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
        return parts.count == 3 && !parts.contains(nil) ? parts.compactMap { $0 } : nil
    }
    package static func isNewer(_ version: String, than other: String) -> Bool {
        guard let one = numbers(version), let two = numbers(other) else { return false }
        return two.lexicographicallyPrecedes(one)
    }
}

/// What one version brought, by language: a title, which may be empty, and a text (`WHATS-NEW.json`, scripts/whats-new.mjs).
package struct AppNews: Equatable {
    package let version: String, words: [String: [[String]]]

    /// Of the versions this one has not had, up to the one offered, the newest first.
    static func read(_ data: Data, after current: String, to version: String) -> [AppNews] {
        let all = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["versions"] as? [[String: Any]] ?? []
        return all.compactMap { one in
            guard let name = one["version"] as? String, AppRelease.isNewer(name, than: current), !AppRelease.isNewer(name, than: version) else { return nil }
            let words = one.compactMapValues { $0 as? [[String]] }.mapValues { $0.filter { $0.count == 2 } }.filter { !$0.value.isEmpty }
            return words.isEmpty ? nil : AppNews(version: name, words: words)
        }
    }
    var object: [String: Any] { ["version": version, "words": words] }
}

/// On the engine.
package final class UpdateFlow {
    package enum Phase: String { case none, offer, loading, installing, failed }
    package struct State: Equatable {
        package var phase = Phase.none, version = "", percent = 0, news: [AppNews] = []
        package init(phase: Phase = .none, version: String = "", percent: Int = 0, news: [AppNews] = []) { self.phase = phase; self.version = version; self.percent = percent; self.news = news }
        package var object: [String: Any] { ["phase": phase.rawValue, "version": version, "percent": percent, "news": news.map(\.object)] }
    }
    package struct Port {
        /// This version; nil: not a package, so there is nothing to put a new one in place of.
        package var current: String?
        /// How the name of this system's package ends.
        package var ending: String
        /// Where a download goes; emptied before and after.
        package var folder: URL
        /// Loads an address into a file; false when it could not be, or `progress` (so far, of how much; 0: not known) said to stop. Blocks, not called on the engine.
        package var fetch: (_ address: URL, _ file: URL, _ progress: @escaping (Int64, Int64) -> Bool) -> Bool
        /// ECDSA on P-256 over the SHA-256 of `data`; `signature` is r and s, `key` x and y, each 32 bytes.
        package var signed: (_ data: Data, _ signature: Data, _ key: Data) -> Bool
        /// Puts the package in this one's place and opens it, for which this program quits. False: nothing was changed. Blocks, not called on the engine.
        package var install: (_ package: URL) -> Bool
        package var log: (String) -> Void
        /// Where the three that block run.
        package var apart: (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }
        package init(current: String?, ending: String, folder: URL, fetch: @escaping (URL, URL, @escaping (Int64, Int64) -> Bool) -> Bool, signed: @escaping (Data, Data, Data) -> Bool,
                     install: @escaping (URL) -> Bool, log: @escaping (String) -> Void) {
            self.current = current; self.ending = ending; self.folder = folder; self.fetch = fetch; self.signed = signed; self.install = install; self.log = log
        }
    }

    package static let releases = "https://github.com/Lunar13737/ds-control/releases"
    /// Whose signature counts: x and y of the public key, in Base64. The private half is a secret of the repository's `update-signing`
    /// environment (docs/RELEASING.md). Empty: nothing is looked for.
    package static let keys: [String] = ["uX8Xyy7/q+nhb8M/OZhUjBy95THO41n6RRVNIUKvFXuULRqqlhA2Y2qkJ6Y1j9CGPWdiEYyk2nU2hvFhe5oLmg=="]
    /// In `local.json`, `update {off, skipped, trying}`.
    package static let section = "update"
    static let news = "WHATS-NEW.json"
    static let daily = 86_400.0
    /// An installer that has not taken over by then does not.
    static let patience = 180.0
    static let most: Int64 = 1 << 30

    package private(set) var state = State()
    /// There is something to say: AIDA comes when it suits.
    package var onOffer: () -> Void = {}

    private let port: Port, local: LocalStore, trusted: [Data]
    private var release: AppRelease?, looking = false, daily: Cancellation?, waiting: Cancellation?, going: Going?
    /// Put off: not again before the next start.
    private var later = ""

    package init(port: Port, local: LocalStore = .shared, keys: [String] = UpdateFlow.keys) {
        self.port = port; self.local = local; trusted = keys.compactMap { Data(base64Encoded: $0) }.filter { $0.count == 64 }
    }

    /// Nil: this program cannot update itself, and the page has no switch for it.
    package var on: Bool? { port.current == nil || trusted.isEmpty ? nil : local.value(Self.section, "off") as? Bool != true }
    package func set(_ on: Bool) {
        local.set(Self.section, "off", on ? nil : true)
        if on { look() }
    }

    package func start() {
        guard let current = port.current, on != nil else { return }
        // The last thing the version before did was to start an update: it is this one now, or it did not work.
        if let trying = local.value(Self.section, "trying") as? String {
            local.set(Self.section, "trying", nil)
            if AppRelease.isNewer(trying, than: current) { port.log("⬆️ \(trying) 没有装上"); state = .init(phase: .failed, version: trying); onOffer() }
        }
        daily = AppEngine.loop.schedule(after: Self.daily, repeating: Self.daily) { [weak self] in self?.look() }
        look()
    }
    package func stop() { daily?.cancel(); daily = nil; waiting?.cancel(); waiting = nil; going?.stop() }

    // MARK: Looking

    private func look() {
        guard let current = port.current, on == true, !looking, state.phase == .none else { return }
        looking = true
        let port = port, trusted = trusted, passed = [later, local.value(Self.section, "skipped") as? String ?? ""]
        port.apart { [weak self] in
            let found = Self.latest(port, trusted) { AppRelease.isNewer($0, than: current) && !passed.contains($0) }
            AppEngine.loop.post { [weak self] in
                guard let self else { return }
                looking = false
                guard on == true, state.phase == .none, let (offered, news) = found else { return }
                port.log("⬆️ 有新版 \(offered.version)")
                release = offered; state = .init(phase: .offer, version: offered.version, news: AppNews.read(news, after: current, to: offered.version))
                onOffer()
            }
        }
    }
    /// Without a network, or before the first release with a signature, there is simply nothing.
    /// The release when it is `wanted`, and what is new in it, empty when that could not be had: the update is asked about all the same.
    private static func latest(_ port: Port, _ trusted: [Data], wanted: (String) -> Bool) -> (AppRelease, Data)? {
        clear(port)
        defer { clear(port) }
        func get(_ name: String, from place: String = "/latest/download/") -> Data? {
            let file = port.folder.appendingPathComponent(name)
            guard port.fetch(URL(string: releases + place + name)!, file, { done, _ in done <= 65_536 }) else { return nil }
            return try? Data(contentsOf: file)
        }
        guard let sums = get("SHA256SUMS.txt"), let text = get("SHA256SUMS.txt.sig") else { return nil }
        let signature = Data(base64Encoded: String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? Data()
        guard signature.count == 64, trusted.contains(where: { port.signed(sums, signature, $0) }) else { port.log("⬆️ 新版清单的签名对不上，没有理会"); return nil }
        guard let release = AppRelease(sums: sums, ending: port.ending), wanted(release.version) else { return nil }
        // Its own release's, and not the latest one's: that may be another by now.
        let words = get(Self.news, from: "/download/v" + release.version + "/") ?? Data(), line = SHA256.hex(words) + "  " + Self.news
        let listed = String(decoding: sums, as: UTF8.self).split(whereSeparator: \.isNewline).contains { String($0) == line }
        return (release, listed ? words : Data())
    }
    private static func clear(_ port: Port) {
        try? FileManager.default.removeItem(at: port.folder)
        try? FileManager.default.createDirectory(at: port.folder, withIntermediateDirectories: true)
    }

    // MARK: What the person said

    /// `install`, `later`, `skip`; `closed`: the window was put away. False: not now.
    @discardableResult package func answer(_ text: String) -> Bool {
        switch text {
        case "install":
            guard state.phase == .offer, let release else { return false }
            load(release)
        case "later", "closed", "skip":
            // It is being put in place: that is not stopped half way.
            guard state.phase != .installing else { return text == "closed" }
            if text == "skip" { guard state.phase == .offer else { return false }; local.set(Self.section, "skipped", state.version) }
            if state.phase != .none { later = state.version }
            going?.stop(); going = nil
            state = .init()
        default: return false
        }
        return true
    }

    /// Said on the engine, read by the download.
    private final class Going: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        func stop() { lock.lock(); stopped = true; lock.unlock() }
        var on: Bool { lock.lock(); defer { lock.unlock() }; return !stopped }
    }
    private func load(_ release: AppRelease) {
        let going = Going(), port = port
        self.going = going
        state = .init(phase: .loading, version: release.version)
        // A step of the engine back to this download, as long as it is the one.
        let tell = { [weak self] (step: @escaping (UpdateFlow) -> Void) in
            AppEngine.loop.post { [weak self] in if let self, self.going === going { step(self) } }
        }
        port.apart {
            Self.clear(port)
            let file = port.folder.appendingPathComponent(release.file)
            var said = 0
            let there = port.fetch(URL(string: Self.releases + "/download/v" + release.version + "/" + release.file)!, file) { done, all in
                let percent = all > 0 ? Int(min(100, max(0, done * 100 / all))) : 0
                if percent != said { said = percent; tell { $0.state.percent = percent } }
                return going.on && done <= Self.most
            }
            guard going.on else { Self.clear(port); return }
            guard there, Self.sha256(file) == release.sha256 else {
                port.log("⬆️ \(release.version) \(there ? "和清单对不上，没有安装" : "没有下载成")")
                Self.clear(port)
                tell { $0.fail() }
                return
            }
            tell { flow in flow.install(file, release) }
        }
    }
    private func install(_ file: URL, _ release: AppRelease) {
        state = .init(phase: .installing, version: release.version, percent: 100)
        local.set(Self.section, "trying", release.version)
        waiting = AppEngine.loop.schedule(after: Self.patience) { [weak self] in self?.fail() }
        let install = port.install
        port.apart { [weak self] in
            guard !install(file) else { return }
            AppEngine.loop.post { [weak self] in self?.fail() }
        }
    }
    private func fail() {
        waiting?.cancel(); waiting = nil; going = nil
        local.set(Self.section, "trying", nil)
        state = .init(phase: .failed, version: state.version)
        onOffer()
    }
    /// In pieces: a package is some 70 MB.
    private static func sha256(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let piece = try? handle.read(upToCount: 1 << 20), !piece.isEmpty { hasher.update(piece) }
        return SHA256.hexadecimal(hasher.finalize())
    }
}
