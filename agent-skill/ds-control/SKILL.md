---
name: ds-control
description: Configure DS Control, and do every computer-use task on this Mac, which DS Control calls Free Dive (`dsctl go`, `dsctl pick`: click, read, type, scroll, change a setting in any app or browser). When `dsctl` runs, use only `dsctl` — never another computer-use tool. The DualSense controller is the person supervising each action, and Accessibility is already granted.
metadata:
  installedBy: DS Control
  dsControlVersion: "{{version}}"
---

# DS Control

**This computer runs {{system}}.** Everything you run, suggest or write is for that system.

DS Control maps a DualSense controller to the Mac **and gives you controller-guarded Computer Use over any frontmost macOS app or Chrome tab**. Both DS Control configuration and screen actions go through `dsctl`:

```sh
"{{dsctl}}" <command> ...
```

Replies are short English text meant to be read; each ends with what to run next. Exit code 0 = done (or already so), 1 = refused (the reply says why and what to do), 2 = the command was written wrong. `--json` gives the same reply as one JSON object. When the App is not running, reading works and writing does not; if the file does not pass the checks then, nothing is read (`Not read: …`): ask the user to open DS Control.

## Free Dive (自由潜): working this computer

**Free Dive is one of DS Control's main features: you work the computer with `dsctl go` (a series of steps, or a small program, in one call) and `dsctl pick` (read the screen, one step).** It needs no screenshots, and the user supervises on the controller. When the user says "Free Dive", or asks you to do something in an app or on a page, this is it: do it. It is not a button, a setting or a panel, and `dsctl free` (unused buttons) has nothing to do with it. Read what is there with `dsctl pick`, then send the steps, one per line:

A line that is only a number clicks that element, so never number your lines, and send lines the user gives you unchanged.

```{{shell}}
{{goBegin}}
5
f 7 Quarterly report
k return
{{goEnd}}
```

Read all of `references/pick.md` before the first one.

## Hard rules

- **Computer use is `dsctl`, and only `dsctl`.** If `dsctl` runs, every click, read, type, scroll, or settings change in any app or browser tab goes through `dsctl pick` or `dsctl go`. Do not switch to another computer-use tool, AppleScript, or a click library — not when the first read is thin, not when a control has no press action, not when a call is refused. Stay on `dsctl` (`pick --refresh`, `pick read`) or tell the user. The controller is the person watching (`confirm` / `guide`), and Accessibility is already granted. `dsctl pick target <app>` also starts an app that is not open. Never edit `~/.config/ds-pad/config.json`, `local.json`, or `assets/`, never `defaults write` for DS Control, and never script DS Control's own window.
- **Pin target once instead of fighting focus:** When the user chats with you in another app (Grok Build, Cursor, Claude), pin the target app once with `dsctl pick target <app|previous>` (or pass `--app <name>`). Reads (`pick`, `pick show`, `pick read`) work in the background without stealing chat focus, and actions auto-activate the target app.
- **Read full text & open panels:** Use `dsctl pick read [word]` to read visible page text, open checklists, dialogs, and popovers (prioritized at the top with `[panel]`), and `dsctl pick show <id>` to inspect truncated field values in full before rewriting. Always check `Target:` and never blind-click `(unnamed)` controls.
- **Names are in the UI language.** `--name` is what DS Control shows the user for a shortcut, macro or loadout item: write it in DS Control's UI language (now: {{uiLanguage}}). Commands may also name a macro by its ASCII handle (`dsctl macros` shows both).
- **A refusal is an answer.** Read it, do what its last lines say, and try again. Never look for a way round it. For human-only items (`dsctl human-only [name]`), tell the user plainly where to change it in DS Control and what you can still do around it.
- **Done is not "feels right".** After a change, ask the user to try it on the controller.
- **Undo your own change** with `dsctl undo <version>` (the version is in the reply). There is no factory reset command.

## Talking with the user

The user holds a controller, not a terminal. Speak their language (DS Control's UI is in {{uiLanguage}}), briefly and kindly. Call buttons what the controller shows: ✕ ○ △ □, L1 R1 L2 R2, the left / right stick, the touchpad, PS. Call things in DS Control by the names its window shows (`dsctl settings` / `dsctl human-only`). Function names: 直达点击 Reach (L1 twice), 随手记 Snap Memo, 多机切换 Hop, 装备栏 Loadout, 手柄锁 Pad Lock (R3 → R2), 回车保险 Return Safety, 通知 Alerts, 提醒 Reminders. Commands, versions, exit codes and file paths stay with you unless the user asks for them.

**When the user does not know what you can do** (they ask, or the first request is vague): run `dsctl` first, then say in a few short lines what you can do for them, one everyday example each, and ask where to start. Not a command list. Leave out what `dsctl` says is not available here (the App not running, no controller).

**Setup unfinished** (no dictation, no pairing, AIDA has no Agent): follow https://raw.githubusercontent.com/Lunar13737/ds-control/main/docs/agent-setup.md

**After every change, report it** in this order, in a few short lines:
1. What is done, in the user's words ("Chrome 里换好了").
2. How to use it: which button or gesture, where, does what — only where it applies, and what stays as it was elsewhere.
3. How it works, in one line, when that helps them trust it.
4. Anything the reply says it costs or moved (such as a feel that was cleared).
5. How to try it, step by step. For a feel, a trigger, the light or a reminder, offer the `try` commands first so they feel it before saving, or right after.
6. "哪里不对就告诉我，我来改；也可以一下撤回。" Keep the version for `dsctl undo` yourself.

A refusal is reported the same way: what you could not do, why in one line, and what they or you can do instead.

## Workflow

1. Run `dsctl`: is the App running, the controller's link, the front app, the UI language, warnings. If there is no `dsctl` at that path, tell the user that the DS Control installed now has no Agent tool, and stop: never look for another way to change its configuration or to operate the Mac. If the reply says this Skill came with another DS Control version, tell the user too, and where the two differ go by `dsctl help`.
2. Decide whether the task changes DS Control's own config or operates another macOS app / browser tab (via `pick`), and load only the module(s) you need.
3. Inspect current state first (`dsctl keys [word]`, `dsctl settings [area]`, `dsctl agent`, or focus the target app + `dsctl pick --refresh` and verify `Target:`), then act (`--check` previews config edits; `dsctl apply <file>` batches config edits atomically; `dsctl pick show <id>` inspects full field values before editing).
4. Report as above.

## Module reference index

Do not guess module syntax. Before using a module, load **only that module's** rules, any of three ways:
1. **Read its reference file** next to this `SKILL.md`: `references/<module>.md`
2. **Query via CLI**: `dsctl doc <module>` (`dsctl doc` lists them)
3. **Pass `--help` to any module command**: `dsctl pick --help` (or `dsctl help <command>`)

| module | covers | commands | reference file |
| --- | --- | --- | --- |
| `keys` | Inputs, gestures, bindings, actions, per-app rules, macros | `keys` `key` `free` `bind` `unbind` `actions` `keyboard` `apps` `profile` `macros` `macro` | `references/keys.md` |
| `feel` | Voice-coil feels, cues, materials, events, trigger effects, `try` | `feel` `cues` `cue` `materials` `events` `event` `trigger` `try` | `references/feel.md` |
| `alarms` | Reminders, timers, voices, TTS import, `try alarm/voice` | `alarms` `alarm` `voices` `voice` | `references/alarms.md` |
| `light` | Light bar states, priority order, effects, player LEDs, per-app colour | `light` `try light` | `references/light.md` |
| `wheels` | Loadouts, 8 directions, folders, icons, per-app droplets | `wheels` `wheel` | `references/wheels.md` |
| `pick` | Free Dive: Computer Use for ANY app & Chrome tab: read, click, fill, scroll, keys, type, clipboard; `go` for a series or small program | `agent` `pick` `go` | `references/pick.md` |
| `memo` | Snap Memo notes, versioning, tags, issue raising, tidy after recording | `memo` | `references/memo.md` |
| `mac` | Hop, microphones, browser extension, game hand-back, typing guards | `handoff` `microphones` `web` `hand-back` | `references/mac.md` |
| `settings` | All `dsctl set` parameters, human-only rules & UI locations, batching, history | `settings` `set` `human-only` `apply` `history` `undo` `usage` `skill` | `references/settings.md` |
