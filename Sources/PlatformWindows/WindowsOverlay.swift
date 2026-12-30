// A page that floats over everything (XP-210): transparent where it paints nothing, never in front in the system's sense,
// and the pointer goes through it, unless it is made for clicks (`pressed`). Asked for from any thread.
import CWinShim
import DSBase
import Foundation
import WinSDK

public final class WindowsOverlay: @unchecked Sendable {
    private let environment: WindowsWebEnvironment, size: (Int32, Int32), resource: (URL) -> WindowsWebAnswer?, loaded: () -> Void, pressed: ((CGPoint) -> Void)?
    private var window: HWND?, view: WindowsWebView?, set: (RECT, Double)?, scripts: [String]?          // interface thread only
    private let url: String

    /// At 96 dots per inch, until `place` says otherwise. Empty until `load`: the page is loaded ahead, so showing it is only a
    /// move. `loaded` comes on the interface thread each time the page says `{type: 'ready'}`; one whose process ends is loaded again.
    /// `pressed`: where it was clicked, in points of the page, on the interface thread; nil: the pointer goes through.
    public init(environment: WindowsWebEnvironment, url: String, size: CGSize, pressed: ((CGPoint) -> Void)? = nil, resource: @escaping (URL) -> WindowsWebAnswer?, loaded: @escaping () -> Void) {
        self.environment = environment; self.url = url; self.size = (Int32(size.width), Int32(size.height)); self.resource = resource; self.loaded = loaded; self.pressed = pressed
        environment.interface.post { [self] in make() }
    }
    /// The page from its beginning, each of `scripts` run before its own.
    public func load(_ scripts: [String]) { environment.interface.post { [self] in self.scripts = scripts; load() } }
    public func unload() { environment.interface.post { [self] in scripts = nil; view?.close(); view = nil } }
    public func close() {
        environment.interface.post { [self] in
            view?.close(); view = nil
            if let window { Self.presses[window] = nil; DestroyWindow(window) }
            window = nil
        }
    }

    /// Where the pointer is, in desktop pixels.
    public static var pointer: CGPoint? {
        var at = POINT()
        return GetCursorPos(&at) ? CGPoint(x: Double(at.x), y: Double(at.y)) : nil
    }
    /// A rectangle in desktop pixels, and how many of them a point of the page has.
    public func place(_ frame: CGRect, scale: Double) {
        environment.interface.post { [self] in
            guard let window else { return }
            let width = Int32(frame.width.rounded()), height = Int32(frame.height.rounded()), inside = RECT(left: 0, top: 0, right: width, bottom: height)
            let x = Int32(frame.minX.rounded()), y = Int32(frame.minY.rounded()), flags = UINT(SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOOWNERZORDER)
            // First there, then sized: arriving on a screen with another scale is a change of its own.
            SetWindowPos(window, nil, x, y, 0, 0, flags | UINT(SWP_NOSIZE))
            SetWindowPos(window, nil, x, y, width, height, flags)
            set = (inside, scale)
            view?.size(scale); view?.place(inside); view?.moved()
        }
    }
    /// Where it is, over everything there now.
    public func show() {
        environment.interface.post { [self] in
            passPresses()
            if let window { WindowsFront.lift(window, showing: true) }
            view?.show(true)
        }
    }
    /// Over everything there now again, if it is seen.
    public func rise() { environment.interface.post { [self] in if let window, IsWindowVisible(window) { WindowsFront.lift(window, showing: false) } } }
    /// 0 not to be seen, 1 as the page draws it.
    public func fade(_ alpha: Double) {
        environment.interface.post { [self] in if let window { SetLayeredWindowAttributes(window, 0, BYTE((max(0, min(1, alpha)) * 255).rounded()), DWORD(LWA_ALPHA)) } }
    }
    private var ways = 0          // interface thread only
    /// Moves it with the screen's beat, its size as it is: `path` on the interface thread, with the seconds since the start; nil
    /// ends it, and `done` comes there, unless another way began.
    public func animate(_ path: @escaping (Double) -> (CGRect, Double)?, _ done: @escaping () -> Void) {
        environment.interface.post { [self] in
            ways += 1
            step(ways, ProcessInfo.processInfo.systemUptime, path, done)
        }
    }
    private func step(_ way: Int, _ began: Double, _ path: @escaping (Double) -> (CGRect, Double)?, _ done: @escaping () -> Void) {
        guard way == ways, let window else { return }
        guard let (frame, alpha) = path(ProcessInfo.processInfo.systemUptime - began) else { done(); return }
        SetWindowPos(window, nil, Int32(frame.minX.rounded()), Int32(frame.minY.rounded()), 0, 0, UINT(SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER))
        SetLayeredWindowAttributes(window, 0, BYTE((max(0, min(1, alpha)) * 255).rounded()), DWORD(LWA_ALPHA))
        let interface = environment.interface
        Thread { [weak self] in
            DwmFlush()
            interface.post { self?.step(way, began, path, done) }
        }.start()
    }
    /// The page is told it is out of sight: it stops drawing.
    public func hide() {
        environment.interface.post { [self] in
            if let window { ShowWindow(window, SW_HIDE) }
            view?.show(false)
        }
    }
    /// `done` on the interface thread, with the value as JSON; nil when it could not run.
    public func run(_ script: String, _ done: ((Data?) -> Void)? = nil) {
        environment.interface.post { [self] in if let view { view.run(script, done) } else { done?(nil) } }
    }

    private static let registered: Bool = {
        let name = wide("DSControl.Overlay")
        var description = WNDCLASSEXW()
        description.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        description.lpfnWndProc = { window, message, wParam, lParam in
            switch message {
            case UINT(WM_ERASEBKGND): 1                             // nothing of its own is drawn
            case UINT(WM_MOUSEACTIVATE): 3                          // MA_NOACTIVATE
            case UINT(WM_LBUTTONUP): WindowsOverlay.press(window, Int16(truncatingIfNeeded: lParam), Int16(truncatingIfNeeded: lParam >> 16))
            default: DefWindowProcW(window, message, wParam, lParam)
            }
        }
        description.hInstance = GetModuleHandleW(nil)
        return name.withUnsafeBufferPointer { description.lpszClassName = $0.baseAddress; return RegisterClassExW(&description) != 0 }
    }()
    nonisolated(unsafe) private static var presses: [HWND: (Int16, Int16) -> Void] = [:]          // interface thread only
    private static func press(_ window: HWND?, _ x: Int16, _ y: Int16) -> LRESULT {
        if let window { presses[window]?(x, y) }
        return 0
    }
    private func make() {
        window = Self.window(size.0, size.1, through: pressed == nil)
        guard let window, let pressed else { return }
        Self.presses[window] = { [weak self] x, y in
            let scale = self?.set?.1 ?? 1
            pressed(CGPoint(x: Double(x) / scale, y: Double(y) / scale))
        }
    }
    /// A click on the browser would take the keyboard from the program in front: its window is disabled, so that the system
    /// gives the click to ours, which never does. The browser makes its window later than its view, so this is asked again.
    private func passPresses() {
        guard pressed != nil, let window, let browser = GetWindow(window, UINT(GW_CHILD)) else { return }
        EnableWindow(browser, false)
    }
    /// On the interface thread.
    static func window(_ width: Int32, _ height: Int32, through: Bool = true) -> HWND? {
        guard registered else { return nil }
        // Layered and transparent together let the pointer through, one of them does not. On top from the start: a window
        // made an ordinary one and raised later stays under a full screen.
        // No surface of its own (NOREDIRECTIONBITMAP): one that grows after the window was made comes out black, not clear.
        let style = DWORD(WS_EX_NOREDIRECTIONBITMAP | WS_EX_LAYERED | (through ? WS_EX_TRANSPARENT : 0) | WS_EX_NOACTIVATE) | WindowsFront.style
        guard let made = CreateWindowExW(style, wide("DSControl.Overlay"), wide(""), DWORD(bitPattern: Int32(bitPattern: 0x8000_0000)), 0, 0, width, height,
                                         nil, nil, GetModuleHandleW(nil), nil) else { return nil }
        SetLayeredWindowAttributes(made, 0, 255, DWORD(LWA_ALPHA))
        return made
    }
    private func load() {
        guard let scripts else { return }
        hold(.url(url), scripts: scripts, terminated: { [weak self] in self?.environment.interface.post { self?.load() } }, message: { [weak self, loaded] in
            guard $0["type"] as? String == "ready" else { return }
            self?.passPresses(); loaded()
        })
    }
    /// A new page into the window, in place of the one there. On the interface thread.
    func hold(_ start: WindowsWebView.Start, scripts: [String], terminated: @escaping () -> Void,
              message: @escaping ([String: Any]) -> Void = { _ in }, opening: ((URL, WindowsWebView.Opening) -> Void)? = nil) {
        guard let window else { if case .opening(let asked) = start { asked.refuse() }; return }
        view?.close()
        let view = WindowsWebView(environment, in: window, scripts: scripts, filter: "dscontrol://*", start: start, background: nil, events: .init(
            message: { data in Self.said(data).map(message) }, starting: { [url] asked, _ in asked.absoluteString.prefix { $0 != "#" } == url }, resource: resource, failed: {}, terminated: terminated, opening: opening))
        view.place(set?.0 ?? RECT(left: 0, top: 0, right: size.0, bottom: size.1))
        if let set { view.size(set.1) }
        view.show(IsWindowVisible(window))
        self.view = view
    }
    /// What a page says (`say`, ui/src/core/panelChannel.ts).
    private static func said(_ data: Data) -> [String: Any]? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["message"] as? [String: Any]
    }
    /// Hidden, without a page. On the interface thread.
    func empty() {
        if let window { ShowWindow(window, SW_HIDE) }
        view?.close(); view = nil
    }
}
