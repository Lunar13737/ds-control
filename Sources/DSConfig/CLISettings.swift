import Foundation

/// AC-TEXT (coverage.md §二 4): the plain numbers and switches, read with `settings [area]` and written with
/// `set <name> <value> [--app A]`. One kebab-case name each; the value is shown and taken in a unit that keeps two
/// decimals meaningful (`0.4s`, `10%`, `180Hz`). Numbers may be relative: `+200`, `-0.05`, `+20%`.
package enum CLISettings {
    /// `settings`, `set`.
    static let commands: [CLICommand] = [
        .read("settings", "dsctl settings [area|setting] [--app A] [--all]", options: ["--app", "--all"], most: 1) { c in
            try settings(c.rest.first, app: try c.app(), all: c.args.all, current: c.current, ui: c.ui)
        },
        .edit("set", "dsctl set <setting> <value> [--app A] [--check]", options: ["--app"]) { c, draft in
            let app = try c.app(), name = c.rest.first ?? ""
            if let row = CLIHumanOnly.row(forSetting: name) { throw CLIHumanOnly.refusal(row.name, ui: c.ui, tried: (["set"] + c.rest).joined(separator: " ")) }
            // A setting in a block only the user changes: said before its value is read, so no second try is made.
            if !c.inApply, let setting = setting(name), let block = ToolHumanOnly.blocksTouched(by: setting.path(app: app.id)).first(where: c.engine.humanOnly.contains) {
                throw CLIHumanOnly.refusal(CLIHumanOnly.row(forBlock: block)?.name ?? "agent-permissions", ui: c.ui, tried: nil)
            }
            try set(c.rest, app: app, draft: &draft)
        },
        // AC-COVER B8: its value is an action (`set` takes one word), so it is a command of its own; `settings` lists it.
        .edit("set return-guard", "dsctl set return-guard action <name>|keys <combo>|macro <name>|default [--app A] [--check]", options: ["--app"]) { c, draft in
            try returnGuard(c.rest, app: try c.app(), draft: &draft)
        },
    ]

    package enum Unit: Equatable {
        case plain, seconds, ms, percent, minutes, hz, toggle, colour, choice
        /// AC-COVER B5: a percentage stored as 0–100 (`reminderVolume`), shown `80%`.
        case points
        /// AC-COVER B6: decibels above the noise floor (`8dB`).
        case db
        /// AC-COVER B6: a fixed level in dBFS (`-60dB`, at or below 0), or `auto` (none: the level follows the room).
        case dbfs
        /// AC-COVER B8: what an action types (`slashText`): 1–4 ASCII characters, shown quoted.
        case text
        /// AC-COVER B8: an action (`returnGuard`), written with `set return-guard`.
        case action
        /// The keys a voice action sends (`CLIVoiceKeys`).
        case keys
    }
    package struct Setting {
        package let name: String
        /// Where Global's value is in the document.
        package let path: [String]
        package let area: String
        package let unit: Unit
        /// Put away under "more" on the settings page; `settings --all` lists it.
        package let rare: Bool
        /// A parameter that is not Global-only: an app's Profile may set it.
        package var perApp: Bool {
            if path == ["returnGuard"] { return true }   // an app's Profile has its own (`Configuration.appSections`)
            return path.first == "parameters" && !(Configuration.parameterSpecs.first { $0.name == path[1] }?.globalOnly ?? true)
        }
        package var hint: String { L10n.of("cli.setting", name + ".hint") }
        package func path(app: String?) -> [String] { app.map { ["apps", $0] + path } ?? path }
    }

    package static let areas = ["cursor", "repeat", "touchpad", "controller", "trigger", "microphone", "appearance", "haptics", "alarms", "light"]

    package static let table: [Setting] = {
        func p(_ name: String, _ id: String, _ area: String, _ unit: Unit, rare: Bool = false) -> Setting {
            Setting(name: name, path: ["parameters", id], area: area, unit: unit, rare: rare)
        }
        func b(_ name: String, _ path: [String], _ area: String, _ unit: Unit, rare: Bool = false) -> Setting {
            Setting(name: name, path: path, area: area, unit: unit, rare: rare)
        }
        return [
            p("cursor-speed", "cursorSpeed", "cursor", .plain), p("scroll-speed", "scrollSpeed", "cursor", .plain),
            p("cursor-deadzone", "cursorDeadzone", "cursor", .percent), p("scroll-deadzone", "scrollDeadzone", "cursor", .percent),
            p("cursor-curve", "cursorCurve", "cursor", .plain), p("scroll-curve", "scrollCurve", "cursor", .plain),
            p("slow-down", "slowReduction", "cursor", .percent), p("speed-up", "fastIncrease", "cursor", .plain),
            p("invert-scroll", "invertScroll", "cursor", .toggle), p("swap-sticks", "swapSticks", "cursor", .toggle),
            p("cursor-stick", "cursorStick", "cursor", .toggle), p("scroll-stick", "scrollStick", "cursor", .toggle),
            p("zoom-deadzone", "zoomDeadzone", "cursor", .percent), p("zoom-interval", "zoomInterval", "cursor", .seconds),
            p("cursor-outer-deadzone", "cursorOuterDeadzone", "cursor", .percent, rare: true),
            p("scroll-outer-deadzone", "scrollOuterDeadzone", "cursor", .percent, rare: true),
            p("cursor-axis-deadzone", "cursorAxisDeadzone", "cursor", .percent, rare: true),
            p("scroll-axis-deadzone", "scrollAxisDeadzone", "cursor", .percent, rare: true),

            p("repeat-delay", "repeatDelay", "repeat", .seconds), p("repeat-interval", "repeatInterval", "repeat", .seconds),
            p("options-hold", "optionsHoldThreshold", "repeat", .seconds), p("touchpad-hold", "touchpadHoldThreshold", "repeat", .seconds),
            p("l1-hold", "l1HoldTime", "repeat", .seconds), p("r1-hold", "r1HoldTime", "repeat", .seconds),
            p("stick-click-time", "stickClickTime", "repeat", .seconds), p("combo-hold", "comboHoldTime", "repeat", .seconds),
            p("combo-double", "comboDoubleWindow", "repeat", .seconds), p("combo-window", "comboWindow", "repeat", .seconds),
            p("pad-shoulder-hold", "padShoulderHold", "repeat", .seconds, rare: true),
            p("web-tap-time", "webTapTime", "repeat", .seconds, rare: true), p("web-chord-window", "webChordWindow", "repeat", .seconds, rare: true),
            p("web-repeat-delay", "webRepeatDelay", "repeat", .seconds, rare: true), p("web-pad-interval", "webPadInterval", "repeat", .seconds, rare: true),
            p("web-stick-interval", "webStickInterval", "repeat", .seconds, rare: true),

            p("touchpad-sensitivity", "touchpadSensitivity", "touchpad", .plain), p("touchpad-deadzone", "touchpadDeadzone", "touchpad", .plain),
            p("touchpad-acceleration", "touchpadAcceleration", "touchpad", .plain), p("touchpad-max-gap", "touchpadMaxGap", "touchpad", .seconds, rare: true),

            p("swap-confirm", "swapConfirm", "controller", .toggle), p("lock-screen-on-lock", "lockScreenOnLock", "controller", .toggle),
            p("pick-step-delay", "agentStepDelay", "controller", .seconds),
            p("sleep-after", "idleSleepMinutes", "controller", .minutes), b("desktop-at-launch", ["input", "desktopAtLaunch"], "controller", .toggle),
            p("stick-edge", "stickEdge", "controller", .percent),
            b("hand-back-steam", ["handBackRules", "steam"], "controller", .toggle),
            b("hand-back-game-category", ["handBackRules", "gameCategory"], "controller", .toggle),
            b("hand-back-steam-path", ["handBackRules", "steamPath"], "controller", .toggle),
            b("edge-push-distance", ["input", "edgePush", "distance"], "controller", .plain, rare: true),
            b("edge-push-time", ["input", "edgePush", "duration"], "controller", .seconds, rare: true),
            b("edge-push-pause", ["input", "edgePush", "pause"], "controller", .seconds, rare: true),
            // AC-COVER B8: what the armed return sends, and what `type-slash` / `type-at` type.
            b("return-guard", ["returnGuard"], "controller", .action),
            b("slash-text", ["slashText"], "controller", .text, rare: true), b("at-text", ["atText"], "controller", .text, rare: true),

            p("safe-threshold", "safeThreshold", "trigger", .percent), p("press-threshold", "pressThreshold", "trigger", .percent),

            b("auto-send", ["dictation", "autoSend"], "microphone", .toggle), b("send-delay", ["dictation", "sendDelayMs"], "microphone", .ms),
            b("haptic-delay", ["dictation", "hapticDelayMs"], "microphone", .ms), b("mic-lock", ["dictation", "micLock"], "microphone", .toggle),
            b("dictation-hold-key", ["macros", "dictation"], "microphone", .keys), b("dictation-toggle-key", ["macros", "dictation_toggle"], "microphone", .keys),
            b("mic-notice", ["dictation", "micNotice"], "microphone", .toggle),
            b("memo-feedback", ["dictation", "memoFeedback"], "microphone", .toggle), b("memo-language", ["dictation", "memoLocale"], "microphone", .choice),

            b("controller-colour", ["appearance", "shell"], "appearance", .colour), b("follow-controller-colour", ["appearance", "follow"], "appearance", .toggle),
            b("web-colour", ["appearance", "web"], "appearance", .colour), b("language", ["appearance", "language"], "appearance", .choice),

            b("haptics", ["haptics", "enabled"], "haptics", .toggle), b("feel", ["haptics", "feel"], "haptics", .choice),
            b("haptic-strength", ["haptics", "strength"], "haptics", .percent), b("rumble-strength", ["haptics", "rumbleStrength"], "haptics", .plain),
            b("voicing-low", ["haptics", "voicing", "lowHz"], "haptics", .hz, rare: true), b("voicing-high", ["haptics", "voicing", "highHz"], "haptics", .hz, rare: true),
            b("voicing-attack", ["haptics", "voicing", "attackMS"], "haptics", .ms, rare: true),
            b("voicing-release", ["haptics", "voicing", "releaseMS"], "haptics", .ms, rare: true),

            // AC-COVER B5: what every alarm shares; the alarms themselves are `dsctl alarms`.
            p("alarm-volume", "reminderVolume", "alarms", .points), b("alarm-gap", ["reminders", "gapSeconds"], "alarms", .seconds),
            b("alarm-lead", ["reminders", "leadSeconds"], "alarms", .seconds, rare: true),

            // AC-COVER B6: what the whole light bar shares; each state's look is `dsctl light`.
            b("light-bar", ["light", "enabled"], "light", .toggle), b("light-brightness", ["light", "brightness"], "light", .percent),
            b("light-breathe", ["light", "breathe"], "light", .toggle), b("voice-light", ["light", "reactive"], "light", .toggle),
            b("player-lights", ["light", "playerLEDs"], "light", .toggle), b("mic-light", ["light", "micLED"], "light", .choice),
            b("light-follows-theme", ["light", "followTheme"], "light", .toggle),   // TASTE-605
            b("low-battery-light", ["light", "lowBatteryPercent"], "light", .points),
            b("light-hid", ["light", "hid"], "light", .toggle, rare: true),
            b("voice-light-gate", ["light", "meter", "gateDB"], "light", .db, rare: true),
            b("voice-light-range", ["light", "meter", "rangeDB"], "light", .db, rare: true),
            b("voice-light-floor", ["light", "meter", "floorDB"], "light", .dbfs, rare: true),
            b("voice-light-ceiling", ["light", "meter", "ceilDB"], "light", .dbfs, rare: true),
        ]
    }()

    /// Values that are not covered yet, by document path (`parameters.workdayStart`): later steps take them
    /// (coverage.md §六). The list only shrinks; `CLICoverageTests` fails on a value in neither place.
    package static let pending: Set<String> = []

    package static func setting(_ name: String) -> Setting? { table.first { $0.name == name } }
    package static func setting(at path: [String]) -> Setting? { table.first { $0.path == path } }

    // MARK: Ranges and choices

    /// The range of a number and its step (1 for whole numbers), and the choices of a choice.
    struct Limits { var range: ClosedRange<Double>?; var integer = false; var choices: [String] = [] }
    static func limits(_ s: Setting) -> Limits {
        if s.path.first == "parameters", let spec = Configuration.parameterSpecs.first(where: { $0.name == s.path[1] }) {
            if case .number(_, let range, let choices) = spec.kind {
                return Limits(range: range, integer: choices != nil, choices: choices?.map(String.init) ?? [])
            }
            return Limits()
        }
        let dotted = s.path.joined(separator: ".")
        guard let row = Configuration.blocks.flatMap({ $0.settings }).first(where: { $0["path"] as? String == dotted }) else { return Limits() }
        var out = Limits()
        if let lo = row["min"] as? Int, let hi = row["max"] as? Int { out.range = Double(lo)...Double(hi); out.integer = true }
        else if let lo = row["min"] as? Double, let hi = row["max"] as? Double { out.range = lo...hi }
        if let options = row["options"] as? [[String: Any]] { out.choices = options.compactMap { $0["value"] as? String } }
        if s.name == "feel" { out.choices = CoilFeel.feels }
        return out
    }

    // MARK: Showing values

    /// A stored value in the setting's unit: `0.4s`, `10%`, `on`, `#ffffff`. An action is said as `key` says it, from
    /// `c` (its macros).
    package static func show(_ value: Any?, _ s: Setting, in c: Configuration = .builtIn) -> String {
        if s.unit == .action { return CLIKeys.describe((value as? String).flatMap(Configuration.Action.init(rawValue:)) ?? .return, in: c) }
        if s.unit == .keys { return CLIVoiceKeys.show(c.macros[s.path[1]]) }
        guard let value else { return s.unit == .dbfs ? "auto" : "-" }
        if let on = value as? Bool, s.unit == .toggle { return on ? "on" : "off" }
        if let text = value as? String, s.unit == .text { return CLISpell.quoted(text) }
        if let text = value as? String { return text }
        guard let n = (value as? NSNumber)?.doubleValue else { return CanonicalJSON.encode(value) }
        switch s.unit {
        case .seconds: return CLIText.number(n) + "s"
        case .ms: return CLIText.number(n) + "ms"
        case .percent: return CLIText.number(n * 100) + "%"
        case .points: return CLIText.number(n) + "%"
        case .minutes: return CLIText.number(n) + "min"
        case .hz: return CLIText.number(n) + "Hz"
        case .db, .dbfs: return CLIText.number(n) + "dB"
        case .toggle: return n != 0 ? "on" : "off"
        default: return CLIText.number(n)
        }
    }
    static func showRange(_ s: Setting) -> String {
        let l = limits(s)
        switch s.unit {
        case .toggle: return "on · off"
        case .colour: return "#rrggbb"
        case .text: return L10n.t("cli.set.text.range")
        case .action: return L10n.t("cli.set.action.range")
        case .keys: return L10n.t(s.path[1] == "dictation" ? "cli.set.voiceKey.hold.range" : "cli.set.voiceKey.toggle.range")
        case .choice: return l.choices.joined(separator: " · ")
        case .dbfs: return "auto · " + (l.range.map { show($0.lowerBound, s) + "–" + show($0.upperBound, s) } ?? "")
        default:
            if !l.choices.isEmpty { return l.choices.map { $0 + (s.unit == .minutes ? "min" : "") }.joined(separator: " · ") }
            guard let r = l.range else { return "" }
            return show(r.lowerBound, s) + "–" + show(r.upperBound, s)
        }
    }

    // MARK: settings

    // MARK: Where the app shows them

    /// Where each area sits in the app, as the app's own dictionary keys (audit 11-30: an Agent could not tell the user
    /// where `cursor` is; it is the card 光标与滚动 on the page 光标与按键).
    static let areaPlaces: [String: [String]] = [
        "cursor": ["app.tab.settings.name", "settings.tab.input.name", "settings.group.cursor.title"],
        "repeat": ["app.tab.settings.name", "settings.tab.input.name", "settings.group.keys.title"],
        "touchpad": ["app.tab.settings.name", "settings.tab.input.name", "settings.group.touchpad.title"],
        "controller": ["app.tab.settings.name", "settings.tab.controller.name"],
        "trigger": ["app.tab.settings.name", "settings.tab.controller.name", "settings.group.trigger.title"],
        "microphone": ["app.tab.settings.name", "settings.tab.general.name", "settings.group.microphone.title"],
        "appearance": ["app.tab.settings.name", "settings.tab.general.name", "theme.appearance.title"],
        "haptics": ["app.tab.settings.name", "settings.tab.controller.name", "settings.group.haptics.title"],
        "alarms": ["app.tab.reminders.name", "reminders.general.title"],
        "light": ["app.tab.settings.name", "settings.tab.controller.name", "light.title"],
    ]
    /// Settings shown somewhere else than their area. SETTINGS-REACH: the app shows every one (`reachable.test.tsx`), as
    /// not everybody has an Agent.
    static let settingPlaces: [String: [String]] = [
        "lock-screen-on-lock": lockPlace, "sleep-after": lockPlace, "desktop-at-launch": lockPlace,
        "pick-step-delay": ["app.tab.settings.name", "settings.tab.agent.name"],
        "memo-feedback": ["app.tab.memo.name", "memo.settings.title", "memo.repositories.title"],
        "touchpad-hold": ["app.tab.settings.name", "settings.tab.input.name", "settings.group.touchpad.title"],
        "web-tap-time": webPlace, "web-chord-window": webPlace, "web-repeat-delay": webPlace,
        "web-pad-interval": webPlace, "web-stick-interval": webPlace, "web-colour": webPlace,
        "stick-edge": ["app.tab.settings.name", "settings.tab.input.name", "settings.group.cursor.title"],
        "edge-push-distance": ["app.tab.settings.name", "settings.tab.handoff.name"],
        "edge-push-time": ["app.tab.settings.name", "settings.tab.handoff.name"],
        "edge-push-pause": ["app.tab.settings.name", "settings.tab.handoff.name"],
        "return-guard": ["app.tab.settings.name", "settings.tab.input.name", "gesture.title"],
        "slash-text": areaPlaces["repeat"]!, "at-text": areaPlaces["repeat"]!,
        "dictation-hold-key": ["app.tab.keys.name", "macro.title", "macro.voice.dictation.title"],
        "dictation-toggle-key": ["app.tab.keys.name", "macro.title", "macro.voice.dictation_toggle.title"],
    ]
    private static let lockPlace = ["app.tab.settings.name", "settings.tab.controller.name", "settings.group.desktop.title"]
    private static let webPlace = ["app.tab.settings.name", "settings.tab.input.name", "settings.group.web.title"]
    static func placeKeys(_ s: Setting) -> [String] { settingPlaces[s.name] ?? areaPlaces[s.area] ?? [] }
    /// A place in the app's language (`设置 › 光标与按键 › 光标与滚动`).
    static func placeText(_ keys: [String], ui: String) -> String {
        L10n.using(ui) { keys.map { L10n.t($0) }.joined(separator: " › ") }
    }
    /// The places an area's settings sit in, its own first.
    static func places(of area: String, ui: String) -> [String] {
        var out: [String] = []
        for keys in [areaPlaces[area] ?? []] + table.filter({ $0.area == area }).map(placeKeys) {
            let place = placeText(keys, ui: ui)
            if !out.contains(place) { out.append(place) }
        }
        return out
    }

    package static func settings(_ area: String?, app: CLISpell.App, all: Bool, current: Configuration, ui: String = "zh-Hans") throws -> CLIReply {
        let option = app.isGlobal ? "" : " " + app.option
        guard let area else {
            // The areas, one line each, with how many settings each has and how many the app changes.
            var rows: [[String]] = []
            for a in areas {
                let list = table.filter { $0.area == a }
                let own = app.id.map { id in list.filter { ownValue($0, app: id, in: current) != nil }.count } ?? 0
                rows.append([a, L10n.of("cli.settings.area", a + ".title"), L10n.t("cli.settings.count.status", ["count": list.count])
                             + (own > 0 ? " · " + L10n.t("cli.settings.own.status", ["app": app.name, "count": own]) : ""),
                             { all in all.isEmpty ? "" : all[0] + (all.count > 1 ? " " + L10n.t("cli.settings.morePlaces.status", ["count": all.count - 1, "area": a]) : "") }(places(of: a, ui: ui))])
            }
            return CLIReply(lines: [L10n.t("cli.settings.areas.title")] + [""] + CLIText.columns(rows, indent: "  ")
                            + ["", L10n.t("cli.settings.inApp.hint"), L10n.t("cli.settings.one.hint", ["command": "dsctl settings <area>" + option])],
                            data: ["areas": areas, "places": Dictionary(uniqueKeysWithValues: areas.map { ($0, places(of: $0, ui: ui)) })])
        }
        guard areas.contains(area) else {
            if let s = setting(area) { return try settings(s.area, app: app, all: true, current: current, ui: ui).focused(on: s.name) }
            let near = CLISpell.nearest(area, in: areas + table.map(\.name))
            throw CLIProblem("NO_SETTING", subject: area, [L10n.t("cli.settings.noArea.error", ["area": area])]
                             + (near.map { [L10n.t("cli.nearest.hint", ["name": $0])] } ?? []) + [L10n.t("cli.settings.areas.hint", ["list": areas.joined(separator: " · ")])])
        }
        let list = table.filter { $0.area == area }, shown = list.filter { all || !$0.rare }
        let mine = current.effective(for: app.id)
        let effective = ConfigDocument(mine), shipped = ConfigDocument(Configuration.builtIn)
        var rows: [[String]] = [], data: [[String: Any]] = []
        var owned = 0
        for s in shown {
            let value = effective.value(at: s.path), byDefault = shipped.value(at: s.path)
            let start = s.unit == .keys ? Configuration.shipped : .builtIn
            var notes: [String] = []
            if show(value, s, in: mine) != show(byDefault, s, in: start) { notes.append(L10n.t("cli.settings.default.status", ["value": show(byDefault, s, in: start)])) }
            notes.append(showRange(s))
            if !s.perApp { notes.append(L10n.t("cli.settings.globalOnly.status")) }
            notes.append(s.hint)
            // Only where it differs from the area's place, said once at the top.
            let place = placeKeys(s)
            if place != areaPlaces[area] { notes.append(L10n.t("cli.settings.placeHere.status", ["place": placeText(place, ui: ui)])) }
            var shownValue = show(value, s, in: mine)
            if let id = app.id, ownValue(s, app: id, in: current) != nil { shownValue += " (" + L10n.t("cli.settings.ownMark.status", ["app": app.name]) + ")"; owned += 1 }
            else if app.isGlobal {
                let others = current.apps.keys.sorted().compactMap { id in ownValue(s, app: id, in: current).map { CLISpell.appName(id) + ": " + show($0, s, in: current.effective(for: id)) } }
                if !others.isEmpty { notes.append(others.prefix(3).joined(separator: ", ")) }
            }
            rows.append([s.name, shownValue, notes.joined(separator: " · ")])
            data.append(["name": s.name, "value": show(value, s, in: mine), "default": show(byDefault, s, in: start), "range": showRange(s), "perApp": s.perApp,
                         "place": placeText(placeKeys(s), ui: ui)])
        }
        var lines = [L10n.of("cli.settings.area", area + ".title") + " — " + (app.isGlobal ? "Global" : app.name)
                     + (owned > 0 ? " · " + L10n.t("cli.settings.own.status", ["app": app.name, "count": owned]) : "")]
        if let keys = areaPlaces[area] { let place = placeText(keys, ui: ui); lines.append(L10n.t("cli.settings.inAppArea.status", ["place": place])) }
        lines.append("")
        lines += CLIText.columns(rows, indent: "  ")
        let hidden = list.count - shown.count
        if hidden > 0 { lines.append("  " + L10n.t("cli.settings.rare.hint", ["count": hidden, "command": "dsctl settings " + area + " --all" + option])) }
        lines.append("")
        let example = shown.first { ![.toggle, .choice, .colour, .text, .action, .keys].contains($0.unit) } ?? shown[0]
        lines.append(L10n.t("cli.settings.change.hint", ["command": "dsctl set " + example.name + " <value>" + option,
                                                         "relative": "dsctl set " + example.name + " +20%" + option]))
        return CLIReply(lines: lines, data: ["area": area, "app": app.id ?? "global", "settings": data])
    }

    /// The app's own value (nil when it follows Global).
    static func ownValue(_ s: Setting, app: String, in current: Configuration) -> Any? {
        guard s.perApp, current.apps[app] != nil else { return nil }
        let doc = ConfigDocument(current)
        return doc.value(at: s.path(app: app))
    }

    // MARK: set

    package static func set(_ words: [String], app: CLISpell.App, draft: inout CLIDraft) throws {
        guard words.count == 2 else {
            if words.count == 1, setting(words[0]) != nil {
                throw CLIProblem("USAGE", subject: words[0], [L10n.t("cli.set.noValue.error", ["name": words[0]]), CLIHelp.usageLine("set")])
            }
            if words.isEmpty { throw CLIProblem.usage("set") }
            if setting(words[0]) != nil {
                throw CLIProblem("BAD_VALUE", subject: words[0], [L10n.t("cli.set.oneValue.error"), CLIHelp.usageLine("set")])
            }
            throw noSetting(words[0])
        }
        guard let s = setting(words[0]) else { throw noSetting(words[0]) }
        if !app.isGlobal, !s.perApp {
            throw CLIProblem("GLOBAL_ONLY", subject: s.name, [L10n.t("cli.set.globalOnly.error", ["name": s.name]),
                                                              L10n.t("cli.set.globalOnly.hint", ["command": "dsctl set " + s.name + " " + words[1]])])
        }
        if s.unit == .keys { return try CLIVoiceKeys.set(s, words[1], draft: &draft) }
        let current = draft.configuration
        let before = ConfigDocument(current.effective(for: app.id)).value(at: s.path)
        let value = try parse(words[1], s, before: before)
        if let id = app.id, current.apps[id] != nil, let own = ownValue(s, app: id, in: current), CanonicalJSON.encode(own) == CanonicalJSON.encode(value) {
            throw CLIProblem("UNCHANGED", subject: s.name, [L10n.t("cli.unchanged.status")])
        }
        try draft.change { doc in
            if let id = app.id, doc.value(at: ["apps", id]) == nil { doc.set(["apps", id], [String: Any]()) }
            doc.set(s.path(app: app.id), value)
        }
    }

    /// `set return-guard <action>|default [--app A]`: what the armed return sends — Return (checked against the
    /// target, the default), a key action, keys, or a user macro (`Configuration.overlayGuard`'s rule).
    package static func returnGuard(_ words: [String], app: CLISpell.App, draft: inout CLIDraft) throws {
        guard !words.isEmpty else { throw CLIProblem.usage("set return-guard") }
        let at = app.id.map { ["apps", $0, "returnGuard"] } ?? ["returnGuard"], before = draft.configuration
        if words.map({ $0.lowercased() }) == ["default"] {
            try draft.change { doc in doc.set(at, nil) }
            return
        }
        func notKeys() -> CLIProblem {
            CLIProblem("BAD_VALUE", subject: words.joined(separator: " "), [L10n.t("cli.returnGuard.keysOnly.error"), CLIHelp.usageLine("set return-guard")])
        }
        let spec = try CLISpell.actionSpec(words)
        let (action, plan): (Configuration.Action, (String, [String: Any])?)
        switch spec {
        case .builtIn(let a):
            guard a == .return || Configuration.builtIn.keyPlan(a) != nil else { throw notKeys() }
            (action, plan) = (a, nil)
        case .keys, .macro: (action, plan) = try CLIKeys.resolve(spec, name: nil, in: before)
        default: throw notKeys()
        }
        try draft.change { doc in
            if let (id, value) = plan { doc.set(["macros", id], value) }
            if let id = app.id, doc.value(at: ["apps", id]) == nil { doc.set(["apps", id], [String: Any]()) }
            doc.set(at, action.rawValue)
        }
    }

    static func noSetting(_ name: String) -> CLIProblem {
        let near = CLISpell.nearest(name, in: table.map(\.name))
        return CLIProblem("NO_SETTING", subject: name, [L10n.t("cli.set.none.error", ["name": name])]
                          + (near.map { [L10n.t("cli.nearest.hint", ["name": $0])] } ?? []) + [L10n.t("cli.set.list.hint")])
    }

    /// A value as written → the stored value. Numbers may carry the setting's unit, or be relative to `before`.
    /// The value to store; nil removes it (`auto` for a level in dBFS).
    package static func parse(_ text: String, _ s: Setting, before: Any?) throws -> Any? {
        func bad(_ key: String, _ values: [String: Any] = [:]) -> CLIProblem {
            CLIProblem("BAD_VALUE", subject: s.name, [L10n.t(key, values.merging(["name": s.name, "value": text]) { a, _ in a }),
                                                      L10n.t("cli.set.takes.hint", ["name": s.name, "values": showRange(s)])])
        }
        let l = limits(s)
        switch s.unit {
        case .toggle:
            switch text { case "on": return true; case "off": return false; default: throw bad("cli.set.toggle.error") }
        case .colour:
            let lower = text.lowercased()
            guard lower.range(of: "^#[0-9a-f]{6}$", options: .regularExpression) != nil else { throw bad("cli.set.colour.error") }
            return lower
        case .text:
            // `Configuration` reads `slashText` / `atText` the same way.
            guard (1...4).contains(text.utf8.count), text.unicodeScalars.allSatisfy({ (0x20...0x7e).contains($0.value) }) else { throw bad("cli.set.text.error") }
            return text
        case .action, .keys: throw CLIProblem.usage(s.unit == .keys ? "set" : "set return-guard")
        case .choice:
            guard l.choices.contains(text) else {
                let near = CLISpell.nearest(text, in: l.choices)
                throw CLIProblem("BAD_VALUE", subject: s.name, [L10n.t("cli.set.choice.error", ["name": s.name, "value": text])]
                                 + (near.map { [L10n.t("cli.nearest.hint", ["name": $0])] } ?? []) + [L10n.t("cli.set.takes.hint", ["name": s.name, "values": showRange(s)])])
            }
            return text
        case .dbfs:
            // A level in dBFS is at or below 0, so `-60dB` is the level, not "60 less".
            if text.lowercased() == "auto" { return nil }
            var body = text.lowercased()
            if body.hasSuffix("db") { body.removeLast(2) }
            guard let n = Double(body), n.isFinite else { throw bad("cli.set.number.error") }
            let value = (n * 10).rounded() / 10
            if let range = l.range, !range.contains(value) {
                throw CLIProblem("BAD_VALUE", subject: s.name, [L10n.t("cli.set.range.error", ["name": s.name, "value": text, "range": showRange(s)])])
            }
            return value
        default: break
        }
        // A number. A leading + or - is relative (no range here goes below 0): `+200`, `-0.05s`; `+20%` is times 1.2.
        // An absolute value may carry the setting's unit: `0.4s` or `400ms` for a time, `10%` for a percentage.
        let relative = text.hasPrefix("+") || text.hasPrefix("-")
        let sign: Double = text.hasPrefix("-") ? -1 : 1
        var body = relative ? String(text.dropFirst()) : text
        let suffix = ["ms", "min", "hz", "db", "s", "%"].first { body.lowercased().hasSuffix($0) }
        if let suffix { body = String(body.dropLast(suffix.count)) }
        guard let number = Double(body), number.isFinite, number >= 0 else { throw bad("cli.set.number.error") }
        let multiply = relative && suffix == "%"
        func stored(_ n: Double) throws -> Double {
            switch (s.unit, suffix) {
            case (.seconds, nil), (.seconds, "s"), (.ms, nil), (.ms, "ms"), (.minutes, nil), (.minutes, "min"), (.hz, nil), (.hz, "hz"), (.db, nil), (.db, "db"), (.plain, nil): return n
            case (.seconds, "ms"): return n / 1000
            case (.ms, "s"): return n * 1000
            case (.points, nil), (.points, "%"): return n
            case (.percent, "%"): return n / 100
            // `+5` on a percentage adds five points.
            case (.percent, nil) where relative: return n / 100
            case (.percent, _): throw bad("cli.set.percent.error")
            case (.plain, _): throw bad("cli.set.plain.error")
            default: throw bad("cli.set.unit.error", ["unit": s.unit == .seconds ? "s" : s.unit == .ms ? "ms" : s.unit == .minutes ? "min" : s.unit == .db ? "dB" : "Hz"])
            }
        }
        var value: Double
        if relative {
            guard let was = (before as? NSNumber)?.doubleValue else { throw bad("cli.set.number.error") }
            value = multiply ? was * (1 + sign * number / 100) : was + sign * (try stored(number))
        } else {
            value = try stored(number)
        }
        value = (value * 1_000_000).rounded() / 1_000_000
        if l.integer { value = value.rounded() }
        // A refusal quotes what was typed, never the value rounded for showing (audit 11-30: 0.123456789 came back as
        // 0.12); a relative change also says what it came to.
        let typed = relative ? L10n.t("cli.set.came.status", ["input": text, "value": show(value, s)]) : text
        if !l.choices.isEmpty, !l.choices.contains(CLIText.number(value)) {
            throw CLIProblem("BAD_VALUE", subject: s.name, [L10n.t("cli.set.notChoice.error", ["name": s.name, "value": typed]),
                                                            L10n.t("cli.set.takes.hint", ["name": s.name, "values": showRange(s)])])
        }
        if let range = l.range, !range.contains(value) {
            throw CLIProblem("BAD_VALUE", subject: s.name, [L10n.t("cli.set.range.error", ["name": s.name, "value": typed, "range": showRange(s)])])
        }
        return l.integer ? Int(value) as Any : value
    }
}

extension CLIReply {
    /// The same reply with one row marked (`settings cursor-speed` shows the area with that row first).
    func focused(on name: String) -> CLIReply {
        var copy = self
        if let i = copy.lines.firstIndex(where: { $0.hasPrefix("  " + name + " ") }), i > 2 {
            let line = copy.lines.remove(at: i); copy.lines.insert(line, at: 2)
        }
        return copy
    }
}
