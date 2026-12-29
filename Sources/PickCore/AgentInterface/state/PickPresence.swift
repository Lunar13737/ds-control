// PICK-EGO state: the presence control (N1, N4). It feeds the pure `PickPresence` what the service does (Agent calls,
// announcements, in progress or not, the bound target, an app quitting, the session's stops) and draws what comes back,
// each change with its voice-coil cue. Nothing here polls: the one timer is the session's idle timeout, re-armed by each
// Agent call and when a step ends; a newer arm makes an older one do nothing.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// Draws the presence. The live one is in state/adapters/presence/ (chosen by wiring/); tests use a recorder.
package protocol PickPresenceDisplay: AnyObject {
    /// Shows the screen-edge glow at `level` and its header (nil hides both).
    func showEdge(_ header: PickPresenceHeader?, level: PickControlLevel, color: String)
    /// Outlines `pid`'s front window, following it as it moves (nil: no target).
    func showTarget(_ pid: ProcessID?, color: String)
    /// One pulse on `pid`'s front window: it was just brought forward.
    func pulseTarget(_ pid: ProcessID, color: String)
}

package final class PickPresenceControl {
    package private(set) var state = PickPresence()
    package let display: PickPresenceDisplay
    /// Plays a cue; false when the voice coil did not take it (the service logs that).
    package var cue: (AgentPickCue) -> Bool = { _ in true }
    package var log: (String) -> Void = { _ in }
    /// The edge and its strip were drawn (true), or went (false).
    package var onEdge: (Bool) -> Void = { _ in }
    package var after: (Double, @escaping () -> Void) -> Void = { _, work in work() }
    /// Whether the Agent has a step in progress (`AgentPickService.isControlling`).
    package var isBusy: () -> Bool = { false }
    /// The callout bubble's colour (the person's highlight colour): the target outline, and the edge glow and its
    /// header unless `tone` says danger.
    package var color: () -> String = { "" }
    /// Whether the edge glow is red (`PickGlowTone.of`): read, never written, each time the edge is drawn and when
    /// `refreshTone` is told the rules, the configuration or the target changed.
    package var tone: () -> PickGlowTone = { .healthy }
    /// No Agent call for this long ends the session.
    package var idleTimeout = PickPresence.idleTimeout
    private var idleSerial = 0
    private var targetName: String?
    /// What the edge shows now (its header and colour), so a refresh redraws only on a change.
    private var shownEdge: (header: PickPresenceHeader, color: String)?

    package init(display: PickPresenceDisplay) { self.display = display }

    /// An Agent call (`dsctl pick …`, `dsctl agent …`) arrived or was answered: starts the session if `starts`, and
    /// keeps a running one on for another `idleTimeout`.
    package func called(starts: Bool = true) {
        if starts { _ = apply(state.called(busy: isBusy())) }
        armIdle()
    }

    /// An announcement is being made. Returns how long the session-start cue lasts (0 when none played), so the
    /// announcement's own cue can follow it instead of cutting it off.
    package func announced(_ what: PickAnnouncement) -> Double {
        let lead = apply(state.announced(pid: what.pid, bringsForward: what.kind == .activate && what.pid != AgentPickService.noProcess, asks: what.asks, step: what.step,
                                         why: what.why, token: what.token, boxes: what.boxes))
        let busy = isBusy()
        if busy { idleSerial += 1 } else { busyChanged(false) }
        return lead
    }

    /// The step in hand ended: a single act's reply, a script's step, a bring-forward. `why`: its own, for a step that
    /// was refused before it was announced.
    package func stepEnded(_ end: PickStepEnd, why: String? = nil) {
        _ = apply(state.stepEnded(end, why: why))
    }

    /// The person allowed the step, and nothing holds it.
    package func approved() { _ = apply(state.approved()) }

    /// Called whenever the service's progress may have changed: the glow's level follows, and the idle timeout runs
    /// only while nothing is in progress.
    package func busyChanged(_ busy: Bool) {
        _ = apply(state.busy(busy))
        armIdle()
    }

    /// An Agent action waits for the person to be still (`true`), or no longer does: the strip says so
    /// and the glow calms while it waits. The hold's own cues are played by the hold (state/PickHold.swift).
    package func holding(_ on: Bool) {
        _ = apply(state.holding(on))
        if !on { busyChanged(isBusy()) }
    }

    /// The session ends now (takeover, cancel, target cleared). The end cue waits `lead` seconds so it does not cut
    /// off a cue that just played (the takeover's).
    package func end(_ why: PickSessionEnd, lead: Double = 0) {
        idleSerial += 1
        let step = state.ended()
        guard !step.changes.isEmpty else { return }
        log(why.log)
        draw(step)
        guard lead > 0 else { playCue(step); return }
        after(lead) { [weak self] in self?.playCue(step) }
    }

    private func armIdle() {
        idleSerial += 1
        guard state.controlling, !isBusy() else { return }
        let serial = idleSerial
        after(idleTimeout) { [weak self] in
            guard let self, serial == self.idleSerial, !self.isBusy() else { return }
            self.end(.idle)
        }
    }

    /// The target binding changed (`pinnedApp`): its pid and name, or nil when cleared.
    package func bind(_ target: (pid: ProcessID, name: String)?) {
        let step = state.bind(target?.pid)
        guard !step.changes.isEmpty else { return }
        if let target {
            log(L10n.t("pick.presence.log.targetOn.status", ["app": target.name]))
        } else if let targetName {
            log(L10n.t("pick.presence.log.targetOff.status", ["app": targetName]))
        }
        targetName = target?.name
        _ = apply(step)
    }

    /// An app quit; when it is the target its glow goes out (the binding stays, so the next call says it exited).
    package func appQuit(_ pid: ProcessID) {
        let step = state.appQuit(pid)
        guard !step.changes.isEmpty else { return }
        log(L10n.t("pick.presence.log.targetQuit.status", ["app": targetName ?? "pid:\(pid)"]))
        _ = apply(step)
    }

    /// Draws `step` and plays its cue; returns the cue's length when it played.
    private func apply(_ step: PickPresence.Step) -> Double {
        if step.cue == .controlOn { log(L10n.t("pick.presence.log.sessionOn.status")) }
        draw(step)
        return playCue(step)
    }

    /// The permissions, the configuration or the Agent's target changed (a notification, not polling): while the
    /// session is on, the edge is redrawn when its colour or warning changes.
    package func refreshTone() {
        guard let level = state.session, let shownEdge else { return }
        let next = edgeLook()
        guard next.header != shownEdge.header || next.color != shownEdge.color else { return }
        drawEdge(level)
    }

    private func edgeLook() -> (header: PickPresenceHeader, color: String) {
        let tone = tone()
        return (PickPresenceHeader.current(why: state.why, steps: state.rows, tone: tone, clear: state.clear), tone.color(healthy: color()))
    }

    private func drawEdge(_ level: PickControlLevel?) {
        guard let level else {
            shownEdge = nil
            display.showEdge(nil, level: .idle, color: color())
            onEdge(false)
            return
        }
        let look = edgeLook()
        shownEdge = look
        display.showEdge(look.header, level: level, color: look.color)
        onEdge(true)
    }

    private func draw(_ step: PickPresence.Step) {
        for change in step.changes {
            switch change {
            case .edge(let level): drawEdge(level)
            case .target(let pid): display.showTarget(pid, color: color())
            case .pulse(let pid): display.pulseTarget(pid, color: color())
            }
        }
    }

    @discardableResult
    private func playCue(_ step: PickPresence.Step) -> Double {
        guard let which = step.cue.map(Self.cue) else { return 0 }
        return cue(which) ? which.length : 0
    }

    package static func cue(_ cue: PickPresence.Cue) -> AgentPickCue {
        switch cue {
        case .controlOn: return .controlOn
        case .controlOff: return .controlOff
        case .targetOn: return .targetOn
        case .targetOff: return .targetOff
        }
    }
}

extension AgentPickService {
    /// Something the Agent started is in progress: a session (not the ring lingering after a direct act), a
    /// `pick run`, or a bring-forward. A request queued behind the person's own selection layer is not (yet).
    package var isControlling: Bool {
        if scriptAbort != nil || activatingTargetPid != nil { return true }
        guard let active else { return false }
        if case .directLingering = active.kind { return false }
        return true
    }

    /// Plays an announcement's cue `lead` seconds from now (after the glow-on cue), or now; `played` says whether the
    /// voice coil took it, once it really played (never before).
    package func playCue(_ which: (AgentPickCue, Double), after lead: Double, _ played: @escaping (Bool) -> Void) {
        guard lead > 0 else { played(cue(which.0, which.1)); return }
        after(lead) { [self] in onMain { played(self.cue(which.0, which.1)) } }
    }
}
