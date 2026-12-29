// The browsers on Windows (XP-306), for the extension's link and its install (`BrowserParts`, Sources/DSApp). The pages of a
// browser whose extension is not connected are read as any other window.
import DSBase
import DSConfig
import DSRuntime
import DSApp
import Foundation
import PAL
import PickCore
import PlatformHost
import PlatformWindows

enum WindowsWebLink {
    /// Beside the program, as build-app.ps1 puts them.
    private static let folder = URL(fileURLWithPath: WindowsProgram.path).deletingLastPathComponent()
    static var extensionFolder: URL? {
        let place = folder.appendingPathComponent("browser-extension")
        return FileManager.default.fileExists(atPath: place.appendingPathComponent("manifest.json").path) ? place : nil
    }
    /// Tells every browser here where the host is. The packaged program only: a build folder comes and goes.
    static func register(_ log: (String) -> Void) {
        let host = folder.appendingPathComponent("ds-control-web-host.exe")
        guard WindowsProgram.version != nil, FileManager.default.fileExists(atPath: host.path) else { return }
        let manifest = URL(fileURLWithPath: AppFolders.data()).appendingPathComponent(WebLink.hostName + ".json")
        do {
            let data = WebLink.manifest(hostPath: windows(host))
            if (try? Data(contentsOf: manifest)) != data {
                try FileManager.default.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: manifest, options: .atomic)
            }
        } catch { log("🌐 网页选择：写浏览器宿主清单失败（\(error)）"); return }
        for browser in WindowsBrowser.all where browser.path != nil && !browser.register(WebLink.hostName, manifest: windows(manifest)) {
            log("🌐 网页选择：没能告诉 \(browser.name) 宿主在哪")
        }
    }
    private static func windows(_ url: URL) -> String { url.path.replacingOccurrences(of: "/", with: "\\") }
}

extension BrowserParts {
    package static let thisComputer: BrowserParts = BrowserParts(
        server: PlatformHost.localServer, owner: { WindowsBrowser.owner(of: $0) }, name: { WindowsBrowser.of($0)?.name },
        installed: { WindowsBrowser.all.filter { $0.path != nil }.map { ($0.name, $0.registered(WebLink.hostName) != nil) } },
        register: { WindowsWebLink.register($0) }, folder: { WindowsWebLink.extensionFolder },
        // Its extensions page is not opened from outside (Chrome shows a new tab instead): the steps name the address,
        // which Edge knows too.
        openExtensions: { process in (process.flatMap { WindowsBrowser.of($0) } ?? WindowsBrowser.all.first { $0.path != nil })?.open("about:blank") ?? false },
        reveal: { WindowsPanels.reveal($0) },
        open: { page, process in WindowsBrowser.of(process).map { $0.open(page.absoluteString) } ?? WindowsPanels.open(page) },
        // The page's own guess knows neither the screen's scale nor its zoom.
        place: .here({ WindowsBrowser.screenPoint($0, of: $1) }))
}
