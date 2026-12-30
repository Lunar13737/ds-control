# DS Control 0.6.8

**New in 0.6.8**

- **DS Control finds new versions by itself.** AIDA says what is new and asks; press Update and it is downloaded, checked and put in. To turn it off: Settings › General.
  This version still has to be installed by hand; from the next one on, AIDA asks.
- **Dictation leaves your AirPods alone.** With the controller on USB, a Mac no longer pulls the AirPods away from your phone.
- **The light follows your voice over Bluetooth.** Until now it did so only over USB.
- **It tells you when dictation uses another microphone.** Hold to dictate, and if it is not the controller's microphone that records, a line above the text cursor says which one it is and which to choose.
- **Windows: a window that would not open.** Some Agents mark their workspace so that programs in it lose their rights. If that was DS Control's folder, install this version over it; the window now also says what is wrong.
- **You can say where an Agent is installed.** When DS Control does not find it, fill it in under Settings › Agent.

DS Control turns a DualSense (the PS5 controller) into a way to run your computer and your Agents:
hold the touchpad and speak, point and click with the sticks, jump to any button on the screen, and call up AIDA to talk to
Claude Code, Codex or DeepSeek Harness. Voice, haptics and adaptive triggers all work over Bluetooth.

What it does, with pictures: [README](https://github.com/Lunar13737/ds-control#readme) · [website](https://lunar13737.github.io/ds-control/)

## Download

| | You need | File below |
| --- | --- | --- |
| macOS | macOS 14 or newer, Apple silicon | `DS-Control-Wireless-0.6.8.dmg` |
| Windows | Windows 11, 64-bit | `DS-Control-0.6.8-windows-x64.exe` |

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

Something off? [Tell us](https://github.com/Lunar13737/ds-control/issues/new/choose).

---

# 中文

**0.6.8 更新**

- **DS Control 会自己发现新版。** AIDA 会告诉你更新了什么，点“更新”就会下载、核对并装好。不想要可以在设置 › 通用里关掉。这一版还要自己动手装，从下一版起 AIDA 会问你。
- **听写不再抢走 AirPods。** 手柄插着 USB 听写时，Mac 不会再把 AirPods 从手机上抢过来。
- **蓝牙下灯条也随人声变化。** 以前只有插 USB 时才会。
- **听写没用手柄麦克风时会提醒你。** 按住听写时，如果正在录音的不是手柄的麦克风，光标上方会写明现在用的是哪个、该选哪个。
- **Windows 上窗口打不开的问题。** 有的 Agent 会给工作区打上标记，让里面的程序失去权限。如果 DS Control 的安装文件夹被这样标过，重新装一次这一版就好；窗口也会说明原因。
- **可以指定 Agent 装在哪。** DS Control 没找到时，在设置 › Agent 里填。

DS Control 让你用一只 DualSense（PS5 手柄）操作电脑、指挥 Agent：按住触控板说话就能输入文字，用摇杆移动和点击，直接跳到屏幕上的任意按钮，随时叫出 AIDA，和 Claude Code、Codex 或 DeepSeek Harness 对话。语音、震动和自适应扳机在蓝牙下都能用。

功能介绍和动图：[README](https://github.com/Lunar13737/ds-control/blob/main/README.zh-Hans.md) · [网站](https://lunar13737.github.io/ds-control/)

## 下载

| | 要求 | 下方的文件 |
| --- | --- | --- |
| macOS | macOS 14 或更新，Apple 芯片 | `DS-Control-Wireless-0.6.8.dmg` |
| Windows | Windows 11，64 位 | `DS-Control-0.6.8-windows-x64.exe` |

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

遇到问题请[告诉我们](https://github.com/Lunar13737/ds-control/issues/new/choose)。
