import AppKit
import Foundation
import PlatformMac

/// UNIFY (maintainer 2026-11-25): the browsers on this Mac and the extension's folder; what is done with them is
/// `BrowserParts` (Sources/DSApp). The install opens Chrome's extensions page and shows the folder in Finder, and the page
/// walks the user through the two things left (turn on 「开发者模式」, drag the folder in).
enum WebExtensionInstall {
    /// Where the unpacked extension stands for Chrome: beside the App, as a folder inside a bundle cannot be chosen there.
    static let installedFolder = URL(fileURLWithPath: "/Applications/DS Control 浏览器扩展")   // l10n: data (the folder's name on disk)

    /// Puts the App's own extension there, and again when an update brings another. A folder of that name without our
    /// manifest is somebody else's and stays.
    static func place(_ bundled: URL? = Bundle.main.resourceURL?.appendingPathComponent("browser-extension"), at folder: URL = installedFolder) throws {
        let files = FileManager.default
        guard let bundled, files.fileExists(atPath: bundled.appendingPathComponent("manifest.json").path) else { return }
        if files.fileExists(atPath: folder.path) {
            guard let manifest = try? String(contentsOf: folder.appendingPathComponent("manifest.json"), encoding: .utf8), manifest.contains("DS Control"),
                  !files.contentsEqual(atPath: bundled.path, andPath: folder.path) else { return }
            try files.removeItem(at: folder)
        }
        try files.copyItem(at: bundled, to: folder)
    }

    /// The folder to load in Chrome: the copy beside the App, else the one inside the app; nil when neither has a manifest.
    static func folder(installed: URL = installedFolder, bundled: URL? = Bundle.main.resourceURL?.appendingPathComponent("browser-extension"),
                       exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> URL? {
        [installed, bundled].compactMap { $0 }.first { exists($0.appendingPathComponent("manifest.json").path) }
    }
    /// The first installed browser of the Chrome family (`WebLink.browsers`, Chrome itself first).
    static func browser(locate: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) -> URL? {
        for candidate in WebLink.browsers { if let url = locate(candidate.bundle) { return url } }
        return nil
    }
    /// The browsers here; `ready` when DS Control's host file is in it.
    static func browsers() -> [(name: String, ready: Bool)] {
        let support = NSHomeDirectory() + "/Library/Application Support"
        return WebLink.browsers.compactMap { b -> (name: String, ready: Bool)? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundle) else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            let file = support + "/" + b.folder + "/NativeMessagingHosts/" + WebLink.hostName + ".json"
            return (name, FileManager.default.fileExists(atPath: file))
        }
    }
    /// The native messaging host manifests, for the host beside this program.
    static func register(_ log: (String) -> Void) {
        // Both the extension in Applications and the host manifests are shared
        // with the installed release. Keep them pointing at that release.
        guard !AppPolicy.localBuild else { return }
        do { try place() } catch { log("🌐 网页选择：没能把浏览器扩展放进「应用程序」（\(error)）") }
        guard let host = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("ds-control-web-host").path,
              FileManager.default.isExecutableFile(atPath: host) else {
            log("🌐 网页选择：没找到 ds-control-web-host，浏览器扩展连不上"); return
        }
        do {
            for file in try WebLink.installManifests(hostPath: host) { log("🌐 已写入浏览器宿主清单：\(file)") }
        } catch { log("🌐 网页选择：写浏览器宿主清单失败（\(error)）") }
    }
    /// Opens `page` in the program at `app`.
    static func open(_ page: URL, in app: URL) -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([page], withApplicationAt: app, configuration: configuration, completionHandler: nil)
        return true
    }
}

extension BrowserParts {
    static let thisMac: BrowserParts = BrowserParts(
        server: MacLocalSocketServer(), owner: { WebLink.owningApp(of: $0) },
        name: { NSRunningApplication(processIdentifier: $0)?.localizedName },
        installed: { AppPolicy.localBuild ? [] : WebExtensionInstall.browsers() }, register: { WebExtensionInstall.register($0) },
        folder: { AppPolicy.localBuild ? nil : WebExtensionInstall.folder() },
        openExtensions: { process in
            guard !AppPolicy.localBuild else { return false }
            let running = process.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleURL }
            guard let app = running ?? WebExtensionInstall.browser(), let page = URL(string: "chrome://extensions") else { return false }
            return WebExtensionInstall.open(page, in: app)
        },
        reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]); return true },
        open: { page, process in
            guard let app = NSRunningApplication(processIdentifier: process)?.bundleURL else { return NSWorkspace.shared.open(page) }
            return WebExtensionInstall.open(page, in: app)
        },
        place: .absent(because: "a page's own answer is right on macOS: both count in points"))
}
