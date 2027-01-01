@testable import DSRuntime
import AppKit
import DSConfig
import WebKit
import XCTest
@testable import ds_pad

final class XboxPresentationTests: XCTestCase {
    func testOfflineReopenKeepsTheLastLayoutWithoutPinningInputOwnership() throws {
        let name = "LayoutTests-" + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let first = ControllerPreferences(store: store)
        XCTAssertFalse(first.offlineXbox(showXbox: false))
        XCTAssertTrue(first.offlineXbox(showXbox: true))
        XCTAssertFalse(first.offlineXbox(showXbox: false), "a local preview cannot claim a device")
        first.rememberConnected(xbox: true)
        let reopened = ControllerPreferences(store: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertTrue(reopened.offlineXbox(showXbox: false))
        XCTAssertEqual(reopened.family, .auto)
        reopened.family = .dualsense
        XCTAssertFalse(reopened.offlineXbox(showXbox: true))
        reopened.family = .auto
        XCTAssertTrue(reopened.offlineXbox(showXbox: false))
        reopened.rememberConnected(xbox: false)
        XCTAssertFalse(first.offlineXbox(showXbox: true))
        first.family = .xbox
        XCTAssertTrue(reopened.offlineXbox(showXbox: false))
    }

    func testPreferenceAndOnlyTheApprovedPlanDeltaSurviveAReopen() throws {
        let name = "ModeTests-" + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let prefs = ControllerPreferences(store: store)
        XCTAssertEqual(prefs.family, .auto)
        XCTAssertEqual(prefs.plan, "[]")
        prefs.family = .xbox
        let receipt = #"[{"kind":"key","input":"tap:r3","action":"cmd_grave","previous":"none"},{"kind":"wheel","input":"up","action":"copy","cell":{"action":"copy","name":"Copy","symbol":"copy"},"existingWheel":false}]"#
        XCTAssertTrue(prefs.record(receipt))
        let next = ControllerPreferences(store: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertEqual(next.family, .xbox)
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(next.plan.utf8)) as? [[String: Any]])
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(XboxPresentation.quickStart(store).contains("cmd_grave"))
        for invalid in ["{}", "[];", String(repeating: " ", count: 8193) + "[]",
                        receipt.replacingOccurrences(of: "cmd_grave", with: "user:custom"),
                        receipt.replacingOccurrences(of: "tap:r3", with: "hold:create"),
                        receipt.replacingOccurrences(of: "copy", with: "paste")] {
            XCTAssertFalse(next.record(invalid))
        }
        XCTAssertTrue(next.plan.contains("cmd_grave"))
        next.family = .dualsense
        XCTAssertEqual(prefs.family, .dualsense)
        XCTAssertTrue(next.record("[]"))
        XCTAssertEqual(prefs.plan, "[]")
    }

    func testGrantNeedsOneRestartOnlyWhenPostingLagsBehindAccessibility() {
        var access = AppSystemAccess()
        access.accessibility = { false }
        access.initiallyTrusted = { false }
        access.posting = { false }
        XCTAssertEqual(access.accessibilityState(xbox: true), "denied")
        access.accessibility = { true }
        XCTAssertEqual(access.accessibilityState(xbox: true), "needsRestart")
        XCTAssertEqual(access.accessibilityState(xbox: false), "authorized")
        access.initiallyTrusted = { true }
        XCTAssertEqual(access.accessibilityState(xbox: true), "denied")
        access.posting = { true }
        XCTAssertEqual(access.accessibilityState(xbox: true), "authorized")
    }

    func testQuickStartIsAcknowledgedOnlyForItsOwnInstallation() throws {
        let name = "XboxQuickStart-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(XboxPresentation.quickStart(defaults).contains("FirstVisit=true"))
        XboxPresentation.didReadQuickStart(defaults)
        XCTAssertTrue(XboxPresentation.quickStart(defaults).contains("FirstVisit=false"))
        XCTAssertFalse(XboxPresentation.bootstrap.contains("FirstVisit"))
    }

    func testFamilyAndPauseAreIndependentAndReversible() {
        let before = L10n.xboxLayout, paused = XboxPresentation.paused
        defer { XboxPresentation.update(xbox: before, paused: paused) }
        XboxPresentation.update(xbox: false, paused: false)
        let original = L10n.t("keycap.pad.cross.name")
        XboxPresentation.update(xbox: true, paused: false)
        XCTAssertEqual(L10n.t("keycap.pad.cross.name"), "A")
        XCTAssertEqual(L10n.t("keycap.pad.l1.name"), "LB")
        XCTAssertEqual(L10n.t("keycap.pad.create.name"), "View")
        XCTAssertTrue(XboxPresentation.bootstrap.contains("__dsXbox=true"))
        XboxPresentation.update(xbox: true, paused: true)
        XCTAssertTrue(XboxPresentation.bootstrap.contains("__dsXboxPaused=true"))
        XCTAssertEqual(L10n.t("keycap.pad.cross.name"), "A")
        XboxPresentation.update(xbox: false, paused: false)
        XCTAssertEqual(L10n.t("keycap.pad.cross.name"), original)
    }

    /// Exercise the actual React shell in a hidden window. No real input or config.
    func testBundledMainWindowSwitchesWithoutReload() throws {
        try exerciseWindow(attachWhileLoading: false)
    }

    func testUSBPresentBeforeTheDocumentIsReady() throws {
        try exerciseWindow(attachWhileLoading: true)
    }

    private func exerciseWindow(attachWhileLoading: Bool) throws {
        guard let ui = ProcessInfo.processInfo.environment["DS_WINDOW_LIVE"] else {
            throw XCTSkip("set DS_WINDOW_LIVE to a built ui folder")
        }
        _ = NSApplication.shared
        let before = L10n.xboxLayout, paused = XboxPresentation.paused
        defer { XboxPresentation.update(xbox: before, paused: paused) }
        XboxPresentation.update(xbox: !attachWhileLoading, paused: false)
        var kit = AppWindowWebKit()
        if attachWhileLoading {
            // Trigger the change after the WKUserScripts are frozen and before
            // the bundle loads, so the notification lands on the empty page.
            kit.load = { view, request in
                XboxPresentation.update(xbox: true, paused: true)
                view.evaluateJavaScript("true") { _, _ in view.load(request) }
            }
        }
        let frame = NativeAppWindow(resources: AppResources(root: URL(fileURLWithPath: ui, isDirectory: true)), webKit: kit)
        let page = AppWindowPage(frame, name: "DS Control", callbacks: .init(
            message: { _, _, _ in }, visibility: { _ in }, failed: { XCTFail("failed") },
            terminated: { XCTFail("terminated") }, retry: { XCTFail("retry") }, stale: {}))
        var active = false
        page.load()
        page.messaging(true)
        page.activity(true, generation: 1) { active = $0 }
        func wait(_ condition: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(12)
            while Date() < end {
                if condition() { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            }
            return false
        }
        guard wait({ active }) else { return XCTFail("no ready message") }
        func expect(_ expression: String) {
            var matches = false, pending = false
            XCTAssertTrue(wait {
                if !pending && !matches {
                    pending = true
                    frame.run("({ok: Boolean(" + expression + ")})", []) { data in
                        let value = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Bool]
                        matches = value?["ok"] == true
                        pending = false
                    }
                }
                return matches
            }, expression)
        }
        expect("window.__dsXbox && window.webkit.messageHandlers.dsXbox && document.querySelector('.ds-app[data-xbox]') && (window.draftProbe = true)")
        if attachWhileLoading { expect("window.__dsXboxPaused") }
        XboxPresentation.update(xbox: true, paused: true)
        expect("window.draftProbe && window.__dsXboxPaused")
        XboxPresentation.update(xbox: false, paused: false)
        expect("window.draftProbe && !window.__dsXbox && document.querySelector('.ds-app:not([data-xbox])')")
        XboxPresentation.update(xbox: true, paused: false)
        expect("window.draftProbe && document.querySelector('.ds-app[data-xbox]')")
        XboxPresentation.update(xbox: true, paused: false, preference: .dualsense)
        expect("window.draftProbe && window.__dsControllerPreference === 'dualsense' && !window.__dsXbox")
        XboxPresentation.update(xbox: false, paused: false, preference: .xbox)
        expect("window.draftProbe && window.__dsControllerPreference === 'xbox' && window.__dsXbox")
        XboxPresentation.update(xbox: false, paused: false, preference: .auto)
        expect("window.draftProbe && window.__dsControllerPreference === 'auto' && !window.__dsXbox")
        withExtendedLifetime(page) {}
    }
}
