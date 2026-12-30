import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// One production entry for HID changes, input, cleanup and reconnection. All calls are main-queue serial.
/// The controller is exactly one eligible HID endpoint; every input (buttons, sticks, triggers, touch, the voice
/// button) is a decoded `PadFrame`, the same on USB and Bluetooth.
package final class ConnectionRuntime {
    private let hid: HIDConnection, desk: DesktopControl, feedback: any ControllerFeedback
    private let inputTimer: () -> ((Double) -> Void)?
    private let tasks: ConnectionTasks, cleanupTasks: ConnectionTasks
    private let touchTasks:ConnectionTasks, handBackTasks:ConnectionTasks
    /// Whether the front app gets the controller (a game): DS Control then lets go of it entirely, seize included,
    /// and takes it back when another app comes to the front. Everywhere else the App holds it seized.
    /// The front app as `HandBack` sees it; the list is the Global configuration's `handBack`.
    package var frontAppDetails: () -> HandBack.App? = { nil }
    package private(set) var handedBack=false
    private var touchpad:TouchpadPress
    private var mappingConfiguration:Configuration
    /// Global with every app layer. The session runs `global.effective(for:activeProfile)`.
    private var global:Configuration
    package private(set) var frontApp:String?
    package private(set) var activeProfile:String? {didSet {desk.coordinator.profile=activeProfile}}   // PROFILE-VIEW §18: whose feels
    private var appObserver:Cancellation?
    private var touchTarget:InputCoordinator.Target?
    private var preparingTouch:UUID?
    private var checkingTouch=false
    package private(set) var immediateVoiceFeedback=false
    private let voice: DictationInput
    private let voiceButtonName: String, desktop: Bool, useHIDLight: Bool
    /// `dictation.autoSend`; main keeps it current with the configuration in effect.
    package var autoSend: Bool
    private let onFeedback: ([DesktopInput.Output]) -> Void, notice: (String) -> Void
    package private(set) var device: PadDevice?
    /// The host owns the event source and permission checks. This connection owns every
    /// desktop effect, including cancellation, regardless of the selected controller.
    package var xboxOutputAllowed: () -> Bool = { true }
    package var xboxPulse: (Double, Double, Double) -> Bool = { _, _, _ in false }
    package var xboxStopPulse: () -> Void = {}
    package var onXboxStop: () -> Void = {}
    /// The guide needs transitions, including a complete tap between two
    /// display ticks. It reads the physical frame without advancing the desk.
    package var onXboxSample: () -> Void = {}
    package var xboxResumeRequested: () -> Void = {}
    /// A preference restricts which physical source may own the desktop.
    /// An offline editor must not manufacture a connected controller.
    package enum InputFamily: String { case auto, xbox, dualsense }
    package private(set) var inputFamily: InputFamily = .auto
    private var sonyNeedsNeutral = false
    package private(set) var xboxActive = false
    package private(set) var xboxTransport: ControllerTransport = .bluetooth
    package private(set) var xboxSessionID = ""
    package var xboxIsPaused: Bool { xboxActive && (xboxStopped || xboxBlocked || xboxRevoked || handedBack) }
    package var xboxAwaitingNeutral: Bool { xboxActive && accepting && !xboxReady }
    /// Explain exactly why practice cannot move or click. Never unlock a
    /// stopped session or change someone's active app profile for a lesson.
    package var xboxPointerBlock: String {
        if !xboxActive { return "disconnected" }
        if handedBack { return "game" }
        if !xboxOutputAllowed() { return "access" }
        if xboxIsPaused || !accepting { return "paused" }
        if xboxAwaitingNeutral { return "neutral" }
        if !desktop || !desk.coordinator.session.state.enabled { return "desktop" }
        if !desk.coordinator.session.state.sticksEnabled { return "sticks" }
        if activeProfile != Configuration.selfApp {
            let base = mappingConfiguration.base
            if base["cross"] != .mouse_left || base["circle"] != .mouse_right || base["leftStick"]?.interface == true { return "mapping" }
        }
        return ""
    }
    package enum XboxWait { case buttons, triggers, leftStick, rightStick }
    package var xboxWait: XboxWait? {
        guard xboxAwaitingNeutral, let sample = xboxRaw else { return nil }
        return XboxCentering.waiting(sample)
    }
    private var xboxCentering = XboxCentering()
    private var xboxStopped = false, xboxBlocked = false, xboxReady = false
    private var xboxRevoked = false, xboxTalking = false, hidDeferred = false
    private var xboxRaw: ControllerSample?
    private var xboxChord = XboxChord()
    /// When the latest frame arrived. A wireless link that goes quiet for `staleAfter` drops its input, and the
    /// controls must all be released before any input is delivered again (`rearming`).
    private var frameTime=0.0, rearming=false
    /// Bluetooth streams a report every few ms, so a quarter second of silence means the controller is gone. A
    /// controller on the other Mac arrives over TCP: Wi-Fi stalls of several hundred ms are ordinary there and every
    /// report still arrives, in order, so the held state resumes as it was. A link that is really gone is ended by
    /// the handoff link itself (keepalive, `leave`), which removes the controller and releases everything.
    /// DUO-TALK (B4): 1.5 s was too short. A stale link rearms, and rearming ends a held dictation without sending
    /// (a toggled one has nothing held, so it survived). The gaps come right when the hold starts: the owner opens
    /// its microphone on its main thread (USB: an audio engine; Bluetooth: microphone audio on the radio that Wi-Fi
    /// shares), and the input it forwards waits behind that. The bound is now past the link's own keepalive
    /// (2 s idle + 3 × 1 s), so a dead link is still ended by the link; this only covers an app that stopped sending.
    package static func staleAfter(_ transport:ControllerTransport) -> Double { transport == .remote ? 6 : 0.25 }
    /// DUO-TALK: a forwarded report later than this after the one before is logged, so real gaps can be measured.
    package static let remoteGapNotice=0.5
    /// DUO-TALK: the touchpad's stroke timing for a controller on the other Mac, from the controller's own clock.
    private var touchClock=TouchpadInput.SensorClock()
    private var epoch=0, voiceArmed=true, stopped=false, started=false, cleaning=false, transitioning=false, dirty=false
    private var lastState="waiting"
    private var cancelInput: (() -> Void)?
    package private(set) var accepting=false
    private var configurationPaused=false
    private var touchNeedsRelease=false
    /// R11: the latest first contact, and the quadrant (1 top right, counterclockwise) it gave the current press.
    private var touchContact:TouchpadInput.Contact?,touchQuadrant=1
    package var onConfigurationCleanup:(()->Void)?
    package var onSuspend: () -> Void = {}
    /// REC-LEVEL (F1): the controller went away while dictation was held (not a configuration change).
    package var onVoiceLost: () -> Void = {}
    package var onResume: (PadDevice) -> Void = { _ in }
    /// Before the dictation key goes down: whoever records already is not the dictation.
    package var onVoiceStarting: () -> Void = {}
    package var onVoiceStarted: () -> Void = {}
    package var onVoiceCaptureStarted: () -> Void = {}
    package var onVoiceStopped: () -> Void = {}
    package var onVoicePhysical: (PadDevice,Bool) -> Void = { _,_ in }
    /// Whether the App now holds a Bluetooth controller (the helper publishes the plug-in's devices only then).
    package var onBluetoothPresence: (Bool) -> Void = { _ in }
    package let capture: BluetoothCapture
    package let speaker: BluetoothSpeaker
    private let link: (Bool) -> Void
    /// BT-RHYTHM: whether the 7.5 ms rhythm really took on this connection (LinkRhythmWatch.swift).
    private var rhythm=LinkRhythmWatch()
    private let rhythmTasks: ConnectionTasks
    package var onTouchpadSpace:(PadDevice)->Void = {_ in}
    package var onTouchpadAction:(PadDevice,Configuration.Action)->Void = {_,_ in}
    package var onStatusContext: () -> Void = {}
    /// TSK-REMIND: every decoded frame, with the scheduler's time (battery, active time).
    package var onFrame: (PadFrame, Double) -> Void = { _, _ in }
    /// TSK-REMIND R5: the reminder intervals are Global only.
    package var globalParameters: Configuration.Parameters { global.parameters }
    package var desktopEnabled: Bool { desktop }
    deinit { appObserver?.cancel() }

    package init(host: ConnectionHost, hid: HIDConnection, scheduler: ConnectionScheduler = .live, voice: DictationInput,
         voiceButtonName: String, autoSend: Bool, desktop: Bool=true, useHIDLight: Bool=true,
         onFeedback: @escaping ([DesktopInput.Output]) -> Void, notice: @escaping (String) -> Void = { print($0) },
         configuration:Configuration = .builtIn, audio:BluetoothAudioRegion = .none) {
        capture=BluetoothCapture(port:.init(open:{hid.beginCapture()},reopen:{hid.openMicrophone()},close:{hid.endCapture()},
            begin:audio.begin,pulled:audio.pulled,write:audio.write),decoder:host.decoder(),scheduler:scheduler)
        speaker=BluetoothSpeaker(port:.init(available:audio.speakerAvailable,read:audio.speakerRead,skip:audio.speakerSkip,
            stream:{hid.streamSpeaker($0)},prepare:{_=hid.prepareSpeaker()}),encoder:host.encoder())
        link=audio.link
        desk=host.desk; feedback=host.feedback; inputTimer=host.inputTimer
        self.hid=hid; self.voice=voice; self.voiceButtonName=voiceButtonName; self.autoSend=autoSend
        self.desktop=desktop; self.useHIDLight=useHIDLight
        self.onFeedback=onFeedback; self.notice=notice
        voice.useScheduler(scheduler)
        tasks=ConnectionTasks(scheduler); cleanupTasks=ConnectionTasks(scheduler); rhythmTasks=ConnectionTasks(scheduler)
        touchTasks=ConnectionTasks(scheduler);handBackTasks=ConnectionTasks(scheduler);touchpad=TouchpadPress(threshold:configuration.parameters.touchpadHoldThreshold)
        mappingConfiguration=configuration;global=configuration
        frontApp=host.foreground.current?.id
        desk.coordinator.onTouchpadContext={ [weak self] force,owner in self?.touchContextChanged(force:force,owner:owner) }
        desk.coordinator.onSettled={ [weak self] in self?.followFrontApp() }
        desk.coordinator.onPadChanged={ [weak self] in self?.followFrontApp() }
        desk.coordinator.ownKeys={ [weak self] in self.map {.init($0.global.effective(for:Configuration.selfApp))} ?? .shipped }
        appObserver=host.foreground.onChange { [weak self] app in self?.frontAppChanged(app?.id) }
        hid.tasks=ConnectionTasks(scheduler)
        // On the HID thread for this Mac's controllers (BT-CAPTURE D1): the capture decodes there, the forward to the
        // other Mac goes through the main thread as before.
        hid.microphonePacket={ [weak self] packet in
            guard let self else { return }
            if self.capture.forwarding { onMainThread { [weak self] in _=self?.forwardMicrophone(packet) } }
            self.capture.packet(packet)
        }
        hid.microphonePCM={ [weak self] in self?.capture.pcm($0) }
        capture.log=notice
        // MIC-GATE: the lease opens the Bluetooth microphone only while DS Control itself records (MicrophoneNeed.swift).
        MicrophoneNeed.shared.reset(); MicrophoneNeed.shared.onChange={ [weak self] in self?.capture.need($0) }
        // The start cue plays when the hold starts, as over USB (hardware 2026-11-19: waiting for the capture took
        // half a second to a second). The App is the only writer, so the coils play through the seize.
        capture.onReady={ [weak self] in self?.notice(L10n.t("app.connectionLifecycle.captureReady.status")) }
        hid.onLend={ [weak self] in self?.notice(L10n.t("app.connectionLifecycle.lent.status")) }
        hid.onChange={ [weak self] in
            guard let self else { return }
            if self.cleaning { _=self.releaseOwned() }
            self.reconcile()
        }
    }
    package func start() {
        guard !stopped,!started else { return }
        started=true; followFrontApp()
        rebuildHIDDiscovery()
        reconcile()
    }
    /// Apply before changing the host's GameController subscription. A fresh
    /// Xbox attach will publish its own sample. Never reset the stop latch here.
    package func selectInputFamily(_ family: InputFamily) {
        guard !stopped, family != inputFamily else { return }
        if inputFamily == .xbox, family == .auto, !xboxActive { sonyNeedsNeutral = true }
        inputFamily = family
        if configurationPaused { hidDeferred = true }
        if family == .dualsense, xboxActive {
            xboxConnected(false)
            return
        }
        guard started else { return }
        if !configurationPaused { rebuildHIDDiscovery() }
        reconcile()
        onStatusContext()
    }
    /// R3: the session follows the front app's layer, swapping only once nothing is held (retried on every sample).
    package func frontAppChanged(_ bundleID:String?) {frontApp=bundleID;followFrontApp()}
    /// DS Control's own Profile while one of its pages is driven (main window in front and ready, or the memo panel);
    /// otherwise the front app's, if it has one that is on. DS Control in front with no page ready follows Global.
    private func profile(in configuration:Configuration) -> String? {
        if desk.coordinator.pad != nil,configuration.apps[Configuration.selfApp] != nil {return Configuration.selfApp}
        return frontApp.flatMap {$0 != Configuration.selfApp && configuration.apps[$0]?.enabled == true ? $0:nil}
    }
    /// Hands the controller to a game once nothing is held and no dictation runs (retried until then); the seize
    /// itself goes once the microphone is quiet (`HIDConnection.deactivate`).
    private func followHandBack() {
        handBackTasks.cancel()
        let wanted=started && HandBack.wanted(frontAppDetails(),list:global.handBack)
        guard wanted != handedBack,!stopped else { return }
        if !wanted { handedBack=false; notice(L10n.t("app.connectionLifecycle.returned.status")); reconcile(); return }
        // Xbox has no HID seize: a game receives the next edge immediately. End held keys on
        // that boundary rather than waiting for the game to see their releases first.
        guard !cleaning,!configurationPaused,xboxActive || (!voice.busy && !touchPressed && touchTarget==nil && desk.coordinator.atRest) else {
            handBackTasks.add(0.25) { [weak self] in self?.followHandBack() }; return
        }
        handedBack=true; notice(L10n.t("app.connectionLifecycle.handedToGame.status"))
        if device != nil { suspend() }
        state("handedBack"); onStatusContext()
    }
    private func followFrontApp() {
        followHandBack()
        feedback.front(app:Configuration.live.profileOff(frontApp) ? nil:frontApp,in:.live)   // CFG-TRIGGER: the front app's resting trigger effect
        let wanted=profile(in:global)
        guard wanted != activeProfile,!stopped,!cleaning,!configurationPaused,!touchPressed,touchTarget==nil,!voice.busy,
              desk.coordinator.atRest else {return}
        let next=global.effective(for:wanted)
        activeProfile=wanted
        desk.coordinator.replaceSession(configuration:next,at:tasks.scheduler.now())
        touchpad=TouchpadPress(threshold:next.parameters.touchpadHoldThreshold);mappingConfiguration=next;desk.touchConfiguration=next.parameters.touch
    }
    /// Construct the next generation before entering any fallible release boundary.
    package func configurationPublication(_ candidate:Configuration) -> ()->Void {
        let profile=profile(in:candidate),effective=candidate.effective(for:profile)
        // CFG-CORE: what is in effect from now on, with this launch's command-line overrides (`Configuration.live`).
        let live=candidate.applyingLaunch(Configuration.launchArguments)
        let session=desk.session.replacement(configuration:effective,rightThreshold:Float(live.parameters.safeThreshold))
        let touch=TouchpadPress(threshold:effective.parameters.touchpadHoldThreshold)
        return { [self] in
            desk.session=session;touchpad=touch;mappingConfiguration=effective;global=candidate;activeProfile=profile
            desk.touchConfiguration=effective.parameters.touch
            Configuration.live=live
            feedback.front(app:live.profileOff(frontApp) ? nil:frontApp,in:live)   // CFG-TRIGGER: a changed library or app table shows at once
        }
    }
    @discardableResult package func pauseConfiguration() -> Bool {
        guard !stopped else {return false}
        configurationPaused=true;touchNeedsRelease=true;desk.requireCenteredRecovery=true
        suspend(configurationChange:true)
        return !cleaning
    }
    package func resumeConfiguration() {
        guard !cleaning,!stopped else {return}
        configurationPaused=false;onConfigurationCleanup=nil
        if hidDeferred, !xboxActive { rebuildHIDDiscovery() }
        reconcile()
    }
    package var cleanupPending:Bool {cleaning}
    package var isStopped:Bool {stopped}
    package var hidCount:Int { inputFamily == .xbox ? 0 : hid.devices.count }
    package var deviceName:String? {device?.name}
    package var connectionState:String {
        if xboxActive {
            if handedBack { return "handedBack" }
            if cleaning { return "faulted" }
            if accepting,device?.isXbox == true { return "connected" }
            return "notDetected"
        }
        if inputFamily == .xbox { return cleaning ? "faulted" : "notDetected" }
        if accepting && hid.ready {return "connected"}
        if cleaning || hid.openError != nil || lastState=="faulted" {return "faulted"}
        if hid.devices.count>1 {return "ambiguous"}
        if handedBack,hid.devices.count==1 {return "handedBack"}
        return "notDetected"
    }
    /// Called only after suspension.
    package func discardDiscovery() { hid.stop(); state("waiting") }
    package func rebuildHIDDiscovery() {
        guard !stopped else { return }
        hidDeferred = xboxActive || inputFamily == .xbox
        if !hidDeferred { hid.start() }
    }
    package func guarded(_ action: @escaping () -> Void) -> () -> Void {
        let token=epoch
        return { [weak self] in guard let self,self.accepting,self.epoch==token else { return }; action() }
    }
    package func after(_ delay: Double, _ action: @escaping () -> Void) {
        guard accepting else { return }; tasks.add(delay,guarded(action))
    }
    package func every(_ interval: Double, _ action: @escaping () -> Void) {
        guard accepting else { return }; tasks.add(interval,repeating:interval,guarded(action))
    }
    /// The visible physical state can include a pending stop chord, even when desktop
    /// actions are suspended. Desktop timers read only the admitted frame below.
    package var frame: PadFrame? {
        if accepting, device?.isXbox == true, let raw = xboxRaw {
            return .xbox(raw, voiceButton: voiceButtonName, at: tasks.scheduler.now())
        }
        return admittedFrame
    }
    private var admittedFrame: PadFrame? {
        guard accepting,!rearming,let device,let frame=device.frame else { return nil }
        guard device.isXbox || device.transport == .usb || tasks.scheduler.now()-frameTime <= Self.staleAfter(device.transport) else { return nil }
        return frame
    }
    private func readInput(_ device:PadDevice)->DesktopInput.Snapshot { admittedFrame?.sample ?? .init() }
    private var touchPressed:Bool { admittedFrame?.pressed ?? false }

    /// Every decoded report. The first frame of a connection is the baseline: Desktop installs on it, so whatever is
    /// held at that moment is suppressed until released (`ConnectionInputGate`), and it produces no edges.
    private func accept(_ next:PadFrame,device:PadDevice,token:Int) {
        let previous=device.frame, arrived=tasks.scheduler.now()
        if device.transport == .remote, previous != nil, arrived-frameTime > Self.remoteGapNotice {
            notice(L10n.t("app.connectionLifecycle.remoteGap.status", ["ms": Int((arrived-frameTime)*1000)]))
            print(AppLogEvent.hopLate.rawValue)
        }
        if previous == nil { touchClock = .init() }
        // Reports from the other Mac come over TCP in bursts; their spacing is the controller's, not the arrival's.
        let touchTime=device.transport == .remote ? touchClock.time(sensor:next.state.timestamp,arrived:arrived) : arrived
        device.frame=next; frameTime=arrived
        if speaker.available { watchRhythm(next.state.timestamp,at:arrived) }
        if !device.isXbox { feedback.travel(l2:next.sample.l2,r2:next.sample.actualR2) }   // CFG-TRIGGER: vibration curves follow the zone
        desk.usage.frame(device)
        onFrame(next,frameTime)
        // Trigger bits are analog travel, not a press macOS acts on: a pulled trigger still lends (hardware 2026-11-19).
        if !device.isXbox {
            hid.observeInput(moving:previous.map { PadFrame.moved($0.state,next.state) } ?? false,held:!next.state.buttons.subtracting([.l2,.r2]).isEmpty)
        }
        if case .contacts(let points)=next.touch,let point=points.first {touchContact=point}
        guard let previous else {
            // The first frame is the controls' baseline (held inputs stay suppressed until released); like every
            // frame it is also a sample and may start a touch segment.
            install(device,first:next)
            guard desktop,accepting,epoch==token else {return}
            desk.receiveSample(next.sample,cause:.input)
            guard accepting,epoch==token,!touchNeedsRelease else {return}
            desk.coordinator.receiveTouch(next.touch,at:tasks.scheduler.now(),strokeTime:touchTime)
            return
        }
        if rearming {
            guard next.sample.controlsReleased,!next.pressed else {return}
            rearming=false;touchpad.cancel(pressed:false);voiceArmed=true
            if desktop {desk.receiveSample(next.sample,cause:.input)}
            return
        }
        if next.pressed && !previous.pressed || !next.state.buttons.subtracting(previous.state.buttons).isEmpty {
            let waited=voice.releaseNow()
            guard accepting,epoch==token else {return}
            // Nothing reached desktop input during the wait: it still has the button down that held the dictation.
            if waited,desktop {
                let down=previous.sample.actualR3 ?? false
                desk.receiveSample(previous.sample,cause:down == desk.session.r3Held ? .input:.r3(down))
                guard accepting,epoch==token else {return}
            }
        }
        if desktop {
            let down=next.sample.actualR3 ?? false
            desk.receiveSample(next.sample,cause:down == desk.session.r3Held ? .input:.r3(down))
            // Delivery may synchronously write HID, quarantine this endpoint and end the connection.
            guard accepting,epoch==token else {return}
        }
        let voiceDown=PadFrame.pressed(voiceButtonName,next.state),wasVoice=PadFrame.pressed(voiceButtonName,previous.state)
        if voiceButtonName != "touchpad",voiceDown != wasVoice {
            if !voiceDown {voiceArmed=true}
            if voiceArmed {
                let wasHeld=voice.held
                if voiceDown {_=startVoice()} else {stopVoice()}
                onVoicePhysical(device,voiceDown && !wasHeld && voice.held)
            }
            guard accepting,epoch==token else {return}
        }
        if next.pressed != previous.pressed {
            if voiceButtonName == "touchpad" {
                if !next.pressed {voiceArmed=true}
                if voiceArmed {onVoicePhysical(device,false);observeTouch(device)}
            } else {observeTouch(device)}
            guard accepting,epoch==token else {return}
        }
        if touchNeedsRelease {
            if case .contacts(let contacts)=next.touch,contacts.isEmpty {touchNeedsRelease=false}
            return
        }
        if desktop {desk.coordinator.receiveTouch(next.touch,at:tasks.scheduler.now(),strokeTime:touchTime)}
    }
    private func install(_ device:PadDevice,first:PadFrame) {
        voiceArmed = !PadFrame.pressed(voiceButtonName,first.state)
        touchpad.cancel(pressed:first.pressed);touchTarget=nil
        guard desktop else {return}
        desk.install(on:device,dryRun:desk.dryRun,onFeedback:onFeedback,
                        input:{ [weak self] in self?.admittedFrame?.sample },startTimer:false,now:tasks.scheduler.now)
        // R12: hold-to-talk bound to a button runs the same voice path as the voice button, after this input settles.
        desk.coordinator.holdDictation={ [weak self,weak device] start in
            self?.after(0) {
                guard let self,let device else {return}
                if start {if self.startVoice() {self.onVoicePhysical(device,true)}} else {self.stopVoice()}
            }
        }
    }
    /// Multi-Mac: while true for a report, the report goes to the other Mac and this Mac does not act on it.
    package var forward: (HIDInputReport) -> Bool = { _ in false }
    /// Multi-Mac: a Bluetooth microphone report the other Mac asked for. `true` means it went there.
    package var forwardMicrophone: ([UInt8]) -> Bool = { _ in false }
    private var forwarded: InputState?
    /// Control moved to the other Mac (true) or came back (false). Going drops everything held here, as a quiet link
    /// does; coming back waits until every control is released, so the press that sent control back does nothing here.
    package func forwardingChanged(_ on:Bool) {
        forwarded=nil
        if on { if device?.frame != nil, !rearming { rearm() } }
        else if accepting { feedback.flush() }  // this Mac's light and triggers again
    }
    /// A Bluetooth link that went quiet: drop held input, end a dictation without sending, rearm.
    private func checkStale() {
        guard let device,device.transport != .usb,device.frame != nil,!rearming,
              tasks.scheduler.now()-frameTime > Self.staleAfter(device.transport) else {return}
        rearm()
    }
    private func rearm() {
        rearming=true
        touchTasks.cancel();touchpad.cancel(pressed:true);touchTarget=nil
        desk.coordinator.resetPhysicalInput(at:tasks.scheduler.now())
        if voice.held {finishVoice(autoSend:false)}
    }
    @discardableResult package func startVoice(immediate:Bool=false,owner:UUID?=nil,checkStart:()->Bool = {true}) -> Bool {
        guard accepting,!xboxIsPaused,desk.enabled,!voice.held else { return false }
        onVoiceStarting()
        guard voice.start(at:tasks.scheduler.now(),voiceOwner:owner,checkStart:checkStart) else { return false }
        let token=epoch
        immediateVoiceFeedback=immediate
        defer {immediateVoiceFeedback=false}
        onVoiceStarted()
        // Feedback writes can synchronously revoke this session and finish cleanup.
        // Never resume the old stack by opening capture after that boundary.
        guard accepting,epoch==token,voice.held,desk.enabled,checkStart() else {
            if epoch==token {_=voice.shutdown()}
            return false
        }
        reportNeed()
        onVoiceCaptureStarted()
        return accepting && epoch==token && voice.held
    }
    /// Leases from the HAL plug-in (AudioHelper): its clients need the microphone and the speaker.
    package func audioLease(mic:Bool,speaker playing:Bool) { capture.lease(mic); speaker.lease(playing) }
    package func stopVoice() {
        guard accepting,voice.held else { return }
        finishVoice(autoSend:autoSend)
    }
    private func finishVoice(autoSend:Bool) {
        let token=epoch
        voice.stop(autoSend:autoSend,at:tasks.scheduler.now(),retryRelease:false)
        reportNeed()
        guard accepting,epoch==token else { return }
        onVoiceStopped()
    }
    private func touchValid(_ id:UUID?=nil,preparing:Bool=false) -> Bool {
        guard accepting,let device,let expected=touchTarget,
              preparing || !voice.busy else {return false}
        let current=desk.coordinator.touchpadTarget(physical:readInput(device),desktop:desktop,preparing:preparing)
        return current==expected && accepting && (id.map{touchpad.owns($0)} ?? true)
    }
    private func cancelTouch() {
        touchTasks.cancel();touchpad.cancel(pressed:touchPressed);touchTarget=nil
    }
    private func touchContextChanged(force:Bool,owner:UUID?) {
        guard accepting,!touchpad.committed,touchTarget != nil else {return}
        let own=owner != nil && owner==preparingTouch
        if force && !own {cancelTouch();return}
        // Reentrant external observations cannot hide a transient revocation.
        guard !checkingTouch else {cancelTouch();return}
        checkingTouch=true
        let allowed=touchValid(preparing:own)
        checkingTouch=false
        if !allowed {cancelTouch()}
    }
    private func observeTouch(_ controller:PadDevice,deadline:UUID?=nil) {
        guard accepting else {return}
        if desk.coordinator.recorder != nil {   // design 12.3: the pad only reports where it was pressed
            if controller.isXbox {
                desk.coordinator.touchRecording = touchPressed ? "touchpad" : nil
                return
            }
            let point=touchContact
            desk.coordinator.touchRecording=touchPressed ? "touchpadQ"+String(point.map {$0.y < 540 ? ($0.x >= 960 ? 1:2):($0.x < 960 ? 3:4)} ?? 1):nil
            return
        }
        if let deadline, touchpad.pending?.id != deadline {return}
        let pressed=touchPressed
        // KBD-MORE: while the floating keyboard is open, pressing the pad presses the cap with the focus.
        if deadline == nil,touchTarget == nil,desk.coordinator.padKeyboard.isOpen {
            touchpad.cancel(pressed:pressed);touchTasks.cancel()
            if pressed {_=desk.coordinator.keyboardTouchPress()}
            return
        }
        if touchTarget == nil,pressed,deadline == nil,touchpad.pending == nil,desk.coordinator.endDictationToggle() {
            touchpad.cancel(pressed:true);return   // R12: this press only ends the dictation toggle
        }
        if touchTarget == nil,pressed,!voice.busy {
            if let point=touchContact {touchQuadrant=point.y < 540 ? (point.x >= 960 ? 1:2):(point.x < 960 ? 3:4)}
            // Under the armed Return guard only voice input gets through.
            desk.coordinator.touchDictates=desk.coordinator.session.guarding &&
                [Bindings.Gesture.tap,.hold,.double].contains {touchAction($0).map(mappingConfiguration.dictates) == true}
            touchTarget=desk.coordinator.touchpadTarget(physical:readInput(controller),desktop:desktop)
            touchpad.doubleWindow=touchAction(.double) == nil ? nil:TriggerStage.doubleWindow
        }
        let actions: [TouchpadPress.Intent]
        if let deadline {
            actions=touchpad.deadline(deadline,pressed:pressed,allowed:touchValid(deadline),at:tasks.scheduler.now())
        } else {
            actions=touchpad.step(pressed:pressed,allowed:touchpad.committed || touchValid(),identity:UUID(),at:tasks.scheduler.now())
        }
        performTouch(actions,controller:controller)
        touchTasks.cancel()
        if let pending=touchpad.pending {
            let token=epoch
            touchTasks.add(max(0,pending.deadline-tasks.scheduler.now())) { [weak self,weak controller] in
                guard let self,let controller,self.accepting,self.epoch==token else {return}
                self.observeTouch(controller,deadline:pending.id)
            }
        }
    }
    /// What this press's zone does for `gesture`: the smallest bound zone holding the quadrant, else the whole pad.
    private func touchAction(_ gesture:Bindings.Gesture) -> Configuration.Action? {touchBinding(gesture)?.action}
    /// The same, with the place it is bound at (`base.touchpad`, `triggers.tap:touchTopLeft`) for its feel.
    private func touchBinding(_ gesture:Bindings.Gesture) -> (action:Configuration.Action,place:String)? {
        let zones = device?.isXbox == true ? ["touchpad"] :
            Bindings.touch.filter({$0.value.contains(touchQuadrant)}).sorted(by:{$0.value.count < $1.value.count}).map(\.key)
        for zone in zones {
            let slot=zone == "touchpad" && gesture != .double ? (gesture == .hold ? "touchpadHold":"touchpad"):nil
            if let slot,let action=mappingConfiguration.base[slot] {
                if action != .none {return (action,"base."+slot)}
                continue
            }
            let trigger=Bindings.Trigger(gesture,[zone])
            if let action=mappingConfiguration.triggers[trigger],action != .none {return (action,"triggers."+trigger.key)}
        }
        return nil
    }
    private func performMappedTouch(_ gesture:Bindings.Gesture,id:UUID,controller:PadDevice) {
        guard let expected=touchTarget,let action=touchAction(gesture) else {return}
        if desk.coordinator.touchDictates {
            guard mappingConfiguration.dictates(action) else {return}
            desk.coordinator.endGuard(at:tasks.scheduler.now())
        }
        let token=epoch
        let valid={self.accepting && self.epoch==token && self.touchpad.owns(id)}
        let sent:Bool
        if action == .space {
            sent=desk.coordinator.sendSpace(target:expected,desktop:desktop,physical:{self.readInput(controller)},valid:valid)
        } else if let plan=mappingConfiguration.plan(of:action) {
            sent=desk.coordinator.sendTouchKeys(KeyOutput.keys(of:plan),target:expected,desktop:desktop,
                                                   physical:{self.readInput(controller)},valid:valid)
        } else if let key=action.key {
            let (main,held)=DeskOutput.plan(key,configuration:mappingConfiguration)
            sent=desk.coordinator.sendTouchKey(key:main,modifiers:held,target:expected,desktop:desktop,
                                                  physical:{self.readInput(controller)},valid:valid)
        } else if let mouse=action.mouse {
            sent=desk.coordinator.sendTouchMouse(mouse,target:expected,desktop:desktop,
                                                    physical:{self.readInput(controller)},valid:valid)
        } else if let symbol=action.symbol {
            sent=desk.coordinator.sendTouchSymbol(symbol,target:expected,desktop:desktop,
                                                     physical:{self.readInput(controller)},valid:valid)
        } else if case .text(let text)=action {
            sent=desk.coordinator.sendTouchText(text,target:expected,desktop:desktop,
                                                   physical:{self.readInput(controller)},valid:valid)
        } else if action.opens || action == .handoff || action == .dictation_toggle || action == .memo_record || action == .keyboard_toggle || action == .aida_toggle || action.media != nil || mappingConfiguration.sequences[action.rawValue] != nil {
            sent=valid() && desk.coordinator.touchpadTarget(physical:readInput(controller),desktop:desktop)==expected
            if sent {desk.coordinator.performOther(action)}
        } else {sent=false}
        guard sent else {return}
        if let place=touchBinding(gesture)?.place {desk.coordinator.feel(place)}   // PROFILE-VIEW §18
        if gesture != .hold,action == .space {onTouchpadSpace(controller)}
        else {onTouchpadAction(controller,action)}
    }
    private func performTouch(_ actions:[TouchpadPress.Intent],controller:PadDevice) {
        for action in actions {
            switch action {
            case .space(let id):
                performMappedTouch(.tap,id:id,controller:controller)
                touchTarget=nil
            case .double(let id):
                performMappedTouch(.double,id:id,controller:controller)
                touchTarget=nil
            case .start(let id):
                if !desk.coordinator.touchDictates,let action=touchAction(.hold),action != .dictation,
                   let plan=mappingConfiguration.macros[action.rawValue],plan.mode == .hold {
                    // A held plan stays down until the finger lifts (`.stop`).
                    let token=epoch,expected=touchTarget
                    let began=expected.map { target in
                        desk.coordinator.startTouchHold(key:plan.key,target:target,desktop:desktop,
                            physical:{self.readInput(controller)},valid:{self.accepting && self.epoch==token && self.touchpad.owns(id)})
                    } ?? false
                    let follow=touchpad.acknowledgeStart(id,success:began)
                    if began,let place=touchBinding(.hold)?.place {desk.coordinator.feel(place)}   // PROFILE-VIEW §18
                    if began {onTouchpadAction(controller,action)}
                    performTouch(follow,controller:controller)
                    continue
                }
                if touchAction(.hold) != .dictation || mappingConfiguration.macros["dictation"]?.mode == .tap {
                    performMappedTouch(.hold,id:id,controller:controller)
                    touchTarget=nil
                    _=touchpad.acknowledgeStart(id,success:false)
                    continue
                }
                if voiceButtonName != "touchpad" {_ = touchpad.acknowledgeStart(id,success:false);touchTarget=nil;continue}
                let token=epoch
                preparingTouch=id
                let began=startVoice(immediate:true,owner:id,checkStart:{self.epoch==token && self.touchValid(id,preparing:true)})
                preparingTouch=nil
                guard epoch==token else {continue}
                let follow=touchpad.acknowledgeStart(id,success:began)
                if began {onVoicePhysical(controller,true)}
                performTouch(follow,controller:controller)
            case .stop:
                touchTarget=nil;desk.coordinator.stopTouchHold();stopVoice()
            }
        }
    }
    private func state(_ next: String) {
        guard next != lastState else { return }; lastState=next
        switch next {
        case "ambiguous": notice(L10n.t("app.connectionLifecycle.ambiguous.status"))
        case "faulted": notice(L10n.t("app.connectionLifecycle.faulted.status"))
        default: break
        }
    }
    private func reconcile() {
        guard started,!stopped,!configurationPaused,!handedBack else { return }
        guard !transitioning else { dirty=true; return }
        transitioning=true
        repeat { dirty=false; reconcileOnce() } while dirty && !stopped
        transitioning=false
    }
    private func reconcileOnce() {
        if xboxActive { reconcileXbox(); return }
        if inputFamily == .xbox {
            if device != nil { suspend() }
            state(cleaning ? "faulted" : "waiting")
            return
        }
        if hid.devices.count>1 { hid.prune() }
        let candidate=hid.devices.count==1 ? hid.devices.first:nil
        if accepting,device?.isXbox == false,let candidate,candidate==device?.id,!hid.quarantined(candidate) { return }
        if device != nil { suspend() }
        if cleaning { state("faulted"); return }
        if hid.openError != nil { state("faulted"); return }
        guard let candidate else { state(hid.devices.count>1 ? "ambiguous":"waiting"); return }
        guard !hid.quarantined(candidate) else { state("faulted"); return }
        epoch += 1
        feedback.prepare(scheduler:tasks.scheduler)
        guard hid.activate(candidate),let transport=hid.transport else { return }
        let device=PadDevice(id:candidate,transport:transport); self.device=device
        desk.usage.attach(device)
        let restored=desktop ? desk.session.state:DesktopInput.State(enabled:false,sticksEnabled:true,layer:.disabled)
        feedback.restore(restored,at:tasks.scheduler.now(),light:useHIDLight)
        let result=feedback.commit()
        guard result==HIDCode.success else { suspend(); state("faulted"); return }
        feedback.resume(enabled:desktop ? desk.enabled:true)
        guard hid.ready else { suspend(); state("faulted"); return }
        accepting=true; state("active")
        // A controller on another Mac has no speaker path yet (multi-mac-forwarding.md §6).
        capture.available=transport.viaPlugin; speaker.available=transport == .bluetooth
        // BT-SPEAKER D1: the 7.5 ms link rhythm for as long as the App holds a Bluetooth controller, so the speaker,
        // the microphone and the coils all get it (15 ms cannot carry a continuous voice). BT-RHYTHM: switched on
        // once the new link has settled, and switched again if the controller's own clock says it did not take.
        rhythm.reset()
        if speaker.available { holdRhythm(after:LinkRhythmWatch.settle) }
        onBluetoothPresence(transport.viaPlugin)
        if inputFamily == .dualsense { sonyNeedsNeutral = true }
        let token=epoch
        let inputTimer=inputTimer
        let cancel=hid.subscribeInput { [weak self,weak device] report in
            let timed=inputTimer(),inputStarted=timed == nil ? 0:AppEngine.clock.now
            defer {timed?(AppEngine.clock.now-inputStarted)}
            guard let self,let device,self.accepting,self.epoch==token,self.device === device,
                  !self.xboxActive, self.inputFamily != .xbox else {return}
            // A stick or finger may be down while switching controllers.
            // Wait for a complete neutral report, even before forwarding it.
            if self.sonyNeedsNeutral {
                guard let neutral = PadFrame.decode(report, voiceButton: self.voiceButtonName),
                      neutral.sample.controlsReleased, neutral.state.buttons.isEmpty,
                      neutral.touch == .contacts([]) || neutral.touch == .ignored else { return }
                self.sonyNeedsNeutral = false
                self.desk.requireCenteredRecovery = true
            }
            if self.forward(report) {
                // Multi-Mac: the other Mac decodes with its own settings. This Mac still lends the seize to macOS's
                // idle timer, so the controller does not drop after 15 minutes of use over there.
                if let frame=PadFrame.decode(report,voiceButton:self.voiceButtonName) {
                    let previous=self.forwarded; self.forwarded=frame.state
                    // The link's rhythm is this computer's to keep: a link that falls back to 15 or 30 ms while the other one
                    // is driven thins the reports sent there, and leaves no room for its microphone.
                    if self.speaker.available { self.watchRhythm(frame.state.timestamp,at:self.tasks.scheduler.now()) }
                    self.hid.observeInput(moving:previous.map { PadFrame.moved($0,frame.state) } ?? false,held:!frame.state.buttons.subtracting([.l2,.r2]).isEmpty)
                }
                return
            }
            guard let frame=PadFrame.decode(report,voiceButton:self.voiceButtonName) else {
                // A failed or malformed input report breaks the touch segment, so the next contact cannot jump.
                if self.desktop,!self.touchNeedsRelease,report.touchFrame == .invalid {
                    desk.coordinator.receiveTouch(.invalid,at:self.tasks.scheduler.now())
                }
                return
            }
            self.accept(frame,device:device,token:token)
        }
        if accepting,epoch==token {cancelInput=cancel} else {cancel()}
        every(1/120) { [weak self] in
            guard let self else {return}
            self.checkStale()
            self.reportNeed()
            if self.desktop {desk.tick()}
        }
        onResume(device)
        onStatusContext()
    }
    /// MIC-GATE: says while this connection's dictation is on (held, or toggled), so the Bluetooth microphone opens
    /// for it and for nothing else (MicrophoneNeed.swift). Read on every tick and right after a start or a stop.
    private var needHold=false,needToggle=false
    private func reportNeed() {
        let hold=accepting && voice.busy,toggle=accepting && desktop && desk.coordinator.stage.toggled
        if hold != needHold { needHold=hold; MicrophoneNeed.shared.set(.hold,hold) }
        if toggle != needToggle { needToggle=toggle; MicrophoneNeed.shared.set(.toggle,toggle) }
    }
    private func holdRhythm(after delay:Double) {
        let token=epoch
        rhythmTasks.add(delay) { [weak self] in
            guard let self,self.accepting,self.epoch==token,self.speaker.available else { return }
            self.link(true); self.rhythm.held(at:self.tasks.scheduler.now())
        }
    }
    private func watchRhythm(_ sensor:UInt32,at now:Double) {
        let step=rhythm.report(sensor:sensor,at:now,listening:capture.state != .idle)
        LinkRhythmReading.interval=rhythm.interval
        switch step {
        case .none: break
        case .reapply:
            notice(L10n.t("app.connectionLifecycle.rhythmAgain.status"))
            link(false); holdRhythm(after:LinkRhythmWatch.gap)
        case .stuck: notice(L10n.t("app.connectionLifecycle.rhythmStuck.status"))
        }
    }
    private func suspend(configurationChange:Bool=false) {
        let xboxTransition = device?.isXbox == true || xboxActive || inputFamily == .xbox
        accepting=false; epoch += 1
        rearming=false;frameTime=0
        cancelTouch();preparingTouch=nil
        if xboxTransition {
            xboxChord = .init(); xboxReady = false; xboxTalking = false
            _ = desk.coordinator.endDictationToggle()
            desk.coordinator.cancelRecording(at: tasks.scheduler.now())
            desk.coordinator.tester.cancel()
        }
        onStatusContext()
        feedback.suspend()
        cancelInput?(); cancelInput=nil
        tasks.cancel(); hid.deactivate()
        rhythmTasks.cancel(); rhythm.reset(); LinkRhythmReading.interval=nil
        capture.deviceGone(); if speaker.available { link(false) }; speaker.available=false
        if device?.isXbox == false,device?.transport.viaPlugin == true { onBluetoothPresence(false) }
        desk.shutdown(reason:"disconnect",cancelSwitch:!configurationChange)
        if !configurationChange && voice.held { onVoiceLost() }
        let voiceReady=voice.shutdown()
        reportNeed()
        feedback.clear()
        onSuspend()
        if let device { desk.usage.cancel(device,reason:"disconnect",remove:true) }
        device=nil
        cleaning = !voiceReady || !desk.coordinator.keyboard.ready || !desk.mouseReady
        if cleaning {
            cleanupTasks.cancel()
            for delay in [0.05,0.15,0.5] {
                cleanupTasks.add(delay) { [weak self] in
                    guard let self,self.cleaning,!self.stopped else { return }
                    if self.releaseOwned() { self.reconcile() }
                }
            }
            // A permission loss can outlast all quick retries. Keep trying only the pending
            // releases. A replacement controller cannot take over until these succeed.
            if configurationChange || xboxTransition {
                cleanupTasks.add(1,repeating:1) { [weak self] in
                    guard let self,self.cleaning,!self.stopped else {return}
                    if self.releaseOwned() {self.reconcile()}
                }
            }
        }
    }
    @discardableResult private func releaseOwned() -> Bool {
        desk.coordinator.keyboard.flush()
        desk.releaseMouseButtons()
        let voiceReady=voice.shutdown()
        cleaning = !desk.coordinator.keyboard.ready || !desk.mouseReady || !voiceReady
        if !cleaning {
            cleanupTasks.cancel()
            let completion=onConfigurationCleanup;onConfigurationCleanup=nil;completion?()
        }
        return !cleaning
    }
    package func stop() {
        guard !stopped else { return }; stopped=true
        suspend(); _=releaseOwned(); cleanupTasks.cancel(); tasks.cancel(); hid.stop()
        xboxActive = false; xboxRaw = nil; xboxSessionID = ""
    }
}

// MARK: - An event-driven Xbox in the same desktop session

extension ConnectionRuntime {
    /// Called before the first sample and immediately on removal. An attached Xbox owns
    /// this desktop even when paused. Sony endpoints discovered meanwhile stay unselected.
    package func xboxConnected(_ present: Bool, transport: ControllerTransport = .bluetooth) {
        let switching = present && xboxActive && xboxTransport != transport
        guard !stopped, !present || inputFamily != .dualsense, present != xboxActive || switching else { return }
        if switching { xboxRevoked = true }
        if present { xboxTransport = transport }
        xboxActive = present
        xboxSessionID = present ? UUID().uuidString : ""
        xboxRaw = nil
        xboxBlocked = false
        guard started else { return }
        if present { followHandBack() }
        reconcile()
        if !present, !configurationPaused { rebuildHIDDiscovery() }
        onStatusContext()
    }

    /// The Stop latch belongs to the host. Losing access never clears it. A reconnect,
    /// a permission change, the first-run guide and an application switch cannot clear it.
    package func xboxPaused(_ paused: Bool) {
        guard !stopped, paused || xboxRaw?.xboxStop != true else { return }
        xboxStopped = paused
        if xboxActive {
            if paused { xboxRevoke() } else { reconcile() }
            onStatusContext()
        }
    }

    /// A lock or sleep can have ended by the time the app receives its notification.
    /// Invalidate the old generation even if this instant's permission is good again.
    package func xboxRevoke() {
        guard !stopped, xboxActive else { return }
        xboxRevoked = true
        reconcile()
    }

    package func xboxInput(_ sample: ControllerSample) {
        guard !stopped, xboxActive else { return }
        let stopEdge = sample.xboxStop && xboxRaw?.xboxStop != true
        xboxRaw = sample.xboxValid ? sample : nil
        if stopEdge || xboxRaw == nil {
            // Forward only the stop to the existing Agent takeover guard, including
            // while recording, in a panel, or mid-dictation. Never bind this chord.
            if stopEdge {
                var takeover = DesktopInput.Snapshot(buttons: InputCoordinator.takeoverChord)
                _ = desk.coordinator.agentTakeoverFirst(&takeover, at: tasks.scheduler.now())
            }
            xboxPaused(true)
            onXboxStop()
            return
        }
        guard !sample.xboxStop, checkXboxPermit() else { return }
        onXboxSample()
        routeXbox(sample)
    }

    private func checkXboxPermit() -> Bool {
        guard accepting, device?.isXbox == true else { return false }
        if xboxBlocked != (xboxStopped || !xboxOutputAllowed()) {
            // Enter and leave preview through a full teardown, just like changing
            // controllers. Never replay the edge that was held across the boundary.
            reconcile()
            return false
        }
        return true
    }

    private func reconcileXbox() {
        let blocked = xboxStopped || !xboxOutputAllowed()
        if !xboxRevoked, accepting, device?.isXbox == true, xboxBlocked == blocked { return }
        if device != nil { suspend() }
        xboxRevoked = false
        if cleaning { state("faulted"); return }
        guard xboxActive, !handedBack, !stopped, !configurationPaused else { return }
        xboxBlocked = blocked
        xboxReady = false
        xboxChord = .init()
        epoch += 1
        let token = epoch
        // This device has no HID endpoint. No HID writes, PCM/radio leases or
        // forwarded reports are set up on this path.
        let controller = PadDevice(id: 0, transport: xboxTransport, isXbox: true)
        device = controller
        desk.usage.attach(controller)
        accepting = true
        state("active")
        every(1/120) { [weak self] in self?.tickXbox() }
        onResume(controller)
        onStatusContext()
        if epoch == token, let raw = xboxRaw, !raw.xboxStop { routeXbox(raw) }
    }

    /// Only changed samples arrive from GameController. Repeats, pointer motion and
    /// release deadlines still use the desktop's own cadence. Idle silence is valid.
    private func tickXbox() {
        guard checkXboxPermit(), let raw = xboxRaw else { return }
        let now = tasks.scheduler.now(), token = epoch
        onFrame(.xbox(raw, voiceButton: voiceButtonName, at: now), now)
        guard accepting, epoch == token, xboxReady, !raw.xboxStop else { return }
        if xboxChord.due(at: now) { routeXbox(raw) }
        guard accepting, epoch == token, let current = device?.frame else { return }
        if xboxBlocked {
            desk.coordinator.receiveInterfaceOnly(current.sample, at: now)
        } else {
            reportNeed()
            if desktop { desk.tick() }
        }
    }

    /// View is also hold-to-talk on controllers where the system reserves Share.
    /// The fallback yields to an explicit View binding, including a custom chord.
    private func viewVoiceTarget(_ sample: ControllerSample) -> InputCoordinator.Target? {
        let coordinator = desk.coordinator
        guard sample.buttons == ["view"], !xboxBlocked, desktop, voiceButtonName == "touchpad",
              !voice.busy, !coordinator.stage.toggled, coordinator.recorder == nil,
              !coordinator.padKeyboard.isOpen, !coordinator.webOpen, !coordinator.holds(.wheel),
              mappingConfiguration.base["create"] == .shift_tab,
              mappingConfiguration.base["touchpadHold"] == .dictation,
              mappingConfiguration.macros["dictation"]?.mode == .hold,
              !mappingConfiguration.triggers.keys.contains(where: { $0.inputs.contains("create") || $0.prefix.contains("create") }),
              !mappingConfiguration.input.gestures.keys.contains(where: { $0.inputs.contains("create") }) else { return nil }
        return coordinator.touchpadTarget(physical: coordinator.sample, desktop: true)
    }

    private func routeXbox(_ raw: ControllerSample) {
        guard accepting, let device, device.isXbox else { return }
        if !xboxReady, XboxCentering.waiting(raw) != nil { return }
        let sample = xboxCentering.filtered(raw, first: !xboxReady, parameters: mappingConfiguration.parameters)
        xboxReady = true
        let now = tasks.scheduler.now(), token = epoch, oldVoice = xboxChord.voiceTarget
        let target = viewVoiceTarget(sample)
        let deliveries: [ControllerSample]
        if desk.coordinator.recorder != nil {
            // The recorder needs the real edge timing even on View/Menu. A stop above
            // cancels the recording before its result can be used as a binding.
            xboxChord = .init()
            deliveries = [sample]
        } else {
            deliveries = xboxChord.input(sample, at: now, viewTarget: target, hold: mappingConfiguration.parameters.touchpadHoldThreshold)
        }
        if let oldVoice, xboxTalking, xboxChord.voiceTarget == nil {
            xboxTalking = false
            if voice.held { finishVoice(autoSend: autoSend && oldVoice == desk.coordinator.target()) }
        }
        for delivery in deliveries {
            guard accepting, epoch == token else { return }
            let next = PadFrame.xbox(delivery, voiceButton: voiceButtonName, at: now)
            if desk.coordinator.recorder != nil { desk.coordinator.touchRecording = next.pressed ? "touchpad" : nil }
            if xboxBlocked {
                device.frame = next
                desk.coordinator.receiveInterfaceOnly(next.sample, at: now)
            } else {
                accept(next, device: device, token: token)
            }
        }
        if oldVoice == nil, let owner = xboxChord.voiceTarget, owner == target, epoch == token {
            let began = startVoice(immediate: true, owner: UUID(), checkStart: {
                self.epoch == token && self.xboxChord.voiceTarget == owner && self.xboxOutputAllowed() &&
                    self.desk.coordinator.target() == owner
            })
            if began { xboxTalking = true; onVoicePhysical(device, true) }
        }
    }
}
