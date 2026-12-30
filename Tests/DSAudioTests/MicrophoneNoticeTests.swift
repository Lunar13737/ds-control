import DSRuntime
import Foundation
import PAL
import PALTesting
import XCTest
@testable import DSAudio

/// Luna, 2026-12-30: the dictation held on the controller says so when it records from another microphone, whatever program it is.
final class MicrophoneNoticeTests: XCTestCase {
    private let mac = AudioInputDevice(id: 1, uid: "mac", name: "MacBook Pro Microphone"), pods = AudioInputDevice(id: 2, uid: "pods", name: "AirPods Pro")
    private let pad = AudioInputDevice(id: 4, uid: "own", name: "DualSense Microphone")
    private let own: Int32 = 7, dictation: Int32 = 50, meeting: Int32 = 60
    private var clock: VirtualLoop!, kept: (any EngineLoop, any EngineClock)!
    private var uses: [AudioInputUse]? = [], quiet: [String] = [], controller: AudioInputDevice?, said: [String] = [], cues: [String] = []
    private var notice: MicrophoneNotice!

    override func setUp() {
        clock = VirtualLoop(); kept = (AppEngine.loop, AppEngine.clock); AppEngine.loop = clock; AppEngine.clock = clock
        uses = []; quiet = []; controller = pad; said = []; cues = []
        let devices = [mac, pods, pad]
        notice = MicrophoneNotice(port: .init(uses: { [unowned self] in $0(uses) }, device: { id in devices.first { $0.id == id } }, controller: { [unowned self] in controller },
                                              quiet: { [unowned self] in quiet }, setQuiet: { [unowned self] in quiet = $0 }, cue: { [unowned self] in cues.append($0) },
                                              show: { [unowned self] in said.append($0 + " / " + $1) }, hide: { [unowned self] in said.append("gone") }), own: own)
        notice.configure(on: true)
    }
    override func tearDown() { notice = nil; (AppEngine.loop, AppEngine.clock) = kept }

    private func use(_ program: Int32, _ device: AudioInputDevice) -> AudioInputUse { .init(program: program, device: device.id) }
    /// Holds the key for a second, with this recording from then on.
    private func hold(_ during: [AudioInputUse]) {
        let before = uses
        notice.starting(); notice.started()
        uses = during; clock.advance(by: 1)
        notice.ended(); uses = before
    }

    func testOnlyAnotherMicrophoneIsSpokenOf() {
        hold([use(dictation, pad), use(own, mac)])
        XCTAssertEqual(said, [], "the controller's own")
        hold([use(dictation, mac), use(own, pad)])
        XCTAssertEqual(said, ["MacBook Pro Microphone / DualSense Microphone"]); XCTAssertEqual(cues, ["other-microphone"])
        clock.advance(by: MicrophoneNotice.stays)
        XCTAssertEqual(said.last, "gone", "by itself")
        said = []
        hold([use(dictation, mac)]); hold([use(dictation, pad)])
        XCTAssertEqual(said, ["MacBook Pro Microphone / DualSense Microphone", "gone"], "put right: it goes at once")
    }

    func testAMeetingThatRunsAlreadyIsNotTheDictation() {
        uses = [use(meeting, pods)]
        hold([use(meeting, pods)]); hold([use(meeting, pods), use(dictation, pad)])
        clock.advance(by: 10)
        XCTAssertEqual(said, [])
        hold([use(meeting, pods), use(dictation, mac)])
        XCTAssertEqual(said, ["MacBook Pro Microphone / DualSense Microphone"])
    }

    /// It recorded before the system could say who did: the first time nothing is said, and from the second on it is known.
    func testAProgramFasterThanTheQuestionIsKnownByItsStopping() {
        for time in 1...2 {
            uses = [use(dictation, mac)]
            notice.starting(); notice.started(); clock.advance(by: 1); notice.ended()
            uses = []; clock.advance(by: MicrophoneNotice.stopped)
            XCTAssertEqual(said.count, time - 1)
        }
    }

    /// A meeting that ended just after the key was let go was taken for a dictation; the next one puts that right.
    func testAMeetingTakenForADictationIsForgotten() {
        uses = [use(meeting, mac)]
        notice.starting(); notice.started(); clock.advance(by: 1); notice.ended()
        uses = []; clock.advance(by: MicrophoneNotice.stopped)
        uses = [use(meeting, mac)]
        hold([use(meeting, mac)]); clock.advance(by: 10)
        XCTAssertEqual(said, ["MacBook Pro Microphone / DualSense Microphone", "gone"]); said = []
        hold([use(meeting, mac)]); clock.advance(by: 10)
        XCTAssertEqual(said, [])
    }

    func testTheSwitchAndNoMoreOfThisMicrophone() {
        hold([use(dictation, mac)]); notice.quiet()
        XCTAssertEqual(quiet, ["mac"]); XCTAssertEqual(said.last, "gone"); XCTAssertEqual(cues.last, "other-microphone-quiet")
        said = []
        hold([use(dictation, mac)]); XCTAssertEqual(said, [])
        hold([use(dictation, pods)]); XCTAssertEqual(said, ["AirPods Pro / DualSense Microphone"], "only that one")
        notice.configure(on: false); XCTAssertEqual(said.last, "gone"); said = []
        hold([use(dictation, pods)]); XCTAssertEqual(said, []); XCTAssertEqual(quiet, ["mac"])
        notice.configure(on: true); XCTAssertEqual(quiet, [], "on again: every microphone")
    }

    func testWhatCannotBeToldIsNotGuessed() {
        controller = nil; hold([use(dictation, mac)])
        controller = pad; uses = nil; hold([use(dictation, mac)])
        uses = []; hold([.init(program: dictation, device: 99)])
        notice.starting(); notice.started(); uses = [use(dictation, mac)]; clock.advance(by: 0.2); notice.ended()
        clock.advance(by: 10)
        XCTAssertEqual(said, [], "no microphone of the controller, a slow system, an unknown device, a key only touched")
    }
}
