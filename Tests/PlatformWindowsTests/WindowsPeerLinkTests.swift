import XCTest
import CWinShim
import DSBase
import PAL
@testable import PlatformWindows

/// The handoff's transport on this computer only (no firewall question): two links, a typed address, the passphrase.
final class WindowsPeerLinkTests: XCTestCase {
    private static var port: UInt16 = 47_900
    private let loop = WindowsEngineLoop()
    override func setUp() { XCTAssertTrue(loop.start()) }
    override func tearDown() { XCTAssertTrue(loop.stop()) }
    /// Reads or acts on the engine, where the links live.
    private func on<T>(_ body: @escaping () -> T) -> T {
        let result = Lock(initialState: T?.none), done = DispatchSemaphore(value: 0)
        loop.post { result.withLock { $0 = body() }; done.signal() }
        done.wait()
        return result.withLock { $0! }
    }
    private func settings(_ passphrase: String, host: String?, port: UInt16) -> PeerLinkSettings {
        var key = [UInt8](repeating: 0, count: 32)
        for (i, byte) in passphrase.utf8.enumerated() { key[i % 32] ^= byte }
        return PeerLinkSettings(service: "_ds-control-test._tcp", port: port, identity: Data("ds-control".utf8), key: Data(key),
                                cipherSuite: 0x00A8, hosts: host.map { [$0] } ?? [])
    }
    private func pair(_ a: String, _ b: String) -> (WindowsPeerLink, WindowsPeerLink, UInt16) {
        Self.port += 1
        let server = WindowsPeerLink(settings(a, host: nil, port: Self.port), engine: loop)
        let client = WindowsPeerLink(settings(b, host: "127.0.0.1", port: Self.port), engine: loop)
        for link in [server, client] { link.loopbackOnly = true; link.retryEvery = 0.3 }
        return (server, client, Self.port)
    }
    private func until(_ seconds: Double = 8, _ done: @escaping () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !on(done), Date() < end { Thread.sleep(forTimeInterval: 0.02) }
    }

    /// How many it is linked with: these tests stand for the session, which would tell twins apart.
    private final class Links: @unchecked Sendable {
        private let open = Lock(initialState: (now: Set<Int>(), ever: 0))
        init(_ link: WindowsPeerLink) {
            link.onConnected = { [open] connection, _, _ in open.withLock { $0.now.insert(connection); $0.ever += 1 } }
            link.onDisconnected = { [open] connection in open.withLock { _ = $0.now.remove(connection) } }
        }
        var now: [Int] { open.withLock { $0.now.sorted() } }
        var ever: Int { open.withLock { $0.ever } }
    }

    func testTwoLinksWithTheSamePassphraseCarryBytesBothWays() {
        let (server, client, _) = pair("same words", "same words")
        let got = Lock(initialState: (server: Data(), client: Data())), servers = Links(server), clients = Links(client)
        server.onBytes = { _, data in got.withLock { $0.server.append(data) } }
        client.onBytes = { _, data in got.withLock { $0.client.append(data) } }
        on { server.start() }; until { server.listening }
        on { client.start() }; until { servers.now.count == 1 && clients.now.count == 1 }
        XCTAssertEqual(servers.now, [1]); XCTAssertEqual(clients.now, [1])
        let big = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        on { client.send(big, to: 1); server.send(Data("back".utf8), to: 1) }
        until { got.withLock { $0.server.count == big.count && $0.client.count == 4 } }
        XCTAssertEqual(got.withLock { $0.server }, big)
        XCTAssertEqual(got.withLock { $0.client }, Data("back".utf8))
        // One side leaving is seen by the other.
        on { client.stop() }
        until { servers.now.isEmpty }
        XCTAssertEqual(servers.now, [])
        on { server.stop() }
    }

    /// HOP-MANY: two computers at one listener, each on a connection of its own; what is linked is not dialled again, and one
    /// leaving leaves the other.
    func testSeveralComputersAreLinkedSideBySide() {
        let (server, client, port) = pair("same words", "same words")
        let third = WindowsPeerLink(settings("same words", host: "127.0.0.1", port: port), engine: loop)
        third.loopbackOnly = true; third.retryEvery = 0.3
        let servers = Links(server), clients = Links(client), thirds = Links(third), got = Lock(initialState: [Int: String]())
        server.onBytes = { connection, data in got.withLock { $0[connection, default: ""] += String(decoding: data, as: UTF8.self) } }
        on { server.start() }; until { server.listening }
        on { client.start() }; until { servers.now.count == 1 }
        on { third.start() }; until { servers.now.count == 2 && thirds.now.count == 1 }
        XCTAssertEqual(servers.now, [1, 2])
        on { client.send(Data("one".utf8), to: 1); third.send(Data("two".utf8), to: 1) }
        until { got.withLock { $0.count == 2 } }
        XCTAssertEqual(got.withLock { $0 }, [1: "one", 2: "two"])
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(clients.ever, 1, "not dialled again"); XCTAssertEqual(servers.ever, 2)
        on { client.stop() }; until { servers.now == [2] }
        XCTAssertEqual(servers.now, [2])
        on { third.stop(); server.stop() }
    }

    func testAnotherPassphraseNeverLinksAndSaysSo() {
        let (server, client, _) = pair("one", "another")
        let servers = Links(server), clients = Links(client)
        on { server.start() }; until { server.listening }
        on { client.start() }; until(6) { !client.problems.isEmpty }
        XCTAssertEqual(servers.ever + clients.ever, 0)
        XCTAssertEqual(on { client.problems }, ["127.0.0.1": .passphrase])
        on { client.stop(); server.stop() }
    }

    func testWhyALinkFailsIsTold() {
        // Winsock's errors as a dial gets them (a real refused dial takes Windows two seconds to tell).
        XCTAssertEqual(WindowsPeerLink.problem(socket: 10061), .refused)
        for error: UInt32 in [10060, 10065, 10051, 11001] { XCTAssertEqual(WindowsPeerLink.problem(socket: error), .unreachable) }
        XCTAssertEqual(WindowsPeerLink.problem(handshake: 0x8009_0330), .passphrase)
        XCTAssertEqual(WindowsPeerLink.problem(handshake: 0x8009_0331), .cipher)
        XCTAssertTrue(WindowsPeerLink.isThisComputer("127.0.0.1") && WindowsPeerLink.isThisComputer("localhost"))
        XCTAssertFalse(WindowsPeerLink.isThisComputer("192.168.1.20"))
    }

    func testTheFirewallRulesAreReadable() {
        XCTAssertNotNil(WindowsFirewall.state(), "read without an administrator")
        XCTAssertNotEqual(WindowsFirewall.state(of: "C:\\nowhere\\never.exe"), .blocked)
    }

    func testThisComputersAddressesAreRealOnes() {
        let addresses = WindowsPeerLink.addresses()
        print("addresses", addresses)
        XCTAssertFalse(addresses.contains { $0.hasPrefix("127.") || $0.hasPrefix("169.254.") || $0.hasPrefix("198.18.") || $0.hasPrefix("198.19.") })
    }

    func testDiscoveryFindsAnAdvertisedInstance() {
        let name = "probe-\(UUID().uuidString.prefix(8))._ds-control-test._tcp.local"
        let advert = Array(name.utf16 + [0]).withUnsafeBufferPointer { ds5_peer_advertise($0.baseAddress, 47_999) }
        XCTAssertNotNil(advert)
        defer { ds5_peer_advert_end(advert) }
        var host = [CChar](repeating: 0, count: 256), port: UInt16 = 0
        var status: UInt32 = 1
        let end = Date().addingTimeInterval(6)
        while status != 0, Date() < end {
            status = Array(name.utf16 + [0]).withUnsafeBufferPointer { ds5_peer_resolve($0.baseAddress, 1500, &host, 256, &port) }
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(port, 47_999)
        print("resolved", String(cString: host))
    }
}
