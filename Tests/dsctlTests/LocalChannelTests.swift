import XCTest
import DSBase
import DSConfig
import Foundation
import PAL
import PlatformHost
import WebWire

/// The built `dsctl` and what it needs to run with no trace of the machine's own setup.
enum DsctlBinary {
    /// Beside the tests: on macOS the test bundle is a folder in the products folder, on Windows the bundle URL is
    /// the products folder itself.
    static var url: URL { program("dsctl") }
    static func program(_ base: String) -> URL {
        let bundle = Bundle(for: LocalChannelTests.self).bundleURL, name = Runtime.windows ? base + ".exe" : base
        let candidates = [bundle.deletingLastPathComponent().appendingPathComponent(name), bundle.appendingPathComponent(name)]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? candidates[0]
    }
    /// `HOME` (macOS) and `USERPROFILE` (Windows) point at the test's folder; Windows also needs `SystemRoot` and the
    /// search path to start a program at all.
    static func environment(socket: String, home: String) -> [String: String] {
        var environment = ["DS_CONTROL_TOOL_SOCKET": socket, "HOME": home, "USERPROFILE": home]
        // Windows finds a program's DLLs (the Swift runtime among them) along the search path.
        for (name, value) in ProcessInfo.processInfo.environment where ["systemroot", "path"].contains(name.lowercased()) && Runtime.windows {
            environment[name] = value
        }
        return environment
    }
}

/// XP-114 (roadmap §7.2, design.md §3.6): the local channel between the App and its tools, through the platform of
/// the system the tests run on (a Unix socket on macOS, a named pipe on Windows), and `dsctl` talking over it to a
/// stand-in App.
final class LocalChannelTests: XCTestCase {
    var folder: URL!
    var address: String { folder.appendingPathComponent("tool.sock").path }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ipc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func readAll(_ connection: LocalConnection, until count: Int) -> Data {
        var data = Data()
        while data.count < count, case .bytes(let more) = connection.read(most: 65536) { data += more }
        return data
    }

    #if os(macOS)
    /// A socket this process may not open is not one that nobody listens on.
    func testBeingKeptFromTheSocketIsToldApart() throws {
        XCTAssertFalse(PlatformHost.localSocket.isKept(from: address))
        let listener = try PlatformHost.localServer.listen(address, seconds: 1)
        defer { listener.close() }
        XCTAssertFalse(PlatformHost.localSocket.isKept(from: address))
        chmod(address, 0)
        XCTAssertNil(PlatformHost.localSocket.connect(address, seconds: 1)); XCTAssertTrue(PlatformHost.localSocket.isKept(from: address))
    }
    #endif

    func testBytesGoBothWaysAndNobodyListeningIsNoConnection() throws {
        XCTAssertNil(PlatformHost.localSocket.connect(address, seconds: 1))
        let listener = try PlatformHost.localServer.listen(address, seconds: 5)
        defer { listener.close() }
        let big = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })   // larger than one pipe buffer
        let served = expectation(description: "served")
        Thread.detachNewThread {
            defer { served.fulfill() }
            guard let connection = listener.accept() else { return XCTFail("no connection") }
            let got = self.readAll(connection, until: big.count)
            XCTAssertEqual(got, big)
            XCTAssertTrue(connection.write(Data("done".utf8) + got.prefix(10)))
            connection.close()
        }
        let client = try XCTUnwrap(PlatformHost.localSocket.connect(address, seconds: 5))
        XCTAssertTrue(client.write(big))
        XCTAssertEqual(readAll(client, until: 14), Data("done".utf8) + big.prefix(10))
        wait(for: [served], timeout: 20)
        XCTAssertEqual(client.read(most: 16), .ended)
        client.close()
    }

    func testAQuietReadEndsAtItsLimitAndTheConnectionStillWorks() throws {
        let listener = try PlatformHost.localServer.listen(address, seconds: 5)
        defer { listener.close() }
        let accepted = expectation(description: "accepted"), wrote = expectation(description: "wrote")
        var server: LocalConnection?
        Thread.detachNewThread { server = listener.accept(); accepted.fulfill() }
        let client = try XCTUnwrap(PlatformHost.localSocket.connect(address, seconds: 1))
        wait(for: [accepted], timeout: 10)
        let started = Date()
        XCTAssertEqual(client.read(most: 16), .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
        Thread.detachNewThread { _ = server?.write(Data("late".utf8)); wrote.fulfill() }
        wait(for: [wrote], timeout: 10)
        XCTAssertEqual(client.read(most: 16), .bytes(Data("late".utf8)))
        server?.close(); client.close()
    }

    func testASecondListenerAtTheSameAddressIsRefused() throws {
        let first = try PlatformHost.localServer.listen(address, seconds: 5)
        XCTAssertThrowsError(try PlatformHost.localServer.listen(address, seconds: 5))
        first.close()
        // Once the first has gone, the address is free again.
        let again = try PlatformHost.localServer.listen(address, seconds: 5)
        again.close()
    }

    func testClosingTheListenerEndsAWaitingAccept() throws {
        let listener = try PlatformHost.localServer.listen(address, seconds: 5)
        let ended = expectation(description: "accept returned")
        Thread.detachNewThread { XCTAssertNil(listener.accept()); ended.fulfill() }
        Thread.sleep(forTimeInterval: 0.3)
        listener.close()
        wait(for: [ended], timeout: 10)
        XCTAssertNil(PlatformHost.localSocket.connect(address, seconds: 1))
    }

    /// `dsctl` asks a running App first: here a stand-in answers on the channel, and its reply is what dsctl prints.
    func testDsctlAsksTheAppOverTheChannel() throws {
        let listener = try PlatformHost.localServer.listen(address, seconds: 5)
        defer { listener.close() }
        let served = expectation(description: "served")
        Thread.detachNewThread {
            defer { served.fulfill() }
            guard let connection = listener.accept() else { return XCTFail("dsctl did not connect") }
            var decoder = WebWire.Decoder(), request: [String: Any]?
            while request == nil, case .bytes(let bytes) = connection.read(most: 65536) {
                request = (try? decoder.append(bytes))?.first.flatMap { try? WebWire.object($0) }
            }
            XCTAssertEqual(request?["words"] as? [String], ["status"])
            XCTAssertEqual(request?["v"] as? Int, ToolWire.version)
            if let frame = try? WebWire.frame(["code": "OK", "text": "stand-in App here"]) { _ = connection.write(frame) }
            connection.close()
        }
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = DsctlBinary.url
        try Data(#"{"schemaVersion":1}"#.utf8).write(to: folder.appendingPathComponent("config.json"))
        process.arguments = ["--config", folder.appendingPathComponent("config.json").path, "status"]
        process.environment = DsctlBinary.environment(socket: address, home: folder.path)
        process.standardOutput = out; process.standardError = err; process.standardInput = FileHandle.nullDevice
        try process.run()
        let printed = out.fileHandleForReading.readDataToEndOfFile(), complained = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        wait(for: [served], timeout: 20)
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: complained, as: UTF8.self))
        XCTAssertEqual(String(decoding: printed, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "stand-in App here")
    }

    func testXboxCLIOnlyAdvertisesTheMacAdapterWhereItShips() throws {
        // On macOS inspect only static capabilities, never a person's settings.
        let queries = Runtime.windows ? ["capabilities", "--capabilities", "settings", "status"] : ["capabilities", "--capabilities"]
        for query in queries {
            let process = Process(), output = Pipe()
            process.executableURL = DsctlBinary.url
            process.arguments = ["--controller", "xbox", query, "--json"]
            process.environment = DsctlBinary.environment(socket: address, home: folder.path)
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            try process.run()
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let reply = try XCTUnwrap(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            if Runtime.windows {
                XCTAssertEqual(process.terminationStatus, 1, query)
                XCTAssertEqual(reply["code"] as? String, "UNAVAILABLE")
                XCTAssertEqual(reply["ok"] as? Bool, false)
                XCTAssertNil(reply["backend"])
                XCTAssertNil(reply["schemaVersion"])
            } else {
                XCTAssertEqual(process.terminationStatus, 0, query)
                XCTAssertEqual(reply["backend"] as? String, "GameController")
                XCTAssertEqual(reply["hardwareVerified"] as? Bool, false)
            }
        }
    }

    /// The browser's native messaging host: frames from the browser reach the App, the App's reach the browser, and
    /// the browser is told when the App comes. The frames' lengths include 0x0A and 0x1A, which a text-mode standard
    /// input or output (Windows) would mangle.
    func testTheBrowserHostForwardsFramesBothWays() throws {
        let listener = try PlatformHost.localServer.listen(address, seconds: 5)
        defer { listener.close() }
        // A payload whose length's low byte is 0x0A (a line feed in text mode).
        let fromBrowser = (0..<512).lazy.map { ["type": "page", "text": String(repeating: "x", count: $0)] }
            .first { ((try? WebWire.frame($0 as [String: Any]))?.count ?? 0) - 4 == 0x10A }!
        let fromApp: [String: Any] = ["type": "app", "text": String(repeating: "y", count: 0x1A0A)]   // 0x1A: end of file in text mode
        let served = expectation(description: "served")
        var hello: [String: Any]?, forwarded: [String: Any]?
        Thread.detachNewThread {
            defer { served.fulfill() }
            guard let connection = listener.accept() else { return XCTFail("the host did not connect") }
            var decoder = WebWire.Decoder(), got: [[String: Any]] = []
            while got.count < 2, case .bytes(let bytes) = connection.read(most: 65536) {
                got += ((try? decoder.append(bytes)) ?? []).compactMap { try? WebWire.object($0) }
            }
            hello = got.first; forwarded = got.count > 1 ? got[1] : nil
            if let frame = try? WebWire.frame(fromApp) { _ = connection.write(frame) }
            Thread.sleep(forTimeInterval: 0.5)
            connection.close()
        }
        let process = Process(), out = Pipe(), input = Pipe()
        process.executableURL = DsctlBinary.program("ds-control-web-host")
        var environment = DsctlBinary.environment(socket: address, home: folder.path)
        environment["DS_CONTROL_WEB_SOCKET"] = address
        process.environment = environment
        process.standardOutput = out; process.standardInput = input; process.standardError = FileHandle.nullDevice
        try process.run()
        // Read the host's frames until the App's has arrived.
        var decoder = WebWire.Decoder(), toBrowser: [[String: Any]] = []
        let reader = expectation(description: "read")
        Thread.detachNewThread {
            defer { reader.fulfill() }
            while !toBrowser.contains(where: { $0["type"] as? String == "app" }) {
                let chunk = out.fileHandleForReading.availableData
                if chunk.isEmpty { return }
                toBrowser += ((try? decoder.append(chunk)) ?? []).compactMap { try? WebWire.object($0) }
                if toBrowser.contains(where: { $0["type"] as? String == "host.connected" }), forwarded == nil {
                    if let frame = try? WebWire.frame(fromBrowser as [String: Any]) { input.fileHandleForWriting.write(frame) }
                }
            }
        }
        wait(for: [served, reader], timeout: 30)
        try input.fileHandleForWriting.close()   // the browser goes: the host exits
        process.waitUntilExit()
        XCTAssertEqual(hello?["type"] as? String, "host.hello")
        XCTAssertEqual(hello?["v"] as? Int, WebWire.version)
        XCTAssertNotNil(hello?["browserPid"] as? Int)
        XCTAssertEqual(forwarded?["text"] as? String, fromBrowser["text"] as? String)
        XCTAssertEqual(toBrowser.first { $0["type"] as? String == "app" }?["text"] as? String, fromApp["text"] as? String)
        XCTAssertEqual(process.terminationStatus, 0)
    }
}
