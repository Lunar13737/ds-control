// PageStatus.swift — what the page is told about the connection and the configuration (`status`), and the controller's
// live input (`liveInput`), on every system. The app adds what its system knows: permissions, microphone, reminders…
// (DSApp's `AppPage.status`).
import DSConfig
import DSProtocol
import Foundation
import VoiceCoil

package enum PageStatus {
    /// The page's live view of the decoded frame. Gravity is the accelerometer in g and rotation the gyro in rad/s,
    /// in GameController's frame, which the page's attitude view was built on. Rotation is (x, z, -y) of the report's
    /// axes and gravity (-x, z, -y): measured flat on a desk against GCMotion (2026-11-19); the x sign of gravity was
    /// settled by a sideways tilt on the controller (2026-11-26: with +x the model leaned the wrong way), and matches
    /// the Lab's frame, whose accelerometer is the opposite of gravity.
    package static func motion(accel:SIMD3<Double>,gyro:SIMD3<Double>)->(gravity:[Double],rotation:[Double]) {
        ([-accel.x,accel.z,-accel.y],[gyro.x,gyro.z,-gyro.y].map {$0 * .pi/180})
    }
    package static func liveInput(_ frame:PadFrame)->[String:Any]? {
        let state=frame.state
        let axes=[state.leftX,-state.leftY,state.rightX,-state.rightY],triggers=[state.l2,state.r2]
        guard axes.allSatisfy({$0.isFinite && (-1...1).contains($0)}),triggers.allSatisfy({$0.isFinite && (0...1).contains($0)}) else {return nil}
        let entries:[(String,Buttons)] = [("cross",.cross),("circle",.circle),("square",.square),("triangle",.triangle),
            ("create",.create),("options",.options),("l1",.l1),("r1",.r1),("l3",.l3),("r3",.r3),("home",.ps),("up",.dpadUp),
            ("down",.dpadDown),("left",.dpadLeft),("right",.dpadRight),("touchpad",.touchpad)]
        var result:[String:Any]=["buttons":entries.filter {state.buttons.contains($0.1)}.map(\.0),
                "sticks":["left":["x":axes[0],"y":axes[1]],"right":["x":axes[2],"y":axes[3]]],
                "triggers":["l2":triggers[0],"r2":triggers[1]]]
        guard !frame.isXbox else { return result }
        let (gravity,rotation)=motion(accel:state.accel,gyro:state.gyro)
        if (gravity+rotation).allSatisfy(\.isFinite),gravity.contains(where:{$0 != 0}) {result["motion"]=["gravity":gravity,"rotation":rotation]}
        return result
    }
    /// The controller descriptor accompanies the normal mapping vocabulary, so an open editor can
    /// change family without losing its draft. This token identifies the attachment, never the device.
    private static func xbox(_ runtime: ConnectionRuntime) -> [String: String] {
        ["family": "xbox", "session": runtime.xboxSessionID, "state": runtime.connectionState,
         "link": runtime.xboxTransport == .usb ? "usb" : "ble"]
    }
    package static func liveInput(_ runtime: ConnectionRuntime) -> [String: Any]? {
        guard let frame = runtime.frame, var result = liveInput(frame) else { return nil }
        if frame.isXbox { result["controller"] = xbox(runtime) }
        return result
    }
    /// The keys held, as `liveInput` names them, the triggers pulled halfway and the sticks pushed (`leftStickUp`…) among
    /// them: what the first-run guide goes by.
    package static func held(_ frame:PadFrame)->[String] {
        let state=frame.state
        func pushed(_ name:String,_ x:Double,_ y:Double)->[String] {   // down is positive
            guard hypot(x,y)>=Double(WebLayer.stickPush) else {return []}
            return [name+(abs(x)>abs(y) ? (x>0 ? "Right":"Left"):(y>0 ? "Down":"Up"))]
        }
        return (liveInput(frame)?["buttons"] as? [String] ?? [])+(state.l2>=Double(PadTranslator.triggerPull) ? ["l2"]:[])+(state.r2>=Double(PadTranslator.triggerPull) ? ["r2"]:[])
            + pushed("leftStick",state.leftX,state.leftY)+pushed("rightStick",state.rightX,state.rightY)
    }
    /// Design 12.3: the page starts a recording, then sees it finish here.
    private static func recording(_ coordinator:InputCoordinator)->[String:Any] {
        let (id,outcome)=coordinator.recording
        var value:[String:Any]=["id":id,"active":coordinator.recorder != nil]
        switch outcome {
        case .trigger(let key)?:value["trigger"]=key
        case .failure(let message)?:value["error"]=message
        default:break
        }
        return value
    }
    /// The theme to wear: the chosen one (PF-02: a Profile no longer puts its own on).
    private static func worn(_ theme:Configuration.Theme)->[String:Any] {
        ["id":theme.current,"theme":theme.currentLook.object(named:false)]
    }
    package static func common(runtime:ConnectionRuntime,store:ConfigurationStore,refresher:ConnectionRefresher,coordinator:InputCoordinator,
                       transport:ControllerTransport?,version:String,uiAvailable:Bool)->[String:Any] {
        let link = runtime.xboxActive ? runtime.xboxTransport : transport
        var status: [String: Any] = [
         "connection":["state":refresher.refreshing ? "refreshing":refresher.state == .stoppedFault ? "faulted":runtime.connectionState,
                       "transport":link?.rawValue as Any? ?? NSNull(),"deviceName":runtime.deviceName as Any? ?? NSNull(),"hidCount":runtime.hidCount],
         "desktopEnabled":coordinator.session.state.enabled && !runtime.xboxIsPaused,"sticksEnabled":coordinator.session.state.sticksEnabled,
         "version":version,"config":["revision":store.revision.object,"source":store.source,"phase":store.phase.rawValue,"diagnostics":store.diagnostics],
         // TASTE-105: the theme stored in the configuration, which the page wears (ui/src/theme/stored.ts).
         "theme":worn(store.current.theme),
         // FILTER: the chain laid over the 3D views, which the page draws (ui/src/filter/stored.ts).
         "filter":store.current.filter.current.map(\.object),"recording":recording(coordinator),
         "lastRefresh":refresher.lastRefresh.map {["finishedAt":$0["finishedAt"]!,"result":$0]} as Any? ?? NSNull(),"uiAvailable":uiAvailable]
        if runtime.xboxActive { status["controller"] = xbox(runtime) }
        return status
    }
}
