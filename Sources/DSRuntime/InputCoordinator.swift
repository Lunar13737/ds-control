// InputCoordinator.swift — 手柄输入归谁：桌面映射、录制、语音、界面模式、网页层、技能轮，同一时刻只有一个（InputOwner）

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Serial main-queue integration. Test seams terminate at the real OS boundaries.
package final class InputCoordinator {
    package struct Target:Equatable {
        package let pid:Int32
        package let launch:Double
        package init(pid:Int32,launch:Double) {self.pid=pid;self.launch=launch}
    }
    /// What the coordinator asks of the app around it (`InputHost`).
    package let host:InputHost
    package var session:DesktopSession
    private var configurationProvider:()->Configuration
    package var configuration:Configuration {configurationProvider()}
    package func useConfiguration(_ provider:@escaping ()->Configuration) {
        configurationProvider=provider;keyboard.useConfiguration(provider)
    }
    package let keyboard:KeyOutput
    package var observe:((DesktopInput.Snapshot,[DesktopInput.Output],Double)->Void)?
    package var onStatusContext: ((Bool) -> Void)?
    // force revokes a provisional output even if its visible conditions later recover.
    package var onTouchpadContext: ((Bool,UUID?) -> Void)?
    /// After each sample, once the session has handled it.
    package var onSettled: (() -> Void)?
    /// TSK-WHEEL: in front of `stage`. The panel and the voice coils follow its events (with the wheel's cells).
    private var wheel=SkillWheel()
    package var onWheel: ((SkillWheel.Event,SkillWheel,[SkillWheel.Slot:SkillWheel.Cell]) -> Void)?
    private func closeWheel() {for event in wheel.cancel() {onWheel?(event,wheel,configuration.wheels.cells(wheel.wheel))}}
    /// TSK-VIMIUM: the web selection layer (double-tap L1 with Chrome in front), in front of the wheel. `WebControl` sets
    /// the two hooks at startup; without them the layer never opens and never holds a shoulder back.
    private var web=WebLayer()
    package var webOpen:Bool {web.isOpen}
    package var webRefusal:()->WebLayer.Refusal? = {.notPickable}
    /// PICK-PAD: what the open layer picks in (the page, another app's window, its context menu); `WebControl` sets it.
    package var webSurface:()->WebLayer.Surface = {.web}
    package var onWeb:(([WebLayer.Command],WebLayer.Refusal?)->Void)?
    /// PICK-AGENT: feeds each frame to `AgentPickService` while an Agent pick is active (confirm / guide / direct takeover).
    package var onAgentPick:((inout DesktopInput.Snapshot,Double,Bool)->Void)?
    /// The Agent's emergency takeover: `Create` and `Options` held together.
    package static let takeoverChord:Set<DesktopInput.Button> = [.create,.options]
    /// PICK-EGO F3: while `Create + Options` is held, the frame goes to the Agent first — before the key recorder,
    /// voice input, the wait for release, a stale Options deadline or the system gestures can return or claim it.
    /// True: this frame was fed (the later call is skipped, so one frame is never seen twice). With the chord held
    /// the service only stops the Agent or does nothing, so the layer's enabled flag does not matter here.
    package func agentTakeoverFirst(_ input:inout DesktopInput.Snapshot,at now:Double)->Bool {
        guard let onAgentPick,Self.takeoverChord.isSubset(of:input.actualButtons) else {return false}
        onAgentPick(&input,now,false)
        return true
    }
    private func closeWeb() {let commands=web.cancel(sample);if !commands.isEmpty {onWeb?(commands,nil)}}
    /// X2 (GH#4): the floating keyboard, in front of the web layer and the wheel. `PadKeyboardService` follows its
    /// commands (the panel, the key events, the voice coils); it opens from `keyboard_toggle` and from `dsctl keyboard`.
    package private(set) var padKeyboard=PadKeyboard()
    package var onKeyboard:(([PadKeyboard.Command],PadKeyboard)->Void)?
    /// Opens the keyboard over the app in front. Not while DS Control's own page has the controller (its fields
    /// are edited the page's way) or voice holds it; false then.
    @discardableResult package func openKeyboard(at now:Double) -> Bool {
        if padKeyboard.isOpen {return true}
        guard pad == nil,!session.voiceBlocked,recorder == nil else {return false}
        take(.keyboard,at:now)
        padKeyboard.swapConfirm=configuration.parameters.swapConfirm
        let commands=padKeyboard.open(sample)
        onKeyboard?(commands,padKeyboard)
        return true
    }
    package func closeKeyboard() {let commands=padKeyboard.close(sample);if !commands.isEmpty {onKeyboard?(commands,padKeyboard)}}
    /// KBD-GLIDE: the fingers on the touchpad while the keyboard is open: the focus slides with them.
    package func keyboardTouch(_ points:[TouchpadInput.Contact],at now:Double) {
        let commands=padKeyboard.touch(points,at:now)
        if !commands.isEmpty {onKeyboard?(commands,padKeyboard)}
    }
    /// KBD-MORE: the touchpad pressed in while the keyboard is open: the cap with the focus is pressed. True when it took it.
    package func keyboardTouchPress() -> Bool {
        guard padKeyboard.isOpen else {return false}
        let commands=padKeyboard.touchPress()
        onKeyboard?(commands,padKeyboard)
        return true
    }
    /// KBD-SHIFT: the keyboard's emoji page or its letters (the 😊 cap, `dsctl keyboard page`).
    package func turnKeyboard(emoji:Bool) {let commands=padKeyboard.turn(emoji:emoji);if !commands.isEmpty {onKeyboard?(commands,padKeyboard)}}
    /// `keyboard_toggle`: opens it, or closes it when open.
    package func toggleKeyboard(at now:Double) {if padKeyboard.isOpen {closeKeyboard()} else {_=openKeyboard(at:now)}}
    /// The page already closed (navigated away, tab gone): end the layer without telling it.
    package func dropWeb() {_=web.cancel(sample)}
    /// CFG-INPUT: the holds of a group (`InputCoordinator+Gestures.swift`), in front of every input owner.
    package var gestureStage=GestureStage()
    package var gestureWalls=(left:false,right:false)
    /// The wheel L2 + R2 opens: the built-in gesture's binding (`input.gestures`, CFG-INPUT) says whether it opens one;
    /// left at its default `system_wheel:main` it opens the wheel the wheel page marks `open: triggers` (CFG-WHEEL),
    /// bound to another wheel by name it opens that one, unbound it opens none.
    package var wheelOpening:String? {configuration.wheelOpening}
    /// A wheel opened by a hold of a group: these inputs keep it open; letting go of one closes it (and runs the pick).
    package var wheelHeldBy:Set<String>?
    /// Plays a voice-coil event; tests stand in for the controller here.
    package var emitEvent:(String)->Void
    /// PROFILE-VIEW §18: the App whose Profile is in effect (nil: Global); `ConnectionLifecycle` keeps it.
    package var profile:String?
    /// Plays a place's feel (the place, its action, the Profile): `BindingFeel.play`, set at startup (`main.swift`)
    /// so a test run never sounds a connected controller; tests stand in here.
    package var playFeel:(String,Configuration.Action?,String?)->Void = {_,_,_ in}
    /// A place of the keys page (`base.cross`, `triggers.hold:cross`) did its function: its feel, once.
    package func feel(_ place:String) {playFeel(place,configuration.action(atPlace:place),profile)}
    package func summonWeb(_ input:DesktopInput.Snapshot,at now:Double) {
        guard session.state.enabled,pad == nil,!web.isOpen else {return}
        closeWheel()
        let summoned=web.summon(input,at:now,availability:webRefusal)
        if !summoned.commands.isEmpty || summoned.refused != nil {onWeb?(summoned.commands,summoned.refused)}
        if web.isOpen {take(.web,at:now)}
    }
    package func openWheel(_ name:String,holding inputs:Set<String>,_ input:DesktopInput.Snapshot,at now:Double) {
        wheel.computers=host.computers()
        guard session.state.enabled,pad == nil,!wheel.isOpen,!configuration.wheels.cells(name).isEmpty || wheel.computers.lent != nil else {return}
        closeWeb()
        for event in wheel.open(name,wheels:configuration.wheels,at:now) {onWheel?(event,wheel,configuration.wheels.cells(name))}
        wheelHeldBy=inputs
        take(.wheel,at:now)
    }
    /// 手柄输入此刻归谁。同一时刻只有一个：新的一个开始时调用 `take`，由 `release` 先结束其余的。
    /// 加一种接管输入的模式 = 在这里加一个 case；`holds` 和 `release` 的 switch 不写 default，编译器会要求
    /// 写清楚它怎样算「占着」、被别人接管时怎样结束。`InputOwnerTests` 检查任何时候最多一个占着。
    package enum InputOwner:CaseIterable {
        /// The ordinary mappings: what is left when nothing else holds.
        case desktop
        /// Design 12.3: the key-binding recorder; samples only feed it.
        case recording
        /// Voice input; the session pauses until its runtime lets go (`voiceReleased`).
        case voice
        /// TSK-PAD-NATIVE: the controller drives DS Control's own page.
        case interface
        /// TSK-VIMIUM: the web selection layer.
        case web
        /// TSK-WHEEL: the skill wheel.
        case wheel
        /// X2: the floating keyboard.
        case keyboard
    }
    /// Every mode holding the controller right now, other than the ordinary mappings: never more than one.
    package var owners:[InputOwner] {InputOwner.allCases.filter {$0 != .desktop && holds($0)}}
    package var owner:InputOwner {owners.first ?? .desktop}
    package func holds(_ owner:InputOwner) -> Bool {
        switch owner {
        case .desktop:return active && owners.isEmpty
        case .recording:return recorder != nil
        case .voice:return session.voiceBlocked
        // Voice pauses the interface mode rather than ending it (the page and the Profile stay as they are).
        case .interface:return pad != nil && !session.voiceBlocked
        case .web:return web.isOpen
        case .wheel:return wheel.isOpen
        case .keyboard:return padKeyboard.isOpen
        }
    }
    /// `next` starts holding the controller: whoever else holds it is ended first.
    package func take(_ next:InputOwner,at now:Double) {
        for other in InputOwner.allCases where other != next && holds(other) {release(other,to:next,at:now)}
    }
    private func release(_ owner:InputOwner,to next:InputOwner,at now:Double) {
        switch owner {
        case .desktop:break // Holds nothing open; a mode that takes over interrupts the session itself.
        case .recording:cancelRecording(at:now)
        // Nothing can open while voice holds (`receive` returns early); only its runtime ends it.
        case .voice:assertionFailure("\(next) opened while voice held the controller")
        case .interface:if next != .voice {switchPad(to:nil,sample,at:now)}
        case .web:closeWeb()
        case .wheel:closeWheel()
        case .keyboard:closeKeyboard()
        }
    }
    /// Nothing held and no gesture in flight: the session may be replaced without cutting anything short.
    package var atRest:Bool {
        rawButtons.isEmpty && sample.l2<0.2 && sample.r2<0.2 && captured==nil && session.optionsPending==nil &&
            !session.switching && !session.interacting && !session.l1Pending && stage.atRest && !wheel.isOpen && web.atRest && padKeyboard.atRest && recorder == nil
    }
    /// Design 12.3: while set, samples only feed the recorder and desktop output stays ended.
    package private(set) var recorder:InputRecorder?
    /// `touchpadQ1`–`Q4` while the pad is pressed during recording.
    package var touchRecording:String?
    /// The last recording: its number, and the trigger or the reason it failed. The page reads it from the status.
    package private(set) var recording:(id:Int,outcome:InputRecorder.Outcome?)=(0,nil)
    package func startRecording(at now:Double,kind:Bindings.Gesture?=nil) -> Bool {
        guard recorder == nil,!session.voiceBlocked else {return false}
        let running=active
        if running {end(at:now)}
        take(.recording,at:now)
        recorder=InputRecorder(at:now,resume:running,kind:kind,window:configuration.parameters.comboWindow);recording=(recording.id+1,nil)
        return true
    }
    package func cancelRecording(at now:Double) {
        guard var current=recorder else {return}
        current.cancel();finishRecording(current,at:now)
    }
    private func finishRecording(_ done:InputRecorder,at now:Double) {
        recorder=nil;touchRecording=nil;recording.outcome=done.outcome
        let toggled=stage.toggled;stage=TriggerStage();stage.toggled=toggled
        if done.resume {begin(sample,at:now)}
    }
    private func recordInput(_ input:DesktopInput.Snapshot,at now:Double) -> Bool {
        guard var current=recorder else {return false}
        sample=input;rawButtons=input.buttons
        current.receive(InputRecorder.names(input,press:configuration.parameters.pressThreshold,full:Float(configuration.parameters.safeThreshold),edge:configuration.parameters.stickEdge).union(touchRecording.map {[$0]} ?? []),at:now);recorder=current
        if current.outcome != nil {finishRecording(current,at:now)}
        return true
    }
    /// Preview and configuration stay usable while permission is missing or control is stopped.
    /// No call into desktop mappings, the keyboard, macros, or system gestures is made here.
    func receiveInterfaceOnly(_ input: DesktopInput.Snapshot, at now: Double) {
        lastNow = now
        defer { onSettled?() }
        if recordInput(input, at: now) { return }
        sample = input; rawButtons = input.buttons
        var keys = input
        let wanted = padWanted(now, preview: true)
        if wanted != pad || (pad != nil && padSwap != configuration.parameters.swapConfirm) {
            switchPad(to: wanted, keys, at: now)
        }
        editKeys(&keys)
        claimKeys(&keys)
        takeAidaKeys(&keys, at: now, preview: true)
        guard pad != nil else { return }
        translator.shoulderTime = configuration.parameters.padShoulderHold
        translate([keys], at: now, map: ownKeys())
    }
    /// Swaps in another configuration's session through the same end/begin as reconnection.
    package func replaceSession(configuration:Configuration,at now:Double,preservingGestures:Bool=false) {
        let next=session.replacement(configuration:configuration),input=sample,running=active
        // A Profile swap (DS Control's own one in or out) keeps the interface mode: the page sees no flicker.
        if running {end(at:now,keepPad:true)}
        session=next
        if running {begin(input,at:now,resetGestures:!preservingGestures)}
        if pad != nil {translator=PadTranslator();translator.swapConfirm=padSwap;translator.begin(input,at:now)}
    }
    package var outputEpoch=0
    package var agentBusy: Bool {
        !active || !available || !sessionAvailable() || !keyboard.ready || keyboard.cleanupFailed ||
            session.outputBlocked || session.voiceBlocked || session.switching || session.l1Pending ||
            session.interacting || session.r3Held || sample.buttons.contains(.l3) || session.state.layer != .base || web.isOpen
    }
    package let target:()->Target?
    package let sessionAvailable:()->Bool
    package var captured:Target?
    package var sample=DesktopInput.Snapshot()
    package var holdTarget:Target?
    package var holdLayer:DesktopInput.Layer?
    package var circlePressed=false
    package var active=false
    package var mouseCleanupFailed=false
    package var available=true
    package func physicallyHeld(_ source:String,_ input:DesktopInput.Snapshot) -> Bool {
        switch source {
        case "create":return input.buttons.contains(.create)
        case "options","optionsHold":return input.buttons.contains(.options)
        case "l2":return input.l2 >= configuration.parameters.pressThreshold
        case "r2":return input.r2 >= configuration.parameters.pressThreshold
        case "r3":return input.actualR3 ?? session.r3Held
        case "rightStickUp":return input.rightY > configuration.parameters.zoomDeadzone
        case "rightStickDown":return input.rightY < -configuration.parameters.zoomDeadzone
        case "touchpadHold":return true // Released by ConnectionRuntime's touchpad stop path.
        default:
            let buttons:[String:DesktopInput.Button] = ["cross":.cross,"circle":.circle,"square":.square,
                "triangle":.triangle,"l1":.l1,"r1":.r1,"l3":.l3,"home":.home,
                "up":.up,"down":.down,"left":.left,"right":.right]
            return buttons[source].map {input.buttons.contains($0)} ?? false
        }
    }
    private func syncHolds() {
        guard !keyboard.holdOwners.isEmpty else {holdTarget=nil;holdLayer=nil;return}
        if !active || !session.state.enabled || holdLayer != session.state.layer ||
            !available || !sessionAvailable() || holdTarget != target() {
            keyboard.flush();holdTarget=nil;holdLayer=nil;return
        }
        for owner in keyboard.holdOwners where !physicallyHeld(owner,sample) {
            _=keyboard.hold(owner:owner,pressed:false)
        }
        if keyboard.holdOwners.isEmpty {holdTarget=nil;holdLayer=nil}
    }
    private let optionsScheduler:ConnectionScheduler
    package var readOptions:(()->DesktopInput.Snapshot?)?
    package var deliverOptions:((DesktopInput.Snapshot,UUID)->Void)?
    package var optionsTarget:Target?
    package var optionsArm:UUID?
    private var optionsJob:UUID?
    private var cancelOptionsJob:(()->Void)?
    package var optionsTargetValid:Bool {
        available && sessionAvailable() && optionsTarget != nil && optionsTarget == target()
    }
    package func cancelOptions() {
        session.cancelOptions(sample)
        optionsArm=nil;optionsTarget=nil
        invalidateOptionsJob()
    }
    private func invalidateOptionsJob() {
        optionsJob=nil
        let cancel=cancelOptionsJob;cancelOptionsJob=nil;cancel?()
    }
    private func updateOptionsJob() {
        guard active,let pending=session.optionsPending else {
            invalidateOptionsJob();optionsArm=nil;optionsTarget=nil;return
        }
        if optionsArm != pending.id {
            invalidateOptionsJob();optionsArm=pending.id;optionsTarget=target()
        }
        guard optionsTargetValid else {cancelOptions();return}
        guard optionsJob == nil else {return}
        let ticket=UUID(),generation=session.generation
        optionsJob=ticket
        cancelOptionsJob=optionsScheduler.schedule(max(0,pending.deadline-optionsScheduler.now()),nil) { [weak self] in
            guard let self,self.active,self.optionsJob == ticket,self.session.generation == generation,
                  self.session.optionsPending?.id == pending.id else {return}
            self.optionsJob=nil;self.cancelOptionsJob=nil
            guard let fresh=self.readOptions?() else {self.cancelOptions();return}
            if let deliver=self.deliverOptions {deliver(fresh,pending.id)}
            else {self.receive(fresh,cause:.optionsDeadline(pending.id),at:self.optionsScheduler.now())}
        }
    }
    package var interactionPlayback:(any InteractionFeel)?
    /// Named macros with steps (R5); stopped by `end`, and each step needs the controller still enabled.
    package private(set) lazy var macros:MacroRunner = {
        let runner=MacroRunner(scheduler:optionsScheduler) { [unowned self] in performStep($0)}
        runner.allowed={ [unowned self] in
            active && sessionAvailable() && session.state.enabled && !session.voiceBlocked && !session.outputBlocked && keyboard.ready
        }
        return runner
    }()
    private func performStep(_ step:MacroStep) -> Bool {
        let result:KeyOutput.Result
        switch step {
        case .key(let plan):result=keyboard.send(plan:plan)
        case .text(let text):result=keyboard.send(text:text,checkTarget:{true})
        case .open(let target):return host.pointer().dryRun || host.open(target)
        case .delay:return true
        }
        if case .failure(_,let message)=result {warn(message);return false}
        return true
    }
    /// Design 14: the page's test button. Same steps as a bound macro, without needing the controller.
    package private(set) lazy var tester:MacroRunner = {
        let runner=MacroRunner(scheduler:optionsScheduler) { [unowned self] in performStep($0)}
        runner.allowed={ [unowned self] in keyboard.ready};return runner
    }()
    package func testMacro(_ steps:[MacroStep],finished:@escaping (Int?) -> Void) {tester.cancel();tester.trigger("test",steps,finished:finished)}
    /// R12: posts the dictation key (`macros.dictation`, Fn by default); set at startup.
    package var postDictation:(Bool) throws -> Void = {_ in}
    /// R12: hold-to-talk on a button slot. The runtime starts voice (true) and stops it (false);
    /// the release is watched here, since voice pauses the session and the engine no longer reports it.
    package var holdDictation:((Bool) -> Void)?
    /// This touchpad press began while the Return guard was armed and can only start voice input.
    package var touchDictates=false
    package var dictationButton:DesktopInput.Button?
    /// Design VOICE R2: starts or ends a recording; set at startup.
    package var toggleMemo:()->Void = {}
    /// AIDA: opens the chat or puts it away; set at startup.
    package var toggleAida:()->Void = {}
    /// AIDA's chat is in view, and L2 + the right stick moves it.
    package var aidaOpen:()->Bool = {false}, dragAida:(AidaDrag.Event)->Void = {_ in}, aidaDrag=AidaDrag()
    /// AIDA's chat has the keyboard: ✕ ○, the directions, Options and the sticks are its page's (`onPad`, `.aida`), by the
    /// names DS Control's own Profile gives them (`ownKeys`, set by `ConnectionRuntime`).
    package var aidaReach:()->AidaKeys.Reach = {.away}, ownKeys:()->PadTranslator.Map = {.shipped}
    private var aidaKeys=AidaKeys()
    private func takeAidaKeys(_ input:inout DesktopInput.Snapshot,at now:Double,preview:Bool = false) {
        let reach=(preview || session.state.enabled) && pad == nil ? aidaReach():.away
        let free = !session.selecting && !session.interacting && session.layer != .macro && !session.r3Held && !wheel.isOpen && !web.isOpen && !padKeyboard.isOpen
        for message in aidaKeys.receive(&input,reach:reach,free:free,swap:configuration.parameters.swapConfirm,map:ownKeys,at:now) {onPad?(message,.aida)}
    }
    /// TSK-INPUT R3: long-press PS; set at startup (brings the app window to the front).
    package var showApp:()->Void = {}
    /// Actions with no key of their own: handoff, the dictation toggle, a macro with steps, media keys.
    package func performOther(_ action:Configuration.Action) {
        if case .open(let target)=action {if !host.pointer().dryRun,!host.open(target) {
            warn(L10n.t(OpenTarget.elsewhere(target) ? "app.input.open.elsewhere.error":"app.input.open.error", ["target": target]))}}
        else if action == .handoff {host.handoff()}
        else if action == .dictation_toggle {toggleDictation()}
        else if action == .memo_record {toggleMemo()}
        else if action == .keyboard_toggle {toggleKeyboard(at:lastNow)}
        else if action == .aida_toggle {toggleAida()}
        else if !runMacro(action) {if let key=action.media {host.media(key)}}
    }
    /// Starts (or, pressed again, stops) a macro with steps. False when `action` is not one.
    package func runMacro(_ action:Configuration.Action) -> Bool {
        guard let steps=configuration.sequences[action.rawValue] else {return false}
        macros.trigger(action.rawValue,steps);return true
    }
    private var watching:[Cancellation]=[]
    package var lastMessage:String?

    /// `surroundings` nil: nothing is watched (tests).
    package init(configuration:Configuration,keyboard:KeyOutput,host:InputHost,surroundings:InputSurroundings?,target:@escaping ()->Target?,
                 sessionAvailable:@escaping ()->Bool,optionsScheduler:ConnectionScheduler = .live,readOptions:(()->DesktopInput.Snapshot?)?=nil) {
        self.configurationProvider={configuration};self.session=DesktopSession(configuration:configuration)
        self.keyboard=keyboard;self.host=host;self.target=target;self.sessionAvailable=sessionAvailable
        self.emitEvent=host.cue
        self.optionsScheduler=optionsScheduler;self.readOptions=readOptions
        guard let surroundings else {return}
        watching=[
            surroundings.foreground.onChange { [weak self] _ in self?.environmentChanged(at:AppEngine.clock.now)},
            surroundings.appExited { [weak self] in self?.environmentChanged(at:AppEngine.clock.now)},
            surroundings.session.subscribe { [weak self] event in
                guard let self else {return}
                switch event {
                case .switchedAway,.willSleep,.locked:available=false
                case .switchedBack,.didWake,.unlocked:available=true
                case .screensChanged,.willQuit:return
                }
                environmentChanged(at:AppEngine.clock.now)
            },
        ]
    }
    deinit {
        cancelOptionsJob?()
        for watch in watching {watch.cancel()}
    }
    package var targetValid:Bool {available && sessionAvailable() && captured != nil && captured==target()}
    /// CFG-INPUT (design 4.1): the status menu's 「开启桌面映射」, a way back in whatever the gestures are.
    package func enableDesktop(at now:Double) {
        guard active,!session.state.enabled else {return}
        process(session.toggleDesktop(sample,at:now),at:now)
    }
    package func begin(_ input:DesktopInput.Snapshot,at now:Double,resetGestures:Bool=true) {
        if active {end(at:now)}
        active=true;sample=input
        if resetGestures {
            stage=TriggerStage()
            // CFG-INPUT: a group already held (through a recording, a reconnect) fires only once let go and held again.
            gestureStage.adopt(heldInputs(input,r3:input.actualR3 ?? false),gestures:groupGestures)
        }
        physicalNeedsRelease=false;rawButtons=input.buttons
        keyboard.flush();holdTarget=nil;holdLayer=nil
        process(session.begin(input,at:now),at:now)
    }
    package func end(at now:Double,cancelSwitch:Bool=true,keepPad:Bool=false) {
        outputEpoch += 1;onTouchpadContext?(true,nil)
        cancelOptions();active=false;macros.cancel();closeWheel();closeWeb();closeKeyboard()
        if !keepPad,let old=pad {pad=nil;onPad?(.mode(active:false,surface:old,swapConfirm:padSwap),old);onPadChanged?()}
        if !keepPad,aidaKeys.on {aidaKeys=AidaKeys();onPad?(.mode(active:false,surface:.aida,swapConfirm:configuration.parameters.swapConfirm),.aida)}
        // Keyboard cleanup precedes mouse, HID, observation and log draining.
        _=keyboard.finishSwitch(cancel:cancelSwitch);keyboard.flush();captured=nil;holdTarget=nil;holdLayer=nil
        process(session.end(at:now).filter {if case .switcher = $0 {return false};return true},at:now)
        if mouseCleanupFailed {host.pointer().releaseButtons();mouseCleanupFailed = !host.pointer().ready}
    }
    package func environmentChanged(at now:Double) {
        onTouchpadContext?(false,nil)
        if !web.atRest,webRefusal() == .notPickable {closeWeb()}
        if active,optionsArm != nil,!optionsTargetValid {cancelOptions()}
        if !keyboard.holdOwners.isEmpty && (!available || !sessionAvailable() || holdTarget != target()) {interrupt(at:now);return}
        guard active,session.switching || session.interacting,!targetValid else {return}
        interrupt(at:now)
    }
    @discardableResult package func interrupt(at now:Double,voiceOwner:UUID?=nil) -> Bool {
        outputEpoch += 1;onTouchpadContext?(true,voiceOwner)
        cancelOptions()
        let events=session.cancelInteractions()+session.cancelSwitch(sample,at:now)
        captured=nil
        _=keyboard.finishSwitch(cancel:true);keyboard.flush();holdTarget=nil;holdLayer=nil
        // finishSwitch always attempts stored releases; no business replay.
        process(events.filter {if case .switcher = $0 {return false};return true},at:now)
        if keyboard.cleanupFailed {warn(L10n.t("app.input.release.error"))}
        return keyboard.ready
    }
    private var rawButtons:Set<DesktopInput.Button>=[]
    /// Long-press, double-tap, chords and combos (R8–R10); passes everything else through untouched.
    package var stage=TriggerStage()
    /// When L1 really went down: the web layer shows it late (it waits for a second tap), and L1 + R1 together is told
    /// from L1 held, then R1, by the time between the two.
    private var l1Since:Double?
    var knownGestures:(gestures:[Bindings.Trigger:Configuration.Action],triggers:[Bindings.Trigger:Configuration.Action],
                       list:[(Bindings.Trigger,Configuration.Action)])?
    /// Design 15: buttons and triggers as last logged; sticks are left out (they move the cursor all the time).
    private var logged:Set<String>=[]
    private func logKeys(_ input:DesktopInput.Snapshot) {
        guard host.keyLog.enabled else {logged=[];return}
        let down=InputRecorder.names(input).filter {!$0.contains("Stick") && !$0.hasSuffix("Full")}
        for name in down.subtracting(logged).sorted() {host.keyLog.record("按下 "+(Bindings.labels[name] ?? name))}
        for name in logged.subtracting(down).sorted() {host.keyLog.record("松开 "+(Bindings.labels[name] ?? name))}
        logged=down
    }
    private func logOutputs(_ events:[DesktopInput.Output]) {
        guard host.keyLog.enabled else {return}
        for event in events {
            switch event {
            case .configured(let source,let action,let down) where down != false:host.keyLog.record("执行 \(source) → \(action.rawValue)")
            case .switcher(.begin):host.keyLog.record("执行 开始切换应用")
            case .layer(_,let to):host.keyLog.record("层 → \(to)")
            default:break
            }
        }
    }
    package var physicalNeedsRelease=false
    package var requireVoiceNeutral=false
    package func resetPhysicalInput(at now:Double) {
        stage=TriggerStage();macros.cancel();closeWheel();closeWeb();closeKeyboard();physicalNeedsRelease=true
        _=interrupt(at:now)
        process(session.shield(sample,at:now),at:now)
        session.resetTouch()
    }

    // MARK: TSK-PAD-NATIVE: the interface mode (spec §4, §7)

    /// Where the interface mode may be right now (main window in front, memo panel's page ready), or nil.
    package var padSurface:()->PadSurface? = {nil}
    /// `padMode`, `pad` and `padScroll` for the page that has the mode.
    package var onPad:((PadMessage,PadSurface)->Void)?
    package var pad:PadSurface?
    /// The interface mode came or went: the Profile follows (DS Control's own one while `pad` is set).
    package var onPadChanged:(()->Void)?
    package var padSwap=false
    package var translator=PadTranslator()
    /// Held when the mode switched: hidden from everything behind until let go (spec §4.1).
    package var padHidden:Set<DesktopInput.Button>=[]
    package var padHiddenSticks=(left:false,right:false)
    package static let padKeys:Set<DesktopInput.Button>=[.cross,.circle,.square,.triangle,.options,.create,.home,.up,.down,.left,.right]
    /// The page asked for the ordinary mappings (`padFocus` 'native', a practice area) on this surface. Cleared by
    /// any other `padFocus`, or when the surface goes away (another app in front, the page reloading).
    package var padNative:PadSurface?
    /// UNIFY: a field is being edited (`padFocus` 'edit'); see `editKeys`.
    package var padEdit=false
    package var padEditHeld:Set<DesktopInput.Button>=[]
    /// TASTE: the buttons the page took for itself (`padClaim`), and those of them held since their press went to it.
    package var padClaimed:Set<PadClaim>=[]
    package var padClaimHeld:Set<DesktopInput.Button>=[]
    /// M2: the page put the drawer on R2 (`padTrigger`); `onPadDrawer` puts the feel on the trigger.
    package var padDrawer=false
    package var onPadDrawer:((Bool)->Void)?

    /// The latest time a sample or page request came in; tests stand in for the lifecycle's clock with it.
    package var lastNow:Double=0
    package func receive(_ input:DesktopInput.Snapshot,cause:DesktopInput.Cause,at now:Double) {
        lastNow=now
        defer { onSettled?() } // runs last
        defer { onTouchpadContext?(false,nil) }
        if let button=dictationButton,!input.buttons.contains(button) {dictationButton=nil;holdDictation?(false)}
        // PICK-EGO F3: the emergency stop reaches the Agent before anything below can return early or claim the chord.
        let asHeld=input
        var input=input
        let agentFed=agentTakeoverFirst(&input,at:now)
        if recordInput(input,at:now) {return}
        guard active else {return}
        if session.voiceBlocked || physicalNeedsRelease {
            stage.suppress(input);aidaKeys.pass(input);closeWheel();closeKeyboard();sample=input;rawButtons=input.buttons;session.resetTouch()
            if !session.voiceBlocked,asHeld.controlsReleased { // a swallowed chord is still held: keep waiting
                physicalNeedsRelease=false
                process(session.shield(input,at:now),at:now)
            }
            return
        }
        if case .optionsDeadline(let id)=cause,session.optionsPending?.id != id {return}
        let wasEnabled=session.state.enabled
        defer {
            // Manual and idle locks share this edge; the system shortcut locks the screen.
            if wasEnabled,!session.state.enabled,configuration.parameters.lockScreenOnLock {
                host.lockScreen(keyboard)
            }
        }
        if !input.actualButtons.contains(.l1) {if l1Since != nil {host.handoffLetGo()};l1Since=nil} else if l1Since == nil {l1Since=now}
        rawButtons=input.buttons
        var replay:[DesktopInput.Snapshot]=[],fired:[Configuration.Action]=[]
        // TSK-PAD-NATIVE: the interface mode starts or ends here; what is held across the switch stays hidden.
        // CFG-INPUT (design 4.1): system gestures first, whoever holds the controller, desktop control on or off.
        let gestureFired=runGestures(&input,at:now)
        let wantedPad=padWanted(now)
        if wantedPad != pad || (pad != nil && padSwap != configuration.parameters.swapConfirm) {switchPad(to:wantedPad,input,at:now)}
        hidePadHeld(&input)
        editKeys(&input)
        claimKeys(&input)
        web.swapConfirm=configuration.parameters.swapConfirm
        web.timing=configuration.parameters.webTiming;web.doubleL1=configuration.input.webHintsBuiltIn
        translator.shoulderTime=configuration.parameters.padShoulderHold
        if pad != nil {take(.interface,at:now)}
        if !agentFed {onAgentPick?(&input,now,session.state.enabled && pad == nil)}
        // X2: the open keyboard takes every input (and hides what is held when it closes until let go).
        if session.state.enabled && pad == nil {
            padKeyboard.swapConfirm=configuration.parameters.swapConfirm
            let keyed=padKeyboard.receive(input,at:now)
            input=keyed.input
            if !keyed.commands.isEmpty {onKeyboard?(keyed.commands,padKeyboard)}
        } else if pad != nil {closeKeyboard()}   // desktop control off: it stays up for `dsctl`, the controller passes it by
        let movesAida=session.state.enabled && pad == nil && !padKeyboard.isOpen && !wheel.isOpen && aidaOpen()
        if let dragged=aidaDrag.receive(&input,open:movesAida,at:now) {dragAida(dragged)}
        if session.state.enabled && pad == nil {
            let webWasOpen=web.isOpen
            if web.isOpen {web.surface=webSurface()}
            let webbed=web.receive(input,at:now,availability:webRefusal)
            input=webbed.input
            if !webbed.commands.isEmpty || webbed.refused != nil {onWeb?(webbed.commands,webbed.refused)}
            if web.isOpen,!webWasOpen {take(.web,at:now)}
        } else {closeWeb()}
        if session.state.enabled && pad == nil {
            let wheelWasOpen=wheel.isOpen
            // After the loop: going hands the controller away, and the wheel has to be closed by then.
            var hop:String??
            defer {if let hop {host.hopTo(hop)}}
            if !wheel.isOpen {wheelHeldBy=nil}
            let heldOpen=wheelHeldBy.map {$0.isSubset(of:heldInputs(input,r3:input.actualR3 ?? session.r3Held))}
            wheel.computers=host.computers()   // HOP-WHEEL
            let wheeled=wheel.receive(input,wheels:configuration.wheels,at:now,opening:wheelOpening,heldOpen:heldOpen)
            host.feel().wheelApproach(wheeled.approaching)   // CFG-TRIGGER
            if !wheel.isOpen {wheelHeldBy=nil}
            input=wheeled.input
            for event in wheeled.events {
                if case .fired(let action)=event {fired.append(action);host.keyLog.record("技能轮 执行 \(action.rawValue)")}
                onWheel?(event,wheel,configuration.wheels.cells(wheel.wheel))
                if case .hopped(let id)=event {host.keyLog.record("技能轮 去另一台电脑");hop = .some(id)}
            }
            if wheel.isOpen,!wheelWasOpen {take(.wheel,at:now)}
        } else {closeWheel()}
        let wheelFired=fired+gestureFired;fired=[]
        logKeys(input)
        takeAidaKeys(&input,at:now)
        if session.state.enabled {
            let staged=stage.receive(input,configuration:configuration,at:now,l1Since:l1Since)
            input=staged.input;replay=staged.before;fired=staged.fired
            for note in staged.notes {host.keyLog.record("判定 "+note)}
            for event in staged.events {
                ComboLog.shared.record(event)
                if case .fired(let key)=event {feel("triggers."+key)}
            }
            if staged.reset {sample=input;replaceSession(configuration:configuration,at:now,preservingGestures:true)}
            if staged.endToggle {tapDictationKey()}
            if staged.showApp {showApp()}
        } else {let toggled=stage.toggled;stage=TriggerStage();stage.toggled=toggled}
        circlePressed=input.buttons.contains(.circle) && !sample.buttons.contains(.circle)
        sample=input
        onTouchpadContext?(false,nil)
        if keyboard.cleanupFailed || mouseCleanupFailed {
            session.outputBlocked=true
            defer {session.outputBlocked=false}
            if mouseCleanupFailed {host.pointer().releaseButtons();mouseCleanupFailed = !host.pointer().ready}
            _=interrupt(at:now)
            // Consume the real sample so insurance and edge/rearm state keep
            // advancing. This frame stays blocked even if cleanup recovered.
            process(session.receive(input,cause:cause,at:now,generation:session.generation),at:now)
            return
        }
        environmentChanged(at:now)
        // A replayed short press (a key with a double tap, held back until its window passed) carries the key in
        // `buttons` only; the translator reads the physical set, so add it there too (R1 with the recording
        // double tap never changed tab, maintainer 2026-11-23).
        let taps=replay.map {tap -> DesktopInput.Snapshot in var tap=tap;tap.physicalButtons?.formUnion(tap.buttons);return tap}
        if pad != nil,session.state.enabled {translate(taps+[input],at:now)}
        for tap in replay {process(session.receive(tap,cause:.input,at:now,generation:session.generation),at:now)}
        let events=session.receive(input,cause:cause,at:now,generation:session.generation)
        logOutputs(events)
        syncHolds()
        if keyboard.cleanupFailed {cleanupOnly(events,at:now);return}
        if let pending=session.optionsPending,optionsArm != pending.id {
            invalidateOptionsJob();optionsArm=pending.id;optionsTarget=target()
            if !optionsTargetValid {cancelOptions()}
        }
        if session.switching || session.interacting,captured == nil {
            captured=target()
            if !targetValid {
                _=interrupt(at:now)
                // The initial freeze may include releases from a previous drag.
                process(events.filter {if case .switcher = $0 {return false};if case .key = $0 {return false};return true},at:now)
                return
            }
        }
        process(events,at:now)
        // R4: the wheel's choice runs exactly as a combo's would.
        fired=wheelFired+fired
        if !fired.isEmpty,session.state.enabled {process(fired.map {.configured("trigger",$0,nil)},at:now)}
        updateOptionsJob()
        if !session.switching && !session.interacting {captured=nil}
    }
}
