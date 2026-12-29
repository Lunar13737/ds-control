# 参与 DS Control

[English](CONTRIBUTING.md)

谢谢你来帮忙。报问题、提想法、改翻译、写代码都欢迎，用中文或英文都可以。

## 动手写代码之前

- **小修小补**（修 bug、错字、翻译不对）：直接开 PR。
- **大一点的改动**（新功能、新页面、新依赖、改某个键的行为）：先开 issue 聊一下，免得花一个周末做的东西合不进来。
- **安全问题**：请不要开 issue，看 [SECURITY.md](SECURITY.md)。

## 准备环境

需要 Node（确切版本写在 `ui/.nvmrc`）；要编译应用本身，还需要 Swift。

| | macOS 14 或更新 | Windows 11 |
| --- | --- | --- |
| Swift | Xcode 或它的命令行工具 | `powershell -ExecutionPolicy Bypass -File scripts\win\bootstrap.ps1` |
| 界面 | `cd ui && npm ci && npm run build` | 一样 |
| 运行 | `swift run ds-pad` | `powershell -ExecutionPolicy Bypass -File scripts\win\build-app.ps1` |

只改界面的话，什么系统都行，不需要 Swift，也不需要手柄。在全新的克隆里一行就能跑起来：

```sh
cd ui && npm ci && npm run dev
```

打开它给的网址就是整个界面，用的是示例数据；后面加 `#host=win` 看 Windows 上的样子。第一次来，可以从改一句文案或修一处排版开始。

## 有一台电脑就够

DS Control 在 macOS 和 Windows 上是同一份代码。功能只写一次，在你有的那个系统上写，另一个系统也会有。

| 改什么 | 写在哪 | 另一个系统 |
| --- | --- | --- |
| 页面、窗口里的内容、文字 | `ui/`、`locales/` | 自动就有。想看它在 Windows 上的样子，在 `npm run dev` 的网址后面加 `#host=win` |
| 应用做什么 | `Sources/DSApp`、`DSRuntime`、`DSAudio`、`PickCore`、`DSConfig` | 自动就有 |
| 只有系统能做的事（设备、系统调用） | 在 `Sources/DSApp` 的某个 `…Parts` 里加一项（窗口、手柄这类是协议，例如 `AppWindowFrame`，就在协议里加），再写 Mac 那一半（`Sources/ds-pad`、`PlatformMac`）和 Windows 那一半（`Sources/WindowsDesk`、`PlatformWindows`） | 没写它那一半就编译不过 |

最后一种这样做：

1. 这一项越小越好：只交系统调用，判断都留在共用代码里。不许有默认值。
2. 两半都写。你跑不了的那一半，照最接近的现有代码写，让 CI 编译。Swift 里不好直接调的 Windows 接口，在 `Sources/CWinShim` 用 C 包一个小函数。
3. 另一个系统真的没有这种东西，才写 `.absent(because: "理由")`。“我没有那台电脑”不算理由：把 PR 开成草稿，写明缺哪一半，有那台电脑的人会来帮忙。两半都有了才合并。
4. 给 `Sources/PALTesting` 或 `Sources/DSTesting` 里的假零件也加上这一项，在那里测行为；协议的假东西有时就写在它自己的测试里，编译器会指给你。这些测试两个系统都跑。

**页面要问应用一件新的事**，几处一起改：

1. `contracts/bridge.json` 加一条，跑 `node scripts/gen-bridge.mjs`。
2. 在 `PageBridge+….swift` 里回答，放在最接近的那一类旁边；慢的事放到后台做，再回到 `AppEngine.loop`。
3. `AppBridgeCommandsTests` 的清单加上名字；`ui/src/preview/bridge.ts` 给一个示例回答，这样没有应用也能预览。

**要在你没有的系统上编译**，用你自己 fork 里的 GitHub 机器：打开 **Actions**，启用工作流，选 **CI**，在你的分支上点 **Run workflow**。它会在 macOS 和 Windows 上各编译、测试一遍。**Package** 会给两个系统各打一个包，可以请别人试。

`OneAppTests` 在哪台电脑上都会读两个系统的源码。新加的零件或协议里的一项，有一边没写就失败，失败信息会说缺什么。它只认名字，写得对不对还要靠那个系统编译和测试。

## 检查

改了什么就跑什么。CI 会按改动的范围选要跑的检查：只改说明文字的 PR 不会编译应用。

```sh
node scripts/check-locale-length.mjs       # 文案长度；这是提醒，不算失败
(cd ui && npm run typecheck && npm test)   # 界面
(cd ui && npm run checks -- --quick)       # 排版和颜色，需要 Chrome
node scripts/swift-test-fast.mjs -O        # 应用
```

## 规矩

- 所有控件都来自 `ui/src/blocks/`。积木缺什么，就给积木加参数。见 [docs/ui-rules.md](docs/ui-rules.md)。
- 用户看到的字都放在 `locales/`，中英文都要有，不写在代码里。
- 不加新依赖，除非先在 issue 里说好。
- 图片、声音、字体、代码，只放你有权分享的，并写进 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。克隆的声音、游戏和电影的片段不能收。
- 完整的规则在 [CLAUDE.md](CLAUDE.md)，对人和对 Agent 是同一套。可以用 Agent 写，但提交的东西由你负责。

## CI 查不了的

CI 没有手柄。改动碰到手感、扳机、灯、声音、麦克风、USB 或蓝牙时，请在 PR 里写明在什么上试过：什么系统、什么手柄、USB 还是蓝牙。没法试也没关系，写明没试过，有设备的人会来试。

## 提 PR

一个 PR 只做一件事，写清楚做了什么，也写为什么。CI 全绿、维护人同意，就可以合并。提交即表示你同意以 [MIT 许可证](LICENSE) 发布你的改动。

大家都遵守[行为准则](CODE_OF_CONDUCT.md)。
