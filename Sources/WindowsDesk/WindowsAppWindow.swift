// The main window on Windows (XP-207): the `AppWindowFrame` of DSRuntime's `AppWindowPage` over a window with WebView2.
// Everything here is on the engine; the window answers from the interface thread.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PlatformWindows
import WinSDK

package final class WindowsAppWindow: AppWindowFrame {
    package weak var page: AppWindowPage?
    private let engine: WindowsEngineLoop
    private var window: WindowsPageWindow!
    private var following: ThemeHub.Following?
    private var powerChanged: () -> Void = {}

    package init(engine: WindowsEngineLoop, environment: WindowsWebEnvironment, resources: AppResources, name: String) {
        self.engine = engine
        func post(_ work: @escaping (WindowsAppWindow) -> Void) { engine.post { [weak self] in if let self { work(self) } } }
        window = WindowsPageWindow(environment: environment, title: name, size: (1180, 780), least: (960, 640), events: .init(
            message: { data in post { $0.message(data) } },
            starting: { url, reload in
                let start = AppWindowPage.start(url, reload: reload)
                if start == .go { return true }
                post { $0.page?.instead(start) }
                return false
            },
            resource: { Self.answer(resources, $0) },
            failed: { post { $0.page?.failed() } }, terminated: { post { $0.page?.terminated() } },
            visible: { visible in post { $0.page?.opened(visible) } }, activated: { post { $0.page?.activated() } },
            retry: { post { $0.page?.retry() } }, power: { post { $0.powerChanged() } }))
        following = ThemeHub.shared.follow { [weak self] in self?.dress($0) }
        if ThemeHub.shared.current == nil { dress(.fallback) }
    }

    /// A file of the interface as every page here gets it.
    static func answer(_ resources: AppResources, _ url: URL) -> WindowsWebAnswer? {
        guard let read = try? resources.read(url) else { return nil }
        return .init(data: read.data, headers: [("Content-Type", read.mime), ("Content-Security-Policy", AppResources.csp),
                                                ("X-Content-Type-Options", "nosniff"), ("Cache-Control", "no-store")])
    }

    /// The frame wears the page's theme.
    private func dress(_ theme: DerivedTheme) {
        let paper = theme[.paper]
        func byte(_ value: Double) -> UInt8 { UInt8((max(0, min(1, value)) * 255).rounded()) }
        window.dress(paper: (byte(paper.red), byte(paper.green), byte(paper.blue)), dark: theme.dark)
    }

    package func show() { window.show() }
    package func minimize() { window.minimize() }
    package var inFront: Bool { window.inFront }
    package var takesInput: Bool { window.inFront }
    package var sight: WindowSight { .init(front: window.inFront, seen: window.seen) }
    package var lowered: Bool { WindowsProgram.lowered }
    package var savesPower: Bool {
        var power = SYSTEM_POWER_STATUS()
        return GetSystemPowerStatus(&power) && power.SystemStatusFlag == 1            // battery saver
    }
    package func followPower(_ changed: @escaping () -> Void) { powerChanged = changed }
    package func close() { window.close() }
    package var handle: HWND? { window.handle }

    package func load(_ scripts: [String]) {
        window.load(AppWindowPage.address, filter: "dscontrol://*", scripts: scripts + [
            // The page's top bar is the title bar, as on a Mac; the window's buttons are at its right end.
            "document.addEventListener('DOMContentLoaded', () => { const root = document.documentElement.style; root.setProperty('--lights-end', '0px'); root.setProperty('--buttons-start', '\(WindowsPageWindow.buttons)px') });",
            Self.bar,
        ])
    }
    static func colour(_ rgb: Any?) -> (UInt8, UInt8, UInt8)? {
        guard let parts = (rgb as? [Int])?.compactMap({ UInt8(exactly: $0) }), parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }
    /// A press on an empty part of the bar drags the window, a double click there makes it as large as the screen and back;
    /// the window's top edge, which the page covers, still sizes it.
    static let bar = """
    { const empty = (x, y) => { \(AppWindowBar.empty) }, edge = event => event.clientY < 5
      const say = type => window.chrome.webview.postMessage({channel: 'dsControlWindow', message: {type}})
      window.addEventListener('mousemove', event => { const on = edge(event); if (on !== (document.documentElement.style.cursor === 'ns-resize')) document.documentElement.style.cursor = on ? 'ns-resize' : '' })
      window.addEventListener('mousedown', event => {
        if (event.button !== 0) return
        if (edge(event)) say('size')
        else if (empty(event.clientX, event.clientY)) say(event.detail === 2 ? 'zoom' : 'drag')
      })
      // What the window's buttons stand on: a layer that comes in has another colour than the bar.
      let last = ''
      setInterval(() => {
        if (document.hidden) return
        let at = document.elementFromPoint(innerWidth - \(WindowsPageWindow.buttons / 2), 16), rgb = null
        for (; at && !rgb; at = at.parentElement) { const part = getComputedStyle(at).backgroundColor.match(/^rgba?\\((\\d+), (\\d+), (\\d+)(?:, ([\\d.]+))?\\)$/); if (part && Number(part[4] ?? 1) > 0.9) rgb = part.slice(1, 4).map(Number) }
        const now = (rgb ?? []).join()
        if (now !== last) { last = now; window.chrome.webview.postMessage({channel: 'dsControlWindow', message: {type: 'under', rgb: rgb ?? []}}) }
      }, 150) }
    """
    package func fail(text: String, button: String) { window.fail(text: text, button: button) }
    /// Every page here can post; `AppWindowPage` refuses what is not wanted.
    package func listen(_ on: Bool) {}
    package func run(_ expression: String, _ values: [(name: String, json: Data)], _ done: @escaping (Data?) -> Void) {
        window.run(AppWindowPage.text(expression, values)) { [engine] answer in engine.post { done(answer) } }
    }

    /// `{channel, message}`, as `ui/src/bridge.ts` posts them. Only the page's own document can post here.
    private func message(_ data: Data) {
        guard let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], envelope.count == 2,
              let channel = envelope["channel"] as? String, let message = envelope["message"] as? [String: Any] else { return }
        guard channel == "dsControlWindow" else {
            page?.message(channel, message, mainFrame: true, url: URL(string: AppWindowPage.address)!)
            return
        }
        switch message["type"] as? String {
        case "drag": window.take(.move)
        case "size": window.take(.top)
        case "zoom": window.take(.zoom)
        case "under": window.stand(on: Self.colour(message["rgb"]))
        default: break
        }
    }
}
