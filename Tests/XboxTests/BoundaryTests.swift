import XCTest
import PAL

final class BoundaryTests: XCTestCase {
    func testUnavailableBackendCannotArm() {
        let backend = UnavailableControllerBackend()
        var states = [String]()
        backend.onStatus = { _, state, _ in states.append(state) }
        backend.onSample = { _ in XCTFail("Unsupported host emitted input") }
        backend.start()
        backend.stop()
        XCTAssertEqual(states, ["unavailable"])
    }
}
