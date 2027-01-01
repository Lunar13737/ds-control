import AppKit
import WebKit
import PAL

/// Only the bundled main frame can send settings actions. No remote clients,
/// arbitrary key injection or agent approval are exposed to the page.
final class Dashboard: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 780),
                          styleMask: [.titled,.closable,.miniaturizable,.resizable],
                          backing: .buffered, defer: false)
    var returnToMain: () -> Void = {}
    var received: (String,String) -> Void = { _,_ in }
    private let page: URL
    private let web: WKWebView
    private(set) var ready = false
    private var last: Data?
    private var inFlight = false
    private var nextFrame = 0.0
    init(page: URL, title: String = ProcessInfo.processInfo.processName) {
        self.page = page
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(self, name: "xbox")
        web.navigationDelegate = self
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 980, height: 680)
        window.title = title
        window.contentView = web
        window.center()
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        last = nil
    }

    func finish() {
        // WKUserContentController otherwise keeps the entire dashboard alive.
        received = { _, _ in }
        web.configuration.userContentController.removeScriptMessageHandler(forName: "xbox")
        web.navigationDelegate = nil
        web.stopLoading()
        window.delegate = nil
        window.orderOut(nil)
    }
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.standardizedFileURL == page.standardizedFileURL ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        received("pause", "")
        webView.reload()
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === web,
              message.frameInfo.request.url?.standardizedFileURL == page.standardizedFileURL,
              let body = message.body as? [String:String], let action = body["action"] else { return }
        if action == "ready" { ready = true; last = nil }
        if action == "main" { returnToMain(); return }
        received(action, body["value"] ?? "")
    }
    func update(_ frame: @autoclosure () -> [String:Any], now: Double) {
        guard ready, window.isVisible, !inFlight, now >= nextFrame else { return }
        nextFrame = now + 1.0/60
        guard let data = try? JSONSerialization.data(withJSONObject: frame(), options: .sortedKeys),
              data != last else { return }
        last = data
        inFlight = true
        web.evaluateJavaScript("window.xboxUpdate(" + String(decoding: data, as: UTF8.self) + ")") {
            [weak self] _, error in
            self?.inFlight = false
            if error != nil { self?.last = nil }
        }
    }

    func pad(_ key: String, nonce: String) {
        guard ready, ["a","b","x","y","left","right","up","down","lt","rt","lb","rb"].contains(key) else { return }
        // Never allow an edge queued before a stop to activate a newer Enable button.
        web.callAsyncJavaScript("window.xboxPad(key, nonce)", arguments: ["key": key, "nonce": nonce],
                                in: nil, in: .page, completionHandler: nil)
    }

    /// Isolated smoke mode never starts GameController, audio or desktop output.
    func smoke() {
        // A UI-only fixture. This object has no reference to the live controller,
        // ledger, stop self-test or approval gate.
        if CommandLine.arguments.contains("--fixture") {
            var data = ControllerBridge.payload(family: "xbox", session: "fixture", state: "connected",
                                                link: "ble", sample: .init(buttons: ["lb","a"], lx: 0.74, ly: 0.53,
                                                                           rx: -0.32, ry: -0.61, lt: 0.5, rt: 0.92))
            data["step"] = 4
            data["language"] = "zh-Hans"
            data["layer"] = "lb"
            update(data, now: ProcessInfo.processInfo.systemUptime)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.inspect(true) }
        } else { inspect(false) }
    }

    private func inspect(_ fixture: Bool) {
        let script = """
        (() => {
          const box = document.querySelector('h1')
          return JSON.stringify({ ready: !!window.xboxUpdate && !!window.xboxPad,
            text: box?.innerText, lang: document.documentElement.lang,
            pressed: !!document.querySelector('.b-xbox-scene[data-layer="lb"] [data-channel="a"][data-down="true"]'),
            controls: document.querySelectorAll('button').length,
            svg: document.querySelectorAll('svg').length,
            width: innerWidth, scroll: document.documentElement.scrollWidth })
        })()
        """
        web.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self, self.ready, let json = result as? String,
                  let frame = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String:Any],
                  frame["ready"] as? Bool == true, frame["pressed"] as? Bool == fixture,
                  (!fixture || frame["lang"] as? String == "zh-Hans"), (frame["controls"] as? Int ?? 0) > 2,
                  (frame["svg"] as? Int ?? 0) > 0 else {
                print("WebKit check failed", result ?? "nil")
                exit(2)
            }
            print(json)
            self.web.takeSnapshot(with: nil) { image, _ in
                if let tiff = image?.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: fixture ? "xbox-fixture.png" : "xbox-start.png"))
                }
                exit(image == nil ? 1 : 0)
            }
        }
    }
}

extension Dashboard: NSWindowDelegate {
    // Closing this panel must not take focus away from DS Control's other windows.
    private func returnFocusIfNeeded() {
        guard NSApp.isActive, !NSApp.windows.contains(where: {
            $0 !== window && $0.isVisible && !$0.isMiniaturized && $0.canBecomeMain
        }) else { return }
        NSApp.deactivate()
    }

    func windowWillClose(_ notification: Notification) {
        returnToMain()
        returnFocusIfNeeded()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        returnFocusIfNeeded()
    }
}
