// AIDA on Windows: the shared chat (AidaFlow) with real processes and their output file, and, on the machine, with Codex.
import DSApp
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PickCore
import PlatformWindows
@testable import WindowsDesk
import WinSDK
import XCTest

final class WindowsAidaTests: XCTestCase {
    private final class Window: AidaSurface {
        var state: [String: Any] = [:]
        func show() {}
        func hide() -> Double? { nil }
        func move(x: Double, y: Double) -> Bool { false }
        func placed() {}
        func fold(_ folded: Bool) {}
        var keyboard: Bool { true }
        func call(_ function: String, _ argument: Any?) { if let argument = argument as? [String: Any] { state = argument } }
        var lines: [[String: Any]] { state["lines"] as? [[String: Any]] ?? [] }
    }
    private var folder: URL!, engine: WindowsEngineLoop!, window: Window!, clipboard: [String] = []
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aida-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        engine = WindowsEngineLoop(); AppEngine.loop = engine; AppEngine.clock = WindowsEngineClock(); window = Window()
        XCTAssertTrue(engine.start())
    }
    override func tearDown() { engine.stop(); try? FileManager.default.removeItem(at: folder) }

    private func onEngine<T>(_ work: @escaping () -> T) -> T {
        var value: T?
        let done = DispatchSemaphore(value: 0)
        engine.post { value = work(); done.signal() }
        done.wait()
        return value!
    }
    private func flow(_ usable: [String] = ["codex"], _ launch: @escaping (String, String?, String?) -> MemoTidyRunner.Launch?) -> AidaFlow {
        onEngine { [self] in
            let flow = AidaFlow(folder: folder, port: .init(
                agents: { usable }, launch: { _, text, front, thread, _ in launch(text, front, thread) }, start: { try WindowsTidy.start($0, directory: $1, log: $2, exit: $3) },
                front: { "Notepad" }, clipboard: { [unowned self] in clipboard.append($0) }, finished: { _ in }, shell: { "#ffffff" }, cue: { _ in }), surface: window, local: LocalStore())
            flow.receive(["type": "ready"]) { _, _ in }
            flow.toggle()
            return flow
        }
    }
    private func say(_ flow: AidaFlow, _ type: String, _ text: String = "") { onEngine { flow.receive(["type": type, "text": text]) { _, error in XCTAssertNil(error) } } }
    private func wait(_ seconds: Double = 10, _ done: @escaping () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !onEngine(done), Date() < end { Thread.sleep(forTimeInterval: 0.03) }
        XCTAssertTrue(onEngine(done))
    }

    func testATurnIsReadWhileItRunsAndStops() throws {
        let system = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows", output = folder.appendingPathComponent("said.jsonl")
        try Data(("{\"type\":\"thread.started\",\"thread_id\":\"T1\"}\r\n"
            + "{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\"好了\\n```sh\\ndir /s\\n```\"}}\r\n").utf8).write(to: output)
        var after = "", threads: [String?] = []
        let chat = flow { _, _, thread in
            threads.append(thread)
            return .init(executable: system + "\\System32\\cmd.exe", arguments: ["/d", "/c", "type said.jsonl" + after], environment: [:])
        }
        // The program runs in the folder of its log.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("aida"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: output, to: folder.appendingPathComponent("aida/said.jsonl"))
        say(chat, "send", "列出文件"); wait { !chat.busy }
        XCTAssertEqual(clipboard, ["dir /s"]); XCTAssertEqual(onEngine { self.window.lines.count }, 2)
        after = " & ping -n 30 127.0.0.1 >nul"
        say(chat, "send", "再来"); wait { (self.window.state["writing"] as? String)?.isEmpty == false }   // read while it still writes
        say(chat, "stop")
        XCTAssertEqual(onEngine { self.window.lines.last?["failed"] as? String }, "stopped"); XCTAssertEqual(threads, [nil, "T1"])
    }

    /// The window stands where it is put, a card no smaller than its least, and is there again after a way of its own. Never shown.
    func testTheWindowStandsWhereItIsPut() throws {
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), title = "aida-test-" + UUID().uuidString
        defer { desk.quit() }
        func settled() { let done = DispatchSemaphore(value: 0); desk.post { done.signal() }; done.wait() }
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        for clear in [true, false] {
            let window = WindowsPanelWindow(environment: environment, title: title, size: (396, 576), events: .init(message: { _ in }, resource: { _ in nil }, terminated: {}, closing: {}, moved: { _ in }),
                                            clear: clear ? .init(solid: [], handle: .zero) : nil, card: clear ? nil : .init(margin: 18, least: (320, 320)))
            defer { window.close(); settled() }
            func frame() throws -> CGRect { settled(); var at = RECT(); GetWindowRect(try XCTUnwrap(FindWindowW(nil, Array(title.utf16) + [0])), &at); return CGRect(x: Double(at.left), y: Double(at.top), width: Double(at.right - at.left), height: Double(at.bottom - at.top)) }
            let home = CGRect(x: 120, y: 90, width: 700, height: 600)   // Windows makes no window larger than the screen, and a CI machine has 1024 × 768
            window.put(home); XCTAssertEqual(try frame(), home); XCTAssertFalse(window.visible)
            guard clear else { continue }
            let over = DispatchSemaphore(value: 0)
            window.animate({ $0 < 0.05 ? (CGRect(x: 120, y: 300, width: 900, height: 200), 1) : nil }) { over.signal() }
            XCTAssertEqual(over.wait(timeout: .now() + 5), .success); XCTAssertEqual(try frame(), CGRect(x: 120, y: 300, width: 900, height: 200))
        }
    }

    /// The real window over the desktop for a few seconds, to be looked at (`DS_AIDA_WINDOW=1`): clear around the shell, then
    /// the way out.
    func testTheClearWindowLeaves() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_AIDA_WINDOW"] == "1", "DS_AIDA_WINDOW=1")
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { desk.quit() }
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        let (window, aida) = onEngine { [self] in
            let window = AidaPage(in: WindowsPageWindows(engine: engine, environment: environment, resources: AppResources(root: root.appendingPathComponent("ui/dist")),
                                                         screens: WindowsScreens(interface: desk, engine: engine)), local: LocalStore())
            let flow = AidaFlow(folder: folder, port: .init(agents: { [] }, launch: { _, _, _, _, _ in nil }, start: { _, _, _, _ in .init {} }, front: { nil }, clipboard: { _ in },
                                                            finished: { _ in }), surface: window, local: LocalStore())
            window.attach(flow)
            return (window, flow)
        }
        defer { withExtendedLifetime(window) {} }
        onEngine { aida.toggle() }
        print("AIDA_WINDOW shown"); Thread.sleep(forTimeInterval: 8)
        onEngine { window.fold(true) }
        print("AIDA_WINDOW strip"); Thread.sleep(forTimeInterval: 2)
        onEngine { window.fold(false) }
        print("AIDA_WINDOW back"); Thread.sleep(forTimeInterval: 2)
        onEngine { aida.toggle() }
        print("AIDA_WINDOW leaving"); Thread.sleep(forTimeInterval: 2)
    }
    /// Keeps the panel it makes, to ask its page.
    private final class Watched: PageWindows {
        let inner: any PageWindows
        var panel: (any PagePanel)?
        init(_ inner: any PageWindows) { self.inner = inner }
        func onFront(_ changed: @escaping () -> Void) -> Any { inner.onFront(changed) }
        var screens: any Screens { inner.screens }
        var working: Screen? { inner.working }
        var reduceMotion: Bool { inner.reduceMotion }
        var pointer: CGPoint? { inner.pointer }
        func overlay(_ page: String, size: CGSize, shadow: Bool, pressed: ((CGPoint) -> Void)?, loaded: @escaping () -> Void) -> any PageWindow { inner.overlay(page, size: size, shadow: shadow, pressed: pressed, loaded: loaded) }
        func group(_ page: String, part: String, _ events: PageGroupEvents) -> any PageGroup { inner.group(page, part: part, events) }
        func panel(_ spec: PagePanelSpec, _ events: PagePanelEvents) -> any PagePanel { let made = inner.panel(spec, events); panel = made; return made }
    }
    /// What is typed after AIDA is called lands in its box (`DS_FOCUS_WINDOW=1`, two and a half minutes): the first time, again, and
    /// when its page had been let go of.
    func testTheKeyboardIsInTheBoxEachTimeItOpens() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_FOCUS_WINDOW"] == "1", "DS_FOCUS_WINDOW=1")
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { desk.quit() }
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        let (windows, window, aida) = onEngine { [self] in
            let windows = Watched(WindowsPageWindows(engine: engine, environment: environment, resources: AppResources(root: root.appendingPathComponent("ui/dist")), screens: WindowsScreens(interface: desk, engine: engine)))
            let window = AidaPage(in: windows, local: LocalStore())
            let flow = AidaFlow(folder: folder, port: .init(agents: { [] }, launch: { _, _, _, _, _ in nil }, start: { _, _, _, _ in .init {} }, front: { nil }, clipboard: { _ in }, finished: { _ in }), surface: window, local: LocalStore())
            window.attach(flow)
            return (windows, window, flow)
        }
        defer { withExtendedLifetime(window) {} }
        for (name, rest) in [("first", 0.0), ("again", 1), ("let go of", PanelPage.rest + 2)] {
            Thread.sleep(forTimeInterval: rest)
            onEngine { aida.toggle() }
            Thread.sleep(forTimeInterval: 2.5)
            // Only into this window, whatever else is in front.
            guard onEngine({ window.keyboard }) else { XCTFail(name + ": not in front"); onEngine { aida.toggle() }; continue }
            for flags in [DWORD(KEYEVENTF_UNICODE), DWORD(KEYEVENTF_UNICODE | KEYEVENTF_KEYUP)] {
                var key = INPUT()
                key.type = DWORD(INPUT_KEYBOARD); key.ki.wScan = 0x5B57; key.ki.dwFlags = flags      // 字
                SendInput(1, &key, Int32(MemoryLayout<INPUT>.size))
            }
            Thread.sleep(forTimeInterval: 0.4)
            var answer = ""
            let said = DispatchSemaphore(value: 0)
            onEngine { windows.panel?.run("[document.hasFocus(), document.activeElement.tagName, window.__dsAida.draft()]") { answer = String(decoding: $0 ?? Data(), as: UTF8.self); said.signal() } }
            XCTAssertEqual(said.wait(timeout: .now() + 5), .success)
            print("FOCUS_WINDOW \(name) \(answer)")
            XCTAssertTrue(answer.hasPrefix("[true,\"TEXTAREA\",\"字"), name + " " + answer)
            onEngine { windows.panel?.run("window.__dsAida.restore('')", nil); aida.toggle() }
        }
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// The Agent's marks in their real windows, one after another (`DS_MARKS_WINDOW=1`), and how long each took to be seen.
    func testTheMarksInTheirWindows() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_MARKS_WINDOW"] == "1", "DS_MARKS_WINDOW=1")
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { desk.quit() }
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        let screens = onEngine { [self] in WindowsScreens(interface: desk, engine: engine) }
        let windows = onEngine { [self] in WindowsPageWindows(engine: engine, environment: environment, resources: AppResources(root: root.appendingPathComponent("ui/dist")), screens: screens) }
        let marks = onEngine { MarksPage(in: windows) }
        let blue = PickColor("#4b6bfb"), screen = onEngine { screens.primary! }, unit = screen.unitsPerPoint
        func at(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: screen.frame.minX + x * unit, y: screen.frame.minY + y * unit, width: w * unit, height: h * unit) }
        func timed(_ name: String, _ work: @escaping () -> Void) {
            let seen = DispatchSemaphore(value: 0)
            var ok = false
            let from = Date()
            onEngine { work(); marks.settled { ok = $0; seen.signal() } }
            seen.wait()
            print("MARKS \(name) \(ok) \(Int(Date().timeIntervalSince(from) * 1000)) ms")
            XCTAssertTrue(ok, name)
        }
        let boxes = (0..<40).map { at(200 + Double($0 % 8) * 120, 150 + Double($0 / 8) * 70, 90, 30) }
        timed("first") { marks.setDots(boxes, hidden: 10, color: blue); marks.placeRing(boxes[10], color: blue); marks.setVisible(true) }
        for index in 11..<31 { timed("jump") { marks.setDot(index - 1, hidden: false); marks.setDot(index, hidden: true); marks.placeRing(boxes[index], color: blue) } }
        timed("all") {
            marks.setBar(PickBar(title: "替你点", hints: [.init(role: .confirm, word: "点它"), .init(role: .back, word: "不点")], label: "保存", labelTitle: "目标", anchor: at(150, 100, 1000, 600)))
            marks.setBubble(PickBubble(title: "填入文字", text: "把会议改到下午三点，顺便问一下材料准备好了没有。", target: PickRect(boxes[30]), payloadLabel: "要填的内容", payload: "明天的会改到下午三点", pulse: true), color: blue)
            marks.setBanner(PickBanner(text: "Agent 想要介入", anchor: at(150, 40, 1000, 600))); marks.setPulse(true, color: blue)
            marks.setCandidates([at(200, 520, 200, 60)], color: blue); marks.setArrow(PickArrow(from: at(450, 550, 0, 0).origin, to: at(800, 620, 0, 0).origin), color: blue)
        }
        var header = PickPresenceHeader.current(why: "把明天的会改到下午三点", steps: [.init(.done, "打开日历")])
        timed("edge") { marks.showEdge(header, level: .working, color: "#4b6bfb") }
        Thread.sleep(forTimeInterval: 1)
        header.steps += [.init(.done, "滚动列表", count: 3), .init(.doing, "点「保存」这个按钮，它的名字特别长，长到两行也放不下的时候要从中间截断，最后面仍然看得见")]
        timed("strip grows") { marks.showEdge(header, level: .acting, color: "#4b6bfb") }
        Thread.sleep(forTimeInterval: Double(ProcessInfo.processInfo.environment["DS_MARKS_SECONDS"] ?? "") ?? 3)
        onEngine { marks.setVisible(false); marks.showEdge(nil, level: .idle, color: "") }
        Thread.sleep(forTimeInterval: 1)
        timed("again") { marks.setVisible(true) }
        // Outside every screen nobody sees it: refused.
        var outside: Bool?
        let answered = DispatchSemaphore(value: 0)
        onEngine { marks.placeRing(at(-9000, -9000, 90, 30), color: blue); marks.settled { outside = $0; answered.signal() } }
        answered.wait(); XCTAssertEqual(outside, false); print("MARKS outside \(outside!)")
        onEngine { marks.setVisible(false) }
        // As after a rest: the browser runs, the pages are new.
        let anew = onEngine { MarksPage(in: windows) }, seen = DispatchSemaphore(value: 0), from = Date()
        onEngine { anew.placeRing(boxes[3], color: blue); anew.setVisible(true); anew.settled { _ in seen.signal() } }
        seen.wait(); print("MARKS anew \(Int(Date().timeIntervalSince(from) * 1000)) ms")
        onEngine { anew.setVisible(false) }
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// The wheel in its real window in the middle of the screen for a few seconds (`DS_WHEEL_WINDOW=1`); the page says what it drew.
    func testTheWheelOpensInItsWindow() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_WHEEL_WINDOW"] == "1", "DS_WHEEL_WINDOW=1")
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { desk.quit() }
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        let loaded = DispatchSemaphore(value: 0), said = DispatchSemaphore(value: 0)
        let windows = onEngine { [self] in
            WindowsPageWindows(engine: engine, environment: environment, resources: AppResources(root: root.appendingPathComponent("ui/dist")), screens: WindowsScreens(interface: desk, engine: engine))
        }
        let page = onEngine { FloatingPage("wheel.html", size: CGSize(width: 520, height: 520), in: windows) { loaded.signal() } }
        XCTAssertEqual(loaded.wait(timeout: .now() + 15), .success)
        var answer: Data?
        onEngine {
            let screen = windows.screens.primary!, side = 520 * screen.unitsPerPoint
            page.window.put(CGRect(x: screen.frame.midX - side / 2, y: screen.frame.midY - side / 2, width: side, height: side), scale: screen.unitsPerPoint)
            page.window.show()
            page.call("window.__dsWheel?.update", ["open": true, "cells": ["n": ["symbol": NSNull(), "name": "One", "image": NSNull(), "folder": false] as [String: Any]], "center": NSNull(), "selected": NSNull(),
                                                   "level": "", "fired": 0, "slots": 8, "confirm": "release", "look": ["color": NSNull(), "opacity": 1, "size": 1, "border": true, "labels": "all"] as [String: Any]] as [String: Any])
        }
        Thread.sleep(forTimeInterval: 3)
        onEngine { page.window.run("[innerWidth, innerHeight, document.querySelectorAll('#root *').length, document.visibilityState]") { answer = $0; said.signal() } }
        XCTAssertEqual(said.wait(timeout: .now() + 5), .success)
        let text = String(decoding: try XCTUnwrap(answer), as: UTF8.self)
        print("WHEEL_WINDOW " + text)
        XCTAssertTrue(text.hasPrefix("[520,520,") && !text.contains(",0,") && text.contains("visible"), text)
        onEngine { page.window.hide() }

        // The floating keyboard: it fades in, its page answers where the focus is, it fades out.
        let keyboard = onEngine { KeyboardPage(in: windows) }
        Thread.sleep(forTimeInterval: 3)
        var step: PadKeyboardStep?
        onEngine {
            keyboard.update(PadKeyboardLook(open: true))
            keyboard.show(at: keyboard.place(keyboard.size, caret: nil).origin)
            keyboard.home { step = $0; said.signal() }
        }
        XCTAssertEqual(said.wait(timeout: .now() + 5), .success); XCTAssertEqual(step?.code, PadKeyboardService.homeCode)
        print("KEYBOARD_WINDOW shown"); Thread.sleep(forTimeInterval: 2)
        onEngine { keyboard.move(to: CGPoint(x: keyboard.origin.x + 200, y: keyboard.origin.y + 100), animated: true) }
        Thread.sleep(forTimeInterval: 1)
        onEngine { keyboard.hide() }
        print("KEYBOARD_WINDOW closed"); Thread.sleep(forTimeInterval: 1)
    }
    /// The note panel in its real window (`DS_NOTE_WINDOW=1`): it has the keyboard, and says a line under the page.
    func testTheNotePanelStandsOnItsCard() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_NOTE_WINDOW"] == "1", "DS_NOTE_WINDOW=1")
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { desk.quit() }
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        let note = onEngine { [self] in NotePage(in: WindowsPageWindows(engine: engine, environment: environment, resources: AppResources(root: root.appendingPathComponent("ui/dist")),
                                                                        screens: WindowsScreens(interface: desk, engine: engine)), local: LocalStore()) }
        Thread.sleep(forTimeInterval: 3)
        onEngine { note.show(); note.focus(); note.hint("正在听写") }
        print("NOTE_WINDOW shown"); Thread.sleep(forTimeInterval: 5)
        onEngine { note.hide() }
        print("NOTE_WINDOW closed"); Thread.sleep(forTimeInterval: 1)
    }
    /// The first-run guide's window, to be looked at (`DS_GUIDE_WINDOW=1`).
    func testTheGuideStandsInAClearWindow() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_GUIDE_WINDOW"] == "1", "DS_GUIDE_WINDOW=1")
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface), root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { desk.quit() }
        let environment = WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil })
        let (window, guide) = onEngine { [self] in
            let window = GuidePage(in: WindowsPageWindows(engine: engine, environment: environment, resources: AppResources(root: root.appendingPathComponent("ui/dist")),
                                                         screens: WindowsScreens(interface: desk, engine: engine)), local: LocalStore())
            let flow = GuideFlow(port: .init(facts: { var facts = GuideFlow.Facts(); facts.pad = true; return facts }, look: { .init() }, open: { _ in }, link: { _ in }),
                                 surface: window, local: LocalStore())
            window.attach(flow)
            return (window, flow)
        }
        defer { withExtendedLifetime(window) {} }
        onEngine { guide.open() }
        print("GUIDE_WINDOW shown"); Thread.sleep(forTimeInterval: 8)
        onEngine { guide.close() }
        print("GUIDE_WINDOW closed"); Thread.sleep(forTimeInterval: 2)
    }

    /// The main window's frame with the preview's page in it, to be looked at (`DS_PAGE_WINDOW=<the preview's address>`).
    func testTheMainWindowHasThePagesOwnBar() throws {
        guard let address = ProcessInfo.processInfo.environment["DS_PAGE_WINDOW"] else { throw XCTSkip("DS_PAGE_WINDOW=http://localhost:5173/preview.html") }
        var interface: WindowsInterface?
        let ready = DispatchSemaphore(value: 0), thread = Thread { interface = WindowsInterface(); ready.signal(); interface?.run() }
        thread.start(); ready.wait()
        let desk = try XCTUnwrap(interface)
        defer { desk.quit() }
        var window: WindowsPageWindow!
        window = WindowsPageWindow(environment: WindowsWebEnvironment(interface: desk, folder: folder.path, scheme: "dscontrol", origin: "dscontrol://app", language: { nil }), title: "ds-page-look", size: (1180, 780), least: (960, 640),
            events: .init(message: {
                let said = (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
                if said?["channel"] as? String == "dsControlWindow", let message = said?["message"] as? [String: Any], message["type"] as? String == "under" { print("PAGE_WINDOW under \(message["rgb"] ?? "")"); window.stand(on: WindowsAppWindow.colour(message["rgb"])) }
            }, starting: { _, _ in true }, resource: { _ in nil }, failed: { print("PAGE_WINDOW failed") }, terminated: {}, visible: { _ in }, activated: {}, retry: {}, power: {}))
        window.load(address, filter: "dscontrol://*", scripts: ["window.__dsControlName = 'DS Control Wireless'; document.addEventListener('DOMContentLoaded', () => document.documentElement.style.setProperty('--buttons-start', '\(WindowsPageWindow.buttons)px'));", WindowsAppWindow.bar])
        window.show()
        var seen = false
        for _ in 0..<(Int(ProcessInfo.processInfo.environment["DS_PAGE_SECONDS"] ?? "12") ?? 12) * 2 {
            if window.seen != seen { seen.toggle(); print("PAGE_WINDOW \(seen ? "seen" : "covered") \(Date())") }
            Thread.sleep(forTimeInterval: 0.5)
        }
        window.close()
    }

    /// Turns of a real Agent, as the App starts it (`DS_AIDA_LIVE=1`; the Agent's tokens). `DS_AIDA_AGENT`: another than Codex,
    /// chosen on the page among those that can be used here. Nothing is put on the real clipboard.
    func testTheRealCodexAnswersAndGoesOn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DS_AIDA_LIVE"] == "1", "DS_AIDA_LIVE=1")
        let dsctl = try XCTUnwrap(ProcessInfo.processInfo.environment["DS_AIDA_DSCTL"])
        var agents = MemoTidyAgents(home: ToolSkill.home(), skillState: { _ in nil }, dsctl: dsctl)
        agents.usable = { $0.lowercased().hasSuffix(".exe") }
        let agent = ProcessInfo.processInfo.environment["DS_AIDA_AGENT"] ?? "codex"
        agents.elsewhere = onEngine { WindowsTidy.agents().elsewhere }; agents.skillState = { _ in ToolSkill.State.installed.rawValue }
        XCTAssertNil(agents.availability(agent).reason)
        let chat = flow(agents.usableIDs) { WindowsAida.launch(agents, agent, text: $0, front: $1, thread: $2) }
        say(chat, "agent", agent)
        XCTAssertEqual(onEngine { self.window.state["agent"] as? String }, agent)
        for text in ["给我一条命令，列出当前文件夹和里面所有文件夹里大于 100 兆的文件。", "改成 200 兆", "现在是什么系统？复制和切换应用按什么键？", "运行 dsctl --version，把输出原样告诉我"] {
            let start = Date()
            say(chat, "send", text); wait(120) { !chat.busy }
            let last = onEngine { self.window.lines.last } ?? [:]
            print("AIDA_LIVE \(String(format: "%.1f", Date().timeIntervalSince(start)))s failed=\(last["failed"] ?? "") \(last["text"] ?? "")")
            XCTAssertEqual(last["failed"] as? String, "")
            // The Agent names the chat in its first answer (`AidaTurn.askingName`); the line itself is not shown.
            let name = onEngine { self.window.state["name"] as? String } ?? ""
            print("AIDA_LIVE name \(name)")
            XCTAssertFalse(name.isEmpty); XCTAssertFalse(name.hasPrefix("给我一条"), "the user's own words: the Agent gave no name")
            XCTAssertFalse((last["text"] as? String ?? "").lowercased().contains("[chat name"))
        }
        print("AIDA_LIVE clipboard \(clipboard)")
    }
}
