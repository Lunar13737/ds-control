import AppKit
import ApplicationServices
import PlatformHost
import AVFoundation
import ServiceManagement
import UniformTypeIdentifiers

struct AppSystemAccess {
    var accessibility:()->Bool = { AXIsProcessTrusted() }
    var posting:()->Bool = { CGPreflightPostEventAccess() }
    static var trustedAtLaunch: Bool?
    var initiallyTrusted:()->Bool? = { AppSystemAccess.trustedAtLaunch }

    /// The AX grant can become visible before event posting does. Reuse
    /// the guide's relaunch action only on a fresh grant, never in a loop.
    func accessibilityState(xbox: Bool = L10n.xboxLayout) -> String {
        guard accessibility() else { return "denied" }
        guard xbox, !posting() else { return "authorized" }
        return initiallyTrusted() == false ? "needsRestart" : "denied"
    }
    var inputMonitoring:()->Bool = {CGPreflightListenEventAccess()}
    /// TASTE-902: Input Monitoring as it was when this process started. Given since, the system only lets a new process
    /// read the controller, so the status says `needsRestart` until the App is opened again.
    static var inputMonitoringAtLaunch:Bool?
    var inputMonitoringAtLaunch:()->Bool? = {AppSystemAccess.inputMonitoringAtLaunch}
    /// TASTE-902: whether this Mac has shown the first-run guide, kept by the App (not the page's web storage).
    var firstRunSeen:()->Bool = {UserDefaults.standard.bool(forKey:"firstRunSeen")}
    var seeFirstRun:()->Void = {UserDefaults.standard.set(true,forKey:"firstRunSeen")}
    /// TASTE-902: quit and open the App again (for Input Monitoring). Only a packaged App can; the waiting shell gives
    /// up after 20 s, so a quit that was cancelled never reopens it later.
    var relaunch:()->Bool = {
        guard PlatformHost.relaunch.relaunchAfterExit() else {return false}
        PlatformHost.quit()
        return true
    }
    /// What the status says for Input Monitoring.
    func inputMonitoringState()->String {
        guard inputMonitoring() else {return "unknown"}
        return inputMonitoringAtLaunch() == false ? "needsRestart":"authorized"
    }
    var microphone:()->AppPolicy.Permission = {
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .authorized:return .authorized
        case .denied:return .denied
        case .restricted:return .restricted
        case .notDetermined:return .notRequested
        @unknown default:return .unknown
        }
    }
    var loginStatus:()->SMAppService.Status = {SMAppService.mainApp.status}
    var loginChange:(Bool)throws->Void = {enabled in
        if enabled {try SMAppService.mainApp.register()} else {try SMAppService.mainApp.unregister()}
    }
    var open:(URL)->Bool = {PlatformHost.shell.open($0)}
    var revealLogs:(URL)->Bool = {PlatformHost.shell.reveal($0.path)}
    var copyDiagnostics:(URL)->Bool = {
        NSPasteboard.general.clearContents();return NSPasteboard.general.setString(Diagnostics.collect(logs:$0),forType:.string)
    }
    /// One Profile file in and out. The page builds and checks the content; these only touch the disk.
    var saveFile:(Data,String)->Bool = { data,name in
        let panel=NSSavePanel();panel.nameFieldStringValue=name;panel.allowedContentTypes=[.json]
        guard panel.runModal() == .OK,let url=panel.url else {return false}
        return (try? data.write(to:url,options:.atomic)) != nil
    }
    var chooseFolder:()->URL? = {
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true;panel.prompt=L10n.t("app.appMenu.chooseFolder.action")
        return panel.runModal() == .OK ? panel.url:nil
    }
    /// An app counts as one file here; a command in a hidden folder (`~/.local/bin`) is shown too.
    var chooseProgram:()->URL? = {
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.showsHiddenFiles=true;panel.prompt=L10n.t("app.appMenu.chooseProgram.action")
        return panel.runModal() == .OK ? panel.url:nil
    }
    var openFile:()->Data? = {
        let panel=NSOpenPanel();panel.allowedContentTypes=[.json];panel.allowsMultipleSelection=false
        guard panel.runModal() == .OK,let url=panel.url,
              let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=262144 else {return nil}
        return try? Data(contentsOf:url)
    }
    /// Design MEMO-RICH R3, R7: a drop leaves what was dragged on the drag pasteboard, so the bytes never cross the bridge.
    var dragFiles:()throws->[(data:Data,name:String)] = {try AppSystemAccess.files(on:NSPasteboard(name:.drag))}
    /// Design MEMO-RICH R1, R7: the files picked in the open panel, any kind, several at once.
    var openFiles:()throws->[(data:Data,name:String)] = {
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=true;panel.prompt=L10n.t("app.appMenu.insertFiles.action")
        guard panel.runModal() == .OK else {return []}
        return try panel.urls.compactMap(AppSystemAccess.file(at:))
    }
    /// The files on a pasteboard (folders left out); with none, a picture's data (dragged out of a web page) as PNG or JPEG.
    static func files(on board:NSPasteboard)throws->[(data:Data,name:String)] {
        let urls=(board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []
        if !urls.isEmpty {return try urls.compactMap(file(at:))}
        for (type,ext) in [(NSPasteboard.PasteboardType.png,"png"),(NSPasteboard.PasteboardType("public.jpeg"),"jpg")] {
            if let data=board.data(forType:type) {return [(data,L10n.t("app.appMenu.pastedImage.name", ["ext": ext]))]}
        }
        if let tiff=board.data(forType:.tiff) {return png(tiff).map {[($0,"图片.png")]} ?? []}   // l10n: data (a name on disk and in note links, never translated)
        return []
    }
    static func png(_ data:Data)->Data? {NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:])}
    static func file(at url:URL)throws->(data:Data,name:String)? {
        try MemoAccess.file(at:url) {data,type in UTType(filenameExtension:type)?.conforms(to:.image) == true ? png(data):nil}
    }
    var requestAccessibility:()->Void = {
        let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        _=AXIsProcessTrustedWithOptions(options)
    }
    var requestInputMonitoring:()->Void = {_=CGRequestListenEventAccess()}
    var requestMicrophone:()->Void = {AVCaptureDevice.requestAccess(for:.audio) {_ in}}
    func permissionPane(_ pane:String) -> [String:Any]? {
        let suffix:String
        switch pane {
        case "bluetoothAudio":
            guard !AppPolicy.localBuild else { return nil }
            AudioHelper.shared.openApprovalSettings()
            return ["opened":true,"guidance":AppInstallation.translocatedOriginal() != nil ? L10n.t("app.appMenu.bluetoothAudio.translocated.status") : L10n.t("app.appMenu.bluetoothAudio.installing.status")]
        case "localNetwork":suffix="LocalNetwork"
        case "accessibility":
            suffix="Accessibility"
            if L10n.xboxLayout && AXIsProcessTrusted() && !CGPreflightPostEventAccess() {
                _ = CGRequestPostEventAccess()
            } else { requestAccessibility() }
        case "inputMonitoring":suffix="ListenEvent";requestInputMonitoring()
        case "microphone":suffix="Microphone";if microphone() == .notRequested {requestMicrophone()}
        default:return nil
        }
        let opened=open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+suffix)!)
        return ["opened":opened,"guidance":L10n.t("app.appMenu.permission.guidance.hint", ["pane": L10n.of("app.permission.pane", suffix + ".name", fallback: suffix)])]
    }
}

/// The icon in the menu bar, the menu bar of the App and the Dock's menu. What the icon's menu says and does is DSApp's
/// `AppMenuModel`; this draws it.
@MainActor
final class AppMenu:NSObject,NSApplicationDelegate,NSMenuDelegate {
    private let item:NSStatusItem
    private let menu=NSMenu()
    private let mode:AppMode
    private let model:AppMenuModel
    private let cleanup:()->Void
    private let gate=AppExitGate()
    private let openWindow:()->Void,uiAvailable:()->Bool
    private var reopenObserver:NSObjectProtocol?
    private let xbox: XboxIntegration?
    init(mode:AppMode,model:AppMenuModel,cleanup:@escaping()->Void,openWindow:@escaping ()->Void,uiAvailable:@escaping ()->Bool,xbox:XboxIntegration? = nil) {
        self.xbox=xbox
        self.mode=mode;self.model=model;self.cleanup=cleanup
        self.openWindow=openWindow;self.uiAvailable=uiAvailable
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        super.init()
        item.button?.image=Self.statusImage()
        item.menu=menu;menu.delegate=self;rebuild()
        installMainMenu()
        if uiAvailable() {
            reopenObserver=DistributedNotificationCenter.default().addObserver(forName:AppMode.reopenNotification,object:AppMode.reopenObject,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { guard let self,self.uiAvailable() else {return};self.reopen() }
            }
        }
    }
    /// TASTE-903 C: the controller silhouette from assets/icon/menubar.svg, 18 pt with @2x, a template image the system tints.
    /// A build run outside the package has no Resources: the system symbol stands in.
    static func statusImage(bundle:Bundle = .main)->NSImage? {
        guard let image=bundle.image(forResource:"MenuBarIcon") else {
            return NSImage(systemSymbolName:"gamecontroller",accessibilityDescription:AppPolicy.displayName)
        }
        image.size=NSSize(width:18,height:18);image.isTemplate=true;image.accessibilityDescription=AppPolicy.displayName
        return image
    }
    /// Opening the menu runs the Bluetooth component's self-check again; the next opening shows what it found.
    func menuWillOpen(_ menu:NSMenu) {if AudioHelper.shared.started {AudioHelper.shared.refreshService()};rebuild()}
    private func rebuild() {
        let content=model.content
        item.button?.toolTip=content.hint
        menu.removeAllItems()
        if let xbox, L10n.xboxLayout {
            if let state=xbox.statusLine { menu.addItem(withTitle:state,action:nil,keyEquivalent:"") }
            menu.addItem(withTitle:L10n.t("app.xbox.chapters.action"),action:#selector(showChapters),keyEquivalent:"").target=self
            if xbox.connected && !xbox.preferred && !xbox.paused {
                menu.addItem(withTitle:L10n.t("xbox.pulse.action"),action:#selector(testGrips),keyEquivalent:"").target=self
            }
            if !xbox.paused {
                menu.addItem(withTitle:L10n.t("xbox.alternate.action"),action:#selector(showXbox),keyEquivalent:"").target=self
            }
            if xbox.paused && !xbox.preferred {
                menu.addItem(withTitle:L10n.t("app.xbox.resume.action"),action:#selector(resumeXbox),keyEquivalent:"").target=self
            } else {
                menu.addItem(withTitle:L10n.t("app.xbox.pause.action"),action:#selector(pauseXbox),keyEquivalent:"").target=self
            }
            menu.addItem(.separator())
        }
        for (index, line) in content.items.enumerated() {
            if index == 0, xbox?.preferred == true, !connection.accepting { continue }
            if line.id == AppMenuModel.Choice.unlock.rawValue, xbox?.paused == true, connection.xboxActive { continue }
            if line.kind == .separator {menu.addItem(.separator());continue}
            let entry=NSMenuItem(title:line.title,action:line.enabled ? #selector(choose):nil,keyEquivalent:"")
            entry.target=self;entry.representedObject=line.id;entry.state=line.checked ? .on:.off
            menu.addItem(entry)
        }
    }
    @objc private func choose(_ sender:NSMenuItem) {
        guard let id=sender.representedObject as? String else {return}
        if id == AppMenuModel.Choice.open.rawValue {showWindow();return}
        if id == AppMenuModel.Choice.refresh.rawValue {refreshConnection();return}
        model.choose(id)
    }
    @objc private func showXbox() { HapticEvents.shared.emit("app-summon"); xbox?.show() }
    @objc private func showChapters() { xbox?.showChapters() }
    @objc private func testGrips() { xbox?.testGrips() }
    @objc private func resumeXbox() { xbox?.resume() }
    @objc private func pauseXbox() { xbox?.pause(); HapticEvents.shared.emit("desktop-off") }
    private func reopen() { if xbox?.preferred == true { showXbox() } else { showWindow() } }
    @objc private func showWindow() {if uiAvailable() {xbox?.useMainWindow();openWindow()}}
    @objc private func refreshConnection() {
        model.choose(AppMenuModel.Choice.refresh.rawValue)
    }
    @objc private func about() {NSApplication.shared.orderFrontStandardAboutPanel(nil)}
    /// The language it is written in: it may be chosen after launch (the guide, the settings), before this menu is ever seen.
    private var written=""
    private var wroteXbox = false
    func applicationDidBecomeActive(_ notification:Notification) {
        if written != L10n.appLanguage || wroteXbox != L10n.xboxLayout { installMainMenu() }
    }
    private func installMainMenu() {
        written=L10n.appLanguage
        wroteXbox=L10n.xboxLayout
        let main=NSMenu(),root=NSMenuItem(),application=NSMenu(title:AppPolicy.displayName)
        root.submenu=application;main.addItem(root)
        func entry(_ title:String,_ action:Selector,_ key:String="") {
            let item=NSMenuItem(title:title,action:action,keyEquivalent:key);item.target=self;application.addItem(item)
        }
        entry(L10n.t("app.appMenu.about.action", ["app": AppPolicy.displayName]),#selector(about));application.addItem(.separator())
        if uiAvailable() {entry(L10n.t("app.appMenu.openWindow.action"),#selector(showWindow),"0")}
        if xbox != nil, L10n.xboxLayout {
            entry(L10n.t("app.xbox.chapters.action"),#selector(showChapters))
            entry(L10n.t("xbox.alternate.action"),#selector(showXbox))
            entry(L10n.t("app.xbox.pause.action"),#selector(pauseXbox))
        }
        entry(L10n.t("app.appMenu.refresh.action"),#selector(refreshConnection),"r");application.addItem(.separator())
        let hide=NSMenuItem(title:L10n.t("app.appMenu.hide.action", ["app": AppPolicy.displayName]),action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        hide.target=NSApplication.shared;application.addItem(hide)
        entry(L10n.t("app.appMenu.quit.action", ["app": AppPolicy.displayName]),#selector(quit),"q")
        if uiAvailable() {
            let editRoot=NSMenuItem(),edit=NSMenu(title:L10n.t("app.appMenu.edit.title"));editRoot.submenu=edit;main.addItem(editRoot)
            for (title,selector,key) in [(L10n.t("app.appMenu.edit.undo.action"),"undo:","z"),(L10n.t("app.appMenu.edit.cut.action"),"cut:","x"),(L10n.t("app.appMenu.edit.copy.action"),"copy:","c"),(L10n.t("app.appMenu.edit.paste.action"),"paste:","v"),(L10n.t("app.appMenu.edit.selectAll.action"),"selectAll:","a")] {
                edit.addItem(NSMenuItem(title:title,action:Selector(selector),keyEquivalent:key))
            }
        }
        NSApplication.shared.mainMenu=main
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool {reopen();return false}
    func applicationDockMenu(_ sender:NSApplication)->NSMenu? {
        let dock=NSMenu()
        func entry(_ title:String,_ action:Selector) {let item=NSMenuItem(title:title,action:action,keyEquivalent:"");item.target=self;dock.addItem(item)}
        if uiAvailable() {entry(L10n.t("app.appMenu.openWindow.action"),#selector(showWindow))}
        if xbox != nil, L10n.xboxLayout {
            entry(L10n.t("app.xbox.chapters.action"),#selector(showChapters))
            entry(L10n.t("xbox.alternate.action"),#selector(showXbox))
            entry(L10n.t("app.xbox.pause.action"),#selector(pauseXbox))
        }
        entry(L10n.t("app.appMenu.refresh.action"),#selector(refreshConnection));entry(L10n.t("app.appMenu.about.action", ["app": AppPolicy.displayName]),#selector(about));entry(L10n.t("app.appMenu.quit.action", ["app": AppPolicy.displayName]),#selector(quit))
        return dock
    }
    @objc private func quit() {PlatformHost.quit()}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        gate.request {PlatformHost.endWithin(6);mode.output?.record(.stopped);RunMarker.finish(in:mode.logDirectory);cleanup()}
        return .terminateLater
    }
    deinit {if let reopenObserver {DistributedNotificationCenter.default().removeObserver(reopenObserver)}}
}

extension MenuParts {
    static func thisMac(_ mode:AppMode,access:AppSystemAccess = .init())->MenuParts {
        var failed:String?
        let panes=[own+"accessibility":"accessibility",own+"inputMonitoring":"inputMonitoring",own+"microphone":"microphone",own+"bluetoothAudio":"bluetoothAudio"]
        return MenuParts(name:AppPolicy.displayName,version:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,
            login:.thisMac(access),openLogs:{NSWorkspace.shared.activateFileViewerSelecting([mode.logDirectory])},more:.here(.init(lines:{
                func row(_ pane:String,_ name:String,_ state:String)->TrayItem {
                    TrayItem(id:own+pane,title:L10n.t("app.appMenu.permission.row.label",["name":L10n.t(name),"state":state]))
                }
                let ax = access.accessibilityState()
                let axStatus = ax == "needsRestart" ? L10n.t("permission.needsRestart.status")
                    : AppPolicy.permissionText(ax == "authorized" ? .authorized : .denied)
                var lines=[TrayItem(title:L10n.t("app.appMenu.permission.title")),
                    row("accessibility","app.permission.pane.Accessibility.name",axStatus),
                    row("inputMonitoring","app.permission.pane.ListenEvent.name",access.inputMonitoring() ? AppPolicy.permissionText(.authorized):L10n.t("app.permission.unconfirmed.status")),
                    row("microphone","app.permission.pane.Microphone.name",AppPolicy.permissionText(access.microphone()))]
                // BT-REPAIR: always here, so a passed check can still be installed again (the page hides its row once all pass).
                if L10n.xboxLayout { lines.removeAll { $0.id == own+"inputMonitoring" } }
                if !L10n.xboxLayout && AudioHelper.shared.started {lines.append(row("bluetoothAudio","app.permission.pane.BluetoothAudio.name",AudioHelper.shared.stateText))}
                lines.append(TrayItem(title:L10n.t("app.appMenu.permission.hint")))
                return lines
            },choose:{id in
                guard let pane=panes[id],let result=access.permissionPane(pane) else {return}
                failed=result["opened"] as? Bool == false ? L10n.t("app.appMenu.permission.openFailed.error"):nil
            })),notices:{
                [mode.diagnostic,mode.output?.status,failed,L10n.t("app.appMenu.logScope.status")].compactMap {$0}
            },show:{_ in},quit:{PlatformHost.quit()})
    }
}

extension LoginParts {
    static func thisMac(_ access:AppSystemAccess)->LoginParts {
        LoginParts(state:{
            switch access.loginStatus() {
            case .enabled:return .on
            case .requiresApproval:return .offBySystem
            case .notRegistered:return .off
            default:return .unavailable
            }
        },unavailable:{L10n.t(access.loginStatus() == .notFound ? "app.appMenu.login.notFound.status":"app.appMenu.login.unknown.status")},set:{on in
            do {try access.loginChange(on);return nil}
            catch {return L10n.t("app.appMenu.login.error",["error":error.localizedDescription])}
        },settings:{SMAppService.openSystemSettingsLoginItems()},
        byInstaller:.absent(because:"a Mac app is dragged into Applications, there is no installer, and macOS announces every new login item"))
    }
}
