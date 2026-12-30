# Xbox local build

This downstream experiment has a separate process and bundle identity. The original ds-pad binary and installed app remain separate. No publishing or system installation is part of this build.

## M0 — baseline

- design/xbox-macos at 4e1c7335a9a64b541eb8312dd33d3d09a4cccf05 started clean. macOS arm64, Swift 6.4.4. All eleven selected upstream XCTest suites passed on the unmodified revision.
- The UI uses Vite, React, a Three.js GLB scene and a flat fallback. The native app starts in Sources/ds-pad/main.swift. Shared bridge bindings are generated from contracts/bridge.json by scripts/gen-bridge.mjs.
- Initial Node 24.22.1 run passed typechecking and 1442 of 1443 tests. The pre-existing languageLoop test observed jsdom localStorage. Use the version pinned in ui/.nvmrc for acceptance.
- Hardware validation remains separate. No new runtime package is required.

## M1 — isolated host

XboxDesk selects Xbox before any hardware registration. Its dependencies are XboxCore, PlatformXboxMac and PAL. The only host provider is GameController. IOKit enumerates metadata only. The CLI supports --probe and --probe --live. The unsupported provider never delivers input. Windows has no claimed Xbox implementation.

## M2 — Fusion C

FusionEngine receives physical edges and monotonic ticks. The host owns cancellation, release and visible confirmations. Overlay panels provide local Reach, Loadout and keyboard interaction. A stop never grants permission. The observer launched on this Mac and reported disconnected with no events.

## M3 — dashboard and settings

The Xbox-only entry uses the existing Vite and React toolchain, shared controls, localization dictionaries, an original layered vector model, and a typed optional payload. Shared input messages retain the existing Sony contract. The separate Xbox settings store never reads another family. The native UI offers read-only preview of Sony families. Sensor cues, adaptive resistance and audio hardware are never inferred from these previews.

Check the page with both languages, an absent controller, neutral and full travel, and the stop chord. Verify first focus, visible labels, the dominant controller image, unobstructed narrow controls, and quiet idle state. Nonessential visual transitions are listed in the motion inventory. This local variant lacks Sony PCM hardware.

## M4 — local integration

Voice capture binds one queue, cancels on source loss and never changes a system default. Dictation requests on-device recognition or holds a user-selected IME key. The assistant uses an available on-device model. Manual decisions are deliberately restricted to one disclosed scroll in the current window. No direct, remote, unattended or persistent approvals exist. The first local emergency overlap qualifies only after neutral. Switching out of a game can restore desktop mode only on the same uninterrupted endpoint after neutral. An ordinary switch into the dashboard can retain a stopped memo for review. Loss and stop cancel pending work.

## M5 — candidate and validation

Build with `./scripts/package-xbox.sh` from the repository root using the UI-pinned Node. Run the bundle under the sibling artifacts directory. The executable supports `--probe` and a longer `--probe --live` for local observation. The WebKit modes `--smoke` and `--smoke --fixture` inspect the page without output. Add `--host` to the first smoke test for a non-key, paused host lifecycle check. Run these checks in a scratch working directory because smoke snapshots are written there.

- The last integration pass tightened stale enable replies, remapping, stop eligibility, focus, memo review, trigger release, occlusion checks and denied event delivery. A fresh physical stop check is required for supervised actions after game return.
- All 44 Xbox XCTest cases covering T1–T18 and 117 named regression cases passed. The replay test now finds the three original recordings under ds-padTests after its move to DSRuntimeTests. No recording, expected result or production Sony code was changed.
- Full debug XCTest run had 2,528 passes and 20 skips. The offscreen WebKit window case passed separately. The optimized runner reports 2,548 completed with zero failures and includes skips in its completion count. Frontend typecheck and all 1,456 tests passed with the pinned Node and three workers. Generated bindings match, and no Xbox copy was flagged by the length scanner.
- The ad hoc application passed signature verification and both host and pressed-state WebKit checks. No controller samples were available. H1–H8, live permission changes, audio routing, real effects and emergency latency remain unverified. Keep this candidate local.

## Follow-up — language and the stop lesson

The original guide chooses language in ui/src/guide/Guide.tsx and advances a skipped lesson with its ordinary next action. The Xbox trial reuses the language names, skip copy and shared controls. The header selector remains available throughout setup and in the dashboard. Existing v1 settings without a language open in Simplified Chinese. A selected language stays in the Xbox settings file.

The stop lesson points to both physical controls, reacts to either button order and identifies a controller that must first return to neutral. Use Skip to preview later pages without a controller. The app keeps the unverified state and won't issue an enable ticket. Testing can be completed in the dashboard. A passed test changes Skip into Next. This choice only advances setup.

Enabling desktop control now dismisses the dashboard and activates pointer output after the original focus and neutral guards. The tray differentiates navigation, paused, waiting, control, lock, game and missing access. Opening the dashboard again redirects the controller to navigation. Return to the desktop to resume. View + Menu always requests a pause while the app owns input.

Two simultaneous read-only observers saw the same sequence of 746 samples in one physical Bluetooth session, including both sticks and A, LB, Menu and View. The operator confirmed pointer motion and a visible stop response in the prior build. This narrows the previous unknowns. It does not certify all buttons, timing, game behavior, speech or haptics.

Verification for the update included a 980 × 680 WebKit layout check in both languages, mixed old/new settings, unverified setup and activation denial, a signed bundle launch, typecheck, 1,458 UI tests and 92 targeted Swift tests including 45 Xbox tests.
