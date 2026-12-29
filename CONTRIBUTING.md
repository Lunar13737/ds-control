# Contributing to DS Control

[简体中文](CONTRIBUTING.zh-Hans.md)

Thanks for helping. Bug reports, ideas, translations and code are all welcome, and English or Chinese are both fine.

## Before you write code

- **A small fix** (a bug, a typo, a wrong translation): open a pull request.
- **Anything larger** (a new feature, a new page, a new dependency, a change to how a button behaves): open an issue first, so nobody spends a weekend on something that will not be merged.
- **A security problem**: please do not open an issue. See [SECURITY.md](SECURITY.md).

## Set up

You need Node (the exact version is in `ui/.nvmrc`) and, for the app itself, Swift.

| | macOS 14 or newer | Windows 11 |
| --- | --- | --- |
| Swift | Xcode or its command line tools | `powershell -ExecutionPolicy Bypass -File scripts\win\bootstrap.ps1` |
| The interface | `cd ui && npm ci && npm run build` | the same |
| Run it | `swift run ds-pad` | `powershell -ExecutionPolicy Bypass -File scripts\win\build-app.ps1` |

You can work on the interface on any system, without Swift and without a controller. In a fresh clone, one line runs it:

```sh
cd ui && npm ci && npm run dev
```

The address it prints is the whole interface with sample data; add `#host=win` to see it as on Windows. New here? A better sentence or a crooked layout is a good first change.

## One computer is enough

DS Control runs on macOS and Windows from one body of code. You add a feature once, on the system you have, and the other one gets it.

| What you change | Where | The other system |
| --- | --- | --- |
| A page, a window's contents, a text | `ui/`, `locales/` | Has it already. Preview it as the other one: add `#host=win` to the address of `npm run dev` |
| What the app does | `Sources/DSApp`, `DSRuntime`, `DSAudio`, `PickCore`, `DSConfig` | Has it already |
| Something only a system can do (a device, a system call) | A field in one of the `…Parts` in `Sources/DSApp` (a window or a controller is a protocol, such as `AppWindowFrame`: add it there), then its Mac half (`Sources/ds-pad`, `PlatformMac`) and its Windows half (`Sources/WindowsDesk`, `PlatformWindows`) | Does not compile until it has its half |

For the last row:

1. Keep the part small: hand over the system call, and leave every decision in the shared code. A part has no default value.
2. Write both halves. For the one you cannot run, start from the closest existing part and let CI compile it. A Windows call that is awkward from Swift gets a small C function in `Sources/CWinShim`.
3. If the other system really has no such thing, hand over `.absent(because: "the reason")`. "I do not have that computer" is not a reason: open the pull request as a draft, say which half is missing, and someone who has it will help. It is merged when both are there.
4. Give the fake in `Sources/PALTesting` or `Sources/DSTesting` the new part, and test the behaviour there. The fake of a protocol may sit in its own test; the compiler points at it. Those tests run on both systems.

**When a page asks the app something new**, these change together:

1. Add it to `contracts/bridge.json` and run `node scripts/gen-bridge.mjs`.
2. Answer it in the closest `PageBridge+….swift`. Do slow work in the background and come back on `AppEngine.loop`.
3. Add its name to the list in `AppBridgeCommandsTests`, and a sample answer to `ui/src/preview/bridge.ts`, so that the page can be previewed without the app.

**To build on the system you do not have**, use GitHub's machines in your own fork: open **Actions**, turn workflows on, choose **CI**, then **Run workflow** on your branch. It compiles and tests on macOS and Windows. **Package** makes an app for each system that someone else can try.

`OneAppTests` reads the source of both systems on either computer. It fails when one of them lacks a new part or a new member of a protocol, and says which. It goes by names only: whether the code is right is for that system to compile and test.

## Checks

Run what your change touches. CI picks its checks by what a pull request changes: one that only edits the documents does not build the app.

```sh
node scripts/check-locale-length.mjs       # text length; these are reminders, not failures
(cd ui && npm run typecheck && npm test)   # the interface
(cd ui && npm run checks -- --quick)       # layout and colours, needs Chrome
node scripts/swift-test-fast.mjs -O        # the app
```

## House rules

- Every control comes from `ui/src/blocks/`. If a block lacks something, add a parameter to it. See [docs/ui-rules.md](docs/ui-rules.md).
- Text the user reads lives in `locales/`, in both Chinese and English, never in the code.
- No new dependencies without agreement in an issue first.
- Only add pictures, sounds, fonts or code you have the right to share, and list them in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Cloned voices and clips from games or films cannot be accepted.
- [CLAUDE.md](CLAUDE.md) holds the full rules. They are the same for people and for coding agents. Using an agent is fine; you answer for what you submit.

## What CI cannot check

CI has no controller. If your change touches the feel, triggers, light, sound, microphone, or USB or Bluetooth, say in the pull request what you tried it on: the system, the controller, and USB or Bluetooth. If you could not try it, say that. It is not a problem; someone with the hardware will.

## Pull requests

Keep each one to a single change, and explain why as well as what. A pull request can be merged when CI is green and the maintainer has approved it. By contributing you agree that your work is released under the [MIT License](LICENSE).

Everyone here follows the [Code of Conduct](CODE_OF_CONDUCT.md).
