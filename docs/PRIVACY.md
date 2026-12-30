# Permissions and data

[简体中文](PRIVACY.zh-Hans.md)

What you may want to know before you install: which permissions DS Control asks for, where your data is and who gets it, and how to
turn things off or remove them.

**In short**: DS Control has no server, needs no account and sends nobody usage data. Text and sound leave this computer only when you
use a feature that says so below. The one thing it goes online for by itself is to ask GitHub for a newer version, and you can turn that off.

## Permissions

| Permission | What it is for | Without it |
| --- | --- | --- |
| Mac: Accessibility | Moves the pointer, clicks, presses keys, and reads which buttons and fields a window has | The controller cannot work the computer |
| Mac: Input Monitoring | Reads the controller's buttons | The controller cannot work the computer |
| Microphone | The light bar follows your voice; Snap Memo records | The light stays still, and memos cannot be recorded |
| Mac: Speech Recognition | Turns a memo's recording into text, on this computer | Memos are recordings only |
| Local network | Hop finds your other computer | No Hop |
| Mac: an administrator's password, the first time it opens | Installs the Bluetooth microphone component | The controller's microphone does not work over Bluetooth |
| Windows: an administrator, optional, while installing | Installs the keyboard driver [usbip-win2](https://github.com/vadimgrn/usbip-win2); needs a restart | The controller cannot start Doubao or be a microphone. Everything else works |

DS Control takes no screenshots. What an Agent sees through it is the buttons, links and text of a window or a page, not a picture.

## What leaves the computer

| Feature | What goes where | By default | Turn it off |
| --- | --- | --- | --- |
| Checking for updates | A request to GitHub for the list of the latest release and what is new in it, at each start and then once a day. GitHub sees your IP address, as when you open its pages. No version, settings or usage data is sent. The package is downloaded only when you press Update | **On** | Settings › General › Check for updates |
| Talking to type | DS Control only presses your dictation app's key. That app decides what happens to the sound | Only while you hold the touchpad | Don't use it, or choose another dictation app |
| Turning a memo into text | Nothing. Mac and Windows both use the system's own recognizer, on this computer | After a recording | |
| Tidy after recording | The memo's text, to the Agent you chose | **Off** | Snap Memo › Snap Memo settings › Tidy after recording |
| Filing a memo as an issue | The title and text you confirmed, to the GitHub or GitLab repository you chose. In a public one, anyone can read it | You file each one | Nothing goes out unless you file it |
| AIDA | What you say, and what it reads while working, to the Agent you chose | Only when you call it | Nothing goes out unless you call it |
| Free Dive | The text and buttons of the front window or page, to the Agent that is working | Only when an Agent asks | Settings › Agents, or remove the Skill (below) |
| Hop | The controller's input and the microphone's sound, encrypted, straight to your other computer | **Off** until you set a passphrase | Settings › Hop, clear the passphrase |

What an Agent does with what it gets is up to its provider. See its privacy policy.

## When an Agent works your computer

- **It asks first by default**: every step that changes something waits for ✕ on the controller. ○ refuses.
- Each app and each website can be set to *Direct* or *Guide* instead. Loosening it takes a confirmation on the controller, so an Agent cannot do it.
- **Create and Options together stop it at once.**
- This covers what is done through DS Control. An Agent's own command line or browser is outside it; set those in that Agent.
- On Windows, Codex's sandbox cannot reach DS Control, so “Tidy after recording” runs Codex without its sandbox for that one job. If you mind, choose another Agent.

## The browser extension, DSV

**You can do without it**: pointer, clicks, scrolling and talking don't need it. With it, pressing L1 twice jumps to links on pages in
Chrome and Edge, and an Agent can work a page.

It is a modified [Vimium](https://github.com/philc/vimium), an open-source extension. The browser lists these permissions:

| Permission | Where it is used |
| --- | --- |
| Read and change data on all websites | Finds what can be clicked on a page and marks it. It cannot know in advance which sites you will use it on |
| Tabs, navigation, scripting | Switches tabs, handles pages inside pages |
| Talking to an app on this computer | Connects to DS Control |

Since 0.6.7 it no longer asks for bookmarks, history, recently closed tabs, search, site icons or notifications; Vimium's keyboard commands that needed them are gone. An extension from before keeps them until it is loaded again.

To stop it, turn it off or remove it in `chrome://extensions`.

## Files it writes elsewhere

- **The Skill for Agents**: put in `~/.claude/skills/ds-control` and `~/.agents/skills/ds-control` at launch, only when a matching Agent is here, and written again after an update. Turn off “Install the Skill for Agents” in Settings › Agents and the files are deleted too, and not written again.
- **Start at login**: on after installing on Windows; yours to turn on on a Mac. Both are in Settings › General.
- **A registration for the browser**, so that the extension finds DS Control.

## Where the data is

| | macOS | Windows |
| --- | --- | --- |
| Memos and recordings (you can move them in the settings) | `~/Documents/DS Control/随手记` | `%USERPROFILE%\Documents\DS Control\随手记` |
| Settings | `~/.config/ds-pad` | `%APPDATA%\DS Control` |
| Other data | `~/Library/Application Support/DS Control` | `%LOCALAPPDATA%\DS Control` |
| Logs | `~/Library/Logs/DS Control` | `%LOCALAPPDATA%\DS Control\Logs` |

- Deleting a memo moves its text and its recording to the Trash or the Recycle Bin.
- The run log does not hold what you say or type. A usage log, also only on this computer, counts buttons and actions and which app was in front.
- Each call an Agent makes to DS Control is recorded in `history/calls.jsonl` in the settings folder, about 4 MB at most, on this computer only. **That includes text the Agent types for you**: only the length when it is over 1 KB, and hidden when it looks like a password.
- “Copy diagnostics” holds the versions, the latest log lines and the start of the last crash report. It goes to the clipboard and nowhere else. Read it through before you paste it into a public issue.

## What stays after you remove it

| | Removed | Stays |
| --- | --- | --- |
| **macOS**: quit it, move it to the Trash | The app | The data above, the Skill for Agents, the folder “DS Control 浏览器扩展” in Applications, the Bluetooth microphone component, the entries in the system's privacy settings |
| **Windows**: uninstall it in Installed apps | The app, its Start menu entry, start at login, the Skill for Agents, the browser's registration | The data above, and the keyboard driver, which other software may use |

The steps to remove the rest are in the guides for [macOS](INSTALL.md#卸载) and [Windows](INSTALL-windows.md#卸载) (in Chinese for now).
Your memos are your own writing: look before you delete them.

If anything here is not what you see, [tell us](https://github.com/Lunar13737/ds-control/issues/new/choose). Report a security problem [privately](../SECURITY.md).
