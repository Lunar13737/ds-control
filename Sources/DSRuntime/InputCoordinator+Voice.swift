// 语音对协调器的部分：听写键、按住说话、语音期间暂停桌面输出

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

extension InputCoordinator {
    /// False when the key could not be sent.
    @discardableResult package func tapDictationKey() -> Bool {
        do {try postDictation(true);try postDictation(false);return true} catch {warn(L10n.t("app.desktopVoice.toggleFailed.error"));return false}
    }
    /// The toggle-type dictation: one tap starts, and the next press of any key (or the touchpad) ends it.
    package func toggleDictation() {
        guard session.state.enabled,!session.voiceBlocked else {return}
        if endDictationToggle() { return }
        guard host.canStartDictation() else { return }
        prepareDictation { [weak self] in
            guard let self, session.state.enabled, !session.voiceBlocked, !stage.toggled else { return }
            stage.toggled = tapDictationKey()
        }
    }
    /// Design VOICE R16: the note panel taps the toggle key itself, without the "next press ends it" mode, so the
    /// second 录音 press reaches the panel. False when the key could not be sent.
    package func tapDictation() -> Bool {
        guard session.state.enabled,!session.voiceBlocked else {return false}
        return tapDictationKey()
    }
    /// A touchpad press while toggled ends the toggle instead of doing anything else.
    package func endDictationToggle() -> Bool {
        guard stage.toggled else {return false}
        stage.toggled=false;tapDictationKey();return true
    }
    @discardableResult package func prepareVoice(at now:Double,voiceOwner:UUID?=nil) -> Bool {
        defer { onTouchpadContext?(false,voiceOwner) }
        guard interrupt(at:now,voiceOwner:voiceOwner) else {return false}
        stage.suppress(sample);macros.cancel()
        take(.voice,at:now)
        if requireVoiceNeutral {physicalNeedsRelease=true}
        session.voiceBlocked=true
        onStatusContext?(false)
        return true
    }
    package func voiceReleased() {session.voiceBlocked=false}
    @discardableResult package func sendReturn(at now:Double) -> Bool {
        guard session.state.enabled,interrupt(at:now) else {return false}
        let result=keyboard.send(key:.enter)
        if case .failure(_,let message)=result {warn(message)}
        return result == .success
    }
}
