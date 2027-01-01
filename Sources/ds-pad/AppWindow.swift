import AppKit
import WebKit
import DSConfig

/// Injectable WebKit SDK operations; production uses the SDK directly.
struct AppWindowWebKit {
    var create:(WKWebViewConfiguration)->WKWebView = {TitleBarWebView(frame:.zero,configuration:$0)}
    var load:(WKWebView,URLRequest)->Void = {view,request in view.load(request)}
    var call:(WKWebView,String,[String:Any],@escaping (Result<Any,Error>)->Void)->Void = {view,script,arguments,completion in
        view.callAsyncJavaScript(script,arguments:arguments,in:nil,in:.page,completionHandler:completion)
    }
}

final class NativeSchemeHandler:NSObject,WKURLSchemeHandler {
    let resources:AppResources
    private let worker=DispatchQueue(label:"dscontrol.ui-resources",qos:.utility)
    private var active=Set<ObjectIdentifier>()
    /// Design MEMO-MD R4: `dscontrol://memo/图片/<name>` is a note's image, looked up (on the main thread) in the notes folder.
    let memoImage:(String)->URL?
    init(_ resources:AppResources,memoImage:@escaping (String)->URL? = {MemoSession.shared.store.image($0)}) {self.resources=resources;self.memoImage=memoImage}
    func webView(_ webView:WKWebView,start urlSchemeTask:WKURLSchemeTask) {
        let id=ObjectIdentifier(urlSchemeTask);active.insert(id)
        let request=urlSchemeTask.request
        let image=request.url.flatMap(AppResources.memoImageName).flatMap(memoImage)
        worker.async { [weak self] in
            guard let self else {return}
            let result=Result {() throws -> AppResources.Resource in
                guard let url=request.url else {throw AppResources.Failure.forbidden}
                if url.host=="memo" {
                    guard request.httpMethod ?? "GET" == "GET",let image else {throw AppResources.Failure.missing}
                    return try AppResources.image(image,most:MemoStore.maxFileBytes)
                }
                return try self.resources.read(url,method:request.httpMethod ?? "GET")
            }
            AppEngine.loop.post {
                guard self.active.remove(id) != nil else {return}
                do {
                    let resource=try result.get()
                    let response=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:"HTTP/1.1",headerFields:[
                        "Content-Type":resource.mime,"Content-Security-Policy":AppResources.csp,"X-Content-Type-Options":"nosniff","Cache-Control":"no-store"])!
                    urlSchemeTask.didReceive(response);urlSchemeTask.didReceive(resource.data);urlSchemeTask.didFinish()
                } catch {urlSchemeTask.didFailWithError(error)}
            }
        }
    }
    func webView(_ webView:WKWebView,stop urlSchemeTask:WKURLSchemeTask) {active.remove(ObjectIdentifier(urlSchemeTask))}
}

private final class WeakScriptHandler:NSObject,WKScriptMessageHandler {
    weak var owner:NativeAppWindow?
    init(_ owner:NativeAppWindow) {self.owner=owner}
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage) {owner?.message(message)}
}

/// The main window with its WebView. What it and the page tell each other is DSRuntime's `AppWindowPage`.
final class NativeAppWindow:NSObject,AppWindowFrame,NSWindowDelegate,WKNavigationDelegate {
    weak var page:AppWindowPage?
    private let resources:AppResources
    private let webKit:AppWindowWebKit
    private let window:NSWindow
    private var web:WKWebView?
    private var listening=false
    private var observers:[NSObjectProtocol]=[]
    /// TASTE-805: the frame wears the page's theme.
    private var theme:ThemeHub.Following?
    init(resources:AppResources,webKit:AppWindowWebKit) {
        self.resources=resources;self.webKit=webKit
        let screen=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1180,height:808)
        let width=min(1180,screen.width),height=min(780,max(1,screen.height-28))
        window=EditingWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        super.init()
        // SHAPE-09: the title is not drawn (WindowShell), but the window keeps it for the Window menu and Mission Control.
        window.title=AppPolicy.appName;window.isReleasedWhenClosed=false
        window.minSize=NSSize(width:min(960,screen.width),height:min(640,screen.height));window.center();window.delegate=self
        WindowShell.prepare(window)
        theme=ThemeHub.shared.follow { [weak self] theme in guard let self else {return};WindowShell.dress(self.window,self.web,theme) }
        let center=NotificationCenter.default
        // TASTE-902: back from System Settings, the next sample builds the status again (the permission just given).
        observers.append(center.addObserver(forName:NSApplication.didBecomeActiveNotification,object:nil,queue:.main) { [weak self] _ in self?.page?.activated() })
        observers.append(center.addObserver(forName:NSApplication.didHideNotification,object:nil,queue:.main) { [weak self] _ in self?.page?.opened(false) })
        observers.append(center.addObserver(forName:NSApplication.didUnhideNotification,object:nil,queue:.main) { [weak self] _ in
            guard let self,self.window.isVisible,!self.window.isMiniaturized else {return};self.page?.opened(true)
        })
    }
    func show() {
        if window.isMiniaturized {window.deminiaturize(nil)}
        window.makeKeyAndOrderFront(nil);NSApplication.shared.activate(ignoringOtherApps:true);page?.opened(true);lightsMoved()
    }
    func load(_ scripts:[String]) {
        web?.navigationDelegate=nil;web?.stopLoading()
        let config=WKWebViewConfiguration();config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(NativeSchemeHandler(resources),forURLScheme:"dscontrol")
        lightsEnd=WindowShell.placeLights(window)
        XboxPresentation.loading(diagnostics: checkXboxLaunch)
        for script in [XboxPresentation.bootstrap, XboxPresentation.quickStart()]+scripts+[WindowShell.script(lightsEnd:lightsEnd)] {
            config.userContentController.addUserScript(WKUserScript(source:script,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        }
        config.userContentController.add(WeakScriptHandler(self),name:"dsControlLifecycle")
        config.userContentController.add(WeakScriptHandler(self),name:"dsXbox")
        let view=webKit.create(config)
        XboxPresentation.track(view)
        view.navigationDelegate=self;web=view;window.contentView=view
        if let current=ThemeHub.shared.current {WindowShell.dress(window,view,current)}
        webKit.load(view,URLRequest(url:URL(string:AppWindowPage.address)!))
    }
    /// The page cannot post on `dsControl` before it is wanted: the handler is not there.
    func listen(_ on:Bool) {
        guard let web else {return}
        if listening {web.configuration.userContentController.removeScriptMessageHandler(forName:"dsControl")}
        listening=on
        if on {web.configuration.userContentController.add(WeakScriptHandler(self),name:"dsControl")}
    }
    func run(_ expression:String,_ values:[(name:String,json:Data)],_ done:@escaping (Data?)->Void) {
        guard let web else {done(nil);return}
        var arguments:[String:Any]=[:]
        for value in values {
            guard let read=try? JSONSerialization.jsonObject(with:value.json,options:.fragmentsAllowed) else {done(nil);return}
            arguments[value.name]=read
        }
        webKit.call(web,"return "+expression,arguments) { result in
            switch result {
            case .success(let value):
                done(JSONSerialization.isValidJSONObject(value) ? try? JSONSerialization.data(withJSONObject:value) : Data("null".utf8))
            case .failure:done(nil)
            }
        }
    }
    func message(_ message:WKScriptMessage) {
        let origin=message.frameInfo.securityOrigin
        guard message.webView === web,origin.protocol=="dscontrol",origin.host=="app",origin.port==0,
              let url=message.frameInfo.request.url,AppResources.allowed(url) else {return}
        if message.name=="dsControlLifecycle", message.frameInfo.isMainFrame,
           (message.body as? [String:Any])?["type"] as? String == "ready", let web {
            XboxPresentation.ready(web)
        }
        if message.name=="dsXbox" {
            guard message.frameInfo.isMainFrame, let action = message.body as? String else { return }
            if XboxPresentation.diagnostics { XboxPresentation.rendered(action) }
            // Acknowledging the drawer can follow the guide taking focus.
            if action == "quickStartSeen", listening { XboxPresentation.didReadQuickStart(); return }
            // Apply may finish after this window leaves the foreground.
            if action.hasPrefix("plan:"), listening {
                ControllerPreferences().record(String(action.dropFirst(5)))
                return
            }
            guard listening, inFront else { return }
            MainActor.assumeIsolated {
                switch action {
                case "family:auto": xboxPanel?.choose(.auto)
                case "family:xbox": xboxPanel?.choose(.xbox)
                case "family:dualsense": xboxPanel?.choose(.dualsense)
                case "open": xboxPanel?.show()
                case "testGrips": xboxPanel?.testGrips()
                case "pause": xboxPanel?.pause()
                case "resume": xboxPanel?.resume()
                case "desktop":
                    guard xboxPanel?.connected == true, !connection.xboxIsPaused,
                          connection.accepting, connection.xboxOutputAllowed() else { return }
                    NSApp.hide(nil)
                default: break
                }
            }
            return
        }
        if message.name=="dsControl" {guard listening else {return}}
        page?.message(message.name,message.body,mainFrame:message.frameInfo.isMainFrame,url:url)
    }
    var lowered:Bool {false}
    /// TASTE-106: Low Power Mode draws 全息 and 辉光 as 平涂; the page follows it (ui/src/theme/degrade.ts).
    var savesPower:Bool {ProcessInfo.processInfo.isLowPowerModeEnabled}
    func followPower(_ changed:@escaping ()->Void) {
        observers.append(NotificationCenter.default.addObserver(forName:Notification.Name.NSProcessInfoPowerStateDidChange,object:nil,queue:.main) { _ in changed() })
    }
    var inFront:Bool {
        NSApplication.shared.isActive && window.isKeyWindow && window.isVisible && !window.isMiniaturized
    }
    /// Into the Dock, then the app steps back so the app behind gets the keyboard again.
    func minimize() {
        window.miniaturize(nil)
        NSApplication.shared.hide(nil)
    }
    var takesInput:Bool {
        web != nil && inFront && NSApplication.shared.modalWindow == nil && window.attachedSheet == nil
    }
    func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard navigationAction.targetFrame?.isMainFrame==true,let url=navigationAction.request.url else {decisionHandler(.cancel);return}
        let start=AppWindowPage.start(url,reload:navigationAction.navigationType == .reload)
        decisionHandler(start == .go ? .allow : .cancel)
        page?.instead(start)
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {if webView === web {page?.failed()}}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {if webView === web {page?.failed()}}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {if webView === web {page?.terminated()}}
    func fail(text:String,button title:String) {
        web?.navigationDelegate=nil;web?.stopLoading();web=nil
        let container=NSView(),label=NSTextField(labelWithString:text),button=NSButton(title:title,target:self,action:#selector(retry))
        label.translatesAutoresizingMaskIntoConstraints=false;button.translatesAutoresizingMaskIntoConstraints=false
        container.addSubview(label);container.addSubview(button)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo:container.centerXAnchor),label.centerYAnchor.constraint(equalTo:container.centerYAnchor),
                                     button.topAnchor.constraint(equalTo:label.bottomAnchor,constant:16),button.centerXAnchor.constraint(equalTo:container.centerXAnchor)])
        window.contentView=container
    }
    @objc private func retry() {page?.retry()}
    func windowWillClose(_ notification:Notification) {page?.opened(false)}
    // SHAPE-09: AppKit lays the title bar out again on these; the lights go back into the top bar, and the page is told
    // where they end (nothing to leave room for in full screen).
    func windowDidResize(_ notification:Notification) {lightsMoved()}
    func windowDidEnterFullScreen(_ notification:Notification) {lightsMoved()}
    func windowDidExitFullScreen(_ notification:Notification) {lightsMoved()}
    private var lightsEnd:CGFloat = -1
    private func lightsMoved() {
        let end=WindowShell.placeLights(window)
        guard end != lightsEnd,let web else {return}
        lightsEnd=end
        webKit.call(web,WindowShell.lightsScript,["end":Double(end)]) {_ in}
    }
    func windowDidMiniaturize(_ notification:Notification) {page?.opened(false)}
    func windowDidDeminiaturize(_ notification:Notification) {page?.opened(true)}
    func windowDidBecomeKey(_ notification:Notification) {page?.check()}
    func windowDidChangeOcclusionState(_ notification:Notification) {page?.check()}
    var sight:WindowSight {
        let front=inFront
        // Public, and without a permission: only names and pictures of windows need one.
        let told=front ? nil : (CGWindowListCopyWindowInfo([.optionIncludingWindow],CGWindowID(window.windowNumber)) as? [[String:Any]])?.first?["kCGWindowBounds"] as? [String:Double]
        return WindowSight(front:front,seen:window.occlusionState.contains(.visible),size:window.frame.size,
                           drawn:told.map {CGSize(width:$0["Width"] ?? 0,height:$0["Height"] ?? 0)})
    }
    deinit {
        listen(false);web?.stopLoading()
        for observer in observers {NotificationCenter.default.removeObserver(observer)}
    }
}

/// ⌘X ⌘C ⌘V ⌘A ⌘Z ⇧⌘Z in this app's windows, sent straight to the focused text (the WebView or a native field).
/// The 编辑 menu does the same when it gets the keys; a non-activating panel (the memo panel) and a window shown
/// while another app is active may never pass them to the menu, and typing there must still edit normally.
enum EditingKeys {
    static func perform(_ event:NSEvent)->Bool {
        guard event.type == .keyDown else {return false}
        let flags=event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock,.numericPad,.function])
        let key=event.charactersIgnoringModifiers?.lowercased() ?? ""
        let action:String?
        switch (flags,key) {
        case ([.command],"x"):action="cut:"
        case ([.command],"c"):action="copy:"
        case ([.command],"v"):action="paste:"
        case ([.command],"a"):action="selectAll:"
        case ([.command],"z"):action="undo:"
        case ([.command,.shift],"z"):action="redo:"
        default:action=nil
        }
        guard let action else {return false}
        return NSApplication.shared.sendAction(Selector(action),to:nil,from:nil)
    }
}
/// TASTE-805: the window's frame in the theme. The title bar takes no colour of its own: it shows the window's background,
/// which is the theme's 底, and the frame's appearance follows the theme's light or dark so a dark theme has no light rim
/// and the traffic lights stay readable. The page draws everything inside.
/// SHAPE-09 (design.md §3.17 名字在顶栏): the page's top bar is the title bar. No title text; the page runs under the
/// title bar; the traffic lights stand in the middle of the bar's left end, and the page puts the name right of them.
enum WindowShell {
    /// The page's top bar (`BARS.top` in ui/src/shell/windowLayout.ts) and where the lights start in it.
    static let bar:CGFloat=76, lightsLeft:CGFloat=20
    /// Once, at creation: a title bar that shows the window background instead of drawing its own, and draws no title.
    static func prepare(_ window:NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent=true
        window.titlebarSeparatorStyle = .none
    }
    /// The lights in the top bar: the title bar's container made as high as the bar, the buttons centred in it and moved
    /// to `lightsLeft`, their spacing kept. AppKit puts them back when it lays the title bar out again (a resize, full
    /// screen), so this runs after each. Returns where the lights end, from the window's left; 0 in full screen (they are
    /// hidden there, and the name then starts at the bar's own edge).
    @discardableResult static func placeLights(_ window:NSWindow)->CGFloat {
        let buttons=[NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton].compactMap {window.standardWindowButton($0)}
        guard !window.styleMask.contains(.fullScreen),let first=buttons.first,let titlebar=first.superview,let container=titlebar.superview else {return 0}
        var frame=container.frame
        frame.size.height=bar;frame.origin.y=window.frame.height-bar
        container.frame=frame
        titlebar.frame=container.bounds
        let shift=lightsLeft-first.frame.minX
        for button in buttons {button.setFrameOrigin(NSPoint(x:button.frame.minX+shift,y:((bar-button.frame.height)/2).rounded()))}
        return buttons.last.map {$0.frame.maxX} ?? 0
    }
    /// At the page's start: where the lights end (`--lights-end`).
    static func script(lightsEnd:CGFloat)->String {
        "document.documentElement.style.setProperty('--lights-end', '\(Int(lightsEnd))px');"
    }
    /// The lights moved (`end`, points): the name moves with them.
    static let lightsScript="document.documentElement.style.setProperty('--lights-end', Math.round(end) + 'px'); return true"
    /// True when (`x`, `y`) on the page is an empty part of the title bar: inside `[data-window-drag]` and on nothing that
    /// can be pressed or typed into.
    static let emptyBarScript=AppWindowBar.empty
    /// A double click on the title bar does what the system's setting says (Desktop & Dock › double-click a window's
    /// title bar): fill (zoom), minimize, or nothing.
    static func doubleClick(_ window:NSWindow,defaults:UserDefaults = .standard) {
        switch defaults.string(forKey:"AppleActionOnDoubleClick") {
        case "Minimize"?:window.performMiniaturize(nil)
        case "None"?,"No Action"?:break
        case nil where defaults.bool(forKey:"AppleMiniaturizeOnDoubleClick"):window.performMiniaturize(nil)
        default:window.performZoom(nil)
        }
    }
    static func dress(_ window:NSWindow,_ web:WKWebView?,_ theme:DerivedTheme) {
        let paper=theme.nsColor(.paper)
        window.appearance=NSAppearance(named:theme.dark ? .darkAqua : .aqua)
        window.backgroundColor=paper
        // What shows past the page's edges while it bounces or before it paints.
        web?.underPageBackgroundColor=paper
    }
}

/// SHAPE-09: the page under the title bar is the title bar. A press on an empty part of the top bar drags the window,
/// a double click there acts as the system says; anywhere else the page has the mouse as before. The page is asked after
/// it has the press (`emptyBarScript`), so what can be pressed in the bar works as it always did.
final class TitleBarWebView:WKWebView {
    override func mouseDown(with event:NSEvent) {
        super.mouseDown(with:event)
        let point=convert(event.locationInWindow,from:nil),y=isFlipped ? point.y : bounds.height-point.y
        guard y<=WindowShell.bar,event.type == .leftMouseDown else {return}
        callAsyncJavaScript(WindowShell.emptyBarScript,arguments:["x":Double(point.x),"y":Double(y)],in:nil,in:.page) { [weak self] result in
            guard case .success(let empty)=result,empty as? Bool==true,let window=self?.window else {return}
            if event.clickCount==2 {WindowShell.doubleClick(window)} else if event.clickCount==1 {window.performDrag(with:event)}
        }
    }
}

final class EditingWindow:NSWindow {
    override func performKeyEquivalent(with event:NSEvent)->Bool {super.performKeyEquivalent(with:event) || EditingKeys.perform(event)}
}
