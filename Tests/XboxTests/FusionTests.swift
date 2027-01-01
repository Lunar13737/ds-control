import PAL
import XboxCore
import XCTest

/// Script all time explicitly. The same input is replayed on independent
/// instances to catch wall-clock dependencies and nondeterministic dispatch.
private final class Trace {
    let engine = FusionEngine()
    var c = FusionContext()
    var log = [Intent]()
    private let replay = FusionEngine()
    private var last = -1

    @discardableResult
    func send(_ ms: Int, _ buttons: Set<String> = [], lx: Double = 0, ly: Double = 0,
              rx: Double = 0, ry: Double = 0, lt: Double = 0, rt: Double = 0,
              file: StaticString = #filePath, line: UInt = #line) -> [Intent] {
        precondition(last <= ms)
        last = ms
        let sample = ControllerSample(buttons: buttons, lx: lx, ly: ly, rx: rx, ry: ry, lt: lt, rt: rt)
        let now = Double(ms) / 1000
        let effects = engine.step(sample, now: now, context: c)
        XCTAssertEqual(effects, replay.step(sample, now: now, context: c), file: file, line: line)
        log += effects
        return effects
    }

    func count(_ intent: Intent) -> Int { log.filter { $0 == intent }.count }
}

final class FusionTests: XCTestCase {
    func testT5FixedOneSecondGainAndCurve() {
        for (lt, rt, expected) in [(0.0, 0.0, 1600.0), (1, 0, 320), (0, 1, 4000)] {
            for (x, fraction) in [(1.0, 1.0), (0.55, 0.25)] {
                let t = Trace()
                t.send(0)
                for step in 1...100 { t.send(step * 10, lx: x, lt: lt, rt: rt) }
                let sum = t.log.reduce(0.0) { sum, intent in
                    guard case let .move(dx, dy) = intent else { XCTFail("unexpected \(intent)"); return sum }
                    XCTAssertEqual(dy, 0, accuracy: 0.0001)
                    return sum + dx
                }
                XCTAssertEqual(sum, expected * fraction, accuracy: 0.01)
            }
        }
    }

    func testT5RadialDriftScrollDragAndClick() {
        let t = Trace()
        t.send(0)
        for i in 1...10 { t.send(i * 10, lx: 0.06, ly: -0.079, rx: 0.08, ry: 0.08) }
        XCTAssertTrue(t.log.isEmpty)
        let scroll = t.send(110, rx: 0.6, ry: 0.8)
        guard scroll.count == 1, case let .scroll(x, y) = scroll[0] else {
            return XCTFail("scroll should not move pointer")
        }
        XCTAssertEqual(abs(x), 8.4, accuracy: 0.01)
        XCTAssertEqual(abs(y), 11.2, accuracy: 0.01)
        t.send(120, ["a"])
        t.send(130, ["a"], lx: 1)
        t.send(140)
        t.send(150, ["b"])
        t.send(160)
        XCTAssertEqual(t.count(.down("mouseLeft")), 1)
        XCTAssertEqual(t.count(.up("mouseLeft")), 1)
        XCTAssertEqual(t.count(.tap("mouseRight")), 1)
        XCTAssertTrue(t.log.contains { if case .move = $0 { return true }; return false })
    }

    func testT7FocusAndStopDuringDrag() {
        for stop in [true, false] {
            let t = Trace()
            t.send(0, ["a"])
            if !stop { t.c.generation += 1 }
            let release = t.send(20, stop ? ["a", "view", "menu"] : ["a"])
            XCTAssertEqual(release.first == .stop, stop)
            t.send(30, ["a"])
            t.send(100)
            XCTAssertEqual(t.count(.down("mouseLeft")), 1)
            XCTAssertEqual(t.count(.up("mouseLeft")), 1)
            t.send(110, ["a"])
            XCTAssertEqual(t.count(.down("mouseLeft")), 2)
        }
    }

    func testT8LeftHandSingleClickScrollOrDrag() {
        let click = Trace()
        click.send(0, ["lb"])
        XCTAssertEqual(click.send(249), [.tap("mouseLeft")])
        let scroll = Trace()
        scroll.send(0, ["lb"], lx: 1)
        scroll.send(20, ["lb"])
        scroll.send(40, ["lb"], ly: 1)
        scroll.send(60)
        XCTAssertTrue(scroll.log.contains { if case .scroll = $0 { return true }; return false })
        XCTAssertFalse(scroll.log.contains(.tap("mouseLeft")))
        let drag = Trace()
        drag.send(0, ["lb"])
        drag.send(10, ["lb", "l3"])
        drag.send(20, ["lb"], lx: 1)
        drag.send(40)
        XCTAssertEqual(drag.log.first, .down("mouseLeft"))
        XCTAssertEqual(drag.log.last, .up("mouseLeft"))
        XCTAssertFalse(drag.log.contains(.tap("mouseLeft")))
        XCTAssertFalse(drag.log.contains(.tap("mouseMiddle")))
    }

    func testT8ShoulderWindowAndConsumedReleases() {
        for ms in [99, 100, 101] {
            for first in ["lb", "rb"] {
                let t = Trace()
                t.send(0, [first])
                t.send(ms, ["lb", "rb"])
                t.send(ms + 20)
                t.send(900)
                XCTAssertEqual(t.log, ms <= 100 ? [.action("aidaToggle")] : [])
            }
        }
    }

    func testT8TapWindowsMediaAndBrowserGuards() {
        let t = Trace()
        t.send(0, ["rb"])
        t.send(20)
        t.send(270, ["rb"])
        t.send(290)
        t.send(800)
        XCTAssertEqual(t.log, [.action("memoToggle")])

        let media = Trace()
        media.send(0, ["lb"])
        media.send(10, ["lb"], lt: 0.501)
        media.send(20)
        media.send(30, ["a"])
        media.send(40)
        XCTAssertEqual(media.count(.action("mediaPlay")), 1)
        XCTAssertFalse(media.log.contains(.down("mouseLeft")))
        XCTAssertFalse(media.log.contains(.tap("mouseLeft")))
        for browser in [true, false] {
            let tab = Trace()
            tab.c.browser = browser
            tab.send(0, ["lb"])
            tab.send(10, ["lb", "b"])
            tab.send(20)
            XCTAssertEqual(tab.count(.tap("cmd+w")), browser ? 1 : 0)
            XCTAssertFalse(tab.log.contains(.tap("mouseRight")))
        }
    }

    func testT9ReachIsModalAndEmergencyCancels() {
        let t = Trace()
        t.send(0, ["lb"])
        t.send(10, ["lb", "up"])
        t.send(20)
        t.send(30, ["right"])
        t.send(40)
        t.send(50, ["a"])
        XCTAssertEqual(t.count(.action("reachOpen")), 1)
        XCTAssertEqual(t.count(.action("reachRight")), 1)
        XCTAssertEqual(t.count(.action("reachActivate")), 1)
        XCTAssertFalse(t.log.contains(.down("mouseLeft")))
        let abandon = Trace()
        abandon.send(0, ["lb"])
        abandon.send(10, ["lb", "up"])
        abandon.send(20)
        XCTAssertEqual(abandon.send(30, ["view", "menu"]).first, .stop)
        XCTAssertEqual(abandon.count(.action("reachClose")), 1)
        XCTAssertFalse(abandon.log.contains(.action("reachActivate")))
    }

    func testT9WheelDoesNotCommitPreheldOrReleaseFrameSelection() {
        for deflection in [0.0, 1.0] {
            let t = Trace()
            t.send(0)
            t.send(30, ly: deflection, lt: 1, rt: 1)
            t.send(60, ly: deflection, lt: 1, rt: 1)
            t.send(90, ly: 1, lt: 0, rt: 0)
            XCTAssertEqual(t.count(.action("wheelExecute")), 0)
        }
    }

    func testT9WheelRequiresBothLowAndOneValidSelection() {
        for cancel in [true, false] {
            let t = Trace()
            t.c.wheelEnabled = true
            t.send(0)
            t.send(10, lt: 0.919, rt: 1)
            XCTAssertFalse(t.log.contains(.action("wheelOpen")))
            t.send(20, lt: 0.92, rt: 0.92)
            t.send(30, ly: 0.499, lt: 1, rt: 1)
            XCTAssertFalse(t.log.contains(.action("wheel0")))
            t.send(40, ly: 0.50, lt: 1, rt: 1)
            XCTAssertEqual(t.count(.action("wheel0")), 1)
            if cancel { t.send(50, ly: 0.30, lt: 1, rt: 1) }
            t.send(60, ly: cancel ? 0 : 1, lt: 0.499, rt: 1)
            t.send(70, lt: 1, rt: 1)
            XCTAssertEqual(t.count(.action("wheelExecute")), cancel ? 0 : 1)
            XCTAssertEqual(t.count(.action("wheelOpen")), 1)
            t.send(80, lt: 0.199, rt: 0.199)
            t.send(100, lt: 1, rt: 1)
            XCTAssertEqual(t.count(.action("wheelOpen")), 2)
            t.c.generation += 1
            t.send(110, lx: 1, lt: 1, rt: 1)
            t.send(120)
            XCTAssertEqual(t.count(.action("wheelExecute")), cancel ? 0 : 1)
        }
    }

    func testT10ModalKeyboardAndLock() {
        let keyboard = Trace()
        keyboard.send(0, ["l3", "r3"])
        keyboard.send(399, ["l3", "r3"])
        XCTAssertTrue(keyboard.log.isEmpty)
        keyboard.send(400, ["l3", "r3"])
        keyboard.send(410)
        keyboard.send(420, ["view"])
        keyboard.send(440)
        keyboard.send(450, ["a"])
        keyboard.send(470)
        XCTAssertEqual(keyboard.log, [.action("keyboardOpen"), .action("keyboardType")])
        let lock = Trace()
        lock.send(0, ["r3"])
        lock.send(10, ["r3"], rt: 0.92)
        lock.send(30, ["r3"], rt: 0.92)
        lock.send(50)
        lock.send(60, ["a"])
        lock.send(70)
        lock.send(80, ["r3"])
        lock.send(90, ["r3"], rt: 0.92)
        lock.send(100)
        XCTAssertEqual(lock.log, [.hud("locked"), .hud("unlocked")])
        lock.send(110, ["l3"])
        lock.send(120, ["l3"], lt: 1)
        lock.send(130)
        XCTAssertTrue(lock.engine.sticksLocked)
        XCTAssertTrue(lock.send(140, lx: 1, ry: 1).isEmpty)
    }
}

extension FusionTests {
    func testT13HoldAndDoubleBoundariesAndEmergency() {
        let t = Trace()
        t.send(0, ["view"])
        t.send(349, ["view"])
        XCTAssertTrue(t.log.isEmpty)
        t.send(350, ["view"])
        t.c.voice = true
        t.send(500)
        XCTAssertEqual(t.log, [.action("dictationStart"), .action("dictationStop")])
        for gap in [249, 250, 251] {
            let latch = Trace()
            latch.send(0, ["view"])
            latch.send(20)
            latch.send(20 + gap, ["view"])
            latch.send(40 + gap)
            if gap > 250 {
                XCTAssertTrue(latch.log.isEmpty)
                continue
            }
            latch.c.voice = true
            latch.send(700, ["view"])
            latch.c.voice = false
            latch.send(1100, ["view"])
            latch.send(1200)
            XCTAssertEqual(latch.log, [.action("dictationStart"), .action("dictationStop")])
        }
        let interrupted = Trace()
        interrupted.send(0, ["view"])
        interrupted.send(400, ["view"])
        interrupted.send(800, ["view", "menu"])
        interrupted.send(820)
        XCTAssertEqual(interrupted.log, [.action("dictationStart"), .stop, .action("dictationStop")])
    }

    func testT14ReviewSuppressesDesktopActions() {
        let t = Trace()
        t.c.review = true
        t.send(0)
        t.send(50, ["y"])
        XCTAssertEqual(t.log, [.action("memoSave")])
        let cancel = Trace()
        cancel.c.review = true
        cancel.send(0)
        cancel.send(50, ["b"])
        cancel.send(70)
        XCTAssertEqual(cancel.log, [.hud("memoDiscard")])
        cancel.send(200, ["b"])
        XCTAssertEqual(cancel.log.last, .action("memoDiscard"))
    }

    private func armReturn() -> Trace {
        let t = Trace()
        t.send(0, ["lb"])
        t.send(10, ["lb", "down"])
        t.send(20, ["lb"])
        XCTAssertEqual(t.log, [.hud("returnReady")])
        t.c.visible = true
        return t
    }

    func testT15BothVisibleStagesAreRequiredAndCommitOnce() {
        for band in [0.5, 0.65, 0.85] {
            let t = armReturn()
            t.send(100, ["lb"], rt: band)
            t.send(279, ["lb"], rt: band)
            XCTAssertEqual(t.log.last, .hud("returnReady"))
            t.send(280, ["lb"], rt: band)
            XCTAssertEqual(t.log.last, .hud("returnConfirm"))
            t.send(290, ["lb"], rt: 0.919)
            t.send(300, ["lb"], rt: 0.92)
            t.send(399, ["lb"], rt: 0.92)
            XCTAssertEqual(t.count(.tap("return")), 0)
            t.send(400, ["lb"], rt: 0.92)
            t.send(600, ["lb"], rt: 1)
            t.send(620)
            XCTAssertEqual(t.log, [.hud("returnReady"), .hud("returnConfirm"), .tap("return"), .hud("returnClear")])
        }
    }

    func testT15EveryInterruptedTraceYieldsZeroReturn() {
        for failure in ["skip", "lostHUD", "focus", "release", "timeout", "extra", "retreat", "stop", "tooFast"] {
            let t = armReturn()
            t.send(100, ["lb"], rt: failure == "skip" ? 0.92 : 0.65)
            t.send(279, ["lb"], rt: failure == "tooFast" ? 0.95 : 0.65)
            t.send(280, ["lb"], rt: 0.65)
            if failure == "lostHUD" { t.c.visible = false }
            if failure == "focus" { t.c.generation += 1 }
            let ms = failure == "timeout" ? 5020 : 300
            let buttons: Set<String>
            switch failure {
            case "extra": buttons = ["lb", "x"]
            case "release": buttons = []
            case "stop": buttons = ["lb", "menu", "view"]
            default: buttons = ["lb"]
            }
            t.send(ms, buttons, rt: failure == "retreat" ? 0.599 : 0.95)
            t.send(ms + 100, ["lb"], rt: 0.95)
            t.send(ms + 250, ["lb"], rt: 0.95)
            t.send(ms + 300)
            XCTAssertFalse(t.log.contains(.tap("return")), "\(failure) \(t.log)")
            XCTAssertTrue(t.log.contains(.hud("returnClear")), failure)
        }
    }
}

extension FusionTests {
    func testT5BackspaceRepeatMenuAndHome() {
        let t = Trace()
        for ms in [0, 399, 400, 449, 450] {
            let events = t.send(ms, ["y"])
            XCTAssertEqual(events, [0, 400, 450].contains(ms) ? [.tap("backspace")] : [])
        }
        t.send(451)
        t.send(600, ["menu"])
        t.send(700, ["menu", "y"])
        t.send(1100, ["menu"])
        t.send(1200)
        XCTAssertEqual(t.log.suffix(2), [.tap("backspace"), .action("home")])
        let menu = Trace()
        menu.send(0, ["menu"])
        menu.send(399, ["menu"])
        XCTAssertTrue(menu.log.isEmpty)
        menu.send(400, ["menu"])
        menu.send(401)
        XCTAssertEqual(menu.log, [.tap("escape")])
    }

    func testT8EditLayerAndExpiredSingles() {
        for (key, chord) in [
            "a": "cmd+v", "b": "cmd+x", "x": "cmd+c", "y": "cmd+a", "up": "ctrl+c",
            "left": "cmd+z", "right": "cmd+shift+z", "menu": "cmd+s", "r3": "/"
        ] {
            let t = Trace()
            t.send(0, ["rb"])
            t.send(15, ["rb", key])
            t.send(40)
            t.send(800)
            XCTAssertEqual(t.log, [.tap(chord)])
        }
        let one = Trace()
        one.send(0, ["rb"])
        one.send(10)
        one.send(260)
        XCTAssertTrue(one.log.isEmpty)
        one.send(261)
        XCTAssertEqual(one.log, [.tap("cmd+tab")])
        let media = Trace()
        media.send(0, ["lb"])
        media.send(50, ["lb"], lt: 1)
        media.send(100)
        media.send(2101)
        XCTAssertEqual(media.log, [.hud("media"), .hud("mediaClear")])
    }

    func testT8SwitcherCancellationReleasesOwnedCommand() {
        for cause in ["focus", "emergency", "b"] {
            let t = Trace()
            t.send(0, ["rb"])
            t.send(249, ["rb"], lx: 1)
            XCTAssertTrue(t.log.isEmpty)
            t.send(250, ["rb"], lx: 1)
            if cause == "focus" { t.c.generation += 1 }
            t.send(260, cause == "emergency" ? ["view", "menu"] : ["rb", "b"])
            t.send(270)
            t.send(600)
            XCTAssertEqual(t.count(.down("cmd")), 1)
            XCTAssertEqual(t.count(.up("cmd")), 1)
            XCTAssertEqual(t.count(.tap("escape")), 1)
            XCTAssertFalse(t.log.contains(.tap("cmd+x")))
        }
    }

    func testT9FolderDwellAndClickModeTimeout() {
        let t = Trace()
        t.c.wheelFolders = [0]
        t.send(0)
        t.send(10, lt: 1, rt: 1)
        for ms in [20, 319] { t.send(ms, ly: 1, lt: 1, rt: 1) }
        XCTAssertFalse(t.log.contains(.action("wheelEnter")))
        t.send(320, ly: 1, lt: 1, rt: 1)
        XCTAssertEqual(t.count(.action("wheelEnter")), 1)
        t.send(330, lt: 1, rt: 1)
        t.send(529, lt: 1, rt: 1)
        XCTAssertFalse(t.log.contains(.action("wheelBack")))
        t.send(530, lt: 1, rt: 1)
        XCTAssertEqual(t.count(.action("wheelBack")), 1)
        t.send(540)
        XCTAssertFalse(t.log.contains(.action("wheelExecute")))

        let click = Trace()
        click.c.wheelClick = true
        click.send(0, lt: 1, rt: 1)
        click.send(20, ly: 1)
        click.send(9999, ly: 1)
        XCTAssertEqual(click.engine.mode, "wheel")
        click.send(10000, ["a"], ly: 1)
        XCTAssertEqual(click.log.last, .action("wheelClose"))
        XCTAssertFalse(click.log.contains(.action("wheelExecute")))
    }

    func testT18AssistantControlsRouteBeforeDesktop() {
        let t = Trace()
        t.send(0, ["lb", "rb"])
        t.send(10)
        t.send(20, ["a"])
        t.c.busy = true
        t.send(30)
        t.send(40, ["b"])
        t.send(50)
        t.send(60, ["lb", "rb"])
        XCTAssertEqual(t.log, [.action("aidaToggle"), .action("aidaSend"), .action("aidaStop"), .action("aidaHide")])

        let choose = Trace()
        choose.c.prompt = true
        choose.send(0, ["a"])
        choose.send(10)
        choose.send(20, ["right"])
        choose.send(30)
        choose.send(40, ["a"])
        choose.send(50, ["a"])
        XCTAssertEqual(choose.log, [.action("guideNext"), .action("approve")])
    }
}
