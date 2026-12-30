import DSApp
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore

/// A window of the application that shows nothing: what the page is sent is kept.
final class FakeAppWindow: AppWindowSurface {
    var loads = 0, focused = true, inFront = false, away = 0, sent: [[String: Any]] = []
    func show() {}
    func load() { loads += 1 }
    func messaging(_ enabled: Bool) {}
    func activity(_ active: Bool, generation: Int, completion: @escaping (Bool) -> Void) { completion(true) }
    func fail() {}
    func send(_ data: Data, completion: @escaping () -> Void) {
        sent.append((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]); completion()
    }
    func minimize() { away += 1 }
}
/// The page with its window, on `PadRig`'s controller.
final class PageRig {
    let pad = PadRig(), surface = FakeAppWindow(), folder: String, store: ConfigurationStore
    var opened: [URL] = [], refreshed = 0, seen = false, window: AppWindowCallbacks!, page: AppPage!
    /// As the system has it; `loginRefused`: what it says instead of switching it.
    var loginState = LoginItemState.off, loginRefused: String?, loginSettings = 0
    private(set) lazy var login = LoginSwitch(.init(state: { [unowned self] in loginState }, unavailable: { nil }, set: { [unowned self] on in
        if loginRefused == nil { loginState = on ? .on : .off }
        return loginRefused
    }, settings: { [unowned self] in loginSettings += 1 }, byInstaller: .here(())))
    /// It never finds anything: there is nothing to load it from.
    private(set) lazy var update = UpdateFlow.none(current: "1.0.0", keys: [Data(count: 64).base64EncodedString()])
    init() throws {
        folder = Paths.standardized(Paths.currentFolder) + "/.build-page-" + UUID().uuidString
        try Files.makePrivateFolder(folder); try Files.writePrivate(Data("page".utf8), to: folder + "/index.html")
        store = ConfigurationStore(current: .shipped, path: folder + "/config.json")
        let refresher = ConnectionRefresher(runtime: pad.pad.connection, store: store, scheduler: .on(pad.clock, clock: pad.clock))
        page = AppPage(parts(), login: login, update: update, session: pad.pad, store: store, refresher: refresher, resources: AppResources(root: URL(fileURLWithPath: folder)),
                       record: { _ in }, surface: { [unowned self] in window = $0; return surface })
    }
    func parts(firewall: Part<() -> String?> = .absent(because: "a test")) -> PageParts {
        PageParts(permissions: { ["microphone": "authorized"] }, permissionPane: { _ in nil },
                  firstRun: .here(.init(seen: { [unowned self] in seen }, see: { [unowned self] in seen = true })), version: "7", applications: { [] },
                  openFile: { nil }, saveFile: { _, _ in false }, openLogs: { true }, copyDiagnostics: { true }, relaunch: { false },
                  notes: .init(dropped: { [] }, chosen: { [] }, folder: { nil }, reveal: { _ in false }, open: { [unowned self] in opened.append($0); return true }),
                  microphoneLock: MicrophoneLock(audio: .init(devices: { [] }, defaultInput: { nil }, setDefaultInput: { _ in 0 }, listen: { _, _ in })),
                  audioHelper: .here(.init(status: { nil }, restart: { true }, refresh: { [unowned self] in refreshed += 1 })), firewall: firewall,
                  browsers: .none(), reported: ["audio.virtualMic": true])
    }
    /// A page context of its own on the same parts: the commands as the application has them.
    func host() -> PageHost {
        PageHost(parts(), login: login, update: update, haptics: { [unowned self] in pad.output.haptics }, play: { _ in true }, pad: nil, handoff: .init())
    }
    func ask(_ type: String, _ payload: [String: Any] = [:]) throws {
        window.message(try JSONSerialization.data(withJSONObject: ["version": 1, "id": type, "type": type, "payload": payload]), true,
                       URL(string: "dscontrol://app/index.html")!)
    }
    func answer(_ id: String) -> [String: Any]? { surface.sent.last { $0["id"] as? String == id } }
    func close() { window?.visibility(false); pad.close(); try? FileManager.default.removeItem(atPath: folder) }
}

extension BrowserParts {
    /// A computer without a browser; each part can be given.
    static func none(server: any LocalSocketServer = NoChannel(), installed: [(name: String, ready: Bool)] = [], folder: URL? = nil,
                     opened: @escaping (String) -> Void = { _ in }) -> BrowserParts {
        BrowserParts(server: server, owner: { _ in nil }, name: { $0 == 7 ? "Edge" : nil }, installed: { installed }, register: { _ in }, folder: { folder },
                     openExtensions: { opened($0.map { "extensions \($0)" } ?? "install"); return !installed.isEmpty }, reveal: { opened($0.lastPathComponent); return true },
                     open: { page, _ in opened(page.absoluteString); return true }, place: .absent(because: "a test"))
    }
    struct NoChannel: LocalSocketServer {
        struct Failure: Error {}
        func listen(_ address: String, seconds: Int) throws -> LocalListener { throw Failure() }
    }
}
extension UpdateFlow {
    /// Without a network.
    static func none(current: String? = nil, keys: [String] = []) -> UpdateFlow {
        UpdateFlow(port: .init(current: current, ending: ".dmg", folder: FileManager.default.temporaryDirectory.appendingPathComponent("ds-update-" + UUID().uuidString),
                               fetch: { _, _, _ in false }, signed: { _, _, _ in false }, install: { _ in false }, log: { _ in }), local: LocalStore(), keys: keys)
    }
}
