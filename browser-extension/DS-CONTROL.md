# DSV（基于 Vimium 2.4.2）

用 DualSense 在 Chrome 里选中并打开链接、按钮和输入框。由 DS Control（TSK-VIMIUM）维护；上游说明见同目录 `README.md`，许可见 `MIT-LICENSE.txt`，改动清单见仓库根目录 `THIRD_PARTY_NOTICES.md`，通信协议见 `PROTOCOL.md`。

## 安装（Chrome，开发者模式加载）

1. 打开 DS Control。它启动时会写好 Chrome 的 native messaging 宿主清单 `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.dscontrol.web_bridge.json`，其中 `path` 指向 App 里的 `ds-control-web-host`。
2. Chrome 地址栏打开 `chrome://extensions`，右上角打开「开发者模式」。
3. 「加载已解压的扩展程序」，选「应用程序 › DS Control 浏览器扩展」（安装器每次安装或更新时放好，里面有 `安装说明.html`）。从源码运行时选这个 `browser-extension/` 目录。
4. 确认扩展 ID 是 `linmkdmahhciadlmedajkpcmmaappehn`。不一致说明 `manifest.json` 的 `key` 被改过，宿主会拒绝连接。
5. 想确认连上了：在 DS Control「诊断 → 最近按键」打开「记录按键」，再在 `chrome://extensions` 里重新加载扩展，列表里会出现「🌐 浏览器扩展已连接（2.4.2.2）」。打包版的 runtime.log 不记这类行。最直接的检验是在 Chrome 里双击 L1。

原 Vimium 的键盘快捷键默认全部取消（`unmapAll`）；想用键盘的话可在扩展选项页自己加映射。打开书签、恢复关掉的标签这几个命令去掉了，搜索框也不再列出书签和历史记录：DSV 不要这些权限。

改了扩展的代码就把 `manifest.json` 的 `version` 加一：DS Control 靠它发现浏览器还在用旧版，提醒用户重新加载。

## 用法

Chrome 在前台时 **双击 L1** 进入网页选择（其他应用里双击 L1 照旧）：

| 输入 | 作用 |
|---|---|
| 十字键 / 左摇杆 | 按方向选下一个元素（按住会连续移动） |
| 右摇杆 | 滚动页面，选中项滚出屏幕时自动跳到最近的可见元素 |
| ✕ | 打开选中项（输入框则聚焦，接着可以打字）并退出；按钮、链接由 DS Control 在屏幕上真点一下，页面里不模拟点击。被遮住、禁用或在屏幕外时拒绝 |
| □ | 在新的后台标签打开链接，不退出 |
| △ | 后退并退出 |
| L1 / R1（单按后松开） | 切到左 / 右边的标签，并在那里继续选择 |
| ○，或 L1+R1 一起 | 退出 |
| PS、R3 | 退出，并照常执行（长按 PS 呼出 App、R3+R2 锁定） |

每一步都有音圈震感：移动「嗒」、撞墙「咚」、滚动刻度、打开 / 聚焦 / 拒绝各不同。

## 浏览器以外（PICK-PAD）

前台不是浏览器时，双击 L1 用 macOS 辅助功能（AX）在前台窗口里选，选法（方向规则 `lib/ds_gamepad_core.js` 的 `rules`，两边共用 `Tests/Fixtures/pick-direction-cases.json`）、圆点、亮框和底部提示条都和网页一样。Chrome 网页内容仍只走本扩展；扩展没连上时照旧拒绝，不改用 AX。

| 输入 | 作用 |
|---|---|
| 十字键 / 左摇杆 | 按方向选下一个元素 |
| 右摇杆 | 在选中项处滚动；滚动停下后重读一次，滚到头「咚」一下 |
| ✕ | 按下（输入框则聚焦）并退出；App 不认 AX 动作时改为点一下，先有一声闷响 |
| □ | 打开选中项的右键菜单，接着在菜单项里选 |
| △ | 发一次 Esc 并退出（菜单里：只关菜单） |
| ○，或 L1+R1 一起 | 退出（菜单里 ○：只关菜单） |
| L1 / R1 单按 | 不切标签（App 里没有标签） |
