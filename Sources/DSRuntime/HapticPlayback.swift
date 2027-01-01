import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

package struct HapticFrame: Equatable {
    package var strong: UInt8=0, weak: UInt8=0
    package var left=[UInt8](repeating:0,count:11), right=[UInt8](repeating:0,count:11)
    package init(strong: UInt8 = 0, weak: UInt8 = 0, left: [UInt8] = [UInt8](repeating: 0, count: 11), right: [UInt8] = [UInt8](repeating: 0, count: 11)) {
        self.strong = strong; self.weak = weak; self.left = left; self.right = right
    }
}

/// The audio backend: the voice coils (VoiceCoilHaptics.swift) or CoreHaptics. Duration is the actual pattern
/// duration in milliseconds. Without one (tests), the motor timeline is only recorded in the frame.
package struct HapticMotorPlayer {
    package var play: (HapticPreset) -> Double?
    package var stop: () -> Void
    package init(play: @escaping (HapticPreset) -> Double?, stop: @escaping () -> Void) {
        self.play = play; self.stop = stop
    }
}

package final class HapticPlayback {
    package enum Priority: Int { case agent, layer, speechEnter, estimated, release, toggle }
    private let scheduler: ConnectionScheduler
    private let motorTasks: ConnectionTasks, speechTasks: ConnectionTasks
    private let leftTasks: ConnectionTasks, rightTasks: ConnectionTasks
    private let write: (HapticFrame) -> Bool
    private let catalog: HapticPresets
    private let gapMS: Double, sendDelayMS: Double, startDelayMS: Double, stopDelayMS: Double, scale: Double
    private let motorPlayer: HapticMotorPlayer?
    /// A motor-only connection uses the normal motor timeline and priorities
    /// but has no HID reports, trigger effects or adaptive trigger receipts.
    private var rumble: HapticRumble?
    private var active=false, enabled=false, hapticsEnabled=true
    private var epoch:UInt64=0, speech:UInt64=0, motor:UInt64=0
    private var recording=false, waiting=false, pending:UInt64?
    private var currentName:String?, currentPriority:Priority?, motorSpeech:UInt64?
    private var frame=HapticFrame()
    private var leftWall:TriggerSound?, rightWall:TriggerSound?
    private var leftEffect:TriggerSound?, rightEffect:TriggerSound?
    private var leftGeneration:UInt64=0, rightGeneration:UInt64=0
    private var interaction:PressureInteraction.Demand?
    /// TSK-PAD-NATIVE (PADUI v2): in the interface mode both triggers get a step near the front (`pad-section-step`),
    /// felt as one click on the pull that changes section. Below the safety walls, the Return confirmation and the
    /// recording pulse; above a passing effect. Kept across a reconnect.
    private var padStep:TriggerSound?
    /// M2: R2 on a head that opens a list (`padTrigger`): the drawer pull, over the section step.
    private var padPull:TriggerSound?
    /// LAB-AIRDRAW (`Lab.swift`): R2's feel while the Lab draws. Below the safety wall, the editor's audition, the
    /// Return confirmation and the recording pulse; above the wheel approach and the interface mode's step, which it
    /// replaces while the Lab captures.
    private var labRight:TriggerSound?
    // CFG-TRIGGER: the editor's audition (above everything but the walls), the skill wheel about to open, the macro
    // layer, and the front app's resting effect (below everything). Each picks its effect through `triggerUses` /
    // `triggerEffects` when published, so a changed configuration shows on the next write.
    private var audition:(left:TriggerSound?,right:TriggerSound?)=(nil,nil)
    private var approaching=false, macroLayer=false
    private var resting:(left:TriggerSound?,right:TriggerSound?)=(nil,nil)
    /// Where each trigger is (zone 0–9, by the travel calibration) and the vibration-curve re-send (`ZoneResend`).
    private var zone=(left:0,right:0)
    private var resend=(left:ZoneResend(),right:ZoneResend())
    private var playing:(left:TriggerSound?,right:TriggerSound?)=(nil,nil)
    private let zoneTasks:ConnectionTasks
    private let interactionTasks:ConnectionTasks
    package let instance=UUID()
    private var agentToken: UUID?
    package var onAgentEnded: ((UUID) -> Void)?
    package var agentBusy: Bool {
        !active || !enabled || recording || waiting || interaction != nil || leftEffect != nil || rightEffect != nil ||
            (currentPriority != nil && currentPriority != .agent)
    }

    @discardableResult package func playAgent(named name: String, token: UUID) throws -> Bool {
        guard AgentKind.allCases.contains(where: { $0.preset == name }), !agentBusy else { return false }
        let preset = try catalog.preset(named: name)
        guard preset.trigger == nil else { return false }
        return startMotor(preset, priority: .agent, session: nil, agent: token)
    }
    package func cancelAgent(_ token: UUID) {
        guard agentToken == token else { return }
        cancelMotor(); _ = publish()
    }

    package init(scheduler:ConnectionScheduler = .live, gapMS:Double=60, sendDelayMS:Double=900,
         startDelayMS:Double=0, stopDelayMS:Double=0, motorPlayer:HapticMotorPlayer?=nil,
         rumbleScale:Double=1, catalog:HapticPresets = .builtIn,
         write:@escaping (HapticFrame)->Bool) {
        self.scheduler=scheduler; self.gapMS=gapMS; self.sendDelayMS=sendDelayMS
        self.startDelayMS=startDelayMS; self.stopDelayMS=stopDelayMS
        self.motorPlayer=motorPlayer; self.write=write; self.catalog=catalog
        scale=rumbleScale.isFinite ? max(0,min(1,rumbleScale)):0
        motorTasks=ConnectionTasks(scheduler); speechTasks=ConnectionTasks(scheduler)
        leftTasks=ConnectionTasks(scheduler); rightTasks=ConnectionTasks(scheduler)
        interactionTasks=ConnectionTasks(scheduler); zoneTasks=ConnectionTasks(scheduler)
    }
    package func resume(enabled:Bool) {
        suspend(); active=true; self.enabled=enabled
        _=publish()
    }
    package func resumeRumble(_ motor: HapticRumble, enabled: Bool) {
        suspend()
        rumble = motor
        active = true
        self.enabled = enabled
    }
    package func suspend() {
        active=false; epoch &+= 1; invalidateSpeech(); cancelMotor()
        rumble?.stop(); rumble = nil
        clearTriggers(); frame=HapticFrame(); enabled=false
    }
    private func invalidateSpeech() {
        speech &+= 1; recording=false; waiting=false; pending=nil; speechTasks.cancel()
    }
    private func clearTriggers() {
        leftGeneration &+= 1; rightGeneration &+= 1
        leftTasks.cancel(); rightTasks.cancel()
        leftWall=nil; rightWall=nil; leftEffect=nil; rightEffect=nil
        interaction=nil; interactionTasks.cancel()
        audition=(nil,nil); approaching=false; macroLayer=false; zoneTasks.cancel()
    }
    private func cancelMotor() {
        let oldAgent = agentToken; agentToken = nil
        motor &+= 1; motorTasks.cancel()
        let token = epoch, generation = motor
        currentName=nil; currentPriority=nil; motorSpeech=nil
        frame.strong=0; frame.weak=0
        motorPlayer?.stop()
        if let oldAgent {
            if epoch == token, motor == generation { _ = publish() }
            onAgentEnded?(oldAgent)
        }
    }
    @discardableResult private func publish() -> Bool {
        guard active else { return false }
        // No HID transport to update. Motor playback checks its own receipt.
        if rumble != nil { return true }
        let token=epoch
        let off=[UInt8](repeating:0,count:11)
        // CFG-TRIGGER §2.3: who wins on each trigger. The order of the uses that existed before is unchanged.
        let feel=hapticsEnabled
        let approach=approaching && feel ? TriggerUse.sound("wheel-approach",catalog:catalog):nil
        let macro=macroLayer && feel ? TriggerUse.sound("macro-layer",catalog:catalog):nil
        let pulse=recording && hapticsEnabled ? TriggerUse.sound("recording",catalog:catalog):nil
        let confirm=interaction != nil ? TriggerUse.sound("press-confirm",catalog:catalog):nil
        let leftCandidates:[TriggerSound?]=[leftWall,audition.left,approach,padStep,macro,leftEffect,feel ? resting.left:nil]
        let rightCandidates:[TriggerSound?]=[rightWall,audition.right,confirm,pulse,labRight,approach,padPull,padStep,macro,rightEffect,feel ? resting.right:nil]
        playing.left=enabled ? leftCandidates.compactMap({$0}).first : nil
        playing.right=enabled ? rightCandidates.compactMap({$0}).first : nil
        frame.left=playing.left?.bytes(zone:zone.left) ?? off
        frame.right=playing.right?.bytes(zone:zone.right) ?? off
        let now=scheduler.now()
        resend.left.wrote(playing.left?.frequencies?[zone.left],now:now)
        resend.right.wrote(playing.right?.frequencies?[zone.right],now:now)
        let success=write(frame)
        // A HID write can synchronously suspend/reconnect. Never revoke a new epoch or resume this stack.
        guard active,epoch==token else { return false }
        if !success { suspend(); return false }
        return true
    }
    /// The interface mode began (true) or ended (false).
    package func padSections(_ on:Bool) {
        let sound = on ? TriggerUse.sound("pad-section",catalog:catalog) : nil
        guard sound != padStep else {return}
        padStep=sound;_=publish()
    }
    /// M2: the focus is on a head R2 opens (true) or not (false); the interface mode ending clears it too.
    package func padDrawer(_ on:Bool) {
        let sound = on ? TriggerUse.sound("pad-drawer",catalog:catalog) : nil
        guard sound != padPull else {return}
        padPull=sound;_=publish()
    }
    /// The Lab's R2 effect (nil: none). Kept across a reconnect, like the interface step; the Lab clears it.
    package func labTrigger(_ bytes:[UInt8]?) {
        let value = bytes?.count == 11 ? bytes.map { TriggerSound(bytes:$0,frequencies:nil) } : nil
        guard value != labRight else {return}
        labRight=value;_=publish()
    }
    package func ownsInteraction(_ token:PressureInteraction.Token) -> Bool {
        active && enabled && interaction?.token==token
    }
    /// Receipt is valid only after the actual write and a second identity/owner check.
    package func setInteraction(_ demand:PressureInteraction.Demand) -> Bool {
        guard active,enabled else {return false}
        guard let confirm=TriggerUse.sound("press-confirm",catalog:catalog) else {return false}
        let token=epoch
        if let rumble {
            guard hapticsEnabled, rightWall == nil else { return false }
            cancelMotor()
            guard active, enabled, epoch == token, self.rumble === rumble,
                  rumble.warning(), active, enabled, epoch == token, self.rumble === rumble else { return false }
            interaction = demand
            return true
        }
        if agentToken != nil { cancelMotor() }
        guard active, enabled, epoch == token else { return false }
        interactionTasks.cancel();interaction=demand
        guard publish(),active,enabled,epoch==token,interaction==demand,
              rightWall == nil && frame.right==confirm.bytes(zone:zone.right) else { return false }
        interactionTasks.add(0.5,repeating:0.5) { [weak self] in
            guard let self,self.active,self.enabled,self.epoch==token,self.interaction==demand else { return }
            _=self.publish()
        }
        return true
    }
    package func clearInteraction(_ token:PressureInteraction.Token) {
        guard interaction?.token==token else {return}
        interaction=nil;interactionTasks.cancel();_=publish()
    }
    private func validDelay(_ seconds:Double) -> Bool {
        seconds.isFinite && seconds>=0 && seconds < Double(Int64.max)/1_000_000_000
            && (scheduler.now()+seconds).isFinite
    }
    private func after(_ milliseconds:Double, tasks:ConnectionTasks, _ action:@escaping ()->Void) {
        let seconds=milliseconds/1000
        guard validDelay(seconds) else { return }
        if seconds==0 { action() } else { tasks.add(seconds,action) }
    }
    @discardableResult package func play(named name:String, priority:Priority = .layer,
                                side:TriggerSide = .right, durationMS:Double=100) throws -> Bool {
        let preset=try catalog.preset(named:name)
        if preset.trigger != nil && (!durationMS.isFinite || durationMS<=0 || !validDelay(durationMS/1000)) {
            throw HapticError(L10n.t("app.hapticPlayback.duration.error", ["name": name]))
        }
        guard active,enabled,hapticsEnabled else { return false }
        if let currentPriority,currentPriority.rawValue>priority.rawValue { return false }
        if let bytes=try preset.triggerBytes() {
            guard rumble == nil else { return false }
            let token=epoch
            // Trigger-only requests own the same priority boundary as motor requests.
            // Retire Agent before writing this effect, while retaining current trigger demands.
            if agentToken != nil { cancelMotor() }
            guard active,enabled,epoch==token else { return false }
            let tasks:ConnectionTasks, generation:UInt64
            switch side {
            case .left:
                leftGeneration &+= 1; generation=leftGeneration; tasks=leftTasks; tasks.cancel(); leftEffect=TriggerSound(bytes:bytes,frequencies:nil)
            case .right:
                rightGeneration &+= 1; generation=rightGeneration; tasks=rightTasks; tasks.cancel(); rightEffect=TriggerSound(bytes:bytes,frequencies:nil)
            }
            guard publish(),active,epoch==token else { return false }
            after(durationMS,tasks:tasks) { [weak self] in
                guard let self,self.active,self.epoch==token else { return }
                switch side {
                case .left: guard self.leftGeneration==generation else { return }; self.leftEffect=nil
                case .right: guard self.rightGeneration==generation else { return }; self.rightEffect=nil
                }
                _=self.publish()
            }
        }
        if !preset.pulses.isEmpty { return startMotor(preset,priority:priority,session:nil) }
        return active
    }
    /// Persistent safety demand; no-haptics deliberately leaves this existing safety channel available.
    /// CFG-TRIGGER: the wall's call site (`Desktop.wall`) names the `safety-wall` effect for both sides; each side then
    /// plays its own use (`safety-wall-left` / `-right`). Any other name is played as named. `off`: no wall felt (the
    /// Return guard itself is unchanged).
    package func setWall(named name:String, side:TriggerSide, on:Bool) throws {
        let chosen=name == TriggerUse.effect("safety-wall") ? TriggerUse.effect(side == .left ? "safety-wall-left":"safety-wall-right"):name
        guard chosen != "off" else { setWallSound(nil,side:side); return }
        guard let sound=TriggerSound.named(chosen,catalog:catalog) else { throw HapticError(L10n.t("app.hapticPlayback.wallMissing.error", ["name": chosen])) }
        setWallSound(on ? sound:nil,side:side)
    }
    package func setWallBytes(_ bytes:[UInt8],side:TriggerSide,on:Bool) {
        guard bytes.count==11 else { return }
        setWallSound(on ? TriggerSound(bytes:bytes,frequencies:nil):nil,side:side)
    }
    private func setWallSound(_ sound:TriggerSound?,side:TriggerSide) {
        guard active,enabled else { return }
        switch side { case .left: leftWall=sound; case .right: rightWall=sound }
        _=publish()
    }

    // MARK: CFG-TRIGGER

    /// The trigger editor's audition (null clears a side); the page clears it when its dialog closes.
    package func audition(left:TriggerZoneEffect??, right:TriggerZoneEffect??) {
        guard rumble == nil else { return }
        if let left { audition.left=left?.sound }
        if let right { audition.right=right?.sound }
        _=publish()
    }
    package var auditioning:Bool { audition.left != nil || audition.right != nil }
    /// Both triggers on their way to open the skill wheel (`wheel-approach`).
    package func wheelApproach(_ on:Bool) {
        guard on != approaching else { return }
        approaching=on
        if active,enabled,TriggerUse.sound("wheel-approach",catalog:catalog) != nil { _=publish() }
    }
    /// The app in front, for its resting effect (`triggerEffects.apps`, else Global's `triggerEffects.global`); also
    /// called when the configuration changes.
    package func front(app:String?, in configuration:Configuration = .live) {
        let names=configuration.triggerEffects.resting(for:app)
        func sound(_ name:String?) -> TriggerSound? { name.flatMap { TriggerSound.named($0,catalog:catalog,in:configuration) } }
        let next=(left:sound(names.l2),right:sound(names.r2))
        guard next.left != resting.left || next.right != resting.right else { return }
        resting=next
        if active,enabled { _=publish() }
    }
    /// Every frame's trigger travel (0…1): a vibration curve follows the zone the trigger is in.
    package func travel(l2:Float, r2:Float) {
        guard active,enabled else { return }
        let calibration=TriggerCalibration.current
        zone.left=TriggerTravel.zoneIndex(at:Double(l2),zones:calibration.zones(.left))
        zone.right=TriggerTravel.zoneIndex(at:Double(r2),zones:calibration.zones(.right))
        let now=scheduler.now(), token=epoch
        let decisions=[resend.left.check(playing.left?.frequencies?[zone.left],now:now),
                       resend.right.check(playing.right?.frequencies?[zone.right],now:now)]
        if decisions.contains(.now) { _=publish(); return }
        for case .after(let wait) in decisions {
            zoneTasks.add(max(0,wait)) { [weak self] in
                guard let self,self.active,self.enabled,self.epoch==token else { return }
                _=self.publish()
            }
        }
    }
    @discardableResult private func startMotor(_ preset:HapticPreset, priority:Priority,
                                               session:UInt64?, shutdown:Bool=false, agent:UUID?=nil) -> Bool {
        guard active,hapticsEnabled,(enabled || shutdown) else { return false }
        if let currentPriority,currentPriority.rawValue>priority.rawValue { return false }
        if priority == .toggle { pending=nil }
        let startEpoch = epoch, nextMotor = motor &+ 1
        cancelMotor()
        guard active, epoch == startEpoch, motor == nextMotor, enabled || shutdown else { return false }
        currentName=preset.name; currentPriority=priority; motorSpeech=session
        agentToken = agent
        let token=epoch, playToken=motor
        func valid() -> Bool { active && epoch==token && motor==playToken }
        if let motorPlayer {
            guard let ms=motorPlayer.play(preset),valid(),validDelay(ms/1000) else {
                if valid() { cancelMotor(); _=publish() }; return false
            }
            guard publish(),valid() else { return false }
            after(ms,tasks:motorTasks) { [weak self] in self?.finishMotor(epoch:token,play:playToken) }
        } else {
            // Merge coincident endpoints so adjoining segments don't emit a spurious zero frame.
            var boundaries:[Double:(UInt8,UInt8)]=[:]
            for p in preset.pulses {
                boundaries[p.atMS+p.durationMS]=(0,0)
                boundaries[p.atMS]=(p.strong,p.weak)
            }
            guard let end=boundaries.keys.max(),validDelay(end/1000) else { cancelMotor(); _=publish(); return false }
            if let first=boundaries.removeValue(forKey:0) { setMotors(first) }
            guard publish(),valid() else { return false }
            for time in boundaries.keys.sorted() {
                guard valid() else { return false }
                let value=boundaries[time]!
                after(time,tasks:motorTasks) { [weak self] in
                    guard let self,self.active,self.epoch==token,self.motor==playToken else { return }
                    if time==end { self.finishMotor(epoch:token,play:playToken) }
                    else { self.setMotors(value); _=self.publish() }
                }
            }
        }
        return active && epoch==token
    }
    private func setMotors(_ value:(UInt8,UInt8)) {
        frame.strong=UInt8(Double(value.0)*scale); frame.weak=UInt8(Double(value.1)*scale)
    }
    private func finishMotor(epoch token:UInt64,play:UInt64) {
        guard active,epoch==token,motor==play else { return }
        let replay=currentPriority == .release && motorSpeech==pending && pending==speech && waiting
        cancelMotor()
        guard publish(),epoch==token else { return }
        if replay { pending=nil; waiting=false; _=namedMotor("speech-estimated",priority:.estimated,session:speech) }
    }
    /// An event's cue on the motor timeline (CFG-CORE: the event names are in `HapticCues.swift`).
    @discardableResult private func namedMotor(_ event:String,priority:Priority,session:UInt64?,shutdown:Bool=false) -> Bool {
        let name=Names.table.events[event]?.cue ?? event
        do { return startMotor(try catalog.preset(named:name),priority:priority,session:session,shutdown:shutdown) }
        catch { print("⚠️ \(error)"); return false }
    }
    @discardableResult package func beginSpeech(immediate:Bool=false) -> UInt64 {
        guard active,enabled,hapticsEnabled else { return speech }
        invalidateSpeech()
        recording=true
        let session=speech, token=epoch
        if motorSpeech != nil || agentToken != nil { cancelMotor() }
        guard active, epoch == token, speech == session, recording else { return session }
        guard publish(),epoch==token,speech==session,recording else { return session }
        let enter:()->Void = { [weak self] in
            guard let self,self.active,self.enabled,self.epoch==token,self.speech==session,self.recording else { return }
            _=self.namedMotor("speech-enter",priority:.speechEnter,session:session)
        }
        if immediate {enter()} else {after(max(0,startDelayMS),tasks:speechTasks,enter)}
        // Trigger demand remains live without the optional light loop. Stop cancels this owner too.
        guard active,epoch==token,speech==session,recording else { return session }
        speechTasks.add(0.5,repeating:0.5) { [weak self] in
            guard let self,self.active,self.enabled,self.epoch==token,self.speech==session,self.recording else { return }
            _=self.publish()
        }
        return session
    }
    package func endSpeech(session:UInt64) {
        guard active,enabled,hapticsEnabled,session==speech,recording else { return }
        recording=false; waiting=true; speechTasks.cancel()
        finishSpeechFeedback(session:session)
    }
    private func finishSpeechFeedback(session:UInt64) {
        let token=epoch
        guard active,enabled,speech==session,waiting else {return}
        guard publish() else {
            if active,epoch==token,speech==session,waiting {
                speechTasks.add(0.05) { [weak self] in self?.finishSpeechFeedback(session:session) }
            }
            return
        }
        guard epoch==token,speech==session,waiting else {return}
        after(max(0,stopDelayMS),tasks:speechTasks) { [weak self] in
            guard let self,self.active,self.enabled,self.epoch==token,self.speech==session,self.waiting else { return }
            _=self.namedMotor("speech-release",priority:.release,session:session)
        }
        guard active,epoch==token,speech==session,waiting else { return }
        let delay=3*max(0,gapMS)+max(0,sendDelayMS)
        guard gapMS.isFinite,sendDelayMS.isFinite,validDelay(delay/1000) else { return }
        after(delay,tasks:speechTasks) { [weak self] in
            guard let self,self.active,self.enabled,self.hapticsEnabled,self.epoch==token,self.speech==session,self.waiting else { return }
            if self.currentPriority == .release,self.motorSpeech==session { self.pending=session; return }
            self.waiting=false; self.pending=nil
            _=self.namedMotor("speech-estimated",priority:.estimated,session:session)
        }
    }
    package func setEnabled(_ value:Bool,announce:Bool=true) {
        guard active,enabled != value else { return }
        enabled=value; invalidateSpeech(); cancelMotor(); clearTriggers()
        let token=epoch
        guard publish(),epoch==token else { return }
        if announce { _=namedMotor(value ? "desktop-on":"desktop-off",priority:.toggle,session:nil,shutdown:!value) }
    }
    package func setHapticsEnabled(_ value:Bool) {
        hapticsEnabled=value
        if !value {
            if let rumble { rumble.stop(); interaction = nil }
            invalidateSpeech(); cancelMotor(); leftTasks.cancel(); rightTasks.cancel()
            leftGeneration &+= 1; rightGeneration &+= 1; leftEffect=nil; rightEffect=nil
            _=publish()
        }
    }
    package func layerEntered(_ layer:DesktopInput.Layer) {
        let macro = layer == .macro
        if macro != macroLayer {
            macroLayer=macro
            if active,enabled,TriggerUse.sound("macro-layer",catalog:catalog) != nil { _=publish() }
        }
        guard macro else { return }
        _=try? play(event:"macro-layer")
    }
    deinit { suspend() }
}

extension HapticPlayback: InteractionFeel {
    package func returnArmed() {
        // A motor-only connection already gave its warning in setInteraction.
        if rumble == nil { _ = try? play(event: "return-armed") }
    }
}
