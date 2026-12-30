// The main window's page on fakes: both systems run this same code, so what the page is told and may ask for is tested once.
import DSAudio
import DSBase
import DSConfig
import DSProtocol
import PALTesting
import XCTest
@testable import DSTesting
@testable import DSApp
@testable import DSRuntime

final class AppPageTests: XCTestCase {
    /// The commands are the contract's, whole, on either system; the page's own first-run mark goes to the system.
    func testThePageMayAskForWhatTheContractSays() throws {
        let rig = try PageRig(); defer { rig.close() }
        let host = rig.host()
        XCTAssertEqual(Set(host.commands.keys), Set(BridgeContract.requests.keys))
        XCTAssertEqual(host.commandParts.map(\.count).reduce(0, +), host.commands.count, "no command is in two parts")
        rig.page.window.show(); rig.window.visibility(true)
        try rig.ask("setFirstRunSeen")
        XCTAssertEqual(rig.answer("setFirstRunSeen")?["ok"] as? Bool, true); XCTAssertTrue(rig.seen)
    }

    func testTheStatusSaysWhatTheSystemAdds() throws {
        let rig = try PageRig(); defer { rig.close() }
        rig.page.window.show(); rig.window.visibility(true)
        let envelope = try XCTUnwrap(rig.surface.sent.first { $0["type"] as? String == "status" })
        let status = try XCTUnwrap((envelope["payload"] ?? envelope["snapshot"] ?? envelope["result"]) as? [String: Any], "\(envelope.keys)")
        for name in ["connection", "permissions", "handoff", "microphone", "haptics", "combo", "memo", "recordingStop", "audioHelper", "battery", "reminders"] {
            XCTAssertNotNil(status[name], name)
        }
        XCTAssertEqual(status["firstRunSeen"] as? Bool, false)
        XCTAssertNil((status["handoff"] as? [String: Any])?["firewall"], "a system without that question says nothing about it")
    }

    func testLookingForANewerVersionIsSwitchedFromThePage() throws {
        let rig = try PageRig(); defer { rig.close() }
        rig.page.window.show(); rig.window.visibility(true)
        for on in [false, true] {
            try rig.ask("setUpdateCheck", ["enabled": on])
            XCTAssertEqual((rig.answer("setUpdateCheck")?["result"] as? [String: Any])?["updateCheck"] as? Bool, on); XCTAssertEqual(rig.update.on, on)
        }
    }

    /// LOGIN-START: 设置 › 通用 › 开机自启 is the menu's switch. Refused, it says why; off in the system's own list, that list opens.
    func testStartingWithTheSessionIsSwitchedFromThePage() throws {
        let rig = try PageRig(); defer { rig.close() }
        rig.page.window.show(); rig.window.visibility(true)
        var changed = 0; rig.login.onChange = { changed += 1 }
        func ask(_ on: Bool) throws -> String? {
            try rig.ask("setStartAtLogin", ["enabled": on])
            return ((rig.answer("setStartAtLogin")?["result"] as? [String: Any])?["startAtLogin"] as? [String: Any])?["state"] as? String
        }
        XCTAssertEqual(rig.login.status?["state"] as? String, "off"); XCTAssertEqual(rig.login.status?["default"] as? Bool, true)
        XCTAssertEqual(try ask(true), "on"); XCTAssertEqual(rig.loginState, .on); XCTAssertEqual(try ask(false), "off"); XCTAssertEqual(changed, 2)
        rig.loginRefused = "No"; _ = try ask(true)
        XCTAssertEqual(rig.answer("setStartAtLogin")?["ok"] as? Bool, false); XCTAssertEqual(rig.login.error, "No")
        rig.loginRefused = nil; rig.loginState = .offBySystem
        XCTAssertEqual(try ask(true), "blocked"); XCTAssertEqual(rig.loginSettings, 1); XCTAssertEqual(rig.loginState, .offBySystem)
        rig.loginState = .unavailable; rig.login.read(); XCTAssertNil(rig.login.status, "a build that cannot has no switch")
    }

    /// MEMO-PATH: 「打开」 opens the notes' folder, and makes it first when no note has been saved yet.
    func testTheNotesFolderIsMadeBeforeItIsOpened() throws {
        let rig = try PageRig(); defer { rig.close() }
        rig.page.window.show(); rig.window.visibility(true)
        let memo = MemoSession.shared, kept = memo.store; defer { memo.store = kept }
        let folder = URL(fileURLWithPath: rig.folder + "/没有过/随手记", isDirectory: true)
        memo.store = MemoStore(folder: folder)
        for _ in 1...2 {
            try rig.ask("revealMemoFolder")
            XCTAssertEqual((rig.answer("revealMemoFolder")?["result"] as? [String: Any])?["opened"] as? Bool, true)
            var directory: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory) && directory.boolValue)
        }
        XCTAssertEqual(rig.opened.map(\.path), [folder.path, folder.path])
    }

    /// SETTINGS-REACH: the page gets the passphrase only by asking (its copy button), never in a status; nothing while it is off.
    func testThePassphraseIsCopiedOnAskOnly() throws {
        let rig = try PageRig(); defer { rig.close() }
        rig.page.window.show(); rig.window.visibility(true)
        defer { Handoff.shared.configure(passphrase: "", edge: .none) }
        try rig.ask("setHandoff", ["passphrase": "correct horse", "edge": "none", "host": NSNull()])
        let status = try XCTUnwrap(rig.answer("setHandoff")?["result"] as? [String: Any])
        XCTAssertEqual(status["enabled"] as? Bool, true); XCTAssertFalse("\(status)".contains("correct horse"))
        try rig.ask("handoffPassphrase")
        XCTAssertEqual((rig.answer("handoffPassphrase")?["result"] as? [String: Any])?["passphrase"] as? String, "correct horse")
    }

    /// The controller works the page only once the page says it can; a page that is loaded again has to say it again.
    func testTheWindowTakesTheControllerWhenItsPageIsReady() throws {
        let rig = try PageRig(); defer { rig.close() }
        let coordinator = rig.pad.desk.coordinator
        rig.page.window.show(); rig.window.visibility(true)
        XCTAssertEqual(rig.refreshed, 1, "the user may have allowed the helper meanwhile")
        XCTAssertNil(coordinator.padSurface())
        try rig.ask("padReady", ["ready": true])
        XCTAssertEqual(coordinator.padSurface(), .window)
        rig.surface.focused = false
        XCTAssertNil(coordinator.padSurface())
        rig.surface.focused = true
        rig.window.terminated()
        XCTAssertNil(coordinator.padSurface()); XCTAssertEqual(rig.surface.loads, 2)
    }

    /// AIDA and the guide both take the controller while they have the keyboard: the one before is told that it is over first.
    func testTheControllerGoesFromOneCardToTheNext() {
        let cards = PadCards()
        var first = AidaKeys.Reach.page, second = AidaKeys.Reach.away, told: [String] = []
        let name = { (message: PadMessage) in message.payload["active"] as? Bool == true ? "on" : "off" }
        cards.cards = [(reach: { first }, pad: { told.append("1 " + name($0)) }), (reach: { second }, pad: { told.append("2 " + name($0)) })]
        func mode(_ on: Bool) { cards.pad(.mode(active: on, surface: .aida, swapConfirm: false)) }
        XCTAssertEqual(cards.reach, .page); mode(true)
        first = .away; second = .all
        XCTAssertEqual(cards.reach, .away); XCTAssertTrue(cards.any); mode(false)
        XCTAssertEqual(cards.reach, .all); mode(true)
        XCTAssertEqual(told, ["1 on", "1 off", "2 on"])
    }

    func testALongPressOfPSShowsTheWindowAndPutsItAway() throws {
        let rig = try PageRig(); defer { rig.close() }
        let coordinator = rig.pad.desk.coordinator
        coordinator.showApp()
        XCTAssertEqual(rig.surface.loads, 1); XCTAssertEqual(rig.surface.away, 0)
        rig.window.visibility(true); rig.surface.inFront = true
        coordinator.showApp()
        XCTAssertEqual(rig.surface.away, 1)
    }
}
