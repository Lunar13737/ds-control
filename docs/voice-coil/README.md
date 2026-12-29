# DualSense 音圈直驱：开发者说明

这份说明写给接手的人：不看聊天记录，只读本文和代码，就能继续做音圈触感，或把它接回 DS Control。

- 音圈库（`Sources/VoiceCoil`）与 `AHAPWaveform` 已由 TSK-COIL 接回 DS Control：第 7 节的第 1–5、7、9 步已做。
- 本文写于最初的调研。试验程序（`ds-haptic-lab`、`lab-ui/`、`scripts/package-lab.sh`） 与 `testRestingImuJSONMatchesParser` 没有放进这个仓库，下文提到它们时只作说明。
- 参考来源：Jellybit 的 [DualSense Haptic Designer](https://github.com/Jellybit/DualSense-Haptic-Designer)，提交 `e4653e82cd7320263b88eaaaf3a9a8036524c6a1`，MIT。移植的文件在文件头注明上游路径；许可全文在 `THIRD_PARTY_NOTICES.md` 的「DualSense Haptic Designer」一节，试验程序的「关于与致谢」页也有。

## 1. 一句话结论

DualSense 经 USB 连接时是一个 4 声道、48 kHz 的音频设备，**声道 3/4 直接驱动左 / 右音圈**。往这两个声道写波形就是触感，不需要兼容震动（两个 0–255 马达值）。唯一的大坑：任何程序在输出报告里置了「震动选择」`valid_flag0 0x02`，手柄就关掉音圈改用模拟马达，而且**一直记住**；DS Control 现在每次发震动都会置它。

## 2. 已探明的事实

全部在 macOS、USB、真机上测得（2026-11）；「维护人确认」表示由人亲手感受，不是自评。

| 事实 | 依据 |
|---|---|
| USB 下手柄是 4 输出声道、48 kHz 的音频设备。声道 1/2（下标 0/1）→ 耳机口或内置扬声器；声道 3/4（下标 2/3）→ 左 / 右音圈 | `system_profiler SPAudioDataType`；探针，维护人确认左右可分辨 |
| 4 声道格式必须用 `kAudioChannelLayoutTag_DiscreteInOrder \| 4` 的离散布局；`AVAudioFormat(standardFormatWithSampleRate:channels: 4)` 返回 nil | 探针；`VoiceCoilOutput.start()` |
| 设备主音量（element 0）**不影响**声道 3/4。音量为 0 时音圈照常工作 | 探针 P1：DS Control 退出 + 音量 0 → 正常 |
| 音圈无感的根因是 `valid_flag0 0x02`（震动选择）。DS Control 的 `DualSenseHID.flush()` 在用过震动后每份报告都置 `report[1] \|= 0x03`、`report[39] \|= 0x04`，灯条更新会持续触发发送 | 探针 P1：DS Control 运行 + 音量拉满 → 无感 |
| 手柄会记住「音圈关闭」：发 0x02 的程序退出后也不恢复，直到拔插 | 维护人发现 |
| **不拔插即可解锁**：发一份只有 `valid_flag0 = 0x01`、两个马达值为 0 的报告，音圈立刻恢复。只发 0x02 会再次关掉；重开音频输出救不回来 | 探针 unlock；试验程序失败基线（`--no-unlock` 无感 → 点解锁有感），维护人确认 |
| 输出报告可把声道 1/2 改道到手柄内置扬声器（扬声器只放右声道）；改回耳机口同样用 HID。字节见第 3 节 | 探针 P3，维护人听到 |
| USB 输入报告 0x01 为 250 Hz（每 4 ms）；IMU 时间戳 3 MHz 计数、会回绕 | 探针；`Tests/VoiceCoilTests/Fixtures/input-resting.hex` |
| `IOHIDDeviceOpen` 非独占打开可以和运行中的 DS Control 同时读输入 | 探针 |
| DS Control 23 个扳机预设经上游编码后的 11 字节与 DS Control 完全一致；唯一差别是「关」：DS Control 发模式 0x00，上游发 0x05，手柄都按关处理 | `lab-ui/src/triggers/dsControl.test.ts` |

仍未分离（不影响现有做法）：

- 扬声器出声是否需要把主音量拉到 1。试验程序开扬声器时若音量 < 1 就拉到 1，关扬声器 / 退出时还原。
- 只发 `valid_flag2 0x04` 或「音频控制」报告能否单独解锁。已知 0x01 足够，不再追究。

## 3. 协议字节

### 输出报告 0x02（USB，63 字节，含报告 ID）

公共块第 i 字节 = `report[1 + i]`（Linux `hid-playstation` 的 `dualsense_output_report_common`）。代码：[OutputReport.swift](../../Sources/VoiceCoil/OutputReport.swift)。

| 字节 | 含义 |
|---|---|
| `[1]` valid_flag0 | 0x01 兼容震动；**0x02 震动选择（关音圈）**；0x04 右扳机；0x08 左扳机；0x20 扬声器音量；0x80 音频控制（路由） |
| `[2]` valid_flag1 | 0x04 灯条（DS Control 用）；0x80 audio_control2 |
| `[3]` / `[4]` | 右马达（小，偏高频）/ 左马达（大，偏低频） |
| `[6]` | 扬声器音量（0x64 实测可用） |
| `[8]` | 音频控制：高 4 位为路由，0x30 扬声器，0x00 耳机口 |
| `[11]`、`[12…21]` | 右扳机模式与 10 个参数 |
| `[22]`、`[23…32]` | 左扳机模式与 10 个参数 |
| `[38]` | audio_control2：走扬声器时置 0x02（实测必需） |
| `[39]` valid_flag2 | 0x02 灯条设置；0x04 新固件兼容震动 |

三种报告：

- **解锁**（`OutputReport.unlock()`）：只有 `[1] = 0x01`，其余全 0。连接建立时发一次。
- **常规**（`OutputReport.make(state)`）：只对用到的功能置 valid 标志；**永不置 0x01、0x02、valid_flag2 0x04**（有属性测试守着）。扬声器：`[1] |= 0xA0`、`[2] |= 0x80`、`[6] = 0x64`、`[8] = 0x30`、`[38] = 0x02`；耳机口：`[1] |= 0x80`、`[8] = 0`。
- **复位**（`OutputReport.reset()`）：两个扳机发 Off（0x05 + 10 个 0），路由改回耳机口；音圈保持开启。

每次**整份**发送完整状态：分开发的局部报告会把别的字段盖成 0（DS Control 的老教训）。

### 输入报告 0x01（USB，64 字节，含报告 ID）

IOHID 回调给的缓冲区**带报告 ID**，所以偏移都比上游 `inputReport.ts`（不带 ID）多 1。代码：[InputReport.swift](../../Sources/VoiceCoil/InputReport.swift)，文件头有完整字节表。要点：

- `[1…4]` 摇杆（128 居中，y 向下为正），`[5…6]` L2 / R2 行程；
- `[8…10]` 十字键（低 4 位，8 = 松开）与按钮位；
- `[16…21]` 陀螺、`[22…27]` 加速度（int16 小端），`[28…31]` 时间戳（uint32，3 MHz）；
- `[33…40]` 两个触点（最高位 1 = 没按着）；`[53]` 电量。
- IMU 校准：连接时读特征报告 0x05（41 字节），算法同 `hid-playstation` 的 `dualsense_get_calibration_data`；数据不对时退回 identity（16.384 LSB/(deg/s)、8192 LSB/g）。

### 扳机效果的 11 字节

编码（Nielk1 方案）在页面层：lab-ui/src/triggers/effects.ts（上游原样移植）。Swift 侧只校验长度并放到 `[11…21]` / `[22…32]`。DS Control 的编码逐行移植在 dsControl.ts。

## 4. 代码地图

```
Sources/VoiceCoil/            库，只用系统框架；DS Control 将来直接依赖它
  VoiceCoilOutput.swift       找设备、建 4 声道输出；声道 3/4 → 音圈，1/2 → 耳机口 / 扬声器
  OutputReport.swift          输出报告构造（纯函数）：解锁、常规、复位
  ControllerLink.swift        IOHID：非独占打开、连接时解锁、读校准、收输入、整份发状态
  InputReport.swift           输入报告与校准报告解析（纯函数）
  FeedbackCatalog.swift       DS Control 10 个马达预设的音圈版本
  Synth/DSP.swift             颗粒、连续音色、Biquad、声像、软限幅（移植上游 dsp.ts）
  Synth/Clip.swift            片段：音调 / 噪声 / 颗粒串，离线渲染（移植上游 clips/model.ts）
  Synth/HapticSynth.swift     音频线程混音器，两条总线 .haptic / .audio（移植上游 mixer.ts）
Sources/AHAPConversion/AHAPWaveform.swift   AHAP → 音圈波形（新增文件，复用既有解析器）
Sources/ds-haptic-lab/        试验程序（AppKit + 两个 WKWebView）
  main.swift                  启动、DS Control 共存、桥接分发、扬声器与音量、--dump-input
  LabMessage.swift            页面消息的格式与校验（不合法即丢弃）
  WebWindow.swift             dslab://app/ 协议读 lab-ui，不放开文件访问
  LabStore.swift              页面要跨启动保存的值（扳机校准等）
  LabResources.swift          资源位置：app 包内优先，开发时退回仓库
  TrySequence.swift           「试一下」：左、右、撞击、扫动
lab-ui/                       页面（React 19 + Vite + three，版本与 ui/ 一致）
  src/pages/                  触感库、现有反馈、扳机（含校准向导）、3D 姿态、关于与致谢
  src/game/                   解压小游戏：sim / liquid（上游）、keys（按键表）、sink（事件 → batch 消息）
  src/orientation/            上游 Madgwick + tracker、自适应增益、DS Control 现有算法对照
  src/triggers/               上游扳机编码与校准、DS Control 23 个预设、现场重发
  src/viewer/                 上游 3D 手柄视图
Tests/VoiceCoilTests/         Swift 测试（含真机录的输入报告 Fixtures/）
scripts/package-lab.sh        打包、签名、安装器、DMG（照搬 scripts/package-app.sh）
```

## 5. 各模块怎么用

### 出触感（最小用法）

```swift
import VoiceCoil

let synth = HapticSynth(sampleRate: 48_000)
let output = VoiceCoilOutput(source: synth)
let link = ControllerLink()          // 默认 unlockOnConnect = true
link.start()                         // 连接时自动发解锁报告
try output.start()                   // 没插 USB 抛 VoiceCoilError.noDevice

synth.send(.grain(.impact(.metal, amp: 0.8, pan: -1), .haptic))   // 左手一下金属撞击
synth.send(.voice(id: "rumble", ContinuousParams(kind: .noise, freq: 60, amp: 0.4, pan: 0), .haptic))
synth.send(.voice(id: "rumble", nil, .haptic))                       // 释放（淡出）
```

- `HapticSynth.send` 可在任意线程调用，下一个回调块（约 10 ms 内）生效。
- 总线：`.haptic` → 音圈，`.audio` → 声道 1/2。`.gain(_, bus)` 调总强度，`.mute(_, bus)` 静音但继续渲染。
- 颗粒：`Grain.impact`（6 种材质）、`.tap`、`.thump`，或直接填 `Grain(freq:duration:decay:amp:pan:…)`；`delay` 用于在块内精确定时。
- 预渲染缓冲：`.play(id:L:R:loop:bus)`，`FeedbackCatalog.render`、`AHAPWaveform.render`、`Clip` 的渲染结果都走它。
- 输出一律经 `tanh` 软限幅，|x| ≤ 1。

### 现有反馈与 AHAP

- `FeedbackCatalog`：每段马达脉冲换成两种载波叠加，`strong`（大马达）→ 80 Hz，`weak`（小马达）→ 220 Hz，起落 3 / 8 ms，两个音圈同一信号。`Voicing` 可调。
- `AHAPWaveform.render(data)`：锐度 → 60–400 Hz（指数）；瞬态 = 一个颗粒，衰减 30 ms（钝）到 8 ms（尖）；连续事件 = 相位连续的正弦，强度 / 锐度随控制曲线变化。AHAP 没有左右，两路相同。
- 预设时间线从 main `4fa5ecf` 拷贝。**main 之后新增了 `tutorial-tick`、`tutorial-success` 两个马达预设，本库还没有**；接回时改成从 DS Control 的预设表直接读（见第 7 节），就不会再漏。

### 扳机、输入、姿态

- 扳机：`link.update { $0.rightTrigger = TriggerBytes(bytes) }`，每次整份发送。
- 输入：`link.onInput = { state, raw in … }`，主线程约 250 Hz；`link.calibration` 是连接时读到的校准。
- 姿态：页面 `orientation/`。上游 Madgwick（β 固定 0.06）静止时会以约 3°/s 来回拉，实测静止抖动约 2.8°/s，反而比 DS Control 现有算法（约 0.42°/s）差。`adaptive.ts` 按加速度计与滤波器「上方向」的夹角缩放 β（≥ 3° 用满 β），静止抖动降到约 0.13°/s，转动跟手与收敛和上游相同。接回时用这一版。

### 试验程序

开发时：

```bash
cd lab-ui && npm ci && npm run build && cd .. && swift run ds-haptic-lab
```

- `--no-unlock`：连接时不发解锁报告（跑失败基线用，页面上也能手动解锁）。
- `--dump-input <文件> [秒数]`：不开窗口、不发任何输出报告，把输入报告按行存成十六进制，第一行是校准报告。A1 的测试数据就是这样录的。录到 0 个报告时，先看手柄是否 USB 连接、DS Control 是否在运行。
- 页面与 Swift 的消息全部在 LabMessage.swift：字段集合必须完全匹配，数值有范围，不合法就丢弃并记日志。
- 启动时 DS Control 在运行会提示先退出（可点「退出它」）；退出时复位扳机、路由、音量（若改过）。

打包（照搬 DS Control 的一套，同一签名身份规则）：

```bash
PATH="$HOME/.nvm/versions/node/v22.22.0/bin:$PATH" bash scripts/package-lab.sh
```

- 签名身份由 `scripts/select-signing-identity.sh` 选：公开发布的那张自签名证书，否则唯一一张「DS Control … Self-Signed」。
- bundle ID 固定 `com.lunar13737.ds-haptic-lab`，签名身份固定，所以系统授权在更新后沿用（维护人已试装确认）。
- 产物在 `dist/lab/releases/<构建号>/`（DMG、SHA256.txt、BUILD.txt），`dist/lab/latest` 指向最新一份；不动 DS Control 的 `dist/latest`。打开 DMG 双击「安装或更新 DS Haptic Lab」。
- 版本号在 `LAB_VERSION`；Node 版本按 `lab-ui/.nvmrc`。

## 6. 坑与放弃的方案

- **音圈没感觉，先查 0x02，不是音量。** 有任何程序（包括旧版 DS Control）发过震动选择，就要发解锁报告或拔插。
- 4 声道格式必须用离散布局（见第 2 节）。
- Core Audio 读设备名要按 `Unmanaged<CFString>` 读，用泛型读会 SIGTRAP（`AudioDevices.name`）。
- 输入缓冲区带报告 ID，偏移比很多资料（不带 ID）多 1。
- 输出报告要整份发；局部报告会互相覆盖。
- 实时安全（原型取舍，见 work.md Backlog）：指令队列用 `OSAllocatedUnfairLock`，新建颗粒 / 音色在音频线程分配对象。接回 DS Control 前宜改成无锁环形队列和预分配对象池。
- 崩溃时无法复位：音量可能停在 1.0（仅开过扬声器时）、扳机停在最后的效果（拔插可复位）。
- 小游戏的颗粒 / 声部振幅允许到 4：上游场景增益会超过 1，最后靠软限幅。
- 校准向导的读数来自约 60 Hz 的输入帧（上游是每个输入报告）；0.7 秒窗口约 42 个读数，够判稳。
- 放弃：全部原生重写（SpriteKit / SceneKit）。工作量大，且和 DS Control 的网页界面接不上。
- 放弃：WebAudio 出触感。WKWebView 不能指定输出设备（未探测），而且原生反馈本来就要在 Swift 侧合成。
- 不做：蓝牙触感（上游的 0x32 / 0x39 报文，标为实验性）。蓝牙下没有音频设备，本库只支持 USB。

## 7. 怎样接回 DS Control

按顺序做，每步都能单独验证。代码位置以 main `599a481` 为准。

1. **加依赖**：`Package.swift` 里 `ds-pad` 目标加 `dependencies: ["VoiceCoil"]`（可能还要 `AHAPConversion`）。`VoiceCoil` 只用系统框架。
2. **不再关音圈**：`Sources/ds-pad/DualSenseHID.swift` 的 `flush()`，`if rumbleUsed` 分支去掉 `report[1] |= 0x03` 和 `report[39] |= 0x04`，马达字节也不再写。灯条、扳机的部分不变。这一步之后旧马达震动就没有了，所以要和第 4 步一起上。
3. **连接时解锁**：设备连上后先发一次 `OutputReport.unlock()` 的字节（`report[1] = 0x01`，其余 0），救回被旧版本关掉的音圈。之后的常规报告不再带 0x01。
4. **把马达播放换成音圈**：`Sources/ds-pad/HapticPlayback.swift` 已有一个现成的接缝 `HapticMotorPlayer { play: (HapticPreset) -> Double?, stop: () -> Void }`，`useMotorPlayer(_:)` 可在运行中切换（main 的 `gcMotorPlayer()` 就是 CoreHaptics 版的实现，在 `Sources/ds-pad/main.swift`）。照它写一个音圈版：
   - 应用启动时建一个 `HapticSynth` 与 `VoiceCoilOutput`，常驻；
   - `play`：把 `preset.pulses` 转成 `[MotorPulse]` 组成 `Feedback`，`FeedbackCatalog.render` 得到缓冲，`synth.send(.play(id: "feedback", L:, R:, loop: false, .haptic))`，返回时长（毫秒，= 时间线结束 + releaseMS）；
   - `stop`：`synth.send(.stop(id: "feedback"))`；
   - 这样预设表仍由 DS Control 的 `HapticPresets.swift` 提供，不必再拷贝，`FeedbackCatalog` 里的副本可以只留给试验程序。
5. **设备拔插**：`VoiceCoilOutput` 本身不监听设备变化，试验程序是在 ControllerLink 连接 / 断开时重建输出（`main.swift` 的 `restartAudio()`）。DS Control 里挂到它已有的连接回调上。
6. **AHAP**：DS Control 现在把 AHAP 转成马达脉冲（`AHAPConverter`）。音圈版用 `AHAPWaveform.render` 得到缓冲，同样走 `.play`。
7. **扳机**：不受影响。DS Control 的编码与上游一致（第 2 节）。
8. **姿态**（可选，独立于音圈）：把 `lab-ui/src/orientation/` 的 tracker + `adaptive.ts` 搬进 `ui/`，替换 `ui/src/core/attitude.ts` 的 `fuseAttitude`；需要每个 IMU 采样（250 Hz）而不是 30 Hz 抽样，Swift 侧要把帧间全部采样带给页面（试验程序的 `input` 消息就是这么做的）。
9. **验证**：在真机上先开旧版 DS Control 用一下震动、退出、不拔插，再开新版：应直接有触感（证明第 3 步生效）；`DualSenseHID` 的测试里补一条「任何报告都不带 0x02」。

## 8. 测试

```bash
swift test --filter VoiceCoilTests                 # 音圈库与试验程序的 Swift 测试
swift test --filter AHAPConversionTests            # 含 AHAPWaveform
cd lab-ui && npm ci && npx tsc --noEmit && npm test && npm run build
bash scripts/test-select-signing-identity.sh
```

- `InputReportTests.testRestingImuJSONMatchesParser` 核对 Swift 解析与页面姿态测试用的 JSON 一致；设 `REGEN_FIXTURES=1` 运行会重写 JSON。
- 有意不写的测试：AppKit 窗口、WKWebView 装配、Three.js 绘制、AVAudioEngine 与真实设备的连接。这些由真机试用兜底。
- 手感无法自动化。改了合成参数，要在真机上亲手试。
