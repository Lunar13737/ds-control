import XCTest
import ServiceManagement
@testable import DSTesting
@testable import ds_pad

final class StatusSnapshotTests:XCTestCase {
    private func status(_ f:RefreshFixture,access:AppSystemAccess = .init(),uiAvailable:Bool=true)->[String:Any] {
        AppPage.status(.thisMac(access:access,logs:f.directory,version:"test"),login:LoginSwitch(.thisMac(access)),update:.none(),runtime:f.rig.runtime,store:f.store,refresher:f.service,
                       coordinator:Desktop.coordinator,transport:DualSenseHID.connection.transport,uiAvailable:uiAvailable)
    }
    /// BT-CAPTURE D2: the status (30 times a second once) never asks the system for the helper's install state; it is
    /// asked off the main thread when something can have changed it.
    func testTheHelpersInstallStateIsReadFromACacheNotTheSystem() {
        let helper=AudioHelper(),lock=NSLock();var asks=0,onMain=0
        helper.selfCheck={lock.lock();asks += 1;if Thread.isMainThread {onMain += 1};lock.unlock();return .ok}
        for _ in 0..<100 {_=helper.permission;_=helper.status}
        XCTAssertEqual(asks,0);XCTAssertEqual(helper.permission,"notRequested")
        helper.refreshService()
        let until=Date().addingTimeInterval(2)
        while helper.permission != "unknown",Date()<until {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        XCTAssertEqual(helper.permission,"unknown","installed, not connected");XCTAssertEqual(helper.status["service"] as? String,"enabled")
        XCTAssertEqual(asks,1);XCTAssertEqual(onMain,0)
    }
    func testLastRefreshWrapsTimestampAndIndependentResults() throws {
        let f=try RefreshFixture();defer {f.close()}
        let ready=expectation(description:"discovery"),done=expectation(description:"refresh")
        f.rig.hardware.onStart={ready.fulfill()}
        f.service.refresh {_ in done.fulfill()}
        wait(for:[ready],timeout:5);f.rig.hardware.onStart=nil;f.rig.clock.advance(2.01)
        wait(for:[done],timeout:5)
        let last=try XCTUnwrap(status(f)["lastRefresh"] as? [String:Any])
        let result=try XCTUnwrap(last["result"] as? [String:Any])
        XCTAssertEqual(last["finishedAt"] as? String,result["finishedAt"] as? String)
        XCTAssertEqual((result["connection"] as? [String:Any])?["outcome"] as? String,"connected")
        XCTAssertEqual((result["configuration"] as? [String:Any])?["outcome"] as? String,"reloaded")
    }
    func testSnapshotReadsControlAndPermissionsWithoutDuplicatingTruth() throws {
        let f=try RefreshFixture();defer {f.close()}
        var access=AppSystemAccess()
        access.accessibility={true};access.inputMonitoring={false};access.microphone={.restricted}
        let initial=status(f,access:access)
        XCTAssertEqual((initial["connection"] as! [String:Any])["state"] as? String,"connected")
        XCTAssertEqual((initial["permissions"] as! [String:String])["inputMonitoring"],"unknown")
        XCTAssertEqual((initial["permissions"] as! [String:String])["microphone"],"restricted")
        f.rig.input(.init(),cause:.r3(true));f.rig.input(.init(r2:0.95),cause:.tick)
        XCTAssertEqual(status(f,access:access)["desktopEnabled"] as? Bool,false)
        XCTAssertEqual(status(f,access:access)["sticksEnabled"] as? Bool,true)
        XCTAssertEqual(status(f,access:access,uiAvailable:false)["uiAvailable"] as? Bool,false)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject:status(f,access:access)))
        XCTAssertTrue(f.rig.runtime.accepting)
    }
    /// TASTE-902: Input Monitoring given after launch needs a reopened App; the first-run mark is the App's.
    func testInputMonitoringGivenAfterLaunchAsksForAReopenAndTheGuideMarkIsTheApps() throws {
        let f=try RefreshFixture();defer {f.close()}
        var access=AppSystemAccess(),seen=false
        access.inputMonitoring={true};access.inputMonitoringAtLaunch={false};access.firstRunSeen={seen}
        let given=access
        XCTAssertEqual((status(f,access:given)["permissions"] as! [String:Any])["inputMonitoring"] as? String,"needsRestart")
        XCTAssertEqual(status(f,access:given)["firstRunSeen"] as? Bool,false)
        seen=true;XCTAssertEqual(status(f,access:given)["firstRunSeen"] as? Bool,true)
        access.inputMonitoringAtLaunch={true}
        XCTAssertEqual(access.inputMonitoringState(),"authorized")
        access.inputMonitoringAtLaunch={nil}
        XCTAssertEqual(access.inputMonitoringState(),"authorized")
        access.inputMonitoring={false}
        XCTAssertEqual(access.inputMonitoringState(),"unknown")
    }
    /// Report axes: x to the right, y reads +1 g lying flat, z at the player. Gravity points down, so lying flat it
    /// is out of the back (-z), and with the right grip lowered it leans to the right (+x): the model leans that way.
    func testMotionGravityFollowsASidewaysTilt() {
        XCTAssertEqual(PageStatus.motion(accel:[0,1,0],gyro:.zero).gravity,[0,0,-1])
        let rightDown=PageStatus.motion(accel:[-0.5,0.866,0],gyro:.zero).gravity
        XCTAssertEqual(rightDown[0],0.5,accuracy:1e-9);XCTAssertEqual(rightDown[2],-0.866,accuracy:1e-9)
        XCTAssertEqual(PageStatus.motion(accel:[0,1,0],gyro:[0,90,0]).rotation[2],-Double.pi/2,accuracy:1e-9)
    }

}
