# DS Control 0.6.6

**New in 0.6.6**: when a Windows computer's policy (a company's, for example) blocks the encryption Hop needs, Hop now says so
instead of only not linking. Everything else is as in 0.6.5.

DS Control turns a DualSense (the PS5 controller) into a way to run your computer and your Agents:
hold the touchpad and speak, point and click with the sticks, jump to any button on the screen, and call up AIDA to talk to
Claude Code, Codex or DeepSeek Harness. Voice, haptics and adaptive triggers all work over Bluetooth.

What it does, with pictures: [README](https://github.com/Lunar13737/ds-control#readme) · [website](https://lunar13737.github.io/ds-control/)

## Download

| | You need | File below |
| --- | --- | --- |
| macOS | macOS 14 or newer, Apple silicon | `DS-Control-Wireless-0.6.6.dmg` |
| Windows | Windows 11, 64-bit | `DS-Control-0.6.6-windows-x64.exe` |

DS Control is free and has no paid certificate from Apple or Microsoft, so your system stops it the first time.

- **macOS**: drag DS Control into Applications. Then run this in Terminal, and DS Control opens by itself:
  `xattr -dr com.apple.quarantine "/Applications/DS Control.app" && open "/Applications/DS Control.app"`
  It takes the download mark off DS Control only; the system's protection stays on. Without Terminal: open the
  app once, then System Settings › Privacy & Security › **Open Anyway**. The button is there for about an hour.
- **Windows**: open the file. If a warning appears: **More info › Run anyway**. Choose your language, then Install. A
  computer with Smart App Control on may refuse it.

`SHA256SUMS.txt` lets you check the files.

## Good to know

- On Windows, the installer also puts in a keyboard driver, so that the controller can start Doubao, which listens only to real keyboards. Windows asks once
  whether to allow it, and you restart the computer once after that. You can leave it out and add it later in
  Settings › Controller; everything else works without it.
- The Windows version is newer, and parts of it have had less time on real hardware.
- In a few full-screen games and programs that keep putting themselves on top, our floating windows can be covered or flicker.
- When an Agent is about to insert a very long text, the end of the preview does not fit on the screen.
- The virtual keyboard can cover an input method's list of candidates.
- Computers you switch between all need the same version of DS Control.

## Licenses

DS Control is released under the [MIT license](https://github.com/Lunar13737/ds-control/blob/v0.6.6/LICENSE). To encode and decode the controller's Bluetooth sound it contains
[Opus](https://opus-codec.org) 1.6.1, under the [BSD 3-Clause license](https://github.com/Lunar13737/ds-control/blob/v0.6.6/Vendor/opus/COPYING). The files below were packed
without these two texts, so they are given here; from 0.6.7 the packages carry them. Everything else DS Control uses:
[third-party notices](https://github.com/Lunar13737/ds-control/blob/v0.6.6/THIRD_PARTY_NOTICES.md).

Something off? [Tell us](https://github.com/Lunar13737/ds-control/issues/new/choose).

---

# 中文

**0.6.6 更新**：有些 Windows 电脑（比如公司统一管理的）用系统策略禁用了多机切换需要的加密。以前只是连不上，现在会说明原因。其他和 0.6.5 一样。

DS Control 让你用一只 DualSense（PS5 手柄）操作电脑、指挥 Agent：按住触控板说话就能输入文字，用摇杆移动和点击，直接跳到屏幕上的任意按钮，随时叫出 AIDA，和 Claude Code、Codex 或 DeepSeek Harness 对话。语音、震动和自适应扳机在蓝牙下都能用。

功能介绍和动图：[README](https://github.com/Lunar13737/ds-control/blob/main/README.zh-Hans.md) · [网站](https://lunar13737.github.io/ds-control/)

## 下载

| | 要求 | 下方的文件 |
| --- | --- | --- |
| macOS | macOS 14 或更新，Apple 芯片 | `DS-Control-Wireless-0.6.6.dmg` |
| Windows | Windows 11，64 位 | `DS-Control-0.6.6-windows-x64.exe` |

DS Control 是免费软件，没有购买苹果或微软的证书，所以第一次打开会被系统拦下。

- **macOS**：把 DS Control 拖进「应用程序」。然后在终端运行下面这一行，DS Control 就会自己打开：`xattr -dr com.apple.quarantine "/Applications/DS Control.app" && open "/Applications/DS Control.app"`。它只去掉 DS Control 的下载标记，不关闭系统的保护。不想用终端，就先打开一次，被拦后到系统设置 › 隐私与安全性，点击**仍要打开**，这个按钮约一小时内有效。
- **Windows**：打开文件，如果出现警告，点击**更多信息 › 仍要运行**。选好语言，再点击“安装”。开启了“智能应用控制”的电脑可能无法安装。

`SHA256SUMS.txt` 可以核对文件。

## 使用前请了解

- 在 Windows 上，安装程序会一起装上键盘驱动：豆包只响应真实键盘，有了它，手柄才能启动豆包语音输入。Windows 会询问一次是否允许，装好后需要重启一次电脑。也可以先不装，以后在设置 › 手柄中补装，其他功能不受影响。
- Windows 版较新，部分功能在真机上试用的时间还不长。
- 少数全屏游戏和一直把自己放在最前面的软件，可能会盖住悬浮窗，或让它闪烁。
- Agent 要填入的文字很长时，预览的末尾在屏幕上显示不下。
- 虚拟键盘可能挡住输入法的候选窗。
- 需要互相切换的几台电脑，请安装同一个版本的 DS Control。

## 许可

DS Control 使用 [MIT 许可](https://github.com/Lunar13737/ds-control/blob/v0.6.6/LICENSE)。手柄的蓝牙声音由 [Opus](https://opus-codec.org) 1.6.1 编码和解码，它使用 [BSD 3-Clause 许可](https://github.com/Lunar13737/ds-control/blob/v0.6.6/Vendor/opus/COPYING)。这一版的安装包里漏放了这两份许可全文，所以在这里补上；从 0.6.7 起，安装包会自带。其他第三方内容见[第三方声明](https://github.com/Lunar13737/ds-control/blob/v0.6.6/THIRD_PARTY_NOTICES.md)。

遇到问题请[告诉我们](https://github.com/Lunar13737/ds-control/issues/new/choose)。
