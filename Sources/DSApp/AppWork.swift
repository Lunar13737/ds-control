// AppWork.swift — what the app does besides the controller and its window: reminders, notes and tidying them, the workshop,
// sounds for the coils, the microphone lock, the Agents' permissions. Both systems use this one; `WorkParts` is what only a
// system can do for it.
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

package struct WorkParts {
    package let notes: NoteParts, clips: ClipParts, coilSounds: CoilSoundParts, wheelPictures: WheelPictureParts
    package let setup: PageBridge.SetupPanels
    package let microphoneLock: MicrophoneLock
    /// The folder with the reminders' voices.
    package let reminderVoices: () -> URL?
    package init(notes: NoteParts, clips: ClipParts, coilSounds: CoilSoundParts, wheelPictures: WheelPictureParts, setup: PageBridge.SetupPanels,
                 microphoneLock: MicrophoneLock, reminderVoices: @escaping () -> URL?) {
        self.notes = notes; self.clips = clips; self.coilSounds = coilSounds; self.wheelPictures = wheelPictures; self.setup = setup
        self.microphoneLock = microphoneLock; self.reminderVoices = reminderVoices
    }
}

package struct NoteParts {
    /// 16-bit samples, as the note's file has them.
    package let microphone: Microphone<Int16>, player: () -> any MemoPlaying, transcriber: () -> any Transcriber
    /// Writes a recording as an m4a and answers on the engine; without it recordings stay WAV.
    package let encoder: Part<(_ wav: URL, _ m4a: URL, _ done: @escaping (Error?) -> Void) -> Void>
    /// Runs `gh` or `glab`.
    package let tracker: (_ repository: MemoRepository, _ arguments: [String], _ input: Data?, _ directory: URL?, _ done: @escaping (Result<Data, Error>) -> Void) -> Void
    package let agents: () -> MemoTidyAgents
    package let launch: (_ agent: String, _ prompt: String, _ model: String?, _ effort: String?) -> MemoTidyRunner.Launch?
    package let start: (MemoTidyRunner.Launch, _ directory: URL, _ log: URL, _ exit: @escaping (Int32) -> Void) throws -> MemoTidyRunner.Job
    package init(microphone: @escaping Microphone<Int16>, player: @escaping () -> any MemoPlaying, transcriber: @escaping () -> any Transcriber,
                 encoder: Part<(_ wav: URL, _ m4a: URL, _ done: @escaping (Error?) -> Void) -> Void>,
                 tracker: @escaping (_ repository: MemoRepository, _ arguments: [String], _ input: Data?, _ directory: URL?, _ done: @escaping (Result<Data, Error>) -> Void) -> Void,
                 agents: @escaping () -> MemoTidyAgents, launch: @escaping (_ agent: String, _ prompt: String, _ model: String?, _ effort: String?) -> MemoTidyRunner.Launch?,
                 start: @escaping (MemoTidyRunner.Launch, _ directory: URL, _ log: URL, _ exit: @escaping (Int32) -> Void) throws -> MemoTidyRunner.Job) {
        self.microphone = microphone; self.player = player; self.transcriber = transcriber; self.encoder = encoder; self.tracker = tracker
        self.agents = agents; self.launch = launch; self.start = start
    }
}

/// The workshop's voice clips.
package struct ClipParts {
    package let pick: () -> [URL], dropped: () -> [URL]
    /// The outputs this computer has now, by the names the system shows. May take a while: not on the main thread.
    package let outputs: () -> [AudioOutputDevice]
    /// Plays 48 kHz mono on the output with this id, or (nil) on the system's own, and says how long it takes; 0 when it cannot.
    package let play: ([Float], String?) -> Double, stop: () -> Void
    package let microphone: Microphone<Float>
    package init(pick: @escaping () -> [URL], dropped: @escaping () -> [URL], outputs: @escaping () -> [AudioOutputDevice],
                 play: @escaping ([Float], String?) -> Double, stop: @escaping () -> Void,
                 microphone: @escaping Microphone<Float>) {
        self.pick = pick; self.dropped = dropped; self.outputs = outputs; self.play = play; self.stop = stop; self.microphone = microphone
    }
}

package struct CoilSoundParts {
    /// A sound file as 48 kHz stereo, at most `Assets.coilSeconds` long.
    package let decode: (URL) throws -> (L: [Float], R: [Float])
    package let pick: () -> URL?, saveTo: (String) -> URL?
    package init(decode: @escaping (URL) throws -> (L: [Float], R: [Float]), pick: @escaping () -> URL?, saveTo: @escaping (String) -> URL?) {
        self.decode = decode; self.pick = pick; self.saveTo = saveTo
    }
}

package struct WheelPictureParts {
    package let pick: () -> URL?, app: (String) -> WheelImages.App?
    package init(pick: @escaping () -> URL?, app: @escaping (String) -> WheelImages.App?) { self.pick = pick; self.app = app }
}

extension MemoSession {
    /// Gives the session a system's microphone, recognizer, player and encoder, and the issues their way to run gh / glab.
    @discardableResult package func use(_ parts: NoteParts) -> MemoSession {
        source = NoteRecorder(parts.microphone); player = parts.player(); transcriber = parts.transcriber(); encoder = parts.encoder.value
        IssueTracker.runner = parts.tracker
        return self
    }
}

extension WorkParts {
    /// Where the parts of the program that stand alone get theirs, before anything asks.
    package func wire() {
        HapticStudio.shared.port = .init(decode: coilSounds.decode, pick: coilSounds.pick, saveTo: coilSounds.saveTo,
                                         play: { VoiceCoilHaptics.shared.playOnController(left: $0, right: $1) },
                                         stop: { VoiceCoilHaptics.shared.stopOnController() }, forwarding: { Handoff.shared.forwarding })
        Workshop.shared.port = .init(pick: clips.pick, dropped: clips.dropped, controller: { ReminderSpeaker.current?.playHere($0) ?? 0 },
                                     controllerStop: { ReminderSpeaker.current?.stopHere() }, computer: clips.play, computerStop: clips.stop, outputs: clips.outputs, recorder: { [clips] in ClipRecorder(clips.microphone) })
        MemoSession.shared.use(notes)
        PageBridge.setupPanels = setup
        WheelImages.pick = wheelPictures.pick; WheelImages.app = wheelPictures.app
    }
}

/// Where the work keeps what it knows. A test gives its own: the user's hold what was confirmed on the controller.
package struct WorkStores {
    package let local: LocalStore, confirmed: ConfirmedValues
    /// The folder with the tidying's state and its working folder; the notes' earlier versions.
    package let tidying: URL, versions: MemoVersions
    package init(local: LocalStore, confirmed: ConfirmedValues, tidying: URL, versions: MemoVersions) {
        self.local = local; self.confirmed = confirmed; self.tidying = tidying; self.versions = versions
    }
    package static let app: WorkStores = WorkStores(local: .shared, confirmed: .shared, tidying: MemoTidyRunner.Environment.folder,
                                                    versions: MemoVersions(root: MemoVersions.shipped))
}

package final class AppWork {
    private let speaker: ReminderSpeaker
    private var clock: Cancellation?

    /// `parts.wire()` comes before it. `store`: nil when the configuration could not be opened for writing.
    package init(_ parts: WorkParts, session: PadSession, store: ConfigurationStore?, stores: WorkStores = .app,
                 showWindow: @escaping () -> Void, say: @escaping (String) -> Void) {
        let connection = session.connection, hid = session.controller.hid, output = session.controller.output, feedback = session.feedback
        // TSK-REMIND: water / stand on the clock and low battery, each a voice-coil cue and then a pre-generated clip.
        let speaker = ReminderSpeaker(port: .init(
            transport: { hid().transport }, forwarding: { Handoff.shared.forwarding },
            usbPlay: { VoiceCoilHaptics.shared.playSpeaker($0) }, usbStop: { VoiceCoilHaptics.shared.stopSpeaker() },
            route: { _ = output.routeSpeaker($0) }, bluetoothPlay: { connection.speaker.play($0) }, bluetoothStop: { connection.speaker.stopClip() },
            after: { _ = AppEngine.loop.schedule(after: $0, $1) }, volume: { connection.globalParameters.reminderVolume / 100 },
            remotePlay: { Handoff.shared.speaker($0) }, remoteStop: { Handoff.shared.stopSpeaker() }), library: ReminderVoice.load(from: parts.reminderVoices()))
        self.speaker = speaker
        Reminders.shared.voiceSource = speaker.library.source
        ReminderService.shared.log = say
        ReminderService.shared.port = .init(cue: { reminder in
            HapticEvents.shared.emitTimed("reminder-" + (ReminderKind(rawValue: reminder.cue) ?? .water).rawValue) ?? 0
        }, voice: { [clips = parts.clips] reminder in
            guard connection.xboxActive else { return speaker.play(reminder) }
            return speaker.play(reminder, computer: { clips.play($0, nil) })
        }, stop: { [clips = parts.clips] in
            if connection.xboxActive { clips.stop() } else { speaker.stop() }
        })
        let clips = speaker.library.clips.count
        if clips < ReminderKind.allCases.count { say(L10n.t("app.main.reminderVoiceMissing.status", ["count": clips, "count2": ReminderKind.allCases.count])) }
        let frame = connection.onFrame
        // The Lab reads the active input link. Controller audio keeps its separate HID-only path.
        Lab.shared.transport = { [weak connection] in
            if let connection, connection.xboxActive { return connection.xboxTransport.rawValue }
            return hid().transport?.rawValue
        }
        connection.onFrame = { frame($0, $1); Reminders.shared.frame($0, at: $1); Lab.shared.frame($0) }
        clock = AppEngine.loop.schedule(after: 0.1, repeating: 0.1) {
            let parameters = connection.globalParameters
            Reminders.shared.tick(at: AppEngine.clock.now, stand: parameters.standReminderMinutes, water: parameters.waterReminderMinutes,
                                  workday: (parameters.workdayStart, parameters.workdayEnd))
        }

        // Design VOICE R1: the lock keeps the chosen microphone the default one. Its switch is in the configuration, the
        // microphone for when no controller is there in the local settings.
        let lock = parts.microphoneLock
        lock.transport = { hid().transport }
        lock.controllerHasMicrophone = { [weak connection] in connection?.xboxActive != true }
        lock.log = say
        lock.restore(enabled: Configuration.live.dictation.micLock, fallback: stores.local.string(forKey: "micLockFallback")) {
            stores.local.set($1, forKey: "micLockFallback")
        }
        let resumed = connection.onResume
        connection.onResume = { resumed($0); lock.controllerChanged() }

        // Design VOICE R2: recording feels like the handoff toggle and lights up like dictation.
        let notes = MemoSession.shared
        notes.log = say; notes.versions = stores.versions
        notes.onReady = showWindow
        notes.onFailed = { HapticEvents.shared.emit("memo-failed") }
        notes.onRecording = { on in
            // REC-LEVEL: a recording that stopped on its own plays `recording-lost` instead (RecordingStops).
            if on || notes.lostReason == nil { HapticEvents.shared.emit(on ? "memo-recording-on" : "memo-recording-off") }
            feedback.listen(on)
        }
        // AC-COVER B10: 录完自动整理, only with the Agent confirmed on the controller.
        stores.confirmed.log = say
        var environment = MemoTidy.Environment.live(local: stores.local, agents: parts.notes.agents)
        environment.confirmed = stores.confirmed; environment.log = say
        let tidy = MemoTidy(environment: environment)
        var running = MemoTidyRunner.Environment.live(session: notes, launch: parts.notes.launch, start: parts.notes.start)
        running.ledger = stores.tidying.appendingPathComponent("memo-tidy.json")
        running.work = stores.tidying.appendingPathComponent("memo-tidy", isDirectory: true); running.log = say
        let runner = MemoTidyRunner(tidy: tidy, environment: running)
        tidy.onChange = { [weak runner] in runner?.kick() }
        notes.tidy = tidy; notes.tidyRunner = runner
        notes.restore(from: stores.local)
        // On the loop's next turn: resuming can start a waiting note's Agent at once, and the dsctl service it writes
        // the note through opens later in the launch.
        AppEngine.loop.post { [weak runner] in runner?.resume() }

        let permissions = AgentPermissions.shared
        permissions.environment.confirmed = stores.confirmed; permissions.environment.log = say
        if let store { permissions.environment.writeGuard = AgentPermissions.guardWriter(store: store, runtime: connection) }
        permissions.sync(with: Configuration.live.agent)
        Configuration.observeLive { live in
            if live.dictation.micLock != lock.enabled { lock.configure(enabled: live.dictation.micLock, fallback: lock.fallback) }
            if live.dictation.memoFeedback != notes.feedback { notes.setFeedback(live.dictation.memoFeedback) }
            permissions.sync(with: live.agent)
        }
    }
}
