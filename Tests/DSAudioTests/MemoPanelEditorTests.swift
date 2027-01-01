
// Design MEMO-RICH R8: the panel's side of the editor page. The page's messages are replayed here as WebKit hands them
// over (dictionaries), with the app's own store behind `addFiles`.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import PALTesting
import XCTest
@testable import DSAudio
@testable import DSTesting

final class MemoPanelEditorTests: XCTestCase {
    private final class Page: MemoPanelSurface {
        var text: String?, hints: [String] = []
        func show() {}
        func hide() {}
        func focus() {}
        var visible: Bool { true }
        func call(_ function: String, _ argument: Any?) { if function.hasSuffix(".set") { text = argument as? String } }
        func hint(_ text: String) { hints.append(text) }
    }

    func testAStopBeforeThePanelHasFocusKeepsTheDraftWithoutStartingDictation() throws {
        final class Recorder: RecordingSource {
            var starts = 0, stops = 0
            func start(to file: URL) throws {
                starts += 1
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try WAV.header(dataBytes: 0).write(to: file)
            }
            func stop() { stops += 1 }
        }
        let clock = VirtualLoop(), saved = (AppEngine.clock, AppEngine.loop)
        AppEngine.clock = clock; AppEngine.loop = clock
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { (AppEngine.clock, AppEngine.loop) = saved; try? FileManager.default.removeItem(at: folder) }
        let session = MemoSession(), recorder = Recorder()
        session.store = MemoStore(folder: folder); session.source = recorder
        let flow = MemoPanelFlow(session: session, port: .init(startDictation: { XCTFail(); return false }, endDictation: { XCTFail() },
            dropped: { [] }, chosen: { [] }, open: { _ in }, pad: { _, _ in nil }), surface: Page())
        flow.toggle()
        XCTAssertNotNil(session.recording)
        flow.end(); flow.end()
        XCTAssertNil(session.recording)
        clock.advance(by: 0.4)
        XCTAssertEqual(recorder.starts, 1)
        XCTAssertEqual(recorder.stops, 1)
        XCTAssertEqual(session.pending.count, 1)
    }
    func testKeepsTheTextStoresFilesAndRefusesWhatItDoesNotKnow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ds-pad-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = MemoSession(); session.store = MemoStore(folder: folder)
        let store = session.store, page = Page()
        var picked: [(data: Data, name: String)] = [(Data([1]), "a.png"), (Data([2]), "报告.pdf")]
        let flow = MemoPanelFlow(session: session, port: .init(startDictation: { true }, endDictation: {}, dropped: { throw MemoError("拖进来的读不了") },
                                                               chosen: { picked }, open: { _ in }, pad: { _, _ in nil }), surface: page)
        func send(_ body: [String: Any]) -> (answer: Any?, error: String?) {
            var result: (Any?, String?) = (nil, "no reply")
            flow.receive(body) { result = ($0, $1) }
            return result
        }

        XCTAssertNil(send(["type": "ready"]).error)
        XCTAssertNil(send(["type": "change", "text": "听写的话"]).error)
        // The page starts over: what was typed comes back with its `ready`.
        flow.reloaded(); XCTAssertNil(send(["type": "ready"]).error)
        XCTAssertEqual(page.text, "听写的话")

        let markdown = try XCTUnwrap((send(["type": "addFiles", "source": "file"]).answer as? [String: Any])?["markdown"] as? [String])
        XCTAssertEqual(markdown.count, 2); XCTAssertTrue(markdown[0].hasPrefix("![](图片/")); XCTAssertEqual(markdown[1], "[报告.pdf](附件/报告.pdf)")
        XCTAssertNotNil(store.attachment("报告.pdf"))

        picked = [(Data(count: MemoStore.maxFileBytes + 1), "大.mov")]
        XCTAssertEqual((send(["type": "addFiles", "source": "file"]).answer as? [String: Any])?["error"] as? String, L10n.t("app.memo.fileTooLarge.error"))
        XCTAssertEqual((send(["type": "addFiles", "source": "drop"]).answer as? [String: Any])?["error"] as? String, "拖进来的读不了")
        XCTAssertEqual(page.hints, [L10n.t("app.memo.fileTooLarge.error"), "拖进来的读不了"].map { L10n.t("app.memoPanel.insert.error", ["error": $0]) })

        for body in [["type": "addFiles", "source": "clipboard"], ["type": "addFiles"], ["type": "open", "url": "file:///etc/passwd"], ["text": "x"]] as [[String: Any]] {
            XCTAssertNotNil(send(body).error, "\(body)")
        }
        flow.reloaded(); XCTAssertNil(send(["type": "ready"]).error)
        XCTAssertEqual(page.text, "听写的话")
    }
}
