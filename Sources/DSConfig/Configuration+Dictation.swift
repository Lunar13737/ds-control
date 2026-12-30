import Foundation

/// CFG-CORE · 听写: the `dictation` block — sending after dictation, the voice-coil delay, the microphone lock and the
/// memo transcription's language and feedback repository.
extension Configuration {
    package struct Dictation: ConfigurationBlock {
        package static let key = "dictation"
        /// Press Return after dictation ends (was `--auto-send`), `sendDelayMs` later (was `--send-delay-ms`).
        package var autoSend = false
        package var sendDelayMs = 900
        /// How long the voice-coil cue waits for the audio path to settle (was `--haptic-delay-ms`).
        package var hapticDelayMs = 200
        /// Keep the system input on the chosen microphone (was UserDefaults `micLockEnabled`). On by default
        /// (maintainer, 2026-11-26): over Bluetooth, dictation and memos need the system input on DualSense Microphone,
        /// and with the lock off a memo would not open at all.
        package var micLock = true
        /// Say so, over the program in front, when the dictation held on the controller records from another microphone.
        package var micNotice = true
        /// Recordings may file feedback to DS Control's own repository (was UserDefaults `memoFeedbackRepository`).
        package var memoFeedback = true
        /// The language memos are transcribed in.
        package var memoLocale = "zh_CN"
        package init() {}
        @PerLanguage package static var locales: [String: String] = ["zh_CN": L10n.t("app.config.dictation.zh_CN.name"), "en_US": L10n.t("app.config.dictation.en_US.name"), "ja_JP": L10n.t("app.config.dictation.ja_JP.name"), "yue_CN": L10n.t("app.config.dictation.yue_CN.name")]
        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .bool("autoSend", L10n.t("app.config.dictation.autoSend.label"), \.autoSend),
            .integer("sendDelayMs", L10n.t("app.config.dictation.sendDelayMs.label"), \.sendDelayMs, 0...5000),
            .integer("hapticDelayMs", L10n.t("app.config.dictation.hapticDelayMs.label"), \.hapticDelayMs, 0...2000),
            .bool("micLock", L10n.t("app.config.dictation.micLock.label"), \.micLock),
            .bool("micNotice", L10n.t("app.config.dictation.micNotice.label"), \.micNotice),
            .bool("memoFeedback", L10n.t("app.config.dictation.memoFeedback.label"), \.memoFeedback),
            .text("memoLocale", L10n.t("app.config.dictation.memoLocale.label"), \.memoLocale, pattern: "^[a-z]{2,3}([_-][A-Za-z]{2,4})?$", maxLength: 16, kind: "choice",
                  options: ["zh_CN", "en_US", "ja_JP", "yue_CN"].map { ["value": $0, "label": locales[$0]!] }),
        ]
    }
}
