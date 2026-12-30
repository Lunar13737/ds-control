import XCTest
import PAL

final class ControllerBridgeTests: XCTestCase {
    func testAtomicFrameContainsOnlyNormalizedDisplayChannels() throws {
        let sample = ControllerSample(buttons: ["view", "a", "unknown", "menu"],
                                      lx: -2, ly: 1.1, rx: .nan, ry: .infinity, lt: -0.2, rt: 0.92)
        let frame = ControllerBridge.payload(family: "xbox", session: "s2", state: "connected",
                                             link: "bluetooth", sample: sample)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(frame))
        XCTAssertEqual(frame["controller"] as? [String: String],
                       ["family": "xbox", "session": "s2", "state": "connected", "link": "bluetooth"])
        let input = try XCTUnwrap(frame["liveInput"] as? [String: Any])
        XCTAssertEqual(Set(input.keys), ["buttons", "lx", "ly", "rx", "ry", "lt", "rt"])
        XCTAssertEqual(input["buttons"] as? [String], ["a", "menu", "view"])
        XCTAssertEqual(["lx", "ly", "rx", "ry", "lt", "rt"].compactMap { input[$0] as? Double },
                       [-1, 1, 0, 0, 0, 0.92])
    }

    func testFamilySwitchDoesNotInheritTheLastSample() {
        for (family, state) in [("xbox", "disconnected"), ("dualsense", "connected"), ("edge", "connected")] {
            let frame = ControllerBridge.payload(family: family, session: family, state: state,
                                                 link: "", sample: ControllerSample(buttons: ["a"], rt: 1))
            let input = frame["liveInput"] as? [String: Any]
            XCTAssertEqual(input?["buttons"] as? [String], [])
            XCTAssertEqual(input?["rt"] as? Double, 0)
            XCTAssertEqual((frame["controller"] as? [String: String])?["family"], family)
        }
        XCTAssertTrue(ControllerBridge.payload(family: "unknown", session: "s3", state: "connected",
                                                link: "", sample: ControllerSample()).isEmpty)
    }
}
