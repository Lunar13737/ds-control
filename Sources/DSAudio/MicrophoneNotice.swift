// MicrophoneNotice.swift — says which microphone the dictation held on the controller records from, when it is not the
// controller's own (Luna, 2026-12-30). For every dictation program, not one by name: the system tells who records and from
// what (`DefaultInputPin.inputUses`), and the one meant is the one that began when the key went down.
//
// A program that recorded before (a meeting) is not it. Some begin within 30 ms of the key, sooner than the system can be
// asked who recorded before it (22 to 110 ms, measured on a Mac), and then look as if they had recorded all along. Those are
// known by their stopping when the key is let go, and are remembered for the next time. What cannot be told is not guessed:
// nothing is said.
import DSBase
import DSRuntime
import Foundation
import PAL

/// On the engine.
package final class MicrophoneNotice {
    package struct Port {
        package var uses: (@escaping ([AudioInputUse]?) -> Void) -> Void
        package var device: (UInt32) -> AudioInputDevice?
        /// The microphone that hears the controller now; nil: there is none to recommend.
        package var controller: () -> AudioInputDevice?
        /// The microphones the user does not want to hear of, by the system's id.
        package var quiet: () -> [String], setQuiet: ([String]) -> Void
        package var cue: (String) -> Void
        package var show: (_ used: String, _ controller: String) -> Void, hide: () -> Void
        package init(uses: @escaping (@escaping ([AudioInputUse]?) -> Void) -> Void, device: @escaping (UInt32) -> AudioInputDevice?,
                     controller: @escaping () -> AudioInputDevice?, quiet: @escaping () -> [String], setQuiet: @escaping ([String]) -> Void,
                     cue: @escaping (String) -> Void, show: @escaping (_ used: String, _ controller: String) -> Void, hide: @escaping () -> Void) {
            self.uses = uses; self.device = device; self.controller = controller; self.quiet = quiet; self.setQuiet = setQuiet
            self.cue = cue; self.show = show; self.hide = hide
        }
    }
    /// Seconds after the key when it looks who records. Said once two looks in a row agree: a program may open one microphone and
    /// go to another.
    package static let looks = [0.15, 0.4, 0.8, 1.5, 3]
    /// How long it is seen, whether the key is still held or not: there is time to press its button after a short sentence.
    package static let stays = 8.0
    /// After the key is let go a dictation program may record a little longer.
    package static let stopped = 2.0
    package static let most = 64

    private let port: Port, own: Int32
    private var on: Bool?
    /// One for each press of the key: what was asked for an earlier one no longer counts.
    private var turn = 0, waiting: [Cancellation] = []
    private var before: Set<Int32>?, during: Set<Int32> = [], last: UInt32?
    private var known: Set<Int32> = []
    private var shown: AudioInputDevice?, closing: Cancellation?

    package init(port: Port, own: Int32 = ProcessInfo.processInfo.processIdentifier) { self.port = port; self.own = own }

    /// `dictation.micNotice`. Turned on again, it speaks of every microphone again.
    package func configure(on: Bool) {
        if on, self.on == false { port.setQuiet([]) }
        self.on = on
        if !on { forget(); hide() }
    }

    /// The key is about to go down.
    package func starting() {
        forget()
        guard on == true, port.controller() != nil else { return }
        let turn = turn
        port.uses { [weak self] uses in
            guard let self, turn == self.turn, let uses else { return }
            before = Set(uses.map(\.program))
        }
    }
    /// It is down.
    package func started() {
        guard on == true, port.controller() != nil else { return }
        let turn = turn
        waiting = Self.looks.map { after in
            AppEngine.loop.schedule(after: after) { [weak self] in
                guard let self, turn == self.turn else { return }
                port.uses { [weak self] uses in
                    guard let self, turn == self.turn, let uses else { return }
                    look(uses)
                }
            }
        }
    }
    /// It is up again.
    package func ended() {
        let during = during
        forget()
        guard !during.isEmpty else { return }
        let turn = turn
        waiting = [AppEngine.loop.schedule(after: Self.stopped) { [weak self] in
            guard let self, turn == self.turn else { return }
            port.uses { [weak self] uses in
                guard let self, turn == self.turn, let uses else { return }
                // One that goes on recording is a meeting, whatever it was taken for before.
                known.formUnion(during); known.subtract(uses.map(\.program))
            }
        }]
    }
    /// 「不再提醒」: this microphone, from now on.
    package func quiet() {
        guard let shown else { return }
        port.setQuiet(Array((port.quiet().filter { $0 != shown.uid } + [shown.uid]).suffix(Self.most)))
        port.cue("other-microphone-quiet")
        hide()
    }

    private func forget() {
        turn += 1
        waiting.forEach { $0.cancel() }; waiting = []
        before = nil; during = []; last = nil
    }
    private func look(_ uses: [AudioInputUse]) {
        let others = uses.filter { $0.program != own }
        during.formUnion(others.map(\.program))
        // Not told who recorded before: only a program known to dictate counts.
        let dictating = others.filter { use in known.contains(use.program) || before?.contains(use.program) == false }
        guard let controller = port.controller(), !dictating.isEmpty else { last = nil; return }
        if dictating.contains(where: { $0.device == controller.id }) { settle(); hide(); return }
        guard let device = dictating.lazy.compactMap({ [port] in port.device($0.device) }).min(by: { $0.id < $1.id }) else { return }
        guard last == device.id else { last = device.id; return }
        settle()
        if port.quiet().contains(device.uid) { hide() } else { show(device, controller) }
    }
    /// This press has its answer; who stops when it ends is still learned.
    private func settle() { waiting.forEach { $0.cancel() }; waiting = [] }
    private func show(_ device: AudioInputDevice, _ controller: AudioInputDevice) {
        if shown != device { port.cue("other-microphone") }
        shown = device
        port.show(device.name, controller.name)
        closing?.cancel()
        closing = AppEngine.loop.schedule(after: Self.stays) { [weak self] in self?.hide() }
    }
    private func hide() {
        closing?.cancel(); closing = nil
        guard shown != nil else { return }
        shown = nil
        port.hide()
    }
}
