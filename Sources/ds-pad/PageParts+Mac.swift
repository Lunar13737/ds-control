import Foundation

/// What this Mac does for the main window's page (DSApp's AppPage.swift).
extension PageParts {
    static let build:String=Bundle.main.object(forInfoDictionaryKey:"DSControlBuild") as? String ?? Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "unknown"

    static func thisMac(access:AppSystemAccess = .init(),logs:URL,version:String=build)->PageParts {
        PageParts(permissions:{
            func name(_ value:AppPolicy.Permission)->String {
                switch value {
                case .authorized:return "authorized"
                case .denied:return "denied"
                case .restricted:return "restricted"
                case .notRequested:return "notRequested"
                case .unknown:return "unknown"
                }
            }
            var permissions:[String:Any]=["accessibility":access.accessibilityState(),
                                          "inputMonitoring":access.inputMonitoringState(),"microphone":name(access.microphone())]
            // The packaged App's Bluetooth audio helper (AudioHelper.swift): installed once with a password, self-checked.
            if AudioHelper.shared.started { permissions["bluetoothAudio"]=AudioHelper.shared.permission }
            // Two-Mac handoff: asked at launch (LocalNetwork.swift).
            if LocalNetworkAccess.shared.started { permissions["localNetwork"]=LocalNetworkAccess.shared.permission }
            return permissions
        },permissionPane:{access.permissionPane($0)},firstRun:.here(.init(seen:{access.firstRunSeen()},see:{access.seeFirstRun()})),version:version,
        applications:{InstalledApplications.cached().prefix(2000).map(\.object)},openFile:{access.openFile()},saveFile:{access.saveFile($0,$1)},
        openLogs:{access.revealLogs(logs)},copyDiagnostics:{access.copyDiagnostics(logs)},relaunch:{access.relaunch()},
        notes:.init(dropped:{try access.dragFiles()},chosen:{try access.openFiles()},folder:{access.chooseFolder()},program:{access.chooseProgram()},reveal:{access.revealLogs($0)},open:{access.open($0)}),
        microphoneLock:MicrophoneLock.shared,
        audioHelper:AppPolicy.localBuild ? .absent(because:"local copies leave system audio untouched") : .here(.init(status:{AudioHelper.shared.started ? AudioHelper.shared.status:nil},restart:{AudioHelper.shared.restartAudio()},
                                refresh:{AudioHelper.shared.refreshService()})),
        firewall:.absent(because:"macOS asks by itself the first time the other computer connects"),
        browsers:.thisMac,
        // What macOS has always done (XP-117): the HAL plug-in gives the controller's microphone to every program, and posted input reaches every window.
        reported:["audio.virtualMic":true,"input.elevatedTargets":true])
    }
}
