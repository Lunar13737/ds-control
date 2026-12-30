# DS Control — Free Dive: Working This Computer (macOS & Web Computer Use)

**Free Dive is what DS Control calls you working this computer: `dsctl go` for a series of steps, `dsctl pick` to read the screen and for one step.** This computer runs {{system}}. This guide is long: if your tool cut it, read the rest before you act ([`dsctl go`](#a-series-of-actions-dsctl-go-ds-control-free-dive) is further down).

Commands: `dsctl agent`, `dsctl pick`, `dsctl pick target`, `dsctl pick read`, `dsctl pick list`, `dsctl pick show`, `dsctl pick fill`, `dsctl pick insert`, `dsctl pick scroll`, `dsctl pick keys`, `dsctl pick type`, `dsctl pick clipboard`, `dsctl pick run`, `dsctl pick cancel`, `dsctl go`.

## Scope & Targeting (No Repeated Focus Switching!)

DS Control gives you screenshot-free Computer Use over **any macOS app** (System Settings, Finder, Notes, Slack, Xcode, etc., via macOS Accessibility) and **any connected Chrome/Chromium tab**, guarded by the user's DualSense controller (`direct`, `confirm`, or `guide`; default `confirm`). DS Control's own window is never pickable.

**This is the only computer-use path while `dsctl` runs.** Do not use another computer-use tool, AppleScript, or a click library for the same job. A thin tree, a missing press action, or a refusal means stay here: `pick --refresh`, `pick read`, then the next `pick` step — or tell the user. The controller is the person supervising the action, and Accessibility is already granted.

- **Pin a target once when the user chats from another app:** When the user switches focus to a chat app (Grok Build, Cursor, Claude, etc.) to talk to you, do **not** make them switch back or manually run `open -a` on every turn:
  - Run `dsctl pick target` to see the current frontmost app, the `previous` app the user was just in, and all running apps (`[web]` marks connected browsers).
  - Run `dsctl pick target chrome` (or `dsctl pick target previous`, or any app name / bundle ID) to pin the target app. **The list shows only apps that are open; one that is missing from it is just not open, so open it yourself with this command and never ask the user to.** An installed app that is not open is started first, with DS Control's own open; the person feels it, and the reply comes once its window is there. Then a web page is `k cmd+t`, `t <address>`, `k return` in `dsctl go`.
  - While pinned (or when passing `--app <name|bundle>` on any `pick` command):
    - **Reads (`pick`, `pick list`, `pick show`, `pick read`) run in the background without stealing focus** from the chat app.
    - **Actions (`pick <id>`, `pick fill`, `pick insert`, `pick scroll`, `pick keys`, `pick type`, `pick clipboard set`, `pick run`) automatically activate the target app first** and fail cleanly with `ACTIVATE_FAILED` if macOS refuses focus (never acting on the wrong window).
  - Run `dsctl pick target clear` when you want `dsctl pick` to follow the frontmost app again.
- **Always check `Target:` first:** Every `dsctl pick` and `dsctl pick read` output starts with `Target:` / `Text:` (showing `[pinned]` when pinned, and `Previous app:` when unpinned). Confirm it matches the app and page you mean to operate before acting.
- **Check rules first:** `dsctl agent` shows active tiers, per-app/per-domain overrides, and whether the frontmost window is pickable. Changing tiers is human-only (`agent-permissions`).

## Reading, Inspecting & Acting

- **Read non-interactive text, alerts & open panels (`dsctl pick read`):** `dsctl pick` lists *interactive* controls (including controls inside visible `<iframe>` subframes on connected Chrome tabs) plus a `Scroll:` overflow hint when more content sits above or below the viewport. Whenever you need to read page content, expanded checklists, modals, drawers, popovers, tables, or validation alerts, run:
  - `dsctl pick read [word] [--page N] [--app A]`
  - Open dialogs, popovers, drawers, and sheets are **prioritized at the top** with `[panel]`, and `[role="alert"]` / `[role="status"]` / system alert banners appear with `! ` (`kind: "alert"`). Password/secure fields are always masked (`••••`).
- **List & search interactive elements:** `dsctl pick [word] [--kind K] [--page N] [--refresh] [--app A]` (use `dsctl pick list <word>` when searching for subcommand words like `cancel`, `scroll`, `read`, `target`, or `show`). Filtering and paging reuse the cached snapshot; pass `--refresh` when listing to capture fresh elements. `--refresh` is **list-only** — do not pass it when acting on an `<id>`.
- **Element IDs & scroll hints:** Every ID has the form `<epoch>:<idx>` (e.g. `1:3`). Connected DOM elements on the same web document and AX elements in the same native window **keep their exact handles stable across `--refresh` and post-action deltas** (newly mounted elements get fresh `<epoch>:<next>` handles; removed or hidden elements immediately return `STALE_ELEMENT` and never alias to another element; page navigation advances the epoch). Check the `Scroll:` line (`more below` / `more above`) before assuming an element does not exist on the page.
- **Scroll areas (web):** Side panels, inspectors and lists often scroll on their own while the page does not. `dsctl pick` (and `pick read`) lists them under `Scroll areas:` — `1:400 Order.Address-form properties (about 2 page(s) below)`, at most 6, largest first (`--json`: `scrollAreas` with `moreAbove/moreBelow/moreLeft/moreRight` and `pagesAbove/…`). The area's id is an element id like any other. Controls in an area's hidden part are **not** listed until you scroll it: `dsctl pick scroll down --in <area id>` (an element's id works too: the box around it scrolls). `pick read` marks text in a hidden part `[hidden in <id>: scroll down --in <id>]`, and a search that finds nothing listed says which area hides the word. When the page itself does not scroll, the `Scroll:` line says so — scroll the area, not the page.
- **State badges:** Elements display `[selected]`, `[checked]`, `[unchecked]`, and `[focused]` when applicable. Check these badges before clicking so you do not re-click an already-selected tab/row or toggle a switch into the wrong state.
- **Inspect full values before editing:** Long values or long element text are previewed as `[=prefix…]` (`valueTruncated: true` in `--json`), and sibling list items sharing long boilerplate prefixes fold the middle so distinct trailing slot/error names stay readable. Run `dsctl pick show <id> [--app A]` (read-only) to read the complete, untruncated value/text (up to 8,000 chars) and metadata before rewriting a field. Password/secure fields always stay masked (`••••`).
- **Never blind-click `(unnamed)`:** If a control shows `(unnamed)`, inspect it with `dsctl pick show <id>`, read surrounding context with `dsctl pick read`, or ask the user instead of guessing.
- **Act, type, or scroll:**
  - `dsctl pick <id> [press|menu|focus|new-tab|increment|decrement|fill <text>|insert <text>] [--why T] [--no-refresh] [--app A]`
  - `dsctl pick fill|insert <text> [--why T] [--no-refresh] [--app A]` (acts on the currently focused input, including inside a focused `<iframe>`)
  - `dsctl pick scroll [down|up|left|right] [1-5] [--in ID] [--why T] [--app A]` (`--in`: a scroll area's id, or an element's id for the box around it; the area is highlighted and announced, and a page is the area's own height. `UNKNOWN_SCROLL_AREA`: the id is not in your last list — list again; `NOT_SCROLLABLE`: nothing around it scrolls. Native apps: `--in <element id>` scrolls the scroll area around that element. A `pick run` line takes it too: `scroll down --in 1:400`)
  - `dsctl pick run <file|-> [--why T] [--step-delay S] [--no-refresh] [--app A]` (up to 12 steps; honors live tier & pacing `0.25–2.0 s`; `find` and `wait` accept `--position <grid>` and `--state <checked|unchecked|selected|focused>` to disambiguate duplicate labels, and `AMBIGUOUS_TARGET` lists matching candidate IDs/positions)
  - Use `--` before text starting with `--` (`dsctl pick fill -- "--verbose"`).
- **Keys, typed text and the clipboard (no element needed):**
  - `dsctl pick keys <combo>… [--why T] [--no-refresh] [--app A]` sends 1–8 key combinations, in order, to whatever has the keyboard in the target app: `dsctl pick keys cmd+a cmd+c`, `dsctl pick keys return`, `dsctl pick keys shift+tab escape`. A combination is modifiers (`cmd` `shift` `option` `ctrl`) plus one key; key names are `dsctl keyboard`'s (`enter`, `esc`, `alt` are read too). Use it for an app's own shortcuts, for Return / Escape / arrows, and where a control has no element to press.
  - `dsctl pick type <text> [--why T] [--no-refresh] [--app A]` types one line as real key events into whatever has the keyboard: a terminal, a canvas editor, a game, any place `fill` / `insert` find no input. It selects nothing and sends no line end: follow with `dsctl pick keys return` when the line should be entered. A real `<input>` is still better served by `fill` / `insert` (they verify the value).
  - `dsctl pick clipboard [word] [--page N]` reads the clipboard's text as lines (`word` keeps matching lines; a long text pages, and the reply gives the command for its end; `--json` has the whole text, up to 20,000 characters). It asks nothing on the controller. A secret a password manager marked is **not given** (`concealed`); files come as paths; a picture is only named.
  - `dsctl pick clipboard set <text> [--why T] [--app A]` replaces the clipboard's text (then `dsctl pick keys cmd+v` pastes it). It overwrites what the person had there, so it is announced and decided by the tier like any action.
  - **What is asked and what never is.** Steps that change nothing are never asked, whatever the tier, and `guide` wants no `--why` for them: every read (`pick`, `pick read`, `pick show`, `pick clipboard`), `pick scroll`, and `pick keys` made only of `cmd+a`, `cmd+c`, `pageup`, `pagedown`, `home`, `end`. They are still announced with their cue, held while the person works, and logged. Everything else changes something and goes through the target's tier: a click, `fill`, `insert`, `type`, `clipboard set`, and any other key (arrows, `return`, `esc`, `tab`, `space`, `cmd+v`, `cmd+x`…). One changing combination in a `pick keys` call and the whole call is asked.
  - The changing forms go through the target's tier exactly like a click: `direct` shows and sends, `confirm` shows the keys (or the whole text) and waits for ✕, `guide` needs `--why`. Typed and clipboard text is shown to the person in full before it goes, and never written to the log.
  - **Keys only reach the target app.** A shortcut macOS answers itself (`cmd+space`, `cmd+tab`, `ctrl+arrows`, lock, force quit, `fn` combinations) is refused `SYSTEM_SHORTCUT`: change apps with `dsctl pick target <app>`. If another app comes to the front part way, the remaining combinations are not sent and the reply says how many went (`Sent 1 of 3 …`).
  - `pick run` lines take them too: `keys cmd+a cmd+c`, `type "ls -la"`, `clipboard set "text"`. Reading the clipboard is its own call.
- **Web terminals, code editors and other self-drawn text:**
  - `pick read` reads text a page shows even when its markup hides it from assistive technology (a terminal's rows, an editor's lines): just read.
  - When the page draws the text on a canvas, it is in no node. `pick read` then says so (`Note: N canvas area(s) draw their own text …`), and `dsctl pick` lists the canvas as an `other` element named after its region (or `canvas`). Read it through the clipboard: press the canvas to give it the keyboard (`dsctl pick <canvas id>`), `dsctl pick keys cmd+a cmd+c`, then `dsctl pick clipboard` (the newest output is on the last page). Press `escape` or click again if the selection should go.
  - To run something there: `dsctl pick type "<command>"`, then `dsctl pick keys return`, then read again.
- **Read post-action diff, notices & fill verification:** Every action validates handles and tier policy *before* switching windows (a refused call starts with `No action taken:` and leaves window focus untouched), streams a controller-wait progress line on `stderr` when awaiting confirmation, and appends an observed screen diff (`On screen — N updated`, `On screen — N appeared`, `Removed N`, `Page notice(s)`, or `Target was already selected; screen unchanged`). Side-panel/inspector fields whose displayed value changed after clicking another element are reported as `now shows <after> (was <before>)` rather than direct writes. Whenever an action or controlled input uses a fallback (`Fallback used: <reason>`), DS Control reports it explicitly — never silently.

## A series of actions: `dsctl go` (DS Control Free Dive)

Use `dsctl go` to do a series of actions in one call, one per line, at most 48 lines. It reads the program from standard input{{goNote}}:

```{{shell}}
{{goBegin}}
5
f 7 Quarterly report
k return
w "Saved"
{{goEnd}}
```

- **Targets:** an index (`7`, element `N:7` of your last read; `3:7` in full works too) or a name in double quotes (`"Save"`), optionally with a kind and a cell of the window: `button "Save" @tr` (`@tl @t @tr @l @c @r @bl @b @br`). A name must match exactly one element; none or several fails the line and the reply lists the candidates by index. Prefer indexes.
- **Verbs:** `p` press (may be left out: a bare target presses), `m` menu, `o` new tab, `+` / `-` increment / decrement, `f` fill, `i` insert, `t` type, `k` keys (up to 8 combinations; `cmd`/`command`, `esc`/`escape` both work), `c` clipboard, `s` scroll (`s [u|d|l|r] [N] [in T]`, 1–5 pages), `w` wait for it to appear (`w T [SEC]`, default 3 s, at most 10), `z` pause (`z MS`, at most 2000), `?` look (what changed so far goes into the reply). `why TEXT` says what the lines below it are for, until the next `why` (see [Say why](#say-why)); `guide` needs one above every line that changes something. `d` drag (`d SRC DST [deliberate|balanced|fast]` or `d SRC +DX,DY`): see [Drag in `dsctl go`](#drag-in-dsctl-go-d) below.
- **Text runs to the end of the line,** with no quotes and no escaping: `f 7 He said "yes"; bye` enters exactly that.
- **`~` at the start of a line:** if it fails, note it and go on (for example, close a popup if there is one).
- **Every keyword is ASCII** (verbs, directions, cells, condition words, codes). Only element names and the text to enter may be in another language.
- **Small programs for what is nearly certain.** Write the follow-up as a small program instead of coming back after every step: `if COND` … `else` … `end`; `repeat N` … `end` (N at most 50); `until COND [N]` … `end` (rounds until the condition holds, default 20, at most 50; if it never holds the run stops `NOT_MET`); `on COND` … `end` (a rule: before every step, while the condition holds, its body runs first, then the program goes on where it was; at most 4 rules, at the top level, no loop or rule inside one); `stop [TEXT]` ends here as done, `fail TEXT` ends here as failed. Conditions read the element table DS Control keeps, nothing else: `"name"` (on screen), `!"name"` (not on screen), `7 checked` (`unchecked` `selected` `focused`), `app NAME`, `page TEXT` (the page title or address contains it). No variables, no arithmetic, nothing read is carried to a later line.

  ```
  on "Allow notifications"
    p "Don't allow"
  end
  until "No more items" 30
    s d
    ~ p "Show all"
  end
  if !"Export"
    fail no export button
  end
  p "Export"
  w "Export finished" 10
  ```
- **Every step is the same step as on its own,** whether you wrote it or a loop or rule runs it: it goes through the target's tier (`confirm` asks for each step, also inside a loop), is checked before it runs, and has the same feel on the controller.
- **Pace:** in `direct` a run of six or more changing lines eases in at about 0.7 s a line, cruises at 0.25 s (the floor, never faster) and eases out; shorter runs go at 0.25 s; a loop cruises until the rest is known. Lines that change nothing wait for nothing. No flag changes this: one program is faster than many calls because there is no round trip, not because the lines go faster.
- **Limits:** 128 actions performed in all, loops and rules included (`TOO_MANY_ACTIONS`); 5 minutes for the whole program (`TIME_LIMIT`); 5 fires per rule (`RULE_LIMIT`); a loop round that changed nothing on screen stops the run (`NO_PROGRESS`). Send the rest as a new program from the line the reply names.
- **One failing line stops the run there; the lines before it are done.** The reply's first line says how far it got (`go 6/9 · stopped at line 7`): continue from there and do not redo the lines that succeeded. `✓` lists the lines done, `✗` the line that failed with its code and the next step, `·` the lines not run, `@` the status line (time, front window, focus, keys held), `Δ` what changed since the start. A program with structures adds a trace line, `go 37 actions · until ×12 · on "Allow notifications" ×2 · ended: done`; when a rule's body failed, the reply also says which line the program stood at. `--json` has the same fields (`ran` `total` `stoppedAt` `failure` `skipped` `notRun` `state` `delta` `trace`).
- ○ on the controller while it runs stops it after the line in hand (`STOPPED_BY_PERSON`): wait for the person before going on. A locked screen stops it at once (`SCREEN_LOCKED`) and every call is refused until it is unlocked; nothing resumes by itself, so read again first.
- `dsctl pick run` still takes the old form (up to 12 lines, all checked before the first runs).

## Three Tiers & Safety

### Say why

The person follows you on a strip in the corner of the screen: your `why` on top, your last four steps under it (waiting, done, skipped, not done). It is the same for a single action (`--why`) and for each line of a program.

- Write a short `why` in every tier whenever the work takes more than one step, and a new one when you turn to something else: in `go` a new `why` line, in single actions the `--why` of each call (it is not carried over from the call before).
- Say it in {{uiLanguage}}, in the words of the person whose work it is: what this is for (`Fill in the application form`), not what you press. No element ids, no codes.

  ```
  why Fill in the application form
  f "Name" Ada
  f "Email" ada@example.com
  why Send it
  p "Submit"
  w "Thank you"
  ```

- `direct`: highlights the target, plays voice-coil feedback, acts at once, and logs it in Diagnostics. Text you enter is shown in full by the target first.
- `confirm`: highlights the target (showing any `--why` note and full text to enter) and asks the user to confirm on the controller (✕ allows, ○ denies).
- `guide`: highlights 1–3 candidates with a callout in {{uiLanguage}} (requires `--why`), letting the user pick on the controller without typing for them. If the user picks another element instead, DS Control runs their choice and reports what they chose so you can adapt.
- **Working alongside the person (same screen, same path):**
  - The person using the mouse, keyboard, or controller never stops you. Right before each action is performed (after its highlight and tier delay), DS Control holds it while the person is working and releases it once they have been still for about 1.5 s. While it waits the step strip says so, the controller gives a hold pulse, and an acting call streams a progress line on `stderr` ("waiting until they stop"). On release it checks the target once more.
  - `CHANGED_BY_PERSON`: the person changed the target while the action waited (it is gone, moved, disabled, or another app/page is in front). Nothing was done. Read the person's section of the reply, then act on the ids shown now.
  - `PERSON_BUSY`: the person kept working for 30 s. Nothing was done. This is a hand-back, not a failure: try again later or ask the person. The session stays on.
  - **"Since your last call the person: …"** opens a reply when the person did something since your previous `dsctl pick` call: what they did through DS Control (pressed, opened a menu, scrolled… with the element and app), how much they used the mouse/keyboard and in which apps (counted only, never what was typed), a front-app change, and what changed on screen against your last list (`--json`: `personChanges`). Your ids stay valid: the same controls keep their ids, new ones get new ids. No section means the person did nothing.
- **Yielding & stillness guard:**
  - Holding `Create + Options` cancels immediately (`TAKEOVER`), even while an action waits for the person; wait if the user's selection layer is open (or cancel with `dsctl pick cancel`).
  - Computer use requires the user to hold the controller. If the controller lies still (no hand tremor), DS Control warns with light + voice-coil pulses during countdown and then blocks actions with `CONTROLLER_STILL`. Ask the user to pick up the controller before retrying.
  - `CONTROLLER_AWAY`: the controller is not on this Mac (unplugged, out of range, or switched to another Mac). Nothing was announced or done. The `confirm` and `guide` tiers need it to answer, and `direct` with the stillness guard on needs its motion, so these are refused (also when it leaves while an action waits). Ask the person to reconnect the controller or switch it back to this Mac; do not retry in a loop. Only full-auto (`direct` with the stillness guard turned off on the controller) goes on without it: the highlight, glow, log and waiting for the person stay, but there are no haptic cues, and the first reply of the session says so once.
  - A `NOT_PICKABLE` reply saying the cue did not play (with a reason such as haptics being off) means the controller is here but its cue failed; nothing was done. Tell the person the reason.
  - Never retry automatically if the user declines (`DECLINED`) or takes over (`TAKEOVER`); re-read with `dsctl pick --refresh` on `STALE_ELEMENT`.

## Drag in `dsctl go` (`d`)

- `d SRC DST [deliberate|balanced|fast]` presses on the centre of `SRC`, moves to the centre of `DST` and lets go there. `d SRC +DX,DY` moves by that many points from the centre of `SRC` (the start is always an element; there are no free coordinates). Targets are written as on any `go` line (`7`, `3:7`, `"name"`). No speed word means `balanced`; only these three English words are accepted.
- Speeds: `deliberate` 500 pt/s, at least 0.8 s; `balanced` 1000 pt/s, at least 0.5 s; `fast` 2000 pt/s, at least 0.3 s; never more than 3 s and never instant, so the person can follow it. The drag holds 0.1 s after pressing and 0.15 s on the target before letting go, then puts the pointer back where the person left it.
- It goes through the tier like a click: `direct` shows the source, the target and an arrow and leaves the reaction time; `confirm` shows the same and waits for ✕. In a browser it is the same real mouse drag, at the screen points the page gives for the two elements.
- Use it to move things (a file onto a folder, a row to another place in a list, a slider's knob), not to select text.
- It is cancelled, never dropped part way, when the person uses the mouse or keyboard, another app comes to the front, the person presses ○, the screen locks or the person takes over: Esc while still held, back to the source, let go there. The line fails with `CHANGED_BY_PERSON`, `STOPPED_BY_PERSON`, `SCREEN_LOCKED` or `TAKEOVER`, and its reason begins `Drag cancelled, nothing dropped`. Read again before trying it again.
- A drop point off every screen (`+DX,DY` too far) is refused `BAD_VALUE` before anything is pressed.
