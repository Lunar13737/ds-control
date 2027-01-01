// Reminders.swift — TSK-REMIND-2: drink water and stand up on the clock, low battery, and the one service that speaks.
// CFG-REMIND: the reminders are now a list (`reminders.items`, `Configuration+Reminders.swift`) run by `ReminderPlan`;
// the rules' own logic is in `ReminderRules.swift`. A file without a list runs the built-in four, made from the old
// parameters, at exactly the times they had (the tests hold it to TSK-REMIND-2's schedule, `ReminderOracle.swift`).
//
// One reminder is a voice-coil cue, then a short pre-generated sentence from the controller's speaker. The clips are
// made offline with Kokoro (scripts/generate-reminder-voices.py) and shipped in the App. The pieces:
//   ReminderService   what plays now: one at a time, urgent first, then by when the item was last edited. Every
//                     reminder — water, stand, battery, later alarms and timers — goes through `post` and nothing else.
//   ReminderSchedule  when water / stand are due: on the wall clock, from the start of the workday, every N minutes.
//                     A slot speaks only if the controller was used in the 15 minutes before it; otherwise it is
//                     skipped. Nothing counts how long the controller is used (maintainer 2026-11-23).
//   BatteryWatch      low-battery tiers, unchanged from TSK-REMIND.
//   Reminders         the glue main.swift feeds with frames and ticks; the page's status.
// The Mac the controller is driving owns its reminders: while this Mac forwards the controller, it says nothing,
// and the other Mac reminds with its own settings (maintainer 2026-11-23).

import DSConfig
import DSProtocol
import Foundation
import VoiceCoil

/// One thing to say. The service only plays it; whoever posts it decided it is due.
package struct Reminder: Equatable {
    /// The same id is never queued twice.
    package var id: String
    /// Chinese, for the log and the page.
    package var label: String
    /// Battery: before every ordinary reminder.
    package var urgent = false
    /// When the item was last edited. Reminders due together play oldest edit first.
    package var order = Date.distantPast
    /// A `ReminderCues` shape.
    package var cue: String
    /// A clip in the voice library (`water`, `builtin:water`) or an `assets/…` voice; "" says nothing.
    package var voice: String
    /// CFG-REMIND: 0–9, higher first; before `urgent` and `order`.
    package var priority = 0
    /// CFG-REMIND: this item's loudness, 0…1, times 「提醒音量」.
    package var volume = 1.0
    package init(id: String, label: String, urgent: Bool = false, order: Date = .distantPast, cue: String, voice: String, priority: Int = 0, volume: Double = 1) {
        self.id = id; self.label = label; self.urgent = urgent; self.order = order; self.cue = cue; self.voice = voice
        self.priority = priority; self.volume = volume
    }
    /// Plays before `other` in the queue.
    package func before(_ other: Reminder) -> Bool {
        if priority != other.priority { return priority > other.priority }
        if urgent != other.urgent { return urgent }
        return order < other.order
    }
}

/// The built-in reminders (AC-CORE: the kinds are in the configuration library).
extension ReminderKind {
    package var reminder: Reminder {
        // Never edited: a fixed order, standing up before drinking.
        let rank: Double = [.batteryCritical: 0, .batteryLow: 1, .stand: 0, .water: 1][self]!
        return Reminder(id: rawValue, label: label, urgent: self == .batteryCritical || self == .batteryLow,
                        order: Date(timeIntervalSince1970: rank), cue: rawValue, voice: rawValue)
    }
}

/// Plays reminders. The hardware is behind `Port`; each call returns how long what it started lasts, 0 when nothing played.
/// Times are seconds on the caller's monotonic clock.
package final class ReminderService {
    package static let shared = ReminderService()
    package init() {}
    package struct Port {
        package var cue: (Reminder) -> Double
        package var voice: (Reminder) -> Double
        package var stop: () -> Void
        package init(cue: @escaping (Reminder) -> Double, voice: @escaping (Reminder) -> Double, stop: @escaping () -> Void) {
            self.cue = cue; self.voice = voice; self.stop = stop
        }
    }
    /// Silence between the cue and the voice, and between two reminders (maintainer: not one straight after another).
    package static let lead = 0.15, gap = 3.0
    /// CFG-REMIND: `reminders.leadSeconds` / `gapSeconds`, set by `Reminders` on every tick.
    package var lead = ReminderService.lead, gap = ReminderService.gap
    package var port = Port(cue: { _ in 0 }, voice: { _ in 0 }, stop: {})
    /// CFG-REMIND: plays each item's own cue (`reminder-<id>`); `main.swift` builds `port.cue` for the four built-in kinds
    /// only, so `Reminders.shared` sets this and it goes first.
    package var cue: ((Reminder) -> Double)?
    package var log: (String) -> Void = { print($0) }
    package var clock: () -> Double = { AppEngine.clock.now }
    package private(set) var waiting: [Reminder] = []
    package private(set) var playing: (reminder: Reminder, voiceAt: Double?, endsAt: Double)?
    private var readyAt = -Double.infinity
    package private(set) var last: (reminder: Reminder, at: Date)?

    /// `start: false` only queues: when several fall due together, they are all in line before the first plays.
    package func post(_ reminder: Reminder, at now: Double? = nil, start: Bool = true) {
        let now = now ?? clock()
        guard playing?.reminder.id != reminder.id, !waiting.contains(where: { $0.id == reminder.id }) else { return }
        log("⏰ 提醒：\(reminder.label)"); last = (reminder, AppEngine.clock.wallNow)
        let index = waiting.firstIndex { reminder.before($0) }
        waiting.insert(reminder, at: index ?? waiting.count)
        if start { tick(at: now) }
    }

    package func tick(at now: Double? = nil) {
        let now = now ?? clock()
        while true {
            if var current = playing {
                if let at = current.voiceAt {
                    guard now >= at else { return }
                    current.voiceAt = nil; current.endsAt = now + port.voice(current.reminder)
                    playing = current
                }
                guard now >= current.endsAt else { return }
                playing = nil; readyAt = current.endsAt + gap
            }
            guard !waiting.isEmpty, now >= readyAt else { return }
            let next = waiting.removeFirst()
            playing = (next, now + (cue?(next) ?? port.cue(next)) + lead, .infinity)
        }
    }
}


/// The glue: fed by main.swift on the main thread.
package final class Reminders {
    package static let shared: Reminders = {
        let reminders = Reminders()
        reminders.service.cue = { HapticEvents.shared.reminderCue($0) ?? 0 }
        reminders.voices = ReminderVoiceOrder(defaults: .standard)
        return reminders
    }()
    package let service: ReminderService
    package private(set) var plan = ReminderPlan()
    /// Which voice each alarm says next (shuffle / rotate).
    package var voices = ReminderVoiceOrder()
    /// Wall-clock time, for the schedule.
    package var now: () -> Date = { AppEngine.clock.wallNow }
    /// This Mac forwards the controller to the other Mac, which then owns the reminders (the app gives it).
    package var away: () -> Bool = { false }
    /// The file's list; nil runs the built-in four from the parameters main passes to `tick`.
    package var configured: () -> [ReminderItem]? = { Configuration.live.reminders.items }
    package var settings: () -> Configuration.ReminderSettings = { Configuration.live.reminders }
    /// Where the clips came from (`assets/reminders/lines.json`), for the page.
    package var voiceSource = "missing"
    package private(set) var battery: (level: Int, charging: Bool)?
    // The Xbox provider supplies control activity but no battery reading. Timers and calendar
    // reminders still run. A missing reading is neither a flat battery nor a missing controller.
    private var connected = false
    /// What each item did at its last slot: spoke, or why it was skipped.
    package private(set) var outcomes: [String: (slot: Date, skipped: String?)] = [:]
    /// The list in effect at the last tick.
    package private(set) var items: [ReminderItem] = ReminderItem.legacy(Configuration.Parameters())
    private var workday = (start: 9 * 60, end: 17 * 60)

    package init(service: ReminderService = .shared) { self.service = service }

    package func frame(_ frame: PadFrame, at now: Double) {
        if DesktopInput.Engine.isStrong(frame.sample) { used() }
        if frame.isXbox {
            connected = true
            battery = nil
            return
        }
        reading(level: frame.state.battery, charging: frame.state.charging, at: now)
    }
    /// The controller is in use now: the only thing the schedule learns about use.
    package func used() { plan.use(at: self.now()) }
    package func reading(level: Int, charging: Bool, at now: Double) {
        connected = true
        battery = (level, charging)
        let said = plan.battery(items, level: level, charging: charging, at: now, date: self.now())
        guard !away() else { return }
        for id in said { if let index = items.firstIndex(where: { $0.id == id }) { service.post(reminder(index), at: now, start: false) } }
        service.tick(at: now)
    }
    package func disconnected() { connected = false; battery = nil }
    /// Tests: the calendar the schedule runs on.
    package func setCalendar(_ calendar: Calendar) { plan.calendar = calendar }
    /// From main.swift every 0.1 s, with the old parameters: they make the list when the file has none.
    package func tick(at now: Double, stand: Double, water: Double, workday: (start: Int, end: Int) = (9 * 60, 17 * 60)) {
        self.workday = workday
        items = configured() ?? ReminderItem.legacy(stand: stand, water: water, workday: workday)
        voices.keep(only: Set(items.map(\.id)))
        tick(at: now)
    }
    package func tick(at now: Double) {
        let settings = settings()
        service.lead = settings.leadSeconds; service.gap = settings.gapSeconds
        for due in plan.check(items, at: self.now()) {
            guard let index = items.firstIndex(where: { $0.id == due.id }) else { continue }
            let item = items[index]
            let skipped = away() ? L10n.t("app.reminders.skipped.away.status") : !connected ? L10n.t("app.reminders.skipped.disconnected.status") : !due.allowed ? L10n.t("app.reminders.skipped.schedule.status")
                : due.present ? nil : L10n.t("app.reminders.skipped.absent.status", ["minutes": item.presenceMinutes])
            outcomes[due.id] = (due.slot, skipped)
            if let skipped { service.log("⏰ \(Self.clock(due.slot)) \(item.name)：\(skipped)，跳过这一次") }
            else { service.post(reminder(index), at: now, start: false) }
        }
        service.tick(at: now)
    }
    /// What the service plays for the item at `index`: ties go by list order. Without `voice`, the alarm's next voice
    /// in its order (and its turn moves on).
    package func reminder(_ index: Int, voice: String? = nil) -> Reminder {
        let item = items[index]
        return Reminder(id: item.id, label: item.name, order: Date(timeIntervalSince1970: Double(index)), cue: item.cue,
                        voice: voice ?? voices.next(item), priority: item.priority, volume: Double(item.volume) / 100)
    }
    /// The page's 试听 button for a built-in kind (`previewReminder`): that item as it is now configured.
    package func preview(_ kind: ReminderKind, at now: Double) {
        if !test(kind.rawValue, at: now) { service.post(kind.reminder, at: now) }
    }
    /// `testReminder`: any item, through the real queue, cue and voice — its next voice in order (which moves its turn
    /// on, so pressing again lets one hear the variety), or with `voice` that one only (on or off).
    @discardableResult package func test(_ id: String, voice: String? = nil, at now: Double) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        if let voice, !items[index].voices.contains(where: { $0.path == voice }) { return false }
        service.post(reminder(index, voice: voice), at: now); return true
    }
    /// `reminderTimer`: start, pause or reset a timer item (`after`).
    @discardableResult package func timer(_ id: String, _ action: ReminderPlan.TimerAction) -> Bool {
        guard let item = items.first(where: { $0.id == id }), case .after = item.rule else { return false }
        plan.timer(item, action, at: now()); return true
    }

    package static func clock(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.dateFormat = "HH:mm"; return formatter.string(from: date)
    }

    /// For the page: the whole list in effect, each with its next time, its last slot and its timer.
    package var status: [String: Any] {
        let now = self.now(), iso = ISO8601DateFormatter(), end = now.addingTimeInterval(ReminderPlan.horizon)
        let list: [[String: Any]] = items.map { item in
            var value = item.json
            value["label"] = item.name
            value["next"] = plan.next(item, after: now).map(iso.string(from:)) as Any? ?? NSNull()
            // ST-09: the page's timetable, from the scheduler itself; a rule without a known time has none.
            value["upcoming"] = plan.upcoming(item, after: now, through: end).map { ["at": iso.string(from: $0.at), "allowed": $0.allowed] as [String: Any] }
            if let outcome = outcomes[item.id] {
                value["lastSlot"] = ["at": iso.string(from: outcome.slot), "skipped": outcome.skipped as Any? ?? NSNull()]
            }
            if case .after(let minutes, _) = item.rule {
                let timer = plan.timers[item.id]
                value["timer"] = ["running": timer?.deadline != nil,
                                  "remaining": timer.map { $0.deadline.map { max(0, $0.timeIntervalSince(now)) } ?? $0.remaining } ?? Double(minutes * 60)]
            }
            return value
        }
        var value: [String: Any] = ["workday": ["start": workday.start, "end": workday.end], "items": list,
                                    "horizon": ["from": iso.string(from: now), "to": iso.string(from: end)], "edited": configured() != nil,
                                    "voice": voiceSource, "playing": service.playing?.reminder.id as Any? ?? NSNull(),
                                    "playingVoice": service.playing?.reminder.voice as Any? ?? NSNull(),
                                    "builtinVoices": ReminderItem.builtinVoices, "cues": ReminderItem.cueChoices,
                                    "gapSeconds": service.gap, "leadSeconds": service.lead]
        if let last = service.last { value["last"] = ["kind": last.reminder.id, "at": iso.string(from: last.at)] }
        return value
    }
}

extension ReminderCues {
    package static func cue(_ reminder: Reminder, strength: Double) -> (L: [Float], R: [Float]) {
        cue(ReminderKind(rawValue: reminder.cue) ?? .water, strength: strength)
    }
}

extension HapticEvents {
    /// A reminder's opening cue: its event `reminder-<id>` when the table has one that plays the item's cue, else the
    /// item's cue itself. Seconds it lasts, nil when nothing played.
    package func reminderCue(_ reminder: Reminder) -> Double? {
        let event = "reminder-" + reminder.id
        if let entry = table.events[event], entry.cue == reminder.cue { return emitTimed(event) }
        return playCue(reminder.cue)
    }
}
