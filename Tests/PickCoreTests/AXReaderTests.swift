import Foundation
import PAL
import PALTesting
import XCTest
@testable import PickCore

/// PICK-PAD 证据 2: with a fake AX tree — what is out of sight is cut, the node cap and the time limits hold, the name
/// fallback order, nameless elements stay pickable, rows and cells, Chromium's everywhere-`AXShowMenu`.
final class AXReaderTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var ax: AXFake!
    override func setUp() { ax = AXFake() }

    private func read(_ root: Int = 1, limits: AXReader<AXFake>.Limits = .init()) -> AXReader<AXFake>.Result {
        AXReader(transport: ax, limits: limits, clock: { [ax] in ax!.now }).read(root: root, screens: [screen])
    }
    private func window(_ children: [Int]) { ax.add(1, "AXWindow", CGRect(x: 100, y: 100, width: 800, height: 600), children: children) }
    private func button(_ id: Int, _ x: Double, _ y: Double, _ title: String? = nil) {
        ax.add(id, "AXButton", CGRect(x: x, y: y, width: 60, height: 24), title: title, actions: ["AXPress"])
    }
    private func ids(_ result: AXReader<AXFake>.Result) -> [Int] { result.found.map(\.node) }

    func testASubtreeOutsideTheWindowIsCutWithoutReadingIt() {
        window([2, 3])
        button(2, 120, 120, "in")
        ax.add(3, "AXGroup", CGRect(x: 1000, y: 120, width: 200, height: 200), children: [4])   // beside the window
        button(4, 1010, 130, "out")
        let result = read()
        XCTAssertEqual(ids(result), [2])
        XCTAssertEqual(ax.infoCalls, 3, "the group outside is read, its child never")
    }

    /// Supervisor change 1: rows scrolled out of a list are still in the tree and inside the window.
    func testRowsScrolledOutOfTheirScrollAreaAreCut() {
        window([2])
        ax.add(2, "AXScrollArea", CGRect(x: 100, y: 200, width: 800, height: 200), children: [3])
        ax.add(3, "AXOutline", CGRect(x: 100, y: -400, width: 800, height: 2000), children: [10, 11, 12])
        ax.add(10, "AXRow", CGRect(x: 100, y: 150, width: 800, height: 24))   // above the scroll area, inside the window
        ax.add(11, "AXRow", CGRect(x: 100, y: 250, width: 800, height: 24))
        ax.add(12, "AXRow", CGRect(x: 100, y: 500, width: 800, height: 24))   // below it
        let result = read()
        XCTAssertEqual(ids(result), [11])
        XCTAssertEqual(result.found[0].scrollArea, 2)
    }

    func testAPartlyScrolledRowIsClippedToWhatShows() {
        window([2])
        ax.add(2, "AXScrollArea", CGRect(x: 100, y: 200, width: 800, height: 200), children: [3])
        ax.add(3, "AXRow", CGRect(x: 100, y: 190, width: 800, height: 24))
        XCTAssertEqual(read().found.first?.rect, CGRect(x: 100, y: 200, width: 800, height: 14))
    }

    func testTheNodeCapStopsTheWalk() {
        window(Array(2...21))
        for i in 2...21 { button(i, 110 + Double(i) * 30, 120) }
        let result = read(limits: .init(nodeCap: 6))
        XCTAssertTrue(result.stats.capped)
        XCTAssertEqual(result.stats.nodes, 6)
        XCTAssertEqual(ids(result), [2, 3, 4, 5, 6], "the window and five buttons")
    }

    func testASingleCallThatTimesOutSkipsOnlyItsSubtree() {
        window([2, 3, 5])
        button(2, 120, 120)
        ax.add(3, "AXGroup", CGRect(x: 200, y: 200, width: 100, height: 100), children: [4]) { $0.timeout = true }
        button(4, 210, 210)
        button(5, 400, 120)
        let result = read()
        XCTAssertTrue(result.stats.timedOut)
        XCTAssertEqual(ids(result), [2, 5], "what was read is kept, the slow subtree is not waited for")
    }

    func testTheTotalBudgetStopsTheWalkAndKeepsWhatItHas() {
        window(Array(2...11))
        for i in 2...11 { button(i, 110 + Double(i) * 30, 120) }
        ax.cost = 0.1   // each call: 0.1 s; budget 0.4 s
        let result = read()
        XCTAssertTrue(result.stats.timedOut)
        XCTAssertFalse(result.stats.capped)
        XCTAssertEqual(ids(result), [2, 3, 4, 5], "window + 4 buttons start within 0.4 s; the next would start past it")
        XCTAssertEqual(result.stats.milliseconds, 500)
    }

    func testNamesFallBackTitleDescriptionValueThenFirstStaticText() {
        window([2, 3, 4, 5, 7])
        ax.add(2, "AXButton", CGRect(x: 110, y: 110, width: 50, height: 20), title: "Title", actions: ["AXPress"]) {
            $0.description = "Description"; $0.value = "Value"
        }
        ax.add(3, "AXButton", CGRect(x: 170, y: 110, width: 50, height: 20), title: "", actions: ["AXPress"]) {
            $0.description = "Description"; $0.value = "Value"
        }
        ax.add(4, "AXTextField", CGRect(x: 230, y: 110, width: 50, height: 20)) { $0.value = "Value" }
        ax.add(5, "AXButton", CGRect(x: 290, y: 110, width: 50, height: 20), children: [6], actions: ["AXPress"])
        ax.add(6, "AXStaticText", CGRect(x: 292, y: 112, width: 20, height: 10)) { $0.value = "  child\n text " }
        ax.add(7, "AXLink", CGRect(x: 350, y: 110, width: 50, height: 20), title: String(repeating: "长", count: 100))
        let labels = read().found.map(\.label)
        XCTAssertEqual(Array(labels.prefix(4)), ["Title", "Description", "Value", "child text"])
        XCTAssertEqual(labels[4].count, 80)
        XCTAssertTrue(labels[4].hasSuffix("…"))
    }

    func testAnElementWithoutAnyNameIsStillPickable() {
        window([2])
        ax.add(2, "AXButton", CGRect(x: 110, y: 110, width: 30, height: 30), actions: ["AXPress"])
        let found = read().found
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].label, "")
        XCTAssertEqual(found[0].kind, .button)
    }

    /// Supervisor change 2: a list row is one stop, not one per cell.
    func testCellsOfAPickableRowAreNotStopsOfTheirOwn() {
        window([2])
        ax.add(2, "AXTable", CGRect(x: 100, y: 100, width: 800, height: 600), children: [3, 7])
        ax.add(3, "AXRow", CGRect(x: 100, y: 120, width: 800, height: 24), children: [4, 5, 6])
        ax.add(4, "AXCell", CGRect(x: 100, y: 120, width: 300, height: 24))
        ax.add(5, "AXCell", CGRect(x: 400, y: 120, width: 200, height: 24))
        ax.add(6, "AXCell", CGRect(x: 600, y: 120, width: 200, height: 24), actions: ["AXPress"])   // a button-like cell
        ax.add(7, "AXCell", CGRect(x: 100, y: 200, width: 300, height: 24))   // a cell with no row around it
        XCTAssertEqual(ids(read()), [3, 6, 7])
    }

    func testAListOnlyReadsItsVisibleRows() {
        window([2])
        ax.add(2, "AXTable", CGRect(x: 100, y: 100, width: 800, height: 600), children: [3, 4]) { $0.lists["AXVisibleRows"] = [4] }
        ax.add(3, "AXRow", CGRect(x: 100, y: 120, width: 800, height: 24))
        ax.add(4, "AXRow", CGRect(x: 100, y: 150, width: 800, height: 24))
        XCTAssertEqual(ids(read()), [4])
    }

    /// Chromium reports `AXShowMenu` on nearly every node: for groups and text only `AXPress` counts.
    func testShowMenuAloneDoesNotMakeAGroupOrTextAnElement() {
        window([2, 3, 4, 5, 6])
        ax.add(2, "AXGroup", CGRect(x: 110, y: 110, width: 50, height: 20), actions: ["AXShowMenu"])
        ax.add(3, "AXStaticText", CGRect(x: 170, y: 110, width: 50, height: 20), actions: ["AXShowMenu"]) { $0.value = "text" }
        ax.add(4, "AXGroup", CGRect(x: 230, y: 110, width: 50, height: 20), actions: ["AXPress", "AXShowMenu"])
        ax.add(5, "AXDateField", CGRect(x: 290, y: 110, width: 50, height: 20)) { $0.focusSettable = true }
        ax.add(6, "AXStaticText", CGRect(x: 350, y: 110, width: 50, height: 20), actions: ["AXPress"]) { $0.value = "会话" }
        let result = read()
        XCTAssertEqual(ids(result), [4, 5, 6])
        XCTAssertEqual(result.found.last?.label, "会话", "pressable static text (WeChat's chat list) is named by itself")
    }

    func testAGroupAroundAButtonOfTheSameSizeIsOneStop() {
        window([2, 4])
        ax.add(2, "AXGroup", CGRect(x: 110, y: 110, width: 100, height: 30), children: [3], actions: ["AXPress"])
        ax.add(3, "AXButton", CGRect(x: 112, y: 111, width: 96, height: 28), title: "Send", actions: ["AXPress"])
        ax.add(4, "AXGroup", CGRect(x: 300, y: 110, width: 300, height: 200), children: [5], actions: ["AXPress"])
        ax.add(5, "AXButton", CGRect(x: 310, y: 120, width: 40, height: 20), title: "Small", actions: ["AXPress"])
        let found = read().found
        XCTAssertEqual(found.map(\.node), [3, 4, 5])
        XCTAssertEqual(found[0].kind, .button)
        XCTAssertEqual(found[0].label, "Send")
    }

    func testDisabledControlsAreSkipped() {
        window([2, 3])
        button(2, 120, 120, "on")
        ax.add(3, "AXButton", CGRect(x: 200, y: 120, width: 60, height: 24), actions: ["AXPress"]) { $0.enabled = false }
        XCTAssertEqual(ids(read()), [2])
    }

    func testFieldsCanBeFocusedAndSlidersStepped() {
        window([2, 3])
        ax.add(2, "AXTextArea", CGRect(x: 110, y: 110, width: 300, height: 80))
        ax.add(3, "AXSlider", CGRect(x: 110, y: 300, width: 300, height: 20), actions: ["AXIncrement", "AXDecrement"])
        let found = read().found
        XCTAssertEqual(found[0].kind, .input)
        XCTAssertEqual(found[0].actions, [.focus, .press])
        XCTAssertEqual(found[1].actions, [.increment, .decrement])
    }

    func testWebKindsGiveTheirActions() {
        XCTAssertEqual(PickElement.webActions(kind: "input"), [.focus, .press])
        XCTAssertEqual(PickElement.webActions(kind: "link"), [.press])
        XCTAssertEqual(PickElement.webActions(kind: "whatever"), [.press])
    }

    func testSliversAndFullWindowUnnamedOtherAreFiltered() {
        window([2, 3, 4])
        ax.add(2, "AXButton", CGRect(x: 110, y: 110, width: 4, height: 24), title: "Sliver", actions: ["AXPress"])
        ax.add(3, "AXGroup", CGRect(x: 100, y: 100, width: 800, height: 600), actions: ["AXPress"])
        button(4, 200, 200, "Real")
        XCTAssertEqual(ids(read()), [4])
    }

    func testNestedSwiftUISettingsRowBubblesStaticTextAndExtractsState() {
        // Simulates macOS System Settings Wi-Fi Details sidebar: AXRow -> AXCell -> AXGroup -> AXStaticText("Proxies")
        window([2, 20, 30, 40])
        ax.add(2, "AXRow", CGRect(x: 110, y: 120, width: 180, height: 32), children: [3]) { $0.selected = true }
        ax.add(3, "AXCell", CGRect(x: 110, y: 120, width: 180, height: 32), children: [4])
        ax.add(4, "AXGroup", CGRect(x: 110, y: 120, width: 180, height: 32), children: [5])
        ax.add(5, "AXStaticText", CGRect(x: 120, y: 126, width: 100, height: 18)) { $0.value = "Proxies" }

        // Toggle switch with numeric AXValue = 1 -> "checked", help fallback label
        ax.add(20, "AXCheckBox", CGRect(x: 320, y: 120, width: 40, height: 24), actions: ["AXPress"]) {
            $0.help = "Auto Proxy Discovery"
            $0.numericValue = 1
        }
        // Long text field -> truncated valuePreview, complete fullValue
        let longDomains = "*.zhihu.com, *.zhimg.com, *.jd.com, *.aliyun.com, *.mxhichina.com"
        ax.add(30, "AXTextField", CGRect(x: 320, y: 180, width: 300, height: 28)) {
            $0.placeholder = "Bypass proxy settings"
            $0.value = longDomains
        }
        // Secure field -> masked in both valuePreview and fullValue
        ax.add(40, "AXTextField", CGRect(x: 320, y: 230, width: 300, height: 28)) {
            $0.subrole = "AXSecureTextField"
            $0.title = "Proxy Password"
            $0.value = "top-secret-123"
        }

        let found = read().found
        let row = try? XCTUnwrap(found.first(where: { $0.node == 2 }))
        XCTAssertEqual(row?.label, "Proxies")
        XCTAssertEqual(row?.state, "selected")

        let toggle = try? XCTUnwrap(found.first(where: { $0.node == 20 }))
        XCTAssertEqual(toggle?.label, "Auto Proxy Discovery")
        XCTAssertEqual(toggle?.state, "checked")

        let field = try? XCTUnwrap(found.first(where: { $0.node == 30 }))
        XCTAssertEqual(field?.label, "Bypass proxy settings")
        XCTAssertEqual(field?.fullValue, longDomains)
        XCTAssertNotEqual(field?.valuePreview, longDomains)

        let secret = try? XCTUnwrap(found.first(where: { $0.node == 40 }))
        XCTAssertEqual(secret?.valuePreview, "••••")
        XCTAssertEqual(secret?.fullValue, "••••")
    }

    func testReadTextPrioritizesPopoverPanelMasksSecretsAndNonInputPreservesFullValue() {
        // Window with main heading, a long non-input row, an open popover checklist, and a password field
        window([2, 3, 10, 40])
        ax.add(2, "AXHeading", CGRect(x: 110, y: 110, width: 300, height: 28), title: "Weekly shop · Tasks")
        let longTitle = String(repeating: "Shopping list summary item ", count: 5).trimmingCharacters(in: .whitespaces)
        ax.add(3, "AXRow", CGRect(x: 110, y: 150, width: 400, height: 32), title: longTitle, actions: ["AXPress"])
        ax.add(10, "AXPopover", CGRect(x: 400, y: 120, width: 320, height: 360), children: [11, 12, 13])
        ax.add(11, "AXHeading", CGRect(x: 410, y: 130, width: 200, height: 24), title: "购物清单 (2)")
        ax.add(12, "AXStaticText", CGRect(x: 410, y: 164, width: 260, height: 20)) { $0.value = "1. 买牛奶和面包 未完成" }
        ax.add(13, "AXCheckBox", CGRect(x: 410, y: 192, width: 260, height: 24)) {
            $0.title = "2. 预约周末配送"
            $0.numericValue = 1
        }
        ax.add(40, "AXTextField", CGRect(x: 110, y: 300, width: 260, height: 28)) {
            $0.subrole = "AXSecureTextField"
            $0.title = "Secret Token"
            $0.value = "ghp_very_secret_value"
        }

        // Non-input element preserves unclipped fullValue when longer than 80-char label clip
        let found = read().found
        let row = try? XCTUnwrap(found.first(where: { $0.node == 3 }))
        XCTAssertEqual(row?.fullValue, longTitle)

        // readText puts popover panel lines first (inPanel == true), masks passwords, and does not duplicate panel lines
        let (lines, panelLines) = AXReader(transport: ax).readText(root: 1, screens: [screen])
        XCTAssertEqual(panelLines, 3)
        XCTAssertEqual(lines.prefix(3).map(\.inPanel), [true, true, true])
        XCTAssertEqual(lines.prefix(3).map(\.text), [
            "购物清单 (2)",
            "1. 买牛奶和面包 未完成",
            "2. 预约周末配送 [checked]",
        ])
        let joined = lines.map(\.text).joined(separator: "\n")
        XCTAssertTrue(joined.contains("Weekly shop · Tasks"), joined)
        XCTAssertTrue(joined.contains("Secret Token = ••••"), joined)
        XCTAssertFalse(joined.contains("ghp_very_secret_value"), joined)
        XCTAssertEqual(lines.filter { $0.text == "1. 买牛奶和面包 未完成" }.count, 1)
    }

    func testSettingsRowsPairAdjacentTitleWithDropdownsAndDetectWindowChromeOnly() {
        // 1. Window with ONLY macOS window-frame buttons (close, zoom, minimize) marks `contentPending == true`
        window([90, 91, 92])
        ax.add(90, "AXButton", CGRect(x: 112, y: 108, width: 14, height: 14), actions: ["AXPress"]) { $0.subrole = "AXCloseButton" }
        ax.add(91, "AXButton", CGRect(x: 132, y: 108, width: 14, height: 14), actions: ["AXPress"]) {
            $0.subrole = "AXFullScreenButton"
            $0.help = "this button also has an action to zoom the window"
        }
        ax.add(92, "AXButton", CGRect(x: 152, y: 108, width: 14, height: 14), actions: ["AXPress"]) { $0.subrole = "AXMinimizeButton" }
        let chromeOnly = read()
        XCTAssertEqual(chromeOnly.found.count, 3)
        XCTAssertTrue(chromeOnly.contentPending, "window with only macOS titlebar buttons must report contentPending")

        // 2. Codex-style Settings rows: two adjacent `select` dropdowns ("Default browser" and "ChatGPT") paired with their row titles,
        //    plus a sidebar profile button with explicit `AXDescription` ("Open profile menu") that keeps its own label and only offers `.press`.
        window([90, 10, 20, 30, 40])
        // Sidebar profile button (even if Chromium advertises AXShowMenu on every node, actions only list `.press`)
        ax.add(10, "AXPopUpButton", CGRect(x: 120, y: 640, width: 140, height: 32), actions: ["AXShowMenu"]) {
            $0.description = "Open profile menu"
        }
        // Settings row 1: AXGroup -> [AXGroup(StaticText title + subtitle), AXPopUpButton(value: "Default browser")]
        ax.add(20, "AXGroup", CGRect(x: 320, y: 200, width: 520, height: 56), children: [21, 24])
        ax.add(21, "AXGroup", CGRect(x: 320, y: 204, width: 340, height: 48), children: [22, 23])
        ax.add(22, "AXStaticText", CGRect(x: 320, y: 206, width: 280, height: 20)) { $0.value = "Web URL and link open destination" }
        ax.add(23, "AXStaticText", CGRect(x: 320, y: 228, width: 300, height: 18)) { $0.value = "Choose where links open" }
        ax.add(24, "AXPopUpButton", CGRect(x: 700, y: 212, width: 140, height: 32), actions: ["AXPress", "AXShowMenu"]) {
            $0.value = "Default browser"
        }
        // Settings row 2: Radix/React custom select where current value is exposed via `title` ("ChatGPT") with no `description`
        ax.add(30, "AXGroup", CGRect(x: 320, y: 268, width: 520, height: 56), children: [31, 32])
        ax.add(31, "AXStaticText", CGRect(x: 320, y: 282, width: 280, height: 20)) { $0.value = "Local file and path open destination" }
        ax.add(32, "AXPopUpButton", CGRect(x: 700, y: 278, width: 140, height: 32), title: "ChatGPT", actions: ["AXPress", "AXShowMenu"])

        // Settings control 3: AppKit `AXTitleUIElement` link
        ax.add(41, "AXStaticText", CGRect(x: 320, y: 340, width: 180, height: 20)) { $0.value = "Theme" }
        ax.add(40, "AXPopUpButton", CGRect(x: 700, y: 336, width: 140, height: 32), actions: ["AXPress"]) {
            $0.value = "System"
            $0.links["AXTitleUIElement"] = 41
        }

        let populated = read()
        XCTAssertFalse(populated.contentPending)

        let profileBtn = populated.found.first(where: { $0.node == 10 })
        XCTAssertEqual(profileBtn?.label, "Open profile menu")
        XCTAssertEqual(profileBtn?.actions, [.press], "Chromium AXShowMenu must not add a misleading .menu action")

        let webDest = populated.found.first(where: { $0.node == 24 })
        XCTAssertEqual(webDest?.label, "Web URL and link open destination")
        XCTAssertEqual(webDest?.valuePreview, "Default browser")
        XCTAssertEqual(webDest?.actions, [.press])

        let localDest = populated.found.first(where: { $0.node == 32 })
        XCTAssertEqual(localDest?.label, "Local file and path open destination")
        XCTAssertEqual(localDest?.valuePreview, "ChatGPT")

        let themeSelect = populated.found.first(where: { $0.node == 40 })
        XCTAssertEqual(themeSelect?.label, "Theme")
        XCTAssertEqual(themeSelect?.valuePreview, "System")
    }
}
