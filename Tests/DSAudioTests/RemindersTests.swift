import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// TSK-REMIND R1/R3, TSK-REMIND-2: water and stand on the wall clock, skipped when nobody is there; the shared service.
final class RemindersTests: XCTestCase {
    private var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }()
    /// 2026-11-23 at hh:mm:ss, Shanghai.
    private func at(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: h, minute: m, second: s))!
    }
    private func schedule(every minutes: Double) -> ReminderSchedule {
        var schedule = ReminderSchedule(); schedule.calendar = calendar
        schedule.configure("water", every: minutes)
        return schedule
    }
    /// Checks every 10 seconds from `from` to `to`; returns each slot handled, as "HH:mm 说/跳过".
    private func run(_ schedule: inout ReminderSchedule, from: Date, to: Date, use: (Date) -> Bool = { _ in false }) -> [String] {
        var seen: [String] = [], t = from
        let format = DateFormatter(); format.dateFormat = "HH:mm"; format.timeZone = calendar.timeZone
        while t <= to {
            if use(t) { schedule.use(at: t) }
            seen += schedule.check(at: t).map { "\(format.string(from: $0.slot)) \($0.present ? "说" : "跳过")" }
            t += 10
        }
        return seen
    }

    func testASlotSpeaksOnlyIfTheControllerWasUsedInTheLast15Minutes() {
        var s = schedule(every: 30)
        s.use(at: at(9, 15))                                            // 15 min before 9:30: still there
        XCTAssertEqual(s.check(at: at(9, 30)), [.init(id: "water", slot: at(9, 30), present: true)])
        XCTAssertEqual(s.check(at: at(9, 30, 30)), [], "a slot is handled once")
        s.use(at: at(9, 44, 59))                                         // 15 min 1 s before 10:00: gone
        XCTAssertEqual(s.check(at: at(10, 0)), [.init(id: "water", slot: at(10, 0), present: false)])
        s.use(at: at(10, 20))                                            // skipped, and the next slot is still on the clock
        XCTAssertEqual(s.check(at: at(10, 30)), [.init(id: "water", slot: at(10, 30), present: true)])
    }

    func testSlotsRunFromTheWorkdayStartPlusAnIntervalUpToAndIncludingTheEnd() {
        var s = schedule(every: 90)
        XCTAssertEqual(run(&s, from: at(0, 0), to: at(23, 59)), ["10:30 跳过", "12:00 跳过", "13:30 跳过", "15:00 跳过", "16:30 跳过"])
        s = schedule(every: 60)
        XCTAssertEqual(run(&s, from: at(8, 0), to: at(18, 0), use: { _ in true }).map { String($0.prefix(5)) },
                       ["10:00", "11:00", "12:00", "13:00", "14:00", "15:00", "16:00", "17:00"], "9:00 itself is not a slot; 17:00 is")
        XCTAssertNil(s.slot(every: 0, atOrBefore: at(12, 0)), "off")
        XCTAssertEqual(s.next("water", after: at(17, 0)), calendar.date(byAdding: .day, value: 1, to: at(10, 0)), "after work: tomorrow")
        XCTAssertEqual(s.next("water", after: at(9, 59, 59)), at(10, 0))
    }

    /// The Mac slept through 10:00 (or the App started late): that slot is skipped, not made up.
    func testASlotMissedByMoreThanAMinuteIsNotMadeUp() {
        var s = schedule(every: 30)
        s.use(at: at(10, 0))
        XCTAssertEqual(s.check(at: at(10, 1, 1)), [])
        XCTAssertEqual(s.check(at: at(10, 30)).map(\.present), [false])
        var late = schedule(every: 30); late.use(at: at(9, 59))
        XCTAssertEqual(late.check(at: at(10, 0, 59)).map(\.present), [true])
    }

    /// Nothing counts how long the controller is used: three hours straight or not at all, the slots are the same,
    /// and the only trace of use the schedule keeps is the last moment.
    func testNoActiveTimeIsAccumulated() {
        var busy = schedule(every: 30), idle = schedule(every: 30)
        let a = run(&busy, from: at(9, 0), to: at(12, 0), use: { _ in true }), b = run(&idle, from: at(9, 0), to: at(12, 0))
        XCTAssertEqual(a.map { $0.prefix(5) }, b.map { $0.prefix(5) })
        XCTAssertEqual(a.count, 6); XCTAssertTrue(a.allSatisfy { $0.hasSuffix("说") }); XCTAssertTrue(b.allSatisfy { $0.hasSuffix("跳过") })
        XCTAssertEqual(Set(Mirror(reflecting: busy).children.compactMap(\.label)), ["workday", "calendar", "items", "lastUse", "handled"])
    }

    /// The glue: skips while away or without a controller, says it when someone is there; this Mac stays quiet
    /// while it forwards the controller (the other Mac owns its reminders).
    func testRemindersPostOnlyWhenThisMacDrivesAControllerSomeoneIsUsing() {
        let service = ReminderService(), reminders = Reminders(service: service)
        var logs: [String] = [], cues: [String] = [], now = at(9, 50), away = false
        service.log = { logs.append($0) }; service.port = .init(cue: { cues.append($0.id); return 0 }, voice: { _ in 0 }, stop: {})
        reminders.now = { now }; reminders.away = { away }
        var schedule = ReminderSchedule(); schedule.calendar = calendar
        reminders.setSchedule(schedule)
        func tick(_ date: Date) { now = date; reminders.tick(at: date.timeIntervalSince1970, stand: 0, water: 30) }
        tick(at(10, 0))
        XCTAssertEqual(reminders.outcomes["water"]?.skipped, L10n.t("app.reminders.skipped.disconnected.status"))
        reminders.reading(level: 80, charging: false, at: 0)
        now = at(10, 20); reminders.used(); tick(at(10, 30)); XCTAssertEqual(cues, ["water"]); XCTAssertNil(reminders.outcomes["water"]?.skipped)
        tick(at(11, 0)); XCTAssertEqual(reminders.outcomes["water"]?.skipped, L10n.t("app.reminders.skipped.absent.status", ["minutes": 15]))
        away = true; now = at(11, 25); reminders.used(); tick(at(11, 30))
        XCTAssertEqual(reminders.outcomes["water"]?.skipped, "手柄在另一台电脑上"); XCTAssertEqual(cues, ["water"])
        reminders.reading(level: 15, charging: false, at: 100); reminders.reading(level: 15, charging: false, at: 103)
        XCTAssertEqual(cues, ["water"], "no battery reminder here while forwarding")
        XCTAssertTrue(logs.contains("⏰ \(Reminders.clock(at(11, 0))) 喝水：\(L10n.t("app.reminders.skipped.absent.status", ["minutes": 15]))，跳过这一次"))
        XCTAssertNil(reminders.status["activeMinutes"])
    }

    /// 「开工时间」「下班时间」: on the half hour, 9:00–17:00 by default, only in Global.
    func testWorkdaySettings() throws {
        let shipped = Configuration.Parameters()
        XCTAssertEqual(shipped.workdayStart, 540); XCTAssertEqual(shipped.workdayEnd, 1020); XCTAssertEqual(shipped.reminderVolume, 100)
        XCTAssertNotNil(conflictFree(#""apps":{"com.apple.Safari":{"parameters":{"reminderVolume":50}}}"#), "volume only in Global")
        let set = try Configuration.validated(Data(#"{"schemaVersion":1,"parameters":{"workdayStart":510,"workdayEnd":1110}}"#.utf8))
        XCTAssertEqual(set.parameters.workdayStart, 510); XCTAssertEqual(set.parameters.workdayEnd, 1110)
        XCTAssertNotNil(conflictFree(#""parameters":{"workdayStart":545}"#), "on the half hour only")
        XCTAssertNotNil(conflictFree(#""apps":{"com.apple.Safari":{"parameters":{"workdayEnd":1080}}}"#), "only in Global")
    }

    func testXboxSchedulesRunWithoutInventingABatteryReading() {
        let service = ReminderService(), reminders = Reminders(service: service)
        var cues = [String](), now = at(9, 50)
        reminders.setCalendar(calendar)
        reminders.now = { now }
        reminders.configured = { nil }
        service.log = { _ in }
        service.port = .init(cue: { cues.append($0.id); return 0 }, voice: { _ in 0 }, stop: {})
        let frame = PadFrame(sample: .init(buttons: [.cross]), touch: .ignored, pressed: false, state: .init(), isXbox: true)
        reminders.reading(level: 90, charging: false, at: 0)
        reminders.frame(frame, at: 1)
        reminders.frame(frame, at: 4)
        XCTAssertNil(reminders.battery)
        XCTAssertTrue(cues.isEmpty, "the zero in an empty input state must not raise a low-battery alarm")
        now = at(10, 0)
        reminders.tick(at: 5, stand: 0, water: 30)
        XCTAssertEqual(cues, ["water"])
        reminders.disconnected()
        now = at(10, 30)
        reminders.tick(at: 1805, stand: 0, water: 30)
        XCTAssertEqual(reminders.outcomes["water"]?.skipped, L10n.t("app.reminders.skipped.disconnected.status"))
    }

    func testBatteryTiersSettleAndRearm() {
        var watch = BatteryOracle(), said: [ReminderKind] = []
        for (level, charging, t) in [(25, false, 0.0), (15, false, 1), (15, false, 3.5), (15, false, 9), (5, false, 10), (5, false, 12.5),
                                     (5, true, 13), (5, true, 16), (15, false, 17), (15, false, 20)] {
            said += watch.update(level: level, charging: charging, at: t)
        }
        XCTAssertEqual(said, [.batteryLow, .batteryCritical, .batteryLow])
    }

    /// One at a time: urgent first, then by last edit (the newer edit later), cue before voice, a few seconds between two.
    func testServicePlaysUrgentFirstThenByLastEditWithAPauseBetween() {
        var log: [String] = []
        let service = ReminderService(); service.log = { _ in }
        service.port = .init(cue: { log.append("cue \($0.id)"); return 0.2 }, voice: { log.append("voice \($0.id)"); return 1 }, stop: {})
        let meeting = Reminder(id: "meeting", label: "开会", order: Date(timeIntervalSince1970: 200), cue: "stand", voice: "stand")
        let lunch = Reminder(id: "lunch", label: "吃饭", order: Date(timeIntervalSince1970: 100), cue: "water", voice: "water")
        service.post(ReminderKind.water.reminder, at: 0)
        service.post(meeting, at: 0.01); service.post(lunch, at: 0.01)
        service.post(ReminderKind.stand.reminder, at: 0.01)
        service.post(ReminderKind.batteryLow.reminder, at: 0.02)
        service.post(ReminderKind.water.reminder, at: 0.03)            // already playing: not queued again
        XCTAssertEqual(service.waiting.map(\.id), ["battery-low", "stand", "lunch", "meeting"])
        service.tick(at: 0.4)                                            // 0.2 + lead: the voice
        service.tick(at: 1.4)                                            // the voice ends; the next waits
        service.tick(at: 1.4 + ReminderService.gap - 0.01)
        XCTAssertEqual(log, ["cue water", "voice water"]); XCTAssertNil(service.playing)
        service.tick(at: 1.4 + ReminderService.gap)
        XCTAssertEqual(log.last, "cue battery-low")
    }

    func testCuesAreDistinctAndBounded() {
        let cues = ReminderKind.allCases.map { ReminderCues.cue($0, strength: 1.5).L }
        for cue in cues { XCTAssertFalse(cue.isEmpty); XCTAssertLessThanOrEqual(cue.map(abs).max()!, 1) }
        XCTAssertEqual(Set(cues.map(\.count)).count, cues.count)
    }

    func testNoReminderGestureIsReserved() {
        XCTAssertFalse(Bindings.reserved.contains { $0.trigger.inputs.contains("l1") && $0.trigger.gesture == .chord })
        XCTAssertNil(conflictFree(#""triggers":{"chord:l1+r1":"copy"}"#))
        XCTAssertTrue(Bindings.conflicts(Configuration.shipped.bindings).isEmpty)
    }
    private func conflictFree(_ body: String) -> Error? {
        do { _ = try Configuration.validated(Data(("{\"schemaVersion\":1," + body + "}").utf8)); return nil } catch { return error }
    }

    func testEveryKindHasAClip() {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/reminders")
        let library = ReminderVoice.load(from: folder)
        XCTAssertEqual(Set(library.clips.keys), Set(ReminderKind.allCases.map(\.rawValue))); XCTAssertEqual(library.source, "kokoro")
        XCTAssertEqual(library.translated["en"].map { Set($0.keys) }, Set(library.clips.keys))
    }

    /// The built-in voice follows the window's language, also when it changes while the App runs.
    func testTheBuiltInVoiceSpeaksTheWindowsLanguage() {
        var library = ReminderVoice.Library(clips: ["water": [0.1], "stand": [0.2]], source: "kokoro"), language = "zh-Hans"
        library.translated = ["en": ["water": [0.3]]]
        let speaker = ReminderSpeaker(port: .init(transport: { nil }, forwarding: { false }, usbPlay: { _ in false }, usbStop: {},
            route: { _ in }, bluetoothPlay: { _ in false }, bluetoothStop: {}, after: { _, _ in }), library: library)
        speaker.language = { language }
        XCTAssertEqual(speaker.clip("builtin:water"), [0.1])
        language = "en"
        XCTAssertEqual(speaker.clip("builtin:water"), [0.3]); XCTAssertEqual(speaker.clip("water"), [0.3])
        XCTAssertEqual(speaker.clip("builtin:stand"), [0.2], "a line without a translation keeps the source language")
    }

    /// 「提醒音量」 scales the voice, here or on its way to the other Mac; 0 says nothing.
    func testVolumeScalesTheVoice() {
        var played: [[Float]] = [], volume = 0.5, transport: ControllerTransport? = .usb
        let speaker = ReminderSpeaker(port: .init(transport: { transport }, forwarding: { false },
            usbPlay: { played.append($0); return true }, usbStop: {}, route: { _ in }, bluetoothPlay: { _ in true }, bluetoothStop: {},
            after: { _, _ in }, volume: { volume }, remotePlay: { played.append($0); return true }, remoteStop: {}),
            library: .init(clips: ["water": [0.8, -0.4]], source: "kokoro"))
        XCTAssertEqual(speaker.play(ReminderKind.water.reminder), 2.0 / 48_000)
        transport = .remote; _ = speaker.play(ReminderKind.water.reminder)
        XCTAssertEqual(played, [[0.4, -0.2], [0.4, -0.2]])
        volume = 0; played = []
        XCTAssertEqual(speaker.play(ReminderKind.water.reminder), 0); XCTAssertTrue(played.isEmpty)
    }

    func testReminderOnComputerHonorsGainAndDoesNotTouchTheController() {
        var played = [[Float]](), forwarding = false
        let speaker = ReminderSpeaker(port: .init(transport: { nil }, forwarding: { forwarding },
            usbPlay: { _ in XCTFail(); return false }, usbStop: { XCTFail() }, route: { _ in XCTFail() },
            bluetoothPlay: { _ in XCTFail(); return false }, bluetoothStop: { XCTFail() },
            after: { _, _ in }, volume: { 0.5 }), library: .init(clips: ["water": [0.8, -0.4]]))
        var item = ReminderKind.water.reminder
        item.volume = 0.5
        let computer: ([Float]) -> Double = { played.append($0); return 0.12 }
        XCTAssertEqual(speaker.play(item, computer: computer), 0.12)
        forwarding = true
        XCTAssertEqual(speaker.play(item, computer: computer), 0)
        forwarding = false
        item.volume = 0
        XCTAssertEqual(speaker.play(item, computer: computer), 0)
        XCTAssertEqual(played, [[0.2, -0.1]])
    }

    /// LAB-DICE: a hit is the library material's grain on the coils, as hard as the page says; off with the haptics.
    func testLabImpactPlaysTheMaterialOnTheCoils() {
        let events = HapticEvents()
        var peaks: [Float] = []
        events.enabled = { true }; events.forwarding = { false }; events.feel = { ("rubber", 1) }
        events.playCoils = { left, right in peaks.append(zip(left, right).map { max(abs($0), abs($1)) }.max() ?? 0); return true }
        XCTAssertTrue(LabImpact.play(event: "lab-dice-hit", material: "glass", pan: 0, gain: 1, pitch: 1, events: events))
        XCTAssertTrue(LabImpact.play(event: "lab-dice-clack", material: "metal", pan: 0, gain: 0.3, pitch: 1.2, events: events))
        XCTAssertEqual(peaks.count, 2); XCTAssertGreaterThan(peaks[0], peaks[1]); XCTAssertGreaterThan(peaks[1], 0)
        events.enabled = { false }
        XCTAssertFalse(LabImpact.play(event: "lab-dice-hit", material: "glass", pan: 0, gain: 1, pitch: 1, events: events))
        XCTAssertEqual(peaks.count, 2)
    }

    func testSpeakerRoutesUSBOnlyForTheClipSendsToTheOtherMacAndStaysQuietWhileForwarding() {
        var log: [String] = [], later: [() -> Void] = [], transport: ControllerTransport? = .usb, forwarding = false
        let speaker = ReminderSpeaker(port: .init(transport: { transport }, forwarding: { forwarding },
            usbPlay: { log.append("usb \($0.count)"); return true }, usbStop: {}, route: { log.append("route \($0)") },
            bluetoothPlay: { log.append("bt \($0.count)"); return true }, bluetoothStop: {}, after: { _, action in later.append(action) },
            remotePlay: { log.append("remote \($0.count)"); return true }, remoteStop: { log.append("remote stop") }),
            library: .init(clips: ["water": [Float](repeating: 0.1, count: 48_000)], source: "kokoro"))
        let water = ReminderKind.water.reminder
        XCTAssertEqual(speaker.play(water), 1)
        XCTAssertEqual(log, ["route speaker", "usb 48000"])
        later.forEach { $0() }
        XCTAssertEqual(log.last, "route headphones")
        transport = .bluetooth; log = []
        XCTAssertEqual(speaker.play(water), 1); XCTAssertEqual(log, ["bt 48000"])
        // This Mac drives the controller on the other Mac: the voice goes there.
        transport = .remote; log = []
        XCTAssertEqual(speaker.play(water), 1); speaker.stop(); XCTAssertEqual(log, ["remote 48000", "remote stop"])
        // This Mac forwards its controller: its own reminders are quiet, but the other Mac's voice still plays here.
        transport = .bluetooth; forwarding = true; log = []
        XCTAssertEqual(speaker.play(water), 0); XCTAssertEqual(speaker.play(ReminderKind.stand.reminder), 0); XCTAssertTrue(log.isEmpty)
        XCTAssertEqual(speaker.playHere([Float](repeating: 0, count: 24_000)), 0.5); XCTAssertEqual(log, ["bt 24000"])
    }
}
