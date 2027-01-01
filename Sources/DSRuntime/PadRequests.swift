// PadRequests.swift — what a page asks of the interface mode (`padCue`, `padFocus`, `padText`…). The mode itself, the
// controller's presses turned into navigation keys, is PadMode.swift.
import DSBase
import DSConfig
import Foundation

/// Spec §7.2: the page's `padCue`, `padFocus` and `padText`, from the main window or the memo panel. One instance,
/// so leaving the interface mode can undo what the page left on (voice input).
package final class PadRequests {
    package static let types: [String: Set<String>] = ["padCue": ["cue", "pan"], "padFocus": ["kind"], "padText": ["action"], "padReady": ["ready"], "padClaim": ["buttons"], "padTrigger": ["r2"]]
    package static let cues: Set<String> = ["select", "wall", "activate", "open", "close", "detent", "edge", "focus", "deny", "page", "section", "drawer-in", "drawer-out", "moment", "ratchet", "theme-roll"]
    private let cue: (WebCue, Double) -> Void
    private let dictation: () -> Bool
    private let native: (Bool) -> Void
    private let edit: (Bool) -> Void
    private let claim: (Set<PadClaim>) -> Void
    private let trigger: (Bool) -> Void
    /// A paused controller may still navigate the page. Only an existing dictation may end.
    package var canStartDictation: () -> Bool = { true }
    private(set) var dictating = false { didSet { MicrophoneNeed.shared.set(.pad, dictating) } }   // MIC-GATE
    /// The main window's page handles the navigation events (`padReady`). Until it says so, the window never takes
    /// the controller: a page without them would leave it with nothing to do. Forgotten when the page reloads.
    package var windowReady = false

    package init(cue: @escaping (WebCue, Double) -> Void, dictation: @escaping () -> Bool,
         native: @escaping (Bool) -> Void = { _ in }, edit: @escaping (Bool) -> Void = { _ in },
         claim: @escaping (Set<PadClaim>) -> Void = { _ in }, trigger: @escaping (Bool) -> Void = { _ in }) {
        self.cue = cue; self.dictation = dictation; self.native = native; self.edit = edit; self.claim = claim; self.trigger = trigger
    }

    /// nil when handled; otherwise why the request was refused (the bridge answers `INVALID_MESSAGE`).
    package func handle(_ type: String, _ payload: [String: Any]) -> String? {
        switch type {
        case "padCue":
            guard let name = payload["cue"] as? String, Self.cues.contains(name), let cue = WebCue(rawValue: name) else { return L10n.t("app.padMode.unknownCue.error") }
            guard let pan = payload["pan"] as? NSNumber, !pan.isJSONBoolean, pan.doubleValue.isFinite else { return L10n.t("app.padMode.pan.error") }
            self.cue(cue, max(-1, min(1, pan.doubleValue)))
        case "padFocus":
            guard let kind = payload["kind"] as? String, ["select", "number", "text", "other", "native", "edit"].contains(kind) else { return L10n.t("app.padMode.controlKind.error") }
            // 'native': a practice area (tutorial, calibration) wants the ordinary mappings; any other kind brings the mode back.
            // 'edit' (UNIFY): a field is being edited — ordinary mappings too, but confirm / back still reach the page.
            edit(kind == "edit")
            native(kind == "native" || kind == "edit")
        case "padReady":
            guard let ready = payload["ready"] as? NSNumber, ready.isJSONBoolean else { return L10n.t("app.padMode.ready.error") }
            windowReady = ready.boolValue
        case "padClaim":
            // The page takes these buttons for itself (the keys page's □); an empty list gives them back.
            guard let names = payload["buttons"] as? [String] else { return L10n.t("app.padMode.claim.error") }
            let buttons = names.compactMap(PadClaim.init(rawValue:))
            guard buttons.count == names.count else { return L10n.t("app.padMode.claim.error") }
            claim(Set(buttons))
        case "padTrigger":
            // M2: the focus is on a head R2 opens ('drawer': resistance, and only a full pull opens it) or not ('none').
            guard let r2 = payload["r2"] as? String, ["drawer", "none"].contains(r2) else { return L10n.t("app.padMode.trigger.error") }
            trigger(r2 == "drawer")
        case "padText":
            guard let action = payload["action"] as? String, ["begin", "end"].contains(action) else { return L10n.t("app.padMode.textAction.error") }
            if action == "begin", !canStartDictation() { return L10n.t("xbox.grant.wait.text") }
            if (action == "begin") != dictating, dictation() { dictating.toggle() }
        default: return L10n.t("app.appBridge.unknownType.error")
        }
        return nil
    }

    /// The interface mode ended (or moved to another surface): voice input stops.
    package func modeEnded() {
        if dictating, dictation() { dictating = false }
        dictating = false
    }
}
