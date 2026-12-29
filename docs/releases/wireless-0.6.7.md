# DS Control 0.6.7

**New in 0.6.7**

- **Free Dive opens apps.** When the app it needs is not open, it now starts it, on both systems. When something fails, AIDA says the actual reason.
- **The browser extension asks for less.** It no longer wants bookmarks, history, recently closed tabs, search, site icons or notifications.
  If you gave Vimium's own shortcuts keys yourself, opening bookmarks and reopening closed tabs are gone.
- **It tells you when the extension is to be reloaded.** After this update, press Reload on DSV in `chrome://extensions` once, then refresh the pages you had open.
- **Licenses.** Both packages now carry the license texts of DS Control and of everything built into the program.
- New page: [permissions and data](https://github.com/Lunar13737/ds-control/blob/main/docs/PRIVACY.md).

DS Control turns a DualSense (the PS5 controller) into a way to run your computer and your Agents:
hold the touchpad and speak, point and click with the sticks, jump to any button on the screen, and call up AIDA to talk to
Claude Code, Codex or DeepSeek Harness. Voice, haptics and adaptive triggers all work over Bluetooth.

What it does, with pictures: [README](https://github.com/Lunar13737/ds-control#readme) · [website](https://lunar13737.github.io/ds-control/)

## Download

| | You need | File below |
| --- | --- | --- |
| macOS | macOS 14 or newer, Apple silicon | `DS-Control-Wireless-0.6.7.dmg` |
| Windows | Windows 11, 64-bit | `DS-Control-0.6.7-windows-x64.exe` |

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
- If you switch between computers with Hop: after this update, enter the passphrase again on each Windows computer. Earlier versions
  did not keep it there after DS Control was closed.
- The Windows version is newer, and parts of it have had less time on real hardware.
- In a few full-screen games and programs that keep putting themselves on top, our floating windows can be covered or flicker.
- When an Agent is about to insert a very long text, the end of the preview does not fit on the screen.
- The virtual keyboard can cover an input method's list of candidates.
- Computers you switch between all need the same version of DS Control.

Something off? [Tell us](https://github.com/Lunar13737/ds-control/issues/new/choose).

---

# 中文

**0.6.7 更新**

- **Free Dive 能打开软件了。** 要用的软件没打开时，它会自己打开，两个系统都可以。出错时，AIDA 会说出真正的原因。
- **浏览器扩展要的权限更少。** 不再要书签、历史记录、最近关闭的标签、搜索、网站图标和通知。如果你自己给 Vimium 的快捷键设过按键，打开书签和恢复标签这两类不能用了。
- **扩展有新版时会提醒你。** 这次更新后，到 `chrome://extensions` 点一次 DSV 的“重新加载”，再刷新已经打开的网页。
- **许可。** 两个安装包都带上了 DS Control 和内置组件的许可全文。
- 新增一页说明：[权限与数据](https://github.com/Lunar13737/ds-control/blob/main/docs/PRIVACY.zh-Hans.md)。

DS Control 让你用一只 DualSense（PS5 手柄）操作电脑、指挥 Agent：按住触控板说话就能输入文字，用摇杆移动和点击，直接跳到屏幕上的任意按钮，随时叫出 AIDA，和 Claude Code、Codex 或 DeepSeek Harness 对话。语音、震动和自适应扳机在蓝牙下都能用。

功能介绍和动图：[README](https://github.com/Lunar13737/ds-control/blob/main/README.zh-Hans.md) · [网站](https://lunar13737.github.io/ds-control/)

## 下载

| | 要求 | 下方的文件 |
| --- | --- | --- |
| macOS | macOS 14 或更新，Apple 芯片 | `DS-Control-Wireless-0.6.7.dmg` |
| Windows | Windows 11，64 位 | `DS-Control-0.6.7-windows-x64.exe` |

DS Control 是免费软件，没有购买苹果或微软的证书，所以第一次打开会被系统拦下。

- **macOS**：把 DS Control 拖进「应用程序」。然后在终端运行下面这一行，DS Control 就会自己打开：`xattr -dr com.apple.quarantine "/Applications/DS Control.app" && open "/Applications/DS Control.app"`。它只去掉 DS Control 的下载标记，不关闭系统的保护。不想用终端，就先打开一次，被拦后到系统设置 › 隐私与安全性，点击**仍要打开**，这个按钮约一小时内有效。
- **Windows**：打开文件，如果出现警告，点击**更多信息 › 仍要运行**。选好语言，再点击“安装”。开启了“智能应用控制”的电脑可能无法安装。

`SHA256SUMS.txt` 可以核对文件。

## 使用前请了解

- 在 Windows 上，安装程序会一起装上键盘驱动：豆包只响应真实键盘，有了它，手柄才能启动豆包语音输入。Windows 会询问一次是否允许，装好后需要重启一次电脑。也可以先不装，以后在设置 › 手柄中补装，其他功能不受影响。
- 用多机切换的话：这次更新后，要在每台 Windows 电脑上重新填一次配对口令。以前的版本在 Windows 上退出 DS Control 就会丢掉口令。
- Windows 版较新，部分功能在真机上试用的时间还不长。
- 少数全屏游戏和一直把自己放在最前面的软件，可能会盖住悬浮窗，或让它闪烁。
- Agent 要填入的文字很长时，预览的末尾在屏幕上显示不下。
- 虚拟键盘可能挡住输入法的候选窗。
- 需要互相切换的几台电脑，请安装同一个版本的 DS Control。

遇到问题请[告诉我们](https://github.com/Lunar13737/ds-control/issues/new/choose)。
