// PageBridge.swift — the page's messages, on every system (XP-207's shared half): what a message must look like, the
// table of commands, one answer to each, and the commands on the configuration and the connection.
//
// The app gives it the commands of its own (`commands`, each with its handler; `perform` for those without one) and
// the object they work on (`host`). Both systems: DSApp's `PageHost` (AppPage.swift).
import DSBase
import DSConfig
import Foundation

/// This object belongs to one page context. Invalidating it never cancels control operations.
package final class PageBridge {
    package let store:ConfigurationStore,runtime:ConnectionRuntime
    private let refresher:ConnectionRefresher,coordinator:InputCoordinator
    private let snapshot:()->[String:Any],startupOverrides:[[String:Any]]
    private let commands:[String:Command]
    /// Held for as long as a message is being answered.
    private let host:()->AnyObject?
    /// The commands without a handler that the configuration's own do not cover; false: not one of the app's either.
    private let perform:(_ type:String,_ payload:[String:Any],_ finish:@escaping (Bool,[String:Any])->Void)->Bool
    /// CFG-CORE: a whole configuration (1 MiB) and its envelope.
    package static let maxMessage=Configuration.maxBytes+64*1024
    package var appearance:[String:Any] {["shell":store.current.appearance.shell,"follow":store.current.appearance.follow]}
    package static func appearance(_ value:Any?)->[String:Any]? {
        guard let fields=value as? [String:Any],Set(fields.keys)==["shell","follow"],let shell=fields["shell"] as? String,
              let follow=fields["follow"] as? NSNumber,follow.isJSONBoolean,shell.utf8.count==7,shell.hasPrefix("#"),
              shell.utf8.dropFirst().allSatisfy({(48...57).contains($0) || (97...102).contains($0)}) else {return nil}
        return ["shell":shell,"follow":follow.boolValue]
    }
    private var pending=Set<String>(),generation=0,active=true
    package init(store:ConfigurationStore,runtime:ConnectionRuntime,refresher:ConnectionRefresher,coordinator:InputCoordinator,
         snapshot:@escaping ()->[String:Any],startupArguments:[String]=[],commands:[String:Command],host:@escaping ()->AnyObject? = {nil},
         perform:@escaping (_ type:String,_ payload:[String:Any],_ finish:@escaping (Bool,[String:Any])->Void)->Bool = {_,_,_ in false}) {
        self.store=store;self.runtime=runtime;self.refresher=refresher;self.coordinator=coordinator;self.snapshot=snapshot
        self.commands=commands;self.host=host;self.perform=perform
        startupOverrides=Configuration.startupOverrides(startupArguments)
    }
    package func invalidate() {active=false;generation += 1;pending.removeAll()}
    package var configuration:[String:Any] {
        ["revision":store.revision.object,"config":store.current.object(),"defaults":Configuration.shipped.object(),
         "source":store.source,"diagnostics":store.diagnostics,"startupOverrides":startupOverrides,"catalog":store.current.catalogIncludingMacros,"appearance":appearance]
    }
    package static func error(_ code:String,_ message:String,fields:[[String:String]] = []) -> [String:Any] {
        ["code":code,"message":message,"fields":fields]
    }
    package static func failure(_ error:Error)->[String:Any] {
        let code=(error as? ConfigurationStore.Failure)?.rawValue ?? "INVALID_CONFIG"
        let message:String
        switch code {
        case "STALE_CONFIG":message=L10n.t("app.appBridge.staleConfig.error")
        case "BUSY":message=L10n.t("app.appBridge.busy.error")
        case "RELEASE_PENDING":message=L10n.t("app.appBridge.releasePending.error")
        case "IO_ERROR":message=L10n.t("app.appBridge.io.error")
        case "UNAVAILABLE":message=L10n.t("app.appBridge.unavailable.error")
        default:message=L10n.t("app.appBridge.rejected.error")
        }
        return Self.error(code,message,fields:Configuration.fieldErrors(error))
    }
    private static func integer(_ value:Any?,range:ClosedRange<Double>)->Int? {
        guard let number=value as? NSNumber,!number.isJSONBoolean,
              number.doubleValue.isFinite,range.contains(number.doubleValue),number.doubleValue.rounded()==number.doubleValue else {return nil}
        return number.intValue
    }
    package static func revision(_ value:Any?) -> ConfigurationStore.Revision? {
        // AC-CORE: `version` (the content hash) may come back with it; the counter decides.
        guard let fields=value as? [String:Any],Set(fields.keys)==["sessionID","counter"] || Set(fields.keys)==["sessionID","counter","version"],
              let session=fields["sessionID"] as? String,session.utf8.count<=64,
              let counter=integer(fields["counter"],range:0...9007199254740991) else {return nil}
        if let version=fields["version"],!(version is String) || (version as! String).utf8.count>64 {return nil}
        return .init(sessionID:session,counter:counter,version:fields["version"] as? String ?? "")
    }
    private static func withinDepth(_ value:Any,_ depth:Int=0)->Bool {
        guard depth<=16 else {return false}
        if let object=value as? [String:Any] {return object.values.allSatisfy {withinDepth($0,depth+1)}}
        if let array=value as? [Any] {return array.allSatisfy {withinDepth($0,depth+1)}}
        return true
    }
    /// Data is generated from WK's message body. Direct tests also exercise byte boundaries.
    package func receive(_ data:Data,mainFrame:Bool,origin:URL,respond:@escaping (Data)->Void) {
        guard active,mainFrame,origin.scheme=="dscontrol",origin.host=="app",origin.port==nil,
              origin.user==nil,origin.password==nil else {return}
        guard let raw=try? JSONSerialization.jsonObject(with:data),let envelope=raw as? [String:Any],
              let id=envelope["id"] as? String,(1...64).contains(id.utf8.count),
              id.utf8.allSatisfy({(65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0==45 || $0==95}) else {return}
        func reject(_ code:String,_ message:String) {
            if let bytes=try? JSONSerialization.data(withJSONObject:["version":1,"id":id,"ok":false,"error":Self.error(code,message)]) {respond(bytes)}
        }
        guard data.count<=Self.maxMessage,Self.withinDepth(raw) else {reject("PAYLOAD_TOO_LARGE",L10n.t("app.appBridge.tooLarge.error"));return}
        guard Set(envelope.keys)==["version","id","type","payload"],Self.integer(envelope["version"],range:1...1)==1,
              let type=envelope["type"] as? String,let payload=envelope["payload"] as? [String:Any] else {
            reject("INVALID_MESSAGE",L10n.t("app.appBridge.protocol.error"));return
        }
        guard pending.count<64,!pending.contains(id) else {reject("INVALID_MESSAGE",L10n.t("app.appBridge.duplicate.error"));return}
        // CFG-CORE: the commands and their fields come from the domains' tables (`PageBridge.sharedParts`).
        guard let command=commands[type] else {reject("UNKNOWN_TYPE",L10n.t("app.appBridge.unknownType.error"));return}
        guard Set(payload.keys).subtracting(command.optional)==command.required else {reject("INVALID_MESSAGE",L10n.t("app.appBridge.payload.error"));return}
        let revision=Self.revision(payload["expectedRevision"])
        if type=="applyConfig",revision==nil {reject("INVALID_MESSAGE",L10n.t("app.appBridge.revision.error"));return}
        var config:Data?
        if type=="applyConfig" || type=="validateConfig" {
            guard let object=payload["config"] as? [String:Any],let encoded=try? JSONSerialization.data(withJSONObject:object,options:.sortedKeys) else {
                reject("INVALID_MESSAGE",L10n.t("app.appBridge.configShape.error"));return
            }
            config=encoded
        }
        pending.insert(id);let token=generation
        let finish:(Bool,[String:Any])->Void = { [weak self] success,value in
            guard let self,self.active,self.generation==token,self.pending.remove(id) != nil else {return}
            let response:[String:Any]=["version":1,"id":id,"ok":success,success ? "result":"error":value]
            if let data=try? JSONSerialization.data(withJSONObject:response,options:.sortedKeys) {respond(data)}
        }
        let changed:(Result<Configuration,Error>)->Void = { [weak self] result in
            switch result {
            case .success:if let self {finish(true,self.configuration)}
            case .failure(let error):finish(false,Self.failure(error))
            }
        }
        if let handle=command.handle {handle(.init(bridge:self,host:host(),payload:payload,finish:finish));return}
        switch type {
        case "getSnapshot":finish(true,snapshot())
        case "getConfig":finish(true,configuration)
        case "validateConfig":
            do {_ = try Configuration.validated(config!,complete:true);finish(true,["valid":true,"fields":[]])}
            catch {finish(true,["valid":false,"fields":Configuration.fieldErrors(error)])}
        case "applyConfig":store.apply(config!,expectedRevision:revision!,runtime:runtime,completion:changed)
        case "refreshConnection":refresher.refresh {result in
            switch result {case .success(let value):finish(true,value);case .failure(let error):finish(false,Self.failure(error))}
        }
        case "startRecording":finish(true,["started":runtime.accepting && coordinator.startRecording(at:AppEngine.clock.now,kind:(payload["kind"] as? String).flatMap(Bindings.Gesture.init))])
        // CFG-INPUT (design 4.1): the window's 「开启桌面映射」, the same way back in as the status menu's.
        case "enableDesktop":
            guard runtime.requestDesktopEnable(coordinator) else {
                finish(false,Self.error("UNAVAILABLE",L10n.t("xbox.grant.wait.text")));return
            }
            finish(true,[:])
        case "cancelRecording":coordinator.cancelRecording(at:AppEngine.clock.now);finish(true,[:])
        case "testMacro":
            guard !runtime.xboxIsPaused else {
                finish(false,Self.error("UNAVAILABLE",L10n.t("xbox.grant.wait.text")));return
            }
            // Design 14: runs what the card shows now, saved or not; answers with the step that failed, if one did.
            do {coordinator.testMacro(try Configuration.testSteps(payload["macro"] as Any)) {finish(true,["failedStep":$0 ?? NSNull()])}}
            catch {finish(false,Self.failure(error))}
        default:
            if !perform(type,payload,finish) {finish(false,Self.error("INTERNAL_ERROR",L10n.t("app.appBridge.unhandled.error")))}
        }
    }
}

extension ConnectionRuntime {
    /// Only the explicit enable actions in the window and status menu may ask to resume an Xbox
    /// session. A denied or interrupted request must not unlock a replacement controller.
    @discardableResult package func requestDesktopEnable(_ coordinator: InputCoordinator) -> Bool {
        if xboxIsPaused {
            let requested = xboxSessionID
            xboxResumeRequested()
            guard xboxActive, xboxSessionID == requested, !xboxIsPaused else { return false }
        }
        coordinator.enableDesktop(at: AppEngine.clock.now)
        return true
    }
}
