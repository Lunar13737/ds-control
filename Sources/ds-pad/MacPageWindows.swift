// The windows of the interface's floating pages on the Mac (`PageWindows`, PAL): a clear panel with a web view as its whole
// content. One kind is only looked at, the other takes the keyboard without bringing DS Control forward. What they show and
// where they stand: DSApp's FloatingPage and PanelPage.
import AppKit
import PAL
import PlatformMac
import WebKit

final class MacPageWindows: PageWindows {
    private let resources: AppResources
    let screens: any Screens = MacScreens.shared
    init(resources: AppResources) { self.resources = resources }

    /// AppKit counts from the bottom left of the primary screen, `Screen` from its top left.
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }
    var pointer: CGPoint? {
        let at = NSEvent.mouseLocation
        return CGPoint(x: at.x, y: Self.primaryHeight - at.y)
    }
    var working: Screen? {
        guard let frame = NSScreen.main?.frame else { return nil }
        return screens.screen(at: CGPoint(x: frame.midX, y: Self.primaryHeight - frame.midY))
    }
    func onFront(_ changed: @escaping () -> Void) -> Any { Fronts(changed) }
    private final class Fronts {
        private var kept: [NSObjectProtocol] = []
        init(_ changed: @escaping () -> Void) {
            kept = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification].map {
                NSWorkspace.shared.notificationCenter.addObserver(forName: $0, object: nil, queue: .main) { _ in changed() }
            }
        }
        deinit { kept.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) } }
    }
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    func overlay(_ page: String, size: CGSize, shadow: Bool, pressed: ((CGPoint) -> Void)?, loaded: @escaping () -> Void) -> any PageWindow {
        MacPageOverlay(resources, page: page, size: size, shadow: shadow, pressed: pressed, loaded: loaded)
    }
    func panel(_ spec: PagePanelSpec, _ events: PagePanelEvents) -> any PagePanel { MacPagePanel(resources, spec, events) }
    func group(_ page: String, part: String, _ events: PageGroupEvents) -> any PageGroup { MacPageGroup(resources, page: page, part: part, events) }
}

/// Windows drawn by one page that is never seen: it asks for each with window.open, and WebKit keeps the views it opened in its
/// own process.
final class MacPageGroup: NSObject, PageGroup, WKNavigationDelegate, WKUIDelegate {
    private let resources: AppResources, url: URL, part: String, events: PageGroupEvents
    /// Never on the screen: only something for the page to be in.
    private let hidden = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 16, height: 16), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var web: WKWebView?, windows: [String: MacPageOverlay] = [:], order: [String] = [], missing: Set<String> = []

    init(_ resources: AppResources, page: String, part: String, _ events: PageGroupEvents) {
        self.resources = resources; url = URL(string: "dscontrol://app/" + page)!; self.part = part; self.events = events
        hidden.isReleasedWhenClosed = false
        super.init()
    }
    func load(_ scripts: [String], parts names: [String]) {
        unload()
        for (name, window) in windows where !names.contains(name) { window.close(); windows[name] = nil }
        for name in names where windows[name] == nil {
            let window = MacPageOverlay(resources, page: part + "#" + name, size: CGSize(width: 16, height: 16), shadow: false, loaded: {})
            window.panel.animationBehavior = .none   // there at once and gone at once
            windows[name] = window
        }
        order = names; missing = Set(names)
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(NativeSchemeHandler(resources), forURLScheme: "dscontrol")
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        for script in scripts { config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)) }
        config.userContentController.addScriptMessageHandler(PageSays { [weak self] in self?.said($0) }, contentWorld: .page, name: "memoEditor")
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 16, height: 16), configuration: config)
        web.navigationDelegate = self; web.uiDelegate = self
        hidden.contentView = web
        self.web = web
        web.load(URLRequest(url: url))
    }
    func unload() {
        for window in windows.values { window.vanish(); window.unload() }
        guard let web else { return }
        self.web = nil
        web.navigationDelegate = nil; web.uiDelegate = nil; web.stopLoading()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        hidden.contentView = NSView()
    }
    func run(_ script: String, _ answer: ((Data?) -> Void)?) {
        guard let web else { answer?(nil); return }
        web.evaluateJavaScript(script) { value, error in
            let value = value ?? NSNull()
            answer?(error == nil && JSONSerialization.isValidJSONObject([value]) ? try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) : nil)
        }
    }
    func spot(_ name: String) -> (any PageSpot)? { windows[name] }
    func close() { unload(); windows.values.forEach { $0.close() }; windows = [:]; hidden.close() }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard webView === web, let asked = action.request.url, let name = asked.fragment, asked.absoluteString == "dscontrol://app/" + part + "#" + name, let window = windows[name] else { return nil }
        return window.adopt(configuration, delegate: self)
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let asked = action.request.url?.absoluteString.prefix { $0 != "#" }
        decisionHandler(asked.map(String.init) == (webView === web && action.targetFrame != nil ? url.absoluteString : "dscontrol://app/" + part) ? .allow : .cancel)
    }
    private func said(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "ready":
            guard let web, let names = (try? JSONEncoder().encode(order)).map({ String(decoding: $0, as: UTF8.self) }) else { return }
            web.evaluateJavaScript("window.__dsOpen(\(names))", completionHandler: nil)
        case "part":
            guard let name = message["name"] as? String, missing.remove(name) != nil, missing.isEmpty else { return }
            AppEngine.loop.post { [weak self] in if let self, web != nil, missing.isEmpty { events.loaded() } }
        default: events.message(message)
        }
    }
    /// Each view says so; once is enough.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard web != nil else { return }
        unload()
        AppEngine.loop.post { [events] in events.ended() }
    }
}

/// What a page says that needs no answer. WebKit's `didFinish` mostly comes before the page's script has run (22 of 24 times), so a
/// page says itself when it can be asked: `ready`.
private final class PageSays: NSObject, WKScriptMessageHandlerWithReply {
    private let said: ([String: Any]) -> Void
    init(_ said: @escaping ([String: Any]) -> Void) { self.said = said }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        replyHandler(nil, nil)
        let from = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, from.protocol == "dscontrol", from.host == "app", let body = message.body as? [String: Any] else { return }
        said(body)
    }
}

/// A clear panel and its page.
class MacPageWindow: NSObject, PageWindow, WKNavigationDelegate {
    let panel: NSPanel
    /// None while the page is let go of: a web view holds its process as long as it is there.
    fileprivate(set) var web: WKWebView?
    private let url: URL, size: CGSize, resources: AppResources
    fileprivate let loaded: () -> Void
    fileprivate var zoom = 1.0

    init(_ resources: AppResources, page: String, size: CGSize, panel: NSPanel, loaded: @escaping () -> Void) {
        url = URL(string: "dscontrol://app/" + page)!; self.size = size; self.resources = resources; self.loaded = loaded; self.panel = panel
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        super.init()
    }
    /// Puts a new web view into the window.
    func hold(_ web: WKWebView) { web.autoresizingMask = [.width, .height]; panel.contentView = web }

    func load(_ scripts: [String]) {
        let web = web ?? make()
        let content = web.configuration.userContentController
        content.removeAllUserScripts()
        for script in scripts { content.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)) }
        web.load(URLRequest(url: url))
    }
    private func make() -> WKWebView {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(NativeSchemeHandler(resources), forURLScheme: "dscontrol")
        let web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = self; web.pageZoom = zoom
        self.web = web
        hold(web)
        return web
    }
    func unload() {
        guard let web else { return }
        web.navigationDelegate = nil; web.stopLoading()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        if panel.contentView === web { panel.contentView = NSView(frame: web.frame) } else { web.removeFromSuperview() }
        self.web = nil
    }
    func run(_ script: String, _ answer: ((Data?) -> Void)?) {
        guard let web else { answer?(nil); return }
        web.evaluateJavaScript(script) { value, error in
            let value = value ?? NSNull()
            answer?(error == nil && JSONSerialization.isValidJSONObject([value]) ? try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) : nil)
        }
    }
    func put(_ frame: CGRect, scale: Double) {
        if zoom != scale { zoom = scale; web?.pageZoom = scale }
        stand(frame)
    }
    /// It is moved from here, not by the user.
    private(set) var standing = false
    private func stand(_ frame: CGRect) {
        standing = true; defer { standing = false }
        let at = NSRect(x: frame.minX, y: MacPageWindows.primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        if at.size == panel.frame.size { panel.setFrameOrigin(at.origin) } else { panel.setFrame(at, display: true) }
    }
    private var way: (link: CADisplayLink, path: @Sendable (Double) -> PageWindowLook?, done: () -> Void, began: Double?)?
    /// The screen's link, not the view's: that one stops while nothing of the window is seen, as at the start of a fade.
    func animate(_ path: @escaping @Sendable (Double) -> PageWindowLook?, _ done: @escaping () -> Void) {
        way?.link.invalidate(); way = nil
        guard let link = (panel.screen ?? NSScreen.main)?.displayLink(target: self, selector: #selector(step(_:))) else { done(); return }
        way = (link, path, done, nil)
        link.add(to: .main, forMode: .common)
    }
    @objc private func step(_ link: CADisplayLink) {
        guard let way, way.link === link else { return }
        let began = way.began ?? link.targetTimestamp
        self.way?.began = began
        guard let look = way.path(link.targetTimestamp - began) else { link.invalidate(); self.way = nil; way.done(); return }
        stand(look.frame); panel.alphaValue = look.alpha
    }
    func fade(_ alpha: Double) { panel.alphaValue = alpha }
    func appear() { OverlayLevel.lift(panel, worked: false) }
    func rise() { if panel.isVisible { appear() } }
    func vanish() { panel.orderOut(nil) }
    func close() { way?.link.invalidate(); way = nil; unload(); panel.close() }

    // MARK: WKNavigationDelegate

    /// The page never leaves: a file dropped beside a text box would otherwise open in its place.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url == url ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { AppEngine.loop.post { [weak self] in self?.loaded() } }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { ended() }
    func ended() { web?.load(URLRequest(url: url)) }
}

/// Only looked at: it never takes focus and lets clicks through, or (`pressed`) says where it was clicked.
final class MacPageOverlay: MacPageWindow {
    private let presses: Presses?
    init(_ resources: AppResources, page: String, size: CGSize, shadow: Bool, pressed: ((CGPoint) -> Void)? = nil, loaded: @escaping () -> Void) {
        presses = pressed.map(Presses.init)
        super.init(resources, page: page, size: size, panel: NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false), loaded: loaded)
        panel.hasShadow = shadow
        OverlayLevel.wear(panel, worked: false, pressed: pressed != nil)   // PF-03: over full-screen apps too
    }
    /// Its own page, not one of a group's, whose opener speaks for it.
    override func hold(_ web: WKWebView) {
        super.hold(web)
        if let presses {
            presses.frame = web.bounds; presses.autoresizingMask = [.width, .height]; presses.zoom = { [weak self] in self?.zoom ?? 1 }
            web.addSubview(presses)
        }
        guard web.navigationDelegate === self else { return }
        web.configuration.userContentController.addScriptMessageHandler(PageSays { [weak self] in
            if $0["type"] as? String == "ready" { AppEngine.loop.post { [weak self] in self?.loaded() } }
        }, contentWorld: .page, name: "memoEditor")
    }
    /// Over the page: a web view in a window that is never key swallows the first click.
    private final class Presses: NSView {
        private let pressed: (CGPoint) -> Void
        var zoom: () -> Double = { 1 }
        init(_ pressed: @escaping (CGPoint) -> Void) { self.pressed = pressed; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {
            let at = convert(event.locationInWindow, from: nil), zoom = zoom()
            guard bounds.contains(at) else { return }
            AppEngine.loop.post { [pressed] in pressed(CGPoint(x: at.x / zoom, y: at.y / zoom)) }
        }
    }
    /// Not yet: the page says when.
    override func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
    /// The view another page asked for (`MacPageGroup`): made of the configuration WebKit hands over, or it is not in that page's process.
    func adopt(_ configuration: WKWebViewConfiguration, delegate: any WKNavigationDelegate) -> WKWebView {
        let web = WKWebView(frame: NSRect(origin: .zero, size: panel.frame.size), configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = delegate; web.pageZoom = zoom
        self.web = web
        hold(web)
        return web
    }
}

/// The user works in it.
final class MacPagePanel: MacPageWindow, PagePanel, NSWindowDelegate {
    let events: PagePanelEvents
    private let isAida: Bool
    private var key: KeyPanel { panel as! KeyPanel }

    init(_ resources: AppResources, _ spec: PagePanelSpec, _ events: PagePanelEvents) {
        self.events = events
        isAida = spec.page == "aida.html"
        let frame = NSRect(origin: .zero, size: spec.size)
        card = spec.card.map { Card(frame: frame, $0) }
        super.init(resources, page: spec.page, size: spec.size, panel: KeyPanel(contentRect: frame, styleMask: spec.card == nil ? [.borderless, .nonactivatingPanel] : [.borderless, .nonactivatingPanel, .resizable],
                                                                              backing: .buffered, defer: false), loaded: events.loaded)
        if isAida {
            NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: NSApplication.didBecomeActiveNotification, object: NSApp)
            NotificationCenter.default.addObserver(self, selector: #selector(lostActivation), name: NSApplication.didResignActiveNotification, object: NSApp)
        }
        key.onCancel = { [weak self] in self?.settled(); events.closing() }
        panel.delegate = self; panel.title = spec.title   // not drawn: VoiceOver reads it
        OverlayLevel.wear(panel, worked: true)
        if let card, let least = spec.card?.least {
            panel.contentView = card
            panel.hasShadow = true; panel.isMovableByWindowBackground = true; panel.minSize = least
            return
        }
        // From the top, and the page keeps its size: the window may be cut from below on its way.
        let content = Content(frame: frame)
        let handle = Handle(frame: spec.handle)
        handle.taken = { [weak self] in self?.taken() }
        content.addSubview(handle)
        panel.contentView = content
    }
    private let card: Card?
    private func moved() {
        let at = panel.frame
        events.moved(CGRect(x: at.minX, y: MacPageWindows.primaryHeight - at.maxY, width: at.width, height: at.height))
    }
    // `performDrag` returns before the window has moved: the window server moves it, and the app may never hear that the button
    // went up. So its place is told once, when the button is up and the window has come to rest.
    /// Where it stood when the user took it by the handle; a card is taken by its ground, which AppKit does by itself.
    private var from: NSRect?, settling: Cancellation?
    private func taken() { from = panel.frame; settle() }
    func windowDidMove(_ notification: Notification) { if !standing, card != nil || from != nil { settle() } }
    func windowDidEndLiveResize(_ notification: Notification) { moved() }
    private func settle() {
        settling?.cancel()
        settling = AppEngine.loop.schedule(after: 0.05) { [weak self] in
            if NSEvent.pressedMouseButtons & 1 != 0 { self?.settle() } else { self?.settled() }
        }
    }
    private func settled() {
        guard settling != nil else { return }
        let still = from == panel.frame
        letGo()
        if !still { moved() }
    }
    /// It goes away, by its own way perhaps: from here on it is not the user who moves it.
    private func letGo() { settling?.cancel(); settling = nil; from = nil }
    func dress(_ ground: PageGround) { card?.wear(ground); panel.appearance = NSAppearance(named: ground.dark ? .darkAqua : .aqua) }

    override func hold(_ web: WKWebView) {
        web.configuration.userContentController.addScriptMessageHandler(Relay(self), contentWorld: .page, name: "memoEditor")
        if let card { card.hold(web) } else {
            web.autoresizingMask = []
            panel.contentView?.addSubview(web, positioned: .below, relativeTo: nil)   // the handle is over it
        }
        if panel.isVisible { panel.makeFirstResponder(web) }
    }
    func focus() { panel.makeFirstResponder(web) }
    override func appear() {
        key.takesKeys = true; panel.ignoresMouseEvents = false
        OverlayLevel.lift(panel, worked: true)
        panel.makeKey()
        panel.makeFirstResponder(web)
        appeared = AppEngine.clock.now
    }
    private var appeared = -Double.infinity
    /// Not while the user types in it and nothing covers it: the input method's window is over it, perhaps on the same level.
    override func rise() {
        let settling = AppEngine.clock.now - appeared < 2 * PageFront.settling.last!
        guard key.takesKeys, panel.isVisible, settling || !panel.isKeyWindow || !OverlayLevel.stands(panel) else { return }
        OverlayLevel.lift(panel, worked: true)
    }
    // A nonactivating panel can type over another app, but macOS Dictation needs its owner
    // active. Only borrow activation for the system shortcut, never for an input method.
    private var previousApp: NSRunningApplication?
    private var pendingDictation: (() -> Void)?
    private var activationTimeout: Cancellation?

    // A key nonactivating panel can make NSApp.isActive true while another app is still frontmost.
    static func prepareDictation(_ send: @escaping () -> Void) {
        guard let chat = NSApp?.keyWindow?.delegate as? MacPagePanel, chat.isAida,
              let front = NSWorkspace.shared.frontmostApplication, front != .current,
              let plan = Desktop.session.configuration.macros["dictation_toggle"]?.onMac,
              matchesDictation(plan, shortcuts: UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"))
        else { send(); return }
        guard chat.pendingDictation == nil else { return }
        chat.previousApp = front
        chat.pendingDictation = send
        chat.activationTimeout = AppEngine.loop.schedule(after: 0.5) { [weak chat] in chat?.lostActivation() }
        NSApp.activate()
    }

    static func matchesDictation(_ plan: Configuration.KeyPlan, shortcuts: [String: Any]?) -> Bool {
        // macOS symbolic hot key 164: character, virtual key code, modifier mask.
        guard let entry = shortcuts?["164"] as? [String: Any], entry["enabled"] as? Bool == true,
              let value = entry["value"] as? [String: Any], let keys = value["parameters"] as? [Int],
              keys.count == 3 else { return false }
        return keys[1] == Int(plan.code) && keys[2] == Int(plan.flags.rawValue)
    }

    @objc private func becameActive() {
        guard let send = pendingDictation, NSWorkspace.shared.frontmostApplication == .current else { return }
        activationTimeout?.cancel()
        pendingDictation = nil
        guard key.takesKeys, panel.isVisible else { lostActivation(); return }
        panel.makeKey()
        focus()
        if panel.isKeyWindow { send() }
    }

    @objc private func lostActivation() {
        activationTimeout?.cancel()
        pendingDictation = nil
        previousApp = nil
    }

    private func returnActivation() {
        defer { lostActivation() }
        guard let app = previousApp, !app.isTerminated, NSWorkspace.shared.frontmostApplication == .current, panel.isKeyWindow else { return }
        app.activate(options: [])
    }

    /// The keyboard goes back to the app in front when the window that has it is ordered out. This one stays in view, so a window
    /// nobody sees takes the keyboard from it and is ordered out instead.
    func handBack() {
        returnActivation()
        letGo()
        panel.ignoresMouseEvents = true
        OverlayLevel.leave(panel)
        guard panel.isKeyWindow else { key.takesKeys = false; return }
        let relay = KeyPanel(contentRect: NSRect(origin: panel.frame.origin, size: NSSize(width: 1, height: 1)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        relay.isReleasedWhenClosed = false; relay.level = panel.level; relay.alphaValue = 0; relay.hasShadow = false; relay.ignoresMouseEvents = true
        relay.collectionBehavior = panel.collectionBehavior
        relay.makeKeyAndOrderFront(nil)
        key.takesKeys = false
        relay.orderOut(nil)
    }
    override func vanish() { returnActivation(); letGo(); super.vanish() }
    var focused: Bool { panel.isKeyWindow }
    override func ended() { events.ended() }

    /// The ground of a card: its colour over the blur of what is behind, rounded.
    private final class Card: NSVisualEffectView {
        private let paper = NSView(), margin: CGFloat
        init(frame: NSRect, _ card: PageCard) {
            margin = card.margin
            super.init(frame: frame)
            material = .popover; state = .active; blendingMode = .behindWindow
            wantsLayer = true; layer?.masksToBounds = true
            layer?.cornerRadius = AwayShape.panel   // SHAPE-11 (design.md §3.17 客场)
            // Over the blur: the material would draw its own grey on top of a layer colour.
            paper.wantsLayer = true; paper.frame = bounds; paper.autoresizingMask = [.width, .height]
            addSubview(paper)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        func hold(_ web: WKWebView) {
            web.frame = bounds.insetBy(dx: margin, dy: margin); web.autoresizingMask = [.width, .height]
            addSubview(web)
        }
        func wear(_ ground: PageGround) { paper.layer?.backgroundColor = CGColor(srgbRed: ground.red, green: ground.green, blue: ground.blue, alpha: ground.opacity) }
    }
    private final class Content: NSView { override var isFlipped: Bool { true } }
    /// What the window is dragged by; it stays where it is left.
    private final class Handle: NSView {
        var taken: () -> Void = {}
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { taken(); window?.performDrag(with: event) }
    }
    /// WebKit keeps its message handlers; this one holds the window weakly so the two do not keep each other.
    private final class Relay: NSObject, WKScriptMessageHandlerWithReply {
        weak var owner: MacPagePanel?
        init(_ owner: MacPagePanel) { self.owner = owner }
        /// Only from the page itself, in its main frame.
        private static func trusted(_ message: WKScriptMessage) -> Bool {
            message.frameInfo.isMainFrame && message.frameInfo.securityOrigin.protocol == "dscontrol" && message.frameInfo.securityOrigin.host == "app"
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
            guard Self.trusted(message), let owner else { replyHandler(nil, "not allowed"); return }
            guard let body = message.body as? [String: Any] else { replyHandler(nil, "bad message"); return }
            owner.events.message(body, replyHandler)
        }
    }
}

/// A borderless panel that can take the keyboard, so the input method types into it.
final class KeyPanel: NSPanel {
    /// Esc that the page did not take.
    var onCancel: () -> Void = {}
    var takesKeys = true
    override var canBecomeKey: Bool { takesKeys }
    override func cancelOperation(_ sender: Any?) { onCancel() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { super.performKeyEquivalent(with: event) || EditingKeys.perform(event) }
}
