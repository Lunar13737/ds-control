import AppKit
import Foundation
import ApplicationServices
import Darwin
import DSBase

enum AppStorage {
    static func directory(_ url:URL) throws {
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var info=stat()
        guard lstat(url.path,&info)==0,(info.st_mode & S_IFMT)==S_IFDIR,info.st_uid==geteuid() else {throw AppStartError.storage}
    }
    static func nextUsage(in root:URL)->URL? {
        do {
            let slots=root.appendingPathComponent("usage",isDirectory:true);try directory(slots)
            let paths=(0..<5).map {slots.appendingPathComponent("run-\($0)",isDirectory:true)}
            var selected:URL?,oldest=Date.distantFuture
            for path in paths {
                var info=stat()
                if lstat(path.path,&info) != 0 {
                    guard errno==ENOENT else {throw AppStartError.storage}
                    if oldest > .distantPast {selected=path;oldest = .distantPast}
                } else {
                    guard (info.st_mode & S_IFMT)==S_IFDIR,info.st_uid==geteuid() else {throw AppStartError.storage}
                    let date=Date(timeIntervalSince1970:Double(info.st_mtimespec.tv_sec))
                    if date<oldest {selected=path;oldest=date}
                }
            }
            guard let path=selected else {throw AppStartError.storage}
            if FileManager.default.fileExists(atPath:path.path) {try FileManager.default.removeItem(at:path)}
            try directory(path)
            return path.appendingPathComponent("usage.jsonl")
        } catch {return nil}
    }
}

enum AppArgumentEntry {
    /// What the App runs with: the launch arguments to use instead of Finder's, and a status line for an argument error.
    struct Launch:Equatable {let arguments:[String]?, diagnostic:String?}
    /// Arguments are applied in this process. Re-executing (`execv`) bumps the pid version, and macOS 27's MenuBarAgent then
    /// refuses the status item ("mismatched pid version"), so the menu bar icon never appears (MENUBAR-EXEC, 2026-12-09).
    /// `bootstrapped` keeps arguments given by hand (`DS_CONTROL_BOOTSTRAPPED=1`) as they are.
    static func resolve(bootstrapped:Bool,read:()throws->Data?)->Launch {
        guard !bootstrapped else {return .init(arguments:nil,diagnostic:nil)}
        let parsed:AppPolicy.Arguments
        do {parsed=AppPolicy.parse(try read())}
        catch {parsed = .init(error:L10n.t("app.appMode.argumentsUnreadable.error"))}
        return .init(arguments:parsed.values,diagnostic:parsed.error)
    }
    static func read(_ url:URL)throws->Data? {
        let fd=Darwin.open(url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC)
        if fd<0 {if errno==ENOENT {return nil};throw AppStartError.storage}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var info=stat()
        guard fstat(fd,&info)==0,(info.st_mode & S_IFMT)==S_IFREG,info.st_size<=65536 else {throw AppStartError.storage}
        return try file.read(upToCount:65537) ?? Data()
    }
}

final class AppInstanceLock {
    private var fd:Int32
    init(url:URL,acquire:(Int32)->(Int32,Int32) = {fd in
        let result=flock(fd,LOCK_EX|LOCK_NB);return (result,errno)
    }) throws {
        fd=Darwin.open(url.path,O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else {throw AppStartError.lock}
        var info=stat()
        guard fstat(fd,&info)==0,(info.st_mode & S_IFMT)==S_IFREG,info.st_uid==geteuid() else {
            Darwin.close(fd);fd = -1;throw AppStartError.lock
        }
        let (result,error)=acquire(fd)
        switch AppPolicy.lockResult(result,error:error) {
        case .acquired:break
        case .busy:Darwin.close(fd);fd = -1;throw AppStartError.busy
        case .failed:Darwin.close(fd);fd = -1;throw AppStartError.lock
        }
    }
    deinit {if fd>=0 {Darwin.close(fd)}}
}

final class AppMode {
    static let reopenNotification=Notification.Name("io.dscontrol.open-main-window")
    static var reopenObject:String {"uid-\(getuid())" + (AppPolicy.localBuild ? "-local" : "")}
    let logDirectory:URL
    let defaultUsage:URL?
    let instance:AppInstanceLock
    var output:AppOutputCapture?
    var diagnostic:String?
    private init(root:URL,logDirectory:URL,arguments:[String],diagnostic:String?) throws {
        try AppStorage.directory(root);try AppStorage.directory(logDirectory)
        instance=try AppInstanceLock(url:root.appendingPathComponent("instance.lock"))
        self.logDirectory=logDirectory;self.diagnostic=diagnostic
        if arguments.contains("--usage-log") {defaultUsage=nil}
        else {
            guard let path=AppStorage.nextUsage(in:logDirectory) else {throw AppStartError.storage}
            defaultUsage=path
        }
        output=try? AppOutputCapture(root:logDirectory)
        KeyLog.shared.start(root:logDirectory)
        if output==nil {
            let null=Darwin.open("/dev/null",O_WRONLY)
            guard null>=0 else {throw AppStartError.storage}
            let a=dup2(null,STDOUT_FILENO),b=dup2(null,STDERR_FILENO);Darwin.close(null)
            guard a>=0,b>=0 else {throw AppStartError.storage}
            self.diagnostic=AppLogRecorder.unwritable
        }
        RunMarker.previous=try? RunMarker.begin(in:logDirectory)
        if RunMarker.previous != nil {output?.record(.uncleanExit)}
        RunMarker.armCrashHandler(in:logDirectory)
    }
    static func bootstrap()->AppMode? {
        guard AppPolicy.isApplication(id:Bundle.main.bundleIdentifier,path:Bundle.main.bundleURL.path) else {return nil}
        // Run from a translocated temporary copy (a quarantined App macOS did not see Finder move): clear the flag on the
        // real App and open it through LaunchServices, so the audio helper is installed for a path that stays (2026-11-23).
        // No execv: LaunchServices registers the new process, so its menu bar item is accepted (MENUBAR-EXEC).
        if !AppPolicy.localBuild, getenv("DS_CONTROL_UNTRANSLOCATED")==nil,let original=AppInstallation.translocatedOriginal(),
           Bundle(url:original)?.bundleIdentifier==AppPolicy.bundleID {
            AppInstallation.clearQuarantine(original)
            if relaunch(original) {exit(0)}
        }
        // Dragged out of a downloaded DMG and let through by the user, the App still carries the download's flag. The audio
        // component and the browser extension are copied out of it, and the flag must not go with them.
        if !AppPolicy.localBuild, getxattr(Bundle.main.bundlePath,AppInstallation.quarantine,nil,0,0,XATTR_NOFOLLOW)>=0 {AppInstallation.clearQuarantine(Bundle.main.bundleURL)}
        // Permissions granted to an earlier signer (the Apple-signed builds before 2026-11-23) are cleared once.
        // A side-by-side development build must never revoke the installed
        // release's grants or change its recorded signing certificate.
        if !AppPolicy.localBuild {
            AppInstallation.forgetPermissionsOfAnotherSigner(current:AppInstallation.signerLeaf(Bundle.main.bundleURL)) {AXIsProcessTrusted()}
        }
        let root=URL(fileURLWithPath:AppFolders.data(),isDirectory:true)
        let launch=AppArgumentEntry.resolve(bootstrapped:getenv("DS_CONTROL_BOOTSTRAPPED") != nil) {
            try AppArgumentEntry.read(root.appendingPathComponent("arguments.txt"))
        }
        // Finder's initial arguments carry no user configuration: arguments.txt replaces them, read once.
        if let arguments=launch.arguments {Configuration.launchArguments=arguments}
        let diagnostic=launch.diagnostic ?? ProcessInfo.processInfo.environment["DS_CONTROL_ARGUMENT_ERROR"]
        unsetenv("DS_CONTROL_ARGUMENT_ERROR")
        do {
            try AppStorage.directory(root)
            guard FileManager.default.changeCurrentDirectoryPath(root.path) else {throw AppStartError.storage}
            return try AppMode(root:root,logDirectory:URL(fileURLWithPath:AppFolders.logs(),isDirectory:true),
                arguments:Configuration.launchArguments,diagnostic:diagnostic)
        } catch AppStartError.busy {
            DistributedNotificationCenter.default().postNotificationName(reopenNotification,object:reopenObject,userInfo:nil,deliverImmediately:true)
            exit(0)
        }
        catch {fail(L10n.t("app.appMode.unsafeStart.error"))}
    }
    /// Opens the real App as a new instance through LaunchServices and waits for it to start; false keeps this copy running.
    private static func relaunch(_ app:URL)->Bool {
        let configuration=NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance=true;configuration.activates=true
        configuration.arguments=Configuration.launchArguments
        configuration.environment=["DS_CONTROL_UNTRANSLOCATED":"1"]
        let done=DispatchSemaphore(value:0)
        nonisolated(unsafe) var opened=false
        NSWorkspace.shared.openApplication(at:app,configuration:configuration) {running,error in
            opened=running != nil && error==nil;done.signal()
        }
        return done.wait(timeout:.now()+15) == .success && opened
    }
    static func fail(_ message:String)->Never {
        let alert=NSAlert();alert.messageText="DS Control";alert.informativeText=message
        alert.addButton(withTitle:L10n.t("app.appMode.alert.ok.action"));alert.runModal();exit(1)
    }
}
