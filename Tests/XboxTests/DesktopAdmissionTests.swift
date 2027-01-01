import AppKit
import WebKit
import XCTest
import PAL
import XboxCore
@testable import XboxDesk

final class DesktopAdmissionTests: XCTestCase {
    func testEachBlockedConditionDeniesAnAlreadyIssuedTicket() {
        for bits in 0..<256 {
            let flags = (0..<8).map { bits & (1 << $0) != 0 }
            let decision = DesktopAdmission.evaluate(blocked: !flags[0], connected: flags[1],
                trusted: flags[2], posting: flags[3], tested: flags[4], locked: !flags[5],
                armed: flags[6], focused: flags[7])
            var ticket = EnableTicket()
            DesktopAdmission.ready.refresh(&ticket) { "old" }
            XCTAssertEqual(decision.accept("old", ticket: &ticket), bits == 255)
            XCTAssertFalse(DesktopAdmission.ready.accept("old", ticket: &ticket))
            decision.refresh(&ticket) { "fresh" }
            XCTAssertEqual(ticket.value, bits == 255 ? "fresh" : "")
        }
    }

    /// Runs against the built file URL with a real WKScriptMessageHandler. No
    /// ControllerWiring instance, real TCC prompts, hardware or event posting.
    func testBundledDashboardActivation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let page = root.appendingPathComponent("ui/dist/xbox.html")
        guard FileManager.default.fileExists(atPath: page.path) else {
            throw XCTSkip("Build the DS Control UI before WebKit integration tests")
        }
        continueAfterFailure = false
        _ = NSApplication.shared
        let panel = Dashboard(page: page)
        let web = try XCTUnwrap(panel.window.contentView as? WKWebView)
        defer { panel.finish() }
        var messages = [(String,String)]()
        panel.received = { messages.append(($0,$1)) }
        panel.window.setContentSize(NSSize(width: 980,height: 680))
        panel.window.setFrameOrigin(NSPoint(x: -32000, y: -32000))
        panel.window.orderBack(nil)
        func waitFor(_ label: String, _ ready: () -> Bool) {
            let deadline = Date().addingTimeInterval(8)
            while !ready() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertTrue(ready(), label)
        }
        waitFor("The local page must reach Swift") { messages.last?.0 == "ready" }
        func script(_ text: String) -> Bool {
            var result: Bool?
            web.evaluateJavaScript(text) { value, error in
                XCTAssertNil(error)
                result = value as? Bool ?? false
            }
            waitFor("JS result") { result != nil }
            return result == true
        }
        var ticket = EnableTicket()
        var neutral = NeutralGate()
        var stop = StopCheck()
        let chord = ControllerSample(buttons: ["view","menu"])
        XCTAssertFalse(stop.observe(.init()))
        XCTAssertTrue(stop.observe(chord))
        neutral.reset()
        XCTAssertFalse(neutral.admit(chord))
        XCTAssertFalse(stop.observe(.init()))
        XCTAssertTrue(neutral.admit(.init()))
        var time = 1.0
        func send(_ trusted: Bool, _ posting: Bool, _ focused: Bool, _ lang: String) -> DesktopAdmission {
            let passed = stop.evidence == .localStopVerified
            let state = DesktopAdmission.evaluate(blocked: false, connected: true, trusted: trusted,
                posting: posting, tested: passed, locked: false, armed: neutral.armed, focused: focused)
            ticket.update(eligible: state == .ready) { UUID().uuidString }
            var data = ControllerBridge.payload(family: "xbox", session: "unit", state: "connected",
                                                link: "ble", sample: .init())
            data.merge(["step":4, "language":lang, "tested":passed, "admission":state.rawValue,
                        "accessibility":trusted && posting, "enableNonce":ticket.value] as [String:Any]) { _,v in v }
            time += 1
            panel.update(data, now: time)
            RunLoop.current.run(until: Date().addingTimeInterval(0.16))
            return state
        }
        func click(_ selector: String) {
            let before = messages.count
            XCTAssertTrue(script("""
            (() => {
              const button = document.querySelector('[data-xbox-\(selector)]')
              if (!button || button.disabled) return false
              const r = button.getBoundingClientRect()
              if (r.left < 0 || r.right > innerWidth || r.top < 0 || r.bottom > innerHeight) return false
              const hit = document.elementFromPoint(r.left+r.width/2, r.top+r.height/2)
              if (hit?.closest('button') !== button) return false
              hit.click()
              return true
            })()
            """),selector)
            waitFor("Exactly one native reply") { messages.count == before + 1 }
        }
        for lang in ["zh-Hans", "en"] {
            XCTAssertEqual(send(false,false,true,lang), .accessibility)
            XCTAssertTrue(script("!document.querySelector('[data-xbox-enable]')"))
            click("access")
            XCTAssertEqual(messages.last?.0,"accessibility")
            XCTAssertEqual(send(true,false,true,lang), .posting)
            click("access")
            XCTAssertEqual(messages.last?.0,"accessibility")
            XCTAssertEqual(send(true,true,false,lang), .focus)
            XCTAssertTrue(script("!document.querySelector('[data-xbox-enable]')"))
            let ready = send(true,true,true,lang)
            XCTAssertEqual(ready,.ready)
            try clickAndVerify(ready, click, { messages.last }, &ticket)
        }
        // The host clears state after enabling. A held button cannot produce
        // output until neutral. A subsequent deliberate click reaches only a spy.
        neutral.reset()
        let engine = FusionEngine()
        _ = engine.reset()
        let ledger = OwnershipLedger()
        var events = [Intent]()
        for (i,buttons) in [["a"],[],["a"],[]].enumerated() {
            let sample = ControllerSample(buttons: Set(buttons))
            guard neutral.admit(sample) else { continue }
            for event in engine.step(sample, now: Double(i)/60, context: .init()) {
                ledger.submit(event, now: Double(i)/60) { events.append($0); return true }
            }
        }
        XCTAssertEqual(events,[.down("mouseLeft"),.up("mouseLeft")])
    }

    private func clickAndVerify(_ state: DesktopAdmission, _ click: (String) -> Void,
                                _ message: () -> (String,String)?, _ ticket: inout EnableTicket) throws {
        click("enable")
        let reply = try XCTUnwrap(message())
        XCTAssertEqual(reply.0,"enable")
        XCTAssertTrue(state.accept(reply.1, ticket: &ticket))
        XCTAssertFalse(state.accept(reply.1, ticket: &ticket))
    }
}
