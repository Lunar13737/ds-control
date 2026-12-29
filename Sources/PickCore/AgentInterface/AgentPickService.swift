// PICK-AGENT / PICK-EGO: the facade of the Agent pick service — its injectable environment and the state the modules
// share. Behaviour lives in the modules beside it: wiring/ (attach), entry/ (controller frames), state/ (targeting,
// snapshots, sessions, the single execution path PickRun, pick run scripts, adapters), checker/ (preflight) and
// history/ (the call record).

import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class AgentPickService {
    package struct Timing: Equatable {
        /// `direct`: brief pre-act window where `Create + Options` aborts before click, plus post-act ring linger (~0.35s total).
        package var directLead = 0.12
        package var directLinger = 0.23
        /// `confirm` / `guide` / queued maximum wait before returning `TIMEOUT`.
        package var requestTimeout = 60.0
        /// Reuse cached read snapshot for pagination/filtering within this window when frontmost target is unchanged.
        package var snapshotTTL = 30.0
        /// Repeating 3-pulse burst (3 pulses in 1.0 s + 0.5 s rest = 1.5 s cycle) while waiting for user approval/choice.
        package var askRepeatInterval = AgentPickCue.askPulseCycle
        /// Smooth ratchet-synced page scroll cadence (~5 steps per page matching the 5-detent `agent-pick-scroll` cue).
        package var scrollStepsPerPage = 5
        package var scrollStepInterval = 0.048
        package var scrollSettleDelay = 0.14
        package var scrollPageFraction = 0.75
        /// Short settle window after element action before capturing the post-action delta snapshot.
        package var postActSettleDelay = 0.10
        /// Additional settle window when the initial post-action read sees no UI diff yet (e.g. Electron/React async popover/route commit).
        package var postActRetryDelay = 0.18
        /// Breathing gap between consecutive `direct`-tier steps in `dsctl pick run`.
        package var scriptStepGap = 0.08
        /// Polling interval for `wait` steps in `dsctl pick run`.
        package var waitPollInterval = 0.25
        /// How long bringing a pinned or `--app` background target forward may take. The answer comes from the
        /// system's front-app notification; this is the one deadline, not a polling interval.
        package var activationTimeout = 0.85
        /// How long a started app may take to show its window (below `ToolWire.clientTimeout`), and how long its window may
        /// stay behind the others before it is taken as it is: an action brings it forward.
        package var startTimeout = 12.0, startBehind = 1.5
        /// Stick deflection thresholds used only when navigating candidates inside `guide` tier.
        package var guideStickPush: Float = 0.6
        package var guideStickRecentre: Float = 0.35
    }

    /// Emergency takeover chord: holding `Create` (`.options` in `PadButton`) and `Options` (`.menu` in `PadButton`) together.
    package static let takeoverChord: Set<DesktopInput.Button> = InputCoordinator.takeoverChord

    package static let shared = AgentPickService()
    package init() {}

    package var timing = Timing()
    /// Every act / scroll / run call and how it ended, refusals included (newest last; `history/PickCallLog.swift`).
    package var callLog: [PickCallRecord] = []
    package var axSource: PickSourcing? { didSet { hookAX() } }
    package var webBridge: WebBridge?
    package var overlay: PickOverlay?
    package var permissions: AgentPermissions = .shared
    package var stillnessGuard: AgentStillnessGuard?
    package var speech: AgentSpeechPlaying = NoAgentSpeech()
    package typealias AppRef = (pid: ProcessID, bundle: String?, name: String?)

    // The system and the real input: inert here, the live adapters are installed by wiring/ (`installLiveAdapters`).
    package var frontmost: () -> AppRef? = { nil }
    package var runningApps: () -> [AppRef] = { [] }
    /// Brings an app forward; takes the bring-forward's announcement (F7: nothing is performed unannounced).
    package var activateApp: (Announced, ProcessID) -> Bool = { _, _ in false }
    /// Starts an installed app by its id, with the App's own `open`; false when it was refused.
    package var openApp: (Announced, String) -> Bool = { _, _ in false }
    /// The stronger bring-forward (LaunchServices) tried once when the first did not take; nil: none (tests).
    package var escalateActivation: ((Announced, ProcessID) -> Bool)?

    /// Calls back with the process id of each app that quits, for as long as the returned observer is kept.
    package var observeQuit: (@escaping (ProcessID) -> Void) -> NSObjectProtocol? = { _ in nil }

    package var ownPid: ProcessID = ProcessInfo.processInfo.processIdentifier
    package var isBrowser: (String?) -> Bool = { WebBrowsers.contains($0) }
    package var isUserLayerOpen: () -> Bool = { false }
    package var onTakeover: () -> Void = {}
    package var screens: () -> [CGRect] = { [] }
    package var highlightColor: () -> String = { Configuration.live.appearance.web }
    package var swapConfirm: () -> Bool = { Configuration.live.parameters.swapConfirm }
    package var speechEnabled: () -> Bool = { Configuration.live.agent.speech }
    package var stepDelay: () -> Double = { Configuration.live.parameters.agentStepDelay }
    package var uiLanguage: () -> String = { L10n.appLanguage }
    /// One native scroll step at a point; takes the scroll's announcement.
    package var nativeScroll: (Announced, Double, Double, CGPoint) -> Void = { _, _, _, _ in }
    /// The real click at a page's `realClick` point (D1).
    package var realClick: (Announced, CGPoint) -> Void = { _, _ in }
    /// GO-6: the pointer a drag moves (`PickDragPointer.live`, wired in PickWiring).
    package var dragPointer = PickDragPointer.none
    /// GO-6: the drag holding the button now, if any (a locked screen cancels it before held input is let go).
    package weak var runningDrag: PickDrag?
    /// F32: the app owning the top window under a point, checked just before a page's real click. Nil: not known.
    package var windowOwnerAt: (CGPoint) -> (pid: ProcessID, name: String?)? = { _ in nil }
    /// D1 write fallback: pastes `text` into the focused field (⌘A first for `fill`) and puts the person's clipboard
    /// back; `done` once the clipboard is restored.
    package var pasteText: (Announced, String, PickTextMode, @escaping () -> Void) -> Void = { _, _, _, done in done() }
    /// PICK-KEYS: one key combination (key codes, modifiers and one key) to whatever has the keyboard; one line of
    /// text typed as key events; text onto the clipboard (false: the clipboard did not take it); the clipboard as read.
    package var sendKeys: (Announced, [Int]) -> Void = { _, _ in }
    package var typeKeys: (Announced, String) -> Void = { _, _ in }
    package var clipboardWrite: (Announced, String) -> Bool = { _, _ in false }
    package var clipboardRead: () -> CLIPickClipboard = { CLIPickClipboard(text: nil) }
    /// Plays an Agent cue; false when the voice coil did not take it (use `cue(_:_:)`, which records that).
    package var emitCue: (AgentPickCue, Double) -> Bool = { cue, pan in cue.emit(pan: pan) }
    /// This Mac's controller is here (connected and not driving another Mac). The live one is set by wiring/.
    package var controllerHere: () -> Bool = { true }
    /// Why a cue did not play while the controller is here: a locale key, or nil for the voice coil not taking it.
    package var cueFailureReason: (AgentPickCue) -> String? = { _ in nil }
    /// Phase-3 hook (N1 screen-edge glow, N4 target glow): every announcement, as it is made.
    package var onAnnounce: (PickAnnouncement) -> Void = { _ in }
    package var emitWebCue: (WebCue, Double) -> Void = { cue, pan in _ = HapticEvents.shared.emit(cue.event, pan: pan) }
    package var now: () -> Date = Date.init
    package var onMain: (@escaping () -> Void) -> Void = {
        AppEngine.loop.onEngine($0)
    }
    package var after: (Double, @escaping () -> Void) -> Void = { delay, work in
        AppEngine.loop.schedule(after: delay, work)
    }
    package var log: (String) -> Void = { line in
        print(line)
        KeyLog.shared.record(line)
    }

    /// The last read; its app and page are the Agent's target for the glow's tone (N1).
    package var cached: LoadedSnapshot? { didSet { presence?.refreshTone() } }
    package var active: ActiveSession? {
        didSet {
            presence?.busyChanged(isControlling)
            dropHoldIfOver()
        }
    }
    package var queued: QueuedRequest?
    package var scriptAbort: ((String, String) -> Void)? { didSet { presence?.busyChanged(isControlling) } }
    /// `dsctl go` running: ○ stops it after the line in hand (`STOPPED_BY_PERSON`).
    package var scriptPersonStop: (() -> Void)?
    /// GO-5: a `dsctl go` run is going: the pace and feel of the line in hand (state/PickGoFeel.swift).
    package var goFeel: PickGoFeel?
    /// GO-5: the run's light (state/PickGoLight.swift); inert here, live from wiring/.
    package var goLight: (GoLightEvent) -> Void = { _ in }
    /// `dsctl go` waiting for the screen to settle after a line: called at the next accessibility change.
    package var axChangeWaiters: [() -> Void] = []
    /// The screen is locked, asleep, or another session is in front (live: `SessionAvailability`; state/PickScreenLock).
    package var screenLocked: () -> Bool = { false }
    /// Lets go of every key and mouse button held down (live: the coordinator's interrupt and `Desktop`).
    package var releaseHeldInput: () -> Void = {}
    /// Keys and mouse buttons held down now, for the status line (`cmd`, `mouse-left` …).
    package var heldInputs: () -> [String] = { [] }
    /// A monotonic clock in seconds, for the status line.
    package var uptime: () -> Double = { AppEngine.clock.now }
    /// The screen was locked since the Agent's last call (said once, when it is open again).
    package var lockSeen = false
    package var nextToken = 1
    package var frontObserver: NSObjectProtocol?
    /// Sticky target app pinned via `dsctl pick target <app>` so reads stay in the background without stealing focus
    /// and actions auto-activate the pinned app cleanly.
    package var pinnedApp: AppRef? {
        didSet {
            presence?.bind(pinnedApp.map { ($0.pid, displayName($0)) })
            presence?.refreshTone()
        }
    }
    /// Most recently focused non-DS-Control app before the current frontmost app (e.g. Chrome before switching to chat).
    package var previousApp: AppRef?
    package var lastObservedFront: AppRef? { didSet { presence?.refreshTone() } }
    package var activatingTargetPid: ProcessID? { didSet { presence?.busyChanged(isControlling) } }
    /// The bring-forward in progress (`ensureFrontmost`): settled by the front-app notification or its deadline.
    package var pendingActivation: PendingActivation?
    package var activationSerial = 0
    /// N1 / N4: the screen-edge glow while the Agent is in control, and the target app's glow (state/PickPresenceCalls).
    package var presence: PickPresenceControl?
    /// `agentActs` (state/PickPresenceCalls.swift).
    package var acting: String?, onWorking: (String?) -> Void = { _ in }
    package var quitObserver: NSObjectProtocol?
    /// Collaboration: the Agent action waiting for the person to be still (state/PickHold.swift), and what the person
    /// did since the Agent's last call (state/PickPersonChanges.swift). The live input monitors are kept here.
    package var hold: PickHold?
    /// Unattended without the controller: said once per control session (state/PickControllerAway.swift).
    package var controllerAwaySaid = false
    package var controllerAwayNotePending = false
    package var holdSerial = 0
    package var person = PickPersonLog()
    package var personMonitors: [Any] = []

    // Controller input state for edge detection & hiding swallowed buttons
    package var lastButtons: Set<DesktopInput.Button> = []
    package var lastGuideStickDeflected = false
    package var guideStickNeedsCentre = false
    package var swallowedButtons: Set<DesktopInput.Button> = []

    package func hookAX() {
        axSource?.onRefresh = { [weak self] snap in
            self?.onMain { self?.axDidRefresh(snap) }
        }
    }

    package static func cliMsg(_ key: String, _ values: [String: Any] = [:]) -> String {
        L10n.using(CLIEngine.language) { L10n.t(key, values) }
    }

    /// An element's label for a reply, or the dictionary's word for "no name" (in the reply's language).
    package static func labelOrUnnamed(_ label: String) -> String {
        label.isEmpty ? cliMsg("cli.pick.unnamed.label") : label
    }

    /// Hard-bounded effective reaction window for `direct`-tier steps (never below 0.25 s).
    package func effectiveStepDelay(override: Double? = nil) -> Double {
        let range = Configuration.Parameters.agentStepDelayRange
        let raw = override ?? stepDelay()
        guard raw.isFinite else { return Configuration.Parameters.agentStepDelayDefault }
        return min(range.upperBound, max(range.lowerBound, raw))
    }
}
