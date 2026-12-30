import DSBase
@testable import DSAudio
@testable import DSRuntime
import Foundation
import PALTesting
import XCTest

/// A newer version: when it is said, what counts as one, and what is done with it. Without a network and without an installer.
final class UpdateFlowTests: XCTestCase {
    private let clock = VirtualLoop(), local = LocalStore(), key = Data(repeating: 7, count: 64)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-update-" + UUID().uuidString)
    private var was = (AppEngine.clock, AppEngine.loop), offers = 0, asked: [String] = [], files: [String: Data] = [:], installed: [String] = [], installs = true

    override func setUp() { was = (AppEngine.clock, AppEngine.loop); AppEngine.clock = clock; AppEngine.loop = clock }
    override func tearDown() { (AppEngine.clock, AppEngine.loop) = was; try? FileManager.default.removeItem(at: folder) }

    private func flow(_ current: String? = "0.6.7", keys: Int = 1, during: @escaping (UpdateFlow?) -> Void = { _ in }) -> UpdateFlow {
        weak var made: UpdateFlow?
        var port = UpdateFlow.Port(current: current, ending: ".dmg", folder: folder, fetch: { [unowned self] address, file, progress in
            asked.append(address.lastPathComponent)
            guard let data = files[address.path] else { return false }
            if file.pathExtension == "dmg" { _ = progress(Int64(data.count) / 2, Int64(data.count)); during(made) }
            guard progress(Int64(data.count), Int64(data.count)) else { return false }
            return (try? data.write(to: file)) != nil
        }, signed: { [key] data, signature, by in by == key && signature == Data(SHA256.hash(data) + SHA256.hash(data)) },
           install: { [unowned self] in installed.append($0.lastPathComponent); return installs }, log: { _ in })
        port.apart = { $0() }
        let flow = UpdateFlow(port: port, local: local, keys: Array(repeating: key.base64EncodedString(), count: keys))
        flow.onOffer = { [unowned self] in offers += 1 }
        made = flow
        return flow
    }
    private func publish(_ version: String, signed: Bool = true, package: Data = Data("package".utf8), news: String? = nil, listed: String? = nil) {
        let name = "DS-Control-Wireless-\(version).dmg", at = "/Lunar13737/ds-control/releases/"
        let sums = Data("\(SHA256.hex(Data("package".utf8)))  \(name)\n\(String(repeating: "0", count: 64))  DS-Control-\(version)-windows-x64.exe\n\((listed ?? news).map { SHA256.hex(Data($0.utf8)) + "  WHATS-NEW.json\n" } ?? "")".utf8), hash = Data(SHA256.hash(sums))
        files = [at + "latest/download/SHA256SUMS.txt": sums, at + "download/v\(version)/\(name)": package]
        if let news { files[at + "download/v\(version)/WHATS-NEW.json"] = Data(news.utf8) }
        files[at + "latest/download/SHA256SUMS.txt.sig"] = signed ? Data(((hash + hash).base64EncodedString() + "\n").utf8) : Data(Data(count: 64).base64EncodedString().utf8)
    }
    private func start(_ flow: UpdateFlow) -> UpdateFlow { flow.start(); clock.runDue(); return flow }

    func testTheListIsReadStrictly() {
        let hash = String(repeating: "a", count: 64)
        func read(_ text: String, _ ending: String = "-windows-x64.exe") -> AppRelease? { AppRelease(sums: Data(text.utf8), ending: ending) }
        let both = "\(hash)  DS-Control-0.6.10-windows-x64.exe\r\n\(hash)  DS-Control-Wireless-0.6.10.dmg\r\n"
        XCTAssertEqual(read(both)?.version, "0.6.10"); XCTAssertEqual(read(both, ".dmg")?.file, "DS-Control-Wireless-0.6.10.dmg")
        for bad in ["", "\(hash)  DS-Control-0.6-windows-x64.exe", "\(hash.dropLast())  DS-Control-0.6.1-windows-x64.exe", "\(hash)  ../DS-Control-0.6.1-windows-x64.exe",
                    "\(hash)  DS-Control-/../0.6.1-windows-x64.exe", both + both] { XCTAssertNil(read(bad), bad) }
        XCTAssertTrue(AppRelease.isNewer("0.6.10", than: "0.6.9")); XCTAssertTrue(AppRelease.isNewer("1.0.0", than: "0.9.9"))
        for old in ["0.6.9", "0.6.8", "0.6", "x"] { XCTAssertFalse(AppRelease.isNewer(old, than: "0.6.9"), old) }
    }

    func testOnlyASignedNewerVersionIsSaid() {
        XCTAssertEqual(start(flow()).state, .init(), "no network"); XCTAssertEqual(asked, ["SHA256SUMS.txt"])
        publish("0.6.8", signed: false); XCTAssertEqual(start(flow()).state, .init())
        publish("0.6.7"); XCTAssertEqual(start(flow()).state, .init())
        publish("0.6.6"); XCTAssertEqual(start(flow()).state, .init()); XCTAssertEqual(offers, 0)
        publish("0.6.8"); XCTAssertEqual(start(flow()).state, .init(phase: .offer, version: "0.6.8")); XCTAssertEqual(offers, 1)
        XCTAssertFalse(asked.contains { $0.hasSuffix(".dmg") }, "nothing is downloaded before a yes")
        // Not a package, or nobody to believe: it asks nobody.
        asked = []
        for one in [flow(nil), flow(keys: 0)] { XCTAssertNil(start(one).on); XCTAssertEqual(one.state, .init()) }
        XCTAssertEqual(asked, [])
    }

    func testWhatIsNewIsOfTheVersionsThisOneHasNotHad() {
        let news = #"{"versions":[{"version":"0.6.9","en":[["A","a"]],"zh-Hans":[["","甲"]]},{"version":"0.6.8","en":[["B","b"],["bad"]]},{"version":"0.6.7","en":[["C","c"]]}]}"#
        publish("0.6.9", news: news)
        let first = start(flow()), said = first.state.news; first.stop()
        XCTAssertEqual(said.map(\.version), ["0.6.9", "0.6.8"]); XCTAssertEqual(said.last?.words, ["en": [["B", "b"]]]); XCTAssertEqual(said.first?.words["zh-Hans"], [["", "甲"]])
        // Not the listed file, or none at all: the update is asked about without it.
        publish("0.6.9", news: news, listed: "another"); let other = start(flow()); XCTAssertEqual(other.state, .init(phase: .offer, version: "0.6.9")); other.stop()
        publish("0.6.9"); let none = start(flow()); XCTAssertEqual(none.state, .init(phase: .offer, version: "0.6.9")); none.stop()
    }

    func testLaterSkipAndOff() {
        publish("0.6.8")
        let first = start(flow())
        XCTAssertTrue(first.answer("later")); XCTAssertEqual(first.state, .init())
        clock.advance(by: UpdateFlow.daily + 1); XCTAssertEqual(first.state, .init(), "not again before the next start")
        publish("0.6.9"); clock.advance(by: UpdateFlow.daily + 1); XCTAssertEqual(first.state.version, "0.6.9", "it runs for days: looked for once a day")
        first.stop()
        let second = start(flow()); XCTAssertEqual(second.state.phase, .offer)
        XCTAssertTrue(second.answer("skip")); second.stop()
        XCTAssertEqual(start(flow()).state, .init(), "this version never again")
        publish("0.7.0"); let third = start(flow()); XCTAssertEqual(third.state.version, "0.7.0"); XCTAssertTrue(third.answer("closed")); third.stop()
        asked = []
        third.set(false); XCTAssertEqual(third.on, false); XCTAssertEqual(start(flow()).on, false); XCTAssertEqual(asked, [])
        third.set(true); clock.runDue(); XCTAssertEqual(third.on, true); XCTAssertEqual(asked.count, 2)
    }

    func testAYesLoadsChecksAndInstalls() {
        publish("0.6.8")
        let good = start(flow()); offers = 0
        XCTAssertTrue(good.answer("install")); XCTAssertFalse(good.answer("install"), "once"); clock.runDue()
        XCTAssertEqual(installed, ["DS-Control-Wireless-0.6.8.dmg"]); XCTAssertEqual(good.state.phase, .installing)
        XCTAssertFalse(good.answer("later"), "it is being put in place"); good.stop()
        // The new one is here: nothing to say. The old one again: it did not work, and it says so.
        XCTAssertEqual(start(flow("0.6.8")).state, .init()); XCTAssertNil(local.value(UpdateFlow.section, "trying"))
        local.set(UpdateFlow.section, "trying", "0.6.8")
        let back = start(flow()); XCTAssertEqual(back.state, .init(phase: .failed, version: "0.6.8")); XCTAssertEqual(offers, 1); back.stop()
    }

    func testWhatIsNotTheListedFileIsNotInstalled() {
        publish("0.6.8", package: Data("another".utf8))
        let flow = start(flow()); flow.answer("install"); clock.runDue()
        XCTAssertEqual(installed, []); XCTAssertEqual(flow.state.phase, .failed); XCTAssertTrue(flow.answer("later")); flow.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("DS-Control-Wireless-0.6.8.dmg").path))
    }

    func testPutAwayWhileItLoadsAndAnInstallerThatDoesNothing() {
        publish("0.6.8")
        let away = start(flow { $0?.answer("closed") }); away.answer("install"); clock.runDue()
        XCTAssertEqual(installed, []); XCTAssertEqual(away.state, .init()); away.stop()
        let stuck = start(flow()); stuck.answer("install"); clock.runDue(); XCTAssertEqual(stuck.state.phase, .installing)
        clock.advance(by: UpdateFlow.patience + 1); XCTAssertEqual(stuck.state.phase, .failed); stuck.stop()
        installs = false
        let refused = start(flow()); refused.answer("install"); clock.runDue(); clock.runDue(); XCTAssertEqual(refused.state.phase, .failed); refused.stop()
    }
}
