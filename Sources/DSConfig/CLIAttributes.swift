import Foundation

/// AC-COVER B0: every field of `config.json` and `local.json`, and who writes it: a `dsctl` command, only the user,
/// DS Control itself, or a later step of AC-COVER. `CLICoverageTests` walks everything the reader accepts and fails
/// on a field that is in no row, or on a row nothing matches, so a new field must say here who writes it.
///
/// A pattern names a field by its path; `*` is any name in a map (an app's bundle id, a wheel's name). A row owns
/// everything below it: `haptics.bindings` is every feel of every place.
package enum CLIAttributes {
    package enum Owner: Equatable {
        /// The commands that write it (their names).
        case commands([String])
        /// A row of `CLISettings.table` (`set <name>`).
        case setting(String)
        /// Only the user, in the app (`CLIHumanOnly` row).
        case human(String)
        /// DS Control keeps it itself (a version, when a card was edited, the deleted cards an `unbind` keeps).
        case kept
        /// A later step of AC-COVER takes it (`B5`): the list only shrinks.
        case pending(String)
        /// Read only while the field named (a row of its own) is absent, and never written once it is there: the old
        /// reminder parameters, which make the built-in alarms until the first `alarm` write stores the list.
        case replaced(String)
    }
    package enum File: String { case config, local }
    package struct Attribute {
        package let pattern: [String]
        package let file: File
        package let owner: Owner
        /// `haptics.bindings`, `local.memo.folder`.
        package var dotted: String { (file == .local ? "local." : "") + pattern.joined(separator: ".") }
    }

    static func row(_ pattern: String, _ owner: Owner, _ file: File = .config) -> Attribute {
        Attribute(pattern: pattern.split(separator: ".").map(String.init), file: file, owner: owner)
    }

    package static let rows: [Attribute] = {
        let keys: Owner = .commands(["bind", "unbind"]), appKeys: Owner = .commands(["bind --app", "unbind --app"])
        var out: [Attribute] = [
            row("schemaVersion", .kept), row("writtenBy", .kept), row("editedAt", .kept), row("trash", .kept),
            row("base", keys), row("macro", keys), row("triggers", keys), row("input.gestures", keys),
            row("macros", .commands(["macro add", "macro rename", "macro remove", "bind"])),
            row("apps.*.base", appKeys), row("apps.*.macro", appKeys), row("apps.*.triggers", appKeys),
            row("apps.*.enabled", .commands(["profile on", "profile off"])),
            row("apps.*.parameters", .commands(["set --app"])),
            row("apps.*.returnGuard", .commands(["set return-guard --app"])), row("apps.*.wheels", .commands(["wheel put --app", "wheel clear --app", "wheel move --app", "wheel icon --app", "wheel remove", "macro rename", "macro remove"])),
            // AC-COVER B8: `slashText`, `atText` and `returnGuard` are settings (below); the hand-back list is its own command.
            row("handBack", .commands(["hand-back set"])),
            // TASTE-105: the theme worn and the player's own themes; presets are not in the file.
            row("theme.current", .commands(["theme use", "theme remove"])),
            row("theme.mine", .commands(["theme copy", "theme set", "theme rename", "theme remove", "theme import"])),
            // TASTE-605: the theme a Profile puts on while it is in effect.
            row("apps.*.theme", .commands(["theme use --app", "theme remove"])),
            // FILTER: the chain laid over the 3D views and the player's saved chains.
            row("filter.current", .commands(["filter add", "filter set", "filter remove", "filter clear", "filter use"])),
            row("filter.mine", .commands(["filter save", "filter drop", "filter import"])),
            // AC-COVER B7: the main wheel's Global droplets are the top-level `wheel`; every other wheel, with its settings and
            // droplets, is in `wheels`. A macro renamed or removed takes its droplets with it.
            row("wheel", .commands(["wheel put", "wheel clear", "wheel move", "wheel icon", "macro rename", "macro remove"])),
            row("wheels", .commands(["wheel add", "wheel set", "wheel remove", "wheel put", "wheel clear", "wheel move", "wheel icon", "macro rename", "macro remove"])),
            row("haptics.bindings", .commands(["feel", "bind --feel"])), row("haptics.appBindings", .commands(["feel --app", "bind --app --feel"])),
            row("haptics.cues", .commands(["cue add", "cue set", "cue change", "cue rename", "cue remove"])),
            row("haptics.events", .commands(["event set", "cue rename"])),
            row("haptics.materials", .commands(["material add", "material set", "material remove"])),
            row("triggerEffects.global", .commands(["trigger rest"])), row("triggerEffects.apps", .commands(["trigger rest --app"])),
            row("triggerEffects.library", .commands(["trigger effect add", "trigger effect set", "trigger effect change", "trigger effect rename", "trigger effect remove"])),
            row("triggerUses", .commands(["trigger use", "trigger effect rename"])),
            // AC-COVER B6: each state's look, the order, the state each Agent notice shows, an app's own colour; the rest
            // of `light` are settings (`light-bar` …).
            row("light.states", .commands(["light set", "light change"])), row("light.priority", .commands(["light order"])),
            row("light.agent", .commands(["light agent"])), row("light.apps", .commands(["light set --app"])),
            row("reminders.items", .commands(["alarm add", "alarm set", "alarm on", "alarm off", "alarm remove", "voice rename"])),
            row("agent.tier", .human("agent-permissions")), row("agent.apps", .human("agent-permissions")),
            row("agent.domains", .human("agent-permissions")), row("agent.speech", .human("agent-permissions")),
            row("agent.stillnessGuard", .human("agent-permissions")),
            row("parameters.standReminderMinutes", .replaced("reminders.items")), row("parameters.waterReminderMinutes", .replaced("reminders.items")),
            row("parameters.workdayStart", .replaced("reminders.items")), row("parameters.workdayEnd", .replaced("reminders.items")),

            row("cards.trash", .kept, .local), row("cards.editedAt", .kept, .local),
            // AC-COVER B9: through the App, which keeps them; a repository is added once its host is signed in to.
            row("memo.folder", .commands(["memo folder"]), .local), row("memo.repositories", .commands(["memo repo add", "memo repo remove"]), .local),
            // AC-COVER B10: 录完自动整理. An Agent may turn it off and change the model, effort and instructions; turning it on
            // and choosing the Agent are the user's, confirmed on the controller (and on only with the Agent confirmed, `ConfirmedValues`).
            row("memo.tidy.enabled", .commands(["memo tidy off"]), .local), row("memo.tidy.agent", .human("memo-tidy"), .local),
            row("memo.tidy.model", .commands(["memo tidy model"]), .local), row("memo.tidy.effort", .commands(["memo tidy effort"]), .local),
            row("memo.tidy.instructions", .commands(["memo tidy instructions"]), .local),
            row("triggerCalibration", .human("trigger-calibration"), .local),
            row("aida.place", .kept, .local), row("aida.agent", .human("aida-agent"), .local), row("aida.options", .human("aida-agent"), .local),
            row("aida.programs", .human("aida-agent"), .local),
            // AC-COVER B8: through the App, which owns `local.json`; the passphrase is never in a file.
            row("microphone.fallback", .commands(["set mic-fallback"]), .local),
            row("handoff.edge", .commands(["handoff edge"]), .local), row("handoff.host", .commands(["handoff host"]), .local),
            row("handoff.computers", .commands(["handoff computer"]), .local),
        ]
        out += CLISettings.table.map { Attribute(pattern: $0.path, file: .config, owner: .setting($0.name)) }
        out += CLISettings.pending.sorted().map { row($0, .pending("B5")) }
        return out
    }()

    /// The row that owns a path (the longest pattern it starts with), nil when none does.
    package static func owner(of path: [String], in file: File) -> Attribute? {
        rows.filter { $0.file == file && matches($0.pattern, prefixOf: path) }.max { $0.pattern.count < $1.pattern.count }
    }
    /// Whether `path` starts with `pattern` (`*` matches any one name).
    package static func matches(_ pattern: [String], prefixOf path: [String]) -> Bool {
        pattern.count <= path.count && zip(pattern, path).allSatisfy { $0 == "*" || $0 == $1 }
    }
}
