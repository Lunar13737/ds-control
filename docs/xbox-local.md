# Xbox control in DS Control for macOS

The same application owns GameController input, the active desktop session, the menu,
the WebKit windows and event posting. XboxDesk is an internal Swift target. There is
no second menu bar application or separate Accessibility client.

![Xbox layout, bindings and controller selector in the Keys window](readme/en/xbox-controller.jpg)

These [practice](readme/zh-Hans/xbox-practice.jpg) and
[Expanded plan](readme/en/xbox-expanded.jpg) previews use sample profiles.
The labels in the app follow the applied configuration.

## Supported equipment

The tested Xbox Series X|S controller identifies as Microsoft `045e:0b13` over Bluetooth
and `045e:0b12` over USB. Use a data cable. GameController must expose the physical
buttons, including View and Menu. The host ignores compatibility mirrors, rejects
ambiguous Xbox devices and waits for neutral input on every new session. Other models
and the Windows Xbox path are outside the verified set.

In the upper right, open **Controller & plan** by clicking the controller name.

- **Auto** gives a single admitted Xbox priority, then resumes Sony discovery when it leaves.
  While disconnected the editor retains the last admitted layout across launches.
  With no previous layout, the local `--show-xbox` launch opens an offline Xbox editor.
  Neither the remembered layout nor the launch option grants input ownership.
- **Xbox** and **DualSense** restrict input to the chosen family, including after relaunch.
  When that family is absent, the layout stays available for editing. The other family
  cannot drive the desktop. A manual choice cannot grant hardware capabilities.
- **Alt layout** temporarily lends the same input queue to the optional Xbox panel.
  Return to the main window to resume normal profiles. The experimental panel keeps
  its own bindings and recordings. The local build keeps the prototype's
  `~/.config/ds-pad-xbox` directory. The release uses `~/.config/ds-pad-xbox-release`.
  The legacy `dsctl --controller xbox` namespace describes that panel only. Use
  the bundled `dsctl` without this qualifier for the shared desktop configuration.

## Start and practice

**Quick start → Practice** opens twelve independently repeatable lessons in three groups.
The menu bar also opens the lesson directory. A single lesson never advances the saved
full tutorial. For the click exercises, let the stick center, move the pointer inside
the marked target and press and release A or B. The main page normally uses the pad
for navigation. Choose the desktop action in Quick start to hide the window.

Factory gestures, subject to the current profile and system shortcuts:

| Input | Effect |
| --- | --- |
| Left stick / right stick | Move / scroll |
| A / B / press left stick | Primary / secondary / middle click |
| Hold View | Push to talk with the configured Mac input method |
| RB / double RB | App switcher / memo on a fresh configuration |
| LB then X / A | Copy / paste |
| Hold both stick buttons | Virtual keyboard |
| Fully press LT and RT together | Open the main loadout when populated |
| View + Menu | Stop immediately. Release both, center sticks and use the lock or Resume Xbox |

Use a microphone on the Mac or another selected recording device. The dictation
shortcut must agree with the input method. Quick start reads the applied global
mappings and can display an existing single-step shortcut to the Codex app. Focus
the desired prompt and check the transcription before sending. Agent activation
and microphone access are separate choices. System interception may affect Share
and the Xbox button.

**Keys → Controller → Basic** previews the **Expanded** global plan. On a fresh
configuration it offers a short right-stick press to switch windows and LB then
left-stick press for the keyboard. Six empty loadout positions can receive copy,
paste, undo, redo, select all and the app switcher. Larger wheels can include zoom.
The preview omits occupied or conflicting positions and incompatible actions.
Expansion is opt-in. It commits one revision. Returning to Basic removes only
unchanged additions. The installation keeps an undo record outside exported
configurations. Reset keys stages the selected profile's key and combo defaults.
Apply makes that draft permanent. Switching away from edited keys or a macro
offers save, discard or cancel.

The Xbox editor uses the existing profile vocabulary on disk. A/B/X/Y correspond
to cross/circle/square/triangle, LB/RB to L1/R1, LT/RT to L2/R2, LS/RS to L3/R3,
View/Menu to Create/Options, Xbox to Home and Share to the touchpad button. The
Xbox UI omits Sony-only sensors, light, touch zones and adaptive resistance. The
lab uses stick and trigger alternatives where available. A request that requires
physical motion verification cannot be satisfied by a substituted button.

## Build a separate, signed test copy

Use the exact Node version in `ui/.nvmrc`, the existing Swift toolchain and Xcode.
Check for the reusable signing identity first. On a new Mac, run the creation
script without `--check` once if it is missing. Keep the certificate and its
private key on that Mac. No trust policy change or permission reset is needed.

```sh
(cd ui && npm ci)
bash scripts/create-local-signing-identity.sh --check
bash scripts/package-app.sh --local
# Set APP to the resulting DS Control.app inside dist/local-builds/<build>/.
bash scripts/test-local-package.sh "$APP"
open "$APP" --args --show-xbox
```

The local client is `local.ds-control.unified`. Keep one stable launch path and quit
the running test copy before refreshing it. Grant **DS Control** Accessibility in
System Settings. A fresh grant may need one relaunch before event posting is ready.
Use the app's own permission display. Terminal and the editor do not send Xbox
desktop events. The local build isolates the shared config in `~/.config/ds-pad-local`,
data in `~/Library/Application Support/DS Control Local` and logs in
`~/Library/Logs/DS Control Local`. It does not replace an installed app, system
audio components, browser extension or global Agent skill. To roll back, quit
the local app and reopen `/Applications/DS Control.app`.

## Rumble and checks

**Test rumble** is next to **Reset keys**. It requests a finite 240 ms grip pulse,
respecting strength, stop, hand-back and permission gates. Test by feel.
Core Haptics may report successful playback on USB while the grips remain still.
The main Mac host verifies the registry entry of the already admitted USB pad and
uses the system XboxGamepad service, non-exclusively, for finite grip output only.
A failed wired output is rejected. The controller input path remains GameController.
Bluetooth uses GameController haptics. No audio driver, additional process or
controller firmware change is required for either route.

```sh
node scripts/check-locale-length.mjs
node scripts/gen-bridge.mjs --check
node scripts/check-public.mjs
(cd ui && npm run typecheck && npm test && npm run build)
swift test
DS_WINDOW_LIVE="$PWD/ui/dist" DS_CONTROL_TEST_LOCAL_APP="$APP" DS_XBOX_PLAN_CROSS=1 swift test -j 4
```

The optional flags add a packaged WebKit check, signed-bundle checks and a
round trip from synthetic Swift fixtures through the real TypeScript proposal
and Swift configuration validator. Automated feedback tests use simulated
endpoints. They cannot confirm mechanical movement.

To preview without hardware, start `npm run dev` in `ui` and open
`/preview.html?at=keys#pending=none&controller=xbox` on the local server.
The preview simulates a USB controller. Family selection and editing stay in the tab.
Run `npm run checks -- --page Xbox --states` for all window sizes and angles,
including both drawers. The standard WebKit walk also opens the Xbox controller,
combo and profile tabs.

The opt-in `--show-xbox` launch writes `xbox-launch.json` with connection,
permission and rendering flags, activity totals and feedback diagnostics.
It omits key names, coordinates, text, hardware identifiers and audio. Check the
actual foreground target and controller when assessing delivery. Verify stops
in both button orders, a disconnect while dragging, neutral reconnect, game
hand-back, plan restoration, authorization after a second build with the same
designated requirement, and a physical DualSense separately.
