import Foundation
import DSBase

enum AppPolicy {
    static let displayName = localBuild ? "DS Control" : "DS Control Wireless"
    /// The App's own name as the system shows it (the bundle's display name, which packaging sets); the fixed name outside
    /// a bundle (`swift run`, tests). SHAPE-09: the window's title and the name in the page's top bar.
    static var appName:String {Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? displayName}
    static let bundleID = localBuild ? AppFolders.localBundleID : "com.lunar13737.ds-control"
    static var localBuild: Bool { AppFolders.localBuild }
    static let blocked:[String:String] = [
        "--trigger-audition":L10n.t("app.appPolicy.--trigger-audition.name"), "--usage-report":L10n.t("app.appPolicy.--usage-report.name"),
        "--usage-help":L10n.t("app.appPolicy.--usage-help.name"), "--ax-inspect":L10n.t("app.appPolicy.--ax-inspect.name"),
        "--ax-samples":L10n.t("app.appPolicy.--ax-samples.name"), "--list-mics":L10n.t("app.appPolicy.--list-mics.name")]
    static let switches:Set<String> = Set("auto-send dry-run no-breathe no-desktop no-haptics no-hid-light no-light no-reactive show-level test-feedback debug-haptics hid-stats invert-scroll usage-no-app list".split(separator:" ").map{"--"+$0})
    static let integers:Set<String> = Set("gap-ms send-delay-ms haptic-delay-ms rumble-strength usage-short-ms usage-low-count".split(separator:" ").map{"--"+$0})
    static let numbers:Set<String> = Set("mic-ceil mic-floor mic-gate mic-range safe-threshold cursor-speed scroll-speed touchpad-acceleration touchpad-deadzone touchpad-hold-threshold touchpad-sensitivity".split(separator:" ").map{"--"+$0})
    static let strings:Set<String> = ["--mic","--config","--agent-status-dir","--usage-log","--idle-color","--preset"]
    static let choices:[String:Set<String>] = ["--button":Set("l1 r1 l2 r2 touchpad cross circle square triangle options menu a b x y".split(separator:" ").map(String.init)),
        "--safe-trigger":["wall","damped"],"--side":["l2","r2"]]
    struct Arguments:Equatable {
        let values:[String], error:String?
        init(_ values:[String]=[],error:String?=nil) {self.values=values;self.error=error}
    }
    static func parse(_ data:Data?) -> Arguments {
        guard let data else {return .init()}
        guard data.count<=65536,let text=String(data:data,encoding:.utf8),!data.contains(0) else {return .init(error:L10n.t("app.appPolicy.arguments.encoding.error"))}
        let values=text.components(separatedBy:"\n").compactMap {raw -> String? in
            let line=raw.hasSuffix("\r") ? String(raw.dropLast()):raw
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            return trimmed.isEmpty || trimmed.hasPrefix("#") ? nil:line
        }
        guard values.count<=256 else {return .init(error:L10n.t("app.appPolicy.arguments.tooMany.error"))}
        var seen=Set<String>(),i=0
        while i<values.count {
            let flag=values[i];i += 1
            if let reason=blocked[flag] {return .init(error:L10n.t("app.appPolicy.arguments.blocked.error", ["reason": reason]))}
            guard seen.insert(flag).inserted else {return .init(error:L10n.t("app.appPolicy.arguments.duplicate.error"))}
            if switches.contains(flag) {continue}
            guard integers.contains(flag) || numbers.contains(flag) || strings.contains(flag) || choices[flag] != nil,
                  i<values.count,!values[i].hasPrefix("--"),!values[i].isEmpty else {return .init(error:L10n.t("app.appPolicy.arguments.unknown.error"))}
            let value=values[i];i += 1
            if integers.contains(flag),Int(value)==nil {return .init(error:L10n.t("app.appPolicy.arguments.integer.error"))}
            if numbers.contains(flag),Double(value)?.isFinite != true {return .init(error:L10n.t("app.appPolicy.arguments.number.error"))}
            if let allowed=choices[flag],!allowed.contains(value.lowercased()) {return .init(error:L10n.t("app.appPolicy.arguments.choice.error"))}
        }
        // These existing public parsers own their validation; no startup singleton is touched.
        guard Configuration.resolve(data:Data("{\"schemaVersion\":1}".utf8),arguments:values).diagnostics.isEmpty else {
            return .init(error:L10n.t("app.appPolicy.arguments.configuration.error"))
        }
        do {_=try UsageOptions.parse(values)} catch {return .init(error:L10n.t("app.appPolicy.arguments.log.error"))}
        return .init(values)
    }
    enum Permission {case authorized,denied,restricted,notRequested,unknown}
    static func permissionText(_ value:Permission)->String {
        switch value {
        case .authorized:return L10n.t("app.permission.authorized.status")
        case .denied:return L10n.t("app.permission.denied.status")
        case .restricted:return L10n.t("app.permission.restricted.status")
        case .notRequested:return L10n.t("app.permission.notRequested.status")
        case .unknown:return L10n.t("app.permission.unknown.status")
        }
    }
    enum LockResult:Equatable {case acquired,busy,failed}
    static func lockResult(_ result:Int32,error:Int32)->LockResult {
        result==0 ? .acquired:(error==EWOULDBLOCK ? .busy:.failed)
    }
    static func isApplication(id:String?,path:String)->Bool {id==bundleID && path.hasSuffix(".app")}
    static let recoveryText=L10n.t("app.appPolicy.recovery.status")
}

final class AppExitGate {
    private var requested=false
    func request(_ cleanup:()->Void) {
        guard !requested else {return};requested=true;cleanup()
    }
}
