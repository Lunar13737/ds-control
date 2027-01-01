// TSK-PAD-NATIVE：界面模式（手柄操作 DS Control 自己的界面，spec §4、§7）

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

extension InputCoordinator {
    package func switchPad(to surface:PadSurface?,_ input:DesktopInput.Snapshot,at now:Double) {
        let old=pad
        pad=surface;padSwap=configuration.parameters.swapConfirm;padClaimHeld=[]
        // The drawer was the page's on the surface left behind; the new one asks again if it wants it.
        if old != surface {padTrigger(false)}
        // What is held now never reaches the other side: not the page, not the ordinary mappings.
        padHidden=input.actualButtons.intersection(Self.padKeys)
        padHiddenSticks=(hypot(input.leftX,input.leftY)>WebLayer.stickRecentre,hypot(input.rightX,input.rightY)>WebLayer.scrollDead)
        let toggled=stage.toggled,spent=stage.spent;stage=TriggerStage();stage.toggled=toggled;stage.adopt(input,spent:spent)
        if let old,old != surface {onPad?(.mode(active:false,surface:old,swapConfirm:padSwap),old)}
        if let surface {
            take(.interface,at:now)
            translator=PadTranslator();translator.swapConfirm=padSwap;translator.begin(input,at:now)
            onPad?(.mode(active:true,surface:surface,swapConfirm:padSwap),surface)
        }
        if (old == nil) != (surface == nil) {onPadChanged?()}
    }
    /// Leaves the interface mode at once (the window closed, the panel ended), without waiting for a sample.
    package func padChanged(at now:Double) {
        guard active,recorder==nil else {return}
        let surface=padWanted(now)
        if surface != pad {switchPad(to:surface,sample,at:now)}
    }
    /// `padFocus` from the page: 'native' hands the controller back to the ordinary mappings while the window stays in front.
    package func padNative(_ on:Bool,at now:Double) {
        lastNow=now
        if on {
            guard let surface=pad ?? padSurface() else {return}
            padNative=surface
        } else {
            guard padNative != nil else {return}
            padNative=nil
        }
        padChanged(at:now)
    }
    /// UNIFY: `padFocus` 'edit' — a field is being edited. The controller has its ordinary mappings (typing, deleting,
    /// the caret), except the confirm and back buttons: those go to the page as `confirm` / `back`, which applies or
    /// gives up the edit. The buttons are the ones the interface mode last used (`translator.map`, DS Control's own Profile).
    package func padEditing(_ on:Bool) {padEdit=on;if !on {padEditHeld=[]}}
    package func editKeys(_ input:inout DesktopInput.Snapshot) {
        guard padEdit,let surface=padNative else {padEditHeld=[];return}
        var keys:[DesktopInput.Button:PadKey]=[:]
        for (button,key) in translator.map.buttons where key == .confirm || key == .back {
            keys[button]=padSwap ? (key == .confirm ? .back:.confirm):key
        }
        let held=input.actualButtons.intersection(Set(keys.keys))
        for button in held.subtracting(padEditHeld) {onPad?(.key(PadTranslator.Event(key:keys[button]!,repeats:false)),surface)}
        padEditHeld=held
        input.buttons.subtract(held)
        if let physical=input.physicalButtons {input.physicalButtons=physical.subtracting(held)}
    }
    /// M2: `padTrigger` from the page: its focus is on a head R2 opens (the drawer) or not.
    package func padTrigger(_ drawer:Bool) {
        guard drawer != padDrawer else {return}
        padDrawer=drawer;onPadDrawer?(drawer)
    }
    /// `padClaim` from the page: the buttons it takes for itself while the interface mode is on (the keys page's □).
    package func padClaim(_ buttons:Set<PadClaim>) {padClaimed=buttons;padClaimHeld=padClaimHeld.intersection(Set(buttons.map(\.button)))}
    /// A claimed button pressed on its own goes to the page as `padButton`, and neither the page's keys nor the
    /// ordinary mappings see it. Pressed with anything else (L1 + □, a combo), it is the engine's as before.
    package func claimKeys(_ input:inout DesktopInput.Snapshot) {
        guard let surface=pad,!padClaimed.isEmpty else {padClaimHeld=[];return}
        let claimed=Set(padClaimed.map(\.button)),held=input.actualButtons
        padClaimHeld.formIntersection(held)
        let alone=input.l2<WebLayer.triggerRest && input.actualR2<WebLayer.triggerRest
        for claim in PadClaim.allCases where padClaimed.contains(claim) && held.contains(claim.button) && !padClaimHeld.contains(claim.button) {
            guard alone,held.subtracting([claim.button]).isEmpty,sample.actualButtons.subtracting(claimed).isEmpty else {continue}
            padClaimHeld.insert(claim.button)
            onPad?(.button(claim),surface)
        }
        input.buttons.subtract(padClaimHeld)
        if let physical=input.physicalButtons {input.physicalButtons=physical.subtracting(padClaimHeld)}
    }
    package func padWanted(_ now:Double, preview:Bool = false)->PadSurface? {
        guard let surface=padSurface() else {padNative=nil;return nil}
        if let native=padNative {
            if native == surface {return nil}
            padNative=nil
        }
        guard preview || session.state.enabled,!session.voiceBlocked else {return nil}
        return surface
    }
    package func hidePadHeld(_ input:inout DesktopInput.Snapshot) {
        host.confirmClaims(&input) // PICK-GUARD: while a confirmation waits, sticks and triggers are its gesture
        padHidden.formIntersection(input.actualButtons)
        if hypot(input.leftX,input.leftY)<=WebLayer.stickRecentre {padHiddenSticks.left=false}
        if hypot(input.rightX,input.rightY)<=WebLayer.scrollDead {padHiddenSticks.right=false}
        input.buttons.subtract(padHidden)
        if let physical=input.physicalButtons {input.physicalButtons=physical.subtracting(padHidden)}
        if padHiddenSticks.left {input.leftX=0;input.leftY=0}
        if padHiddenSticks.right {input.rightX=0;input.rightY=0}
    }
    package func translate(_ samples:[DesktopInput.Snapshot],at now:Double, map:PadTranslator.Map? = nil) {
        guard let surface=pad else {return}
        // A pending R1 is still the page's (its short press is a tab); the switcher once up is not.
        let handedOver=session.selecting || session.interacting || session.layer == .macro
        translator.map=map ?? PadTranslator.Map(configuration)
        translator.sticksClaimed=host.sticksClaimed()
        translator.r2Drawer=padDrawer
        for var input in samples {
            // R3 held (the R3+R2 desktop switch) comes from its own callback, not the sample.
            if session.r3Held {input.actualR3=true}
            let out=translator.receive(input,at:now,handedOver:handedOver)
            for event in out.events {onPad?(.key(event),surface)}
            if let scroll=out.scroll {onPad?(.scroll(dx:scroll.dx,dy:scroll.dy),surface)}
        }
    }
}
