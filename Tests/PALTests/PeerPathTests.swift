import PAL
import XCTest

final class PeerPathTests: XCTestCase {
    func testOnlyAddressesOfTheLocalNetworkAreDialledPastVirtualAdapters() {
        for host in ["10.0.0.5", "172.16.0.1", "172.31.255.1", "192.168.1.20", "169.254.3.4"] { XCTAssertTrue(PeerPath.isLocal(host), host) }
        // A public address, a tailnet's, this computer, a name, IPv6 and what is no address: the system's own way only.
        for host in ["8.8.8.8", "100.100.1.1", "172.32.0.1", "127.0.0.1", "mac.local", "::1", "10.1.2", "10.1.2.300", ""] { XCTAssertFalse(PeerPath.isLocal(host), host) }
    }
}
