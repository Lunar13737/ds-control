# DS Control configuration reference

Generated from the validator's own tables (`Sources/DSConfig/Schema.swift`). Do not edit by hand:
`DS_WRITE_CONFIG_REFERENCE=1 swift test --filter ConfigReferenceTests` rewrites it. `dsctl schema` gives the same data as JSON.

Change the configuration only through `dsctl plan` / `dsctl commit` (or the settings page); a file written by hand that does not pass is not loaded.

## Top-level keys

Configuration: `agent`, `appearance`, `apps`, `atText`, `base`, `dictation`, `filter`, `handBack`, `handBackRules`, `haptics`, `input`, `light`, `macro`, `macros`, `parameters`, `reminders`, `returnGuard`, `schemaVersion`, `slashText`, `theme`, `triggerEffects`, `triggerUses`, `triggers`, `wheel`, `wheels`

Kept on this Mac only (never shared, never written by a tool): `editedAt`, `trash`

Recorded by DS Control when it saves the file (read and ignored; not part of the version): `writtenBy`

## Naming an object (refs)

| Ref | Names |
| --- | --- |
| `global` | the whole configuration (Global and its blocks) |
| `profile:default` | Global's bindings |
| `profile:<bundle id>` | an app's Profile |
| `profile:<p>/slot:<slot>` | a button slot of the base layer |
| `profile:<p>/macro-slot:<slot>` | a button slot of the L1 macro layer |
| `macro:<id>` | a macro (cmd_grave, user:<name> ...) |
| `combo:<p>/<trigger>` | a combo (seq: / hold: / double: / chord: / tap:) |
| `wheel:<name>` | a wheel's settings |
| `wheel:<name>/item:<slot>` | a wheel's droplet |
| `gesture:<trigger>` | a system gesture (input.gestures) |
| `block:<name>` | a top-level block |
| `setting:<path>` | any field by its path (light.brightness, or light/apps/com.x when a name has dots) |
| `asset:<path>` | a file in assets/ (read only) |

## Operations

| op | Fields | Example |
| --- | --- | --- |
| `set` | ref, field?, value | `{"op":"set","ref":"setting:light.brightness","value":0.4}` |
| `unset` | ref, field? | `{"op":"unset","ref":"profile:default/slot:cross"}` |
| `add` | collection, id, value | `{"op":"add","collection":"macro","id":"user:copy","value":{"keyCodes":[55,8]}}` |
| `remove` | ref | `{"op":"remove","ref":"macro:user:copy"}` |
| `rename` | ref, newId | `{"op":"rename","ref":"macro:user:copy","newId":"user:copy2"}` |

`add` collections: `profile`, `macro`, `wheel`, `gesture`, `combo:<profile>`, `wheel:<name>`

## Blocks only a person may change

Any write that touches these is refused with `HUMAN_ONLY`; ask the user to change it in the settings page: `agent`

## Rules

Safety rules (a plan that breaks one is refused): `safety.lockout`, `safety.reachable`, `safety.assets`

Warning rules (reported, not refused): `warning.wheelEmpty`, `warning.macroUnused`, `warning.shadowed`, `warning.assetChanged`, `warning.keysCollide`

## Blocks and their settings

### `agent` (person only)

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `agent.tier` | 默认档位 | choice |  |  | {"label":"直接做","value":"direct"}, {"label":"要确认","value":"confirm"}, {"label":"交给人选","value":"guide"} |
| `agent.apps` | 按应用覆盖 | agentApps |  |  |  |
| `agent.domains` | 按网站覆盖 | agentDomains |  |  |  |
| `agent.speech` | 交给人选时朗读理由 | boolean |  |  |  |
| `agent.stillnessGuard` | 手柄动态检测 | boolean |  |  |  |

### `appearance`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `appearance.shell` | 外壳颜色 | color |  |  |  |
| `appearance.follow` | 跟随手柄 | boolean |  |  |  |
| `appearance.web` | 直达点击的颜色 | color |  |  |  |
| `appearance.language` | 语言 | choice |  |  | {"label":"跟随系统","value":"system"}, {"label":"中文","value":"zh-Hans"}, {"label":"English","value":"en"} |

### `dictation`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `dictation.autoSend` | 语音输入后自动发送 | boolean |  |  |  |
| `dictation.sendDelayMs` | 自动发送延迟（毫秒） | number | 0 | 5000 |  |
| `dictation.hapticDelayMs` | 音圈提示延迟（毫秒） | number | 0 | 2000 |  |
| `dictation.micLock` | 锁定麦克风 | boolean |  |  |  |
| `dictation.micNotice` | 没用手柄麦克风时提醒 | boolean |  |  |  |
| `dictation.memoFeedback` | 随手记可当反馈 | boolean |  |  |  |
| `dictation.memoLocale` | 转写语言 | choice |  |  | {"label":"中文","value":"zh_CN"}, {"label":"英文","value":"en_US"}, {"label":"日文","value":"ja_JP"}, {"label":"粤语","value":"yue_CN"} |

### `filter`

No setting rows.

### `handBackRules`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `handBackRules.steam` | 由 Steam 启动的 App | boolean |  |  |  |
| `handBackRules.gameCategory` | App Store 分类为游戏 | boolean |  |  |  |
| `handBackRules.steamPath` | Steam 目录内的 App | boolean |  |  |  |

### `haptics`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `haptics.enabled` | 音圈反馈 | boolean |  |  |  |
| `haptics.feel` | 手感 | choice |  |  | {"label":"wood","value":"wood"}, {"label":"glass","value":"glass"}, {"label":"metal","value":"metal"}, {"label":"rubber","value":"rubber"}, {"label":"stone","value":"stone"}, {"label":"soft","value":"soft"}, {"label":"motor","value":"motor"} |
| `haptics.strength` | 力度 | number | 0.1 | 1.5 |  |
| `haptics.rumbleStrength` | 音圈总强度 | number | 0 | 255 |  |
| `haptics.voicing.lowHz` | 强马达载波（Hz） | number | 20 | 1000 |  |
| `haptics.voicing.highHz` | 弱马达载波（Hz） | number | 20 | 1000 |  |
| `haptics.voicing.attackMS` | 马达起音（毫秒） | number | 0 | 50 |  |
| `haptics.voicing.releaseMS` | 马达释放（毫秒） | number | 0 | 200 |  |
| `haptics.materials` | 材质 | hidden |  |  |  |
| `haptics.cues` | 提示库 | hidden |  |  |  |
| `haptics.events` | 事件表 | hidden |  |  |  |
| `haptics.bindings` | 各功能的音圈手感 | hidden |  |  |  |
| `haptics.appBindings` | 各 App 功能的手感 | hidden |  |  |  |

### `input`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `input.desktopAtLaunch` | 启动时解锁手柄 | boolean |  |  |  |
| `input.edgePush.distance` | 推过边缘的距离（点） | number | 50 | 2000 |  |
| `input.edgePush.duration` | 推住的时间（秒） | number | 0.05 | 2 |  |
| `input.edgePush.pause` | 切换后的停顿（秒） | number | 0 | 2 |  |
| `input.gestures` | 系统手势 | gestures |  |  |  |

### `light`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `light.enabled` | 灯条 | boolean |  |  |  |
| `light.hid` | 直接写灯条 | boolean |  |  |  |
| `light.breathe` | 待机呼吸 | boolean |  |  |  |
| `light.reactive` | 说话时随音量变化 | boolean |  |  |  |
| `light.brightness` | 总亮度 | number | 0.05 | 1 |  |
| `light.followTheme` | 跟着主题 | boolean |  |  |  |
| `light.playerLEDs` | 玩家灯 | boolean |  |  |  |
| `light.micLED` | 麦克风灯 | choice |  |  | {"label":"不亮","value":"off"}, {"label":"常亮","value":"on"}, {"label":"闪烁","value":"pulse"} |
| `light.lowBatteryPercent` | 低电量阈值（%） | number | 1 | 99 |  |
| `light.meter.gateDB` | 起亮音量（dB） | number | 0 | 40 |  |
| `light.meter.rangeDB` | 起亮至最亮（dB） | number | 3 | 60 |  |
| `light.meter.floorDB` | 固定范围下限（dBFS） | number | -100 | 0 |  |
| `light.meter.ceilDB` | 固定范围上限（dBFS） | number | -100 | 0 |  |
| `light.agent.done` | 外部脚本「完成」的灯光 | choice |  |  | {"label":"手柄已锁","value":"off"}, {"label":"说话（随音量）","value":"listening-voice"}, {"label":"进出 L1 组合层","value":"macro-hint"}, {"label":"外部脚本：出错","value":"agent-error"}, {"label":"外部脚本：等待批准","value":"agent-approval"}, {"label":"外部脚本：完成","value":"agent-done"}, {"label":"语音输入 / 随手记","value":"listening"}, {"label":"电量低","value":"low-battery"}, {"label":"多机切换中","value":"forwarding"}, {"label":"摇杆已锁定","value":"sticks-locked"}, {"label":"正常","value":"normal"} |
| `light.agent.approval` | 外部脚本「等待批准」的灯光 | choice |  |  | {"label":"手柄已锁","value":"off"}, {"label":"说话（随音量）","value":"listening-voice"}, {"label":"进出 L1 组合层","value":"macro-hint"}, {"label":"外部脚本：出错","value":"agent-error"}, {"label":"外部脚本：等待批准","value":"agent-approval"}, {"label":"外部脚本：完成","value":"agent-done"}, {"label":"语音输入 / 随手记","value":"listening"}, {"label":"电量低","value":"low-battery"}, {"label":"多机切换中","value":"forwarding"}, {"label":"摇杆已锁定","value":"sticks-locked"}, {"label":"正常","value":"normal"} |
| `light.agent.error` | 外部脚本「出错」的灯光 | choice |  |  | {"label":"手柄已锁","value":"off"}, {"label":"说话（随音量）","value":"listening-voice"}, {"label":"进出 L1 组合层","value":"macro-hint"}, {"label":"外部脚本：出错","value":"agent-error"}, {"label":"外部脚本：等待批准","value":"agent-approval"}, {"label":"外部脚本：完成","value":"agent-done"}, {"label":"语音输入 / 随手记","value":"listening"}, {"label":"电量低","value":"low-battery"}, {"label":"多机切换中","value":"forwarding"}, {"label":"摇杆已锁定","value":"sticks-locked"}, {"label":"正常","value":"normal"} |
| `light.priority` | 状态优先级 | lightPriority |  |  |  |
| `light.states` | 各状态的灯光 | lightStates |  |  |  |
| `light.apps` | 各 App 的正常颜色 | lightApps |  |  |  |

### `reminders`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `reminders.gapSeconds` | 两条提醒的间隔（秒） | number | 0 | 60 |  |
| `reminders.leadSeconds` | 提示至语音间隔（秒） | number | 0 | 2 |  |
| `reminders.items` | 提醒项 | reminderList |  |  |  |

### `theme`

No setting rows.

### `triggerEffects`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `triggerEffects.library` | 扳机效果库 | triggerLibrary |  |  |  |
| `triggerEffects.apps` | 各 App 的平时效果 | triggerApps |  |  |  |
| `triggerEffects.global` | 全局平时效果 | hidden |  |  |  |

### `triggerUses`

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `triggerUses.safety-wall-left` | 保险墙（L2） | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.safety-wall-right` | 保险墙（R2） | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.press-confirm` | 回车确认 | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.recording` | 录音中 | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.pad-section` | 界面模式换小分页 | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.pad-drawer` | 界面模式拉开列表 | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.wheel-approach` | 装备栏打开前 | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.macro-layer` | L1 组合层 | choice |  |  | {"label":"关","value":"off"}, {"label":"confirm-wall","value":"confirm-wall"}, {"label":"damped-wall","value":"damped-wall"}, {"label":"light-feedback","value":"light-feedback"}, {"label":"recording-pulse","value":"recording-pulse"}, {"label":"pad-section-step","value":"pad-section-step"}, {"label":"pad-drawer-pull","value":"pad-drawer-pull"}, {"label":"audition-soft-resistance","value":"audition-soft-resistance"}, {"label":"audition-medium-resistance","value":"audition-medium-resistance"}, {"label":"audition-heavy-resistance","value":"audition-heavy-resistance"}, {"label":"audition-early-wall","value":"audition-early-wall"}, {"label":"audition-middle-wall","value":"audition-middle-wall"}, {"label":"audition-late-wall","value":"audition-late-wall"}, {"label":"audition-rising-ramp","value":"audition-rising-ramp"}, {"label":"audition-falling-ramp","value":"audition-falling-ramp"}, {"label":"audition-slow-vibration","value":"audition-slow-vibration"}, {"label":"audition-vibration-15hz","value":"audition-vibration-15hz"}, {"label":"audition-vibration-30hz","value":"audition-vibration-30hz"}, {"label":"audition-spring","value":"audition-spring"}, {"label":"audition-detent","value":"audition-detent"}, {"label":"audition-bow","value":"audition-bow"}, {"label":"audition-galloping-heartbeat","value":"audition-galloping-heartbeat"}, {"label":"audition-galloping-wide","value":"audition-galloping-wide"}, {"label":"audition-galloping","value":"audition-galloping"}, {"label":"audition-machine-slow","value":"audition-machine-slow"}, {"label":"audition-machine","value":"audition-machine"} |
| `triggerUses.safety-wall` | 保险墙（旧格式） | legacy |  |  |  |

### `wheels`

No setting rows.

## Parameters

| Path | Label | Kind | Min | Max | Options |
| --- | --- | --- | --- | --- | --- |
| `parameters.agentStepDelay` | 自动执行反应窗 | number | 0.25 | 2 |  |
| `parameters.comboDoubleWindow` | 组合键双击间隔（秒） | number | 0.1 | 0.6 |  |
| `parameters.comboHoldTime` | 组合键长按时间（秒） | number | 0.2 | 1.5 |  |
| `parameters.comboWindow` | 组合键判定时间（秒） | number | 0.03 | 0.4 |  |
| `parameters.cursorAxisDeadzone` | 光标轴向死区 | number | 0 | 0.5 |  |
| `parameters.cursorCurve` | 光标曲线指数 | number | 1 | 3 |  |
| `parameters.cursorDeadzone` | 光标摇杆死区 | number | 0 | 0.9 |  |
| `parameters.cursorOuterDeadzone` | 光标外圈死区 | number | 0 | 0.5 |  |
| `parameters.cursorSpeed` | 光标速度 | number | 1 | 10000 |  |
| `parameters.fastIncrease` | R2 加速增量 | number | 0 | 5 |  |
| `parameters.idleSleepMinutes` | 闲置自动锁定 | number | 0 | 60 | 0, 5, 10, 15, 30, 60 |
| `parameters.l1HoldTime` | L1 组合层长按（秒） | number | 0.1 | 1 |  |
| `parameters.optionsHoldThreshold` | Options 键长按（秒） | number | 0.2 | 1.5 |  |
| `parameters.padShoulderHold` | 界面肩键长按（秒） | number | 0.1 | 1 |  |
| `parameters.pressThreshold` | 扳机「按下」阈值 | number | 0.2 | 0.8 |  |
| `parameters.r1HoldTime` | R1 切换 App（秒） | number | 0.1 | 1 |  |
| `parameters.reminderVolume` | 提醒音量 | number | 0 | 100 |  |
| `parameters.repeatDelay` | 重复等待（秒） | number | 0.1 | 2 |  |
| `parameters.repeatInterval` | 重复间隔（秒） | number | 0.02 | 1 |  |
| `parameters.safeThreshold` | 保险扳机阈值 | number | 0.7 | 0.98 |  |
| `parameters.scrollAxisDeadzone` | 滚动轴向死区 | number | 0 | 0.5 |  |
| `parameters.scrollCurve` | 滚动曲线指数 | number | 1 | 3 |  |
| `parameters.scrollDeadzone` | 滚动摇杆死区 | number | 0 | 0.9 |  |
| `parameters.scrollOuterDeadzone` | 滚动外圈死区 | number | 0 | 0.5 |  |
| `parameters.scrollSpeed` | 滚动速度 | number | 1 | 10000 |  |
| `parameters.slowReduction` | L2 减速比例 | number | 0 | 0.95 |  |
| `parameters.standReminderMinutes` | 起身提醒 | number | 0 | 120 | 0, 30, 45, 60, 90, 120 |
| `parameters.stickClickTime` | R3 / L3 短按（秒） | number | 0.1 | 1 |  |
| `parameters.stickEdge` | 摇杆手势推到底阈值 | number | 0.6 | 0.98 |  |
| `parameters.touchpadAcceleration` | 触控板加速度 | number | 0 | 3 |  |
| `parameters.touchpadDeadzone` | 触控板死区 | number | 0 | 20 |  |
| `parameters.touchpadHoldThreshold` | 触控板长按时间（秒） | number | 0.15 | 1.5 |  |
| `parameters.touchpadMaxGap` | 触控板帧间上限（秒） | number | 0.03 | 0.5 |  |
| `parameters.touchpadSensitivity` | 触控板灵敏度 | number | 0.01 | 5 |  |
| `parameters.waterReminderMinutes` | 喝水提醒 | number | 0 | 120 | 0, 30, 45, 60, 90, 120 |
| `parameters.webChordWindow` | L1+R1 同按（秒） | number | 0.03 | 0.3 |  |
| `parameters.webPadInterval` | 网页十字键重复（秒） | number | 0.03 | 1 |  |
| `parameters.webRepeatDelay` | 网页重复延迟（秒） | number | 0.1 | 1.5 |  |
| `parameters.webStickInterval` | 网页摇杆重复（秒） | number | 0.03 | 1 |  |
| `parameters.webTapTime` | 网页 L1 单击（秒） | number | 0.1 | 0.6 |  |
| `parameters.workdayEnd` | 下班时间 | number | 900 | 1380 | 900, 930, 960, 990, 1020, 1050, 1080, 1110, 1140, 1170, 1200, 1230, 1260, 1290, 1320, 1350, 1380 |
| `parameters.workdayStart` | 开工时间 | number | 360 | 720 | 360, 390, 420, 450, 480, 510, 540, 570, 600, 630, 660, 690, 720 |
| `parameters.zoomDeadzone` | 缩放死区 | number | 0.13 | 0.95 |  |
| `parameters.zoomInterval` | 缩放间隔（秒） | number | 0.05 | 2 |  |
| `parameters.cursorStick` | 摇杆移动光标 | boolean |  |  |  |
| `parameters.invertScroll` | 反转滚动 | boolean |  |  |  |
| `parameters.lockScreenOnLock` | 锁定时同时锁屏 | boolean |  |  |  |
| `parameters.scrollStick` | 摇杆滚动 | boolean |  |  |  |
| `parameters.swapConfirm` | 叉键返回、圆键确认 | boolean |  |  |  |
| `parameters.swapSticks` | 左右摇杆互换 | boolean |  |  |  |

## Actions

| Id | Label |
| --- | --- |
| `none` | 停用 |
| `mouse_left` | 鼠标左键 |
| `mouse_right` | 鼠标右键 |
| `mouse_middle` | 鼠标中键 |
| `return` | 回车 |
| `shift_return` | 换行（Shift+回车） |
| `backspace` | 退格 |
| `cmd_grave` | 切换窗口 |
| `cmd_tab` | 切换 App |
| `tab` | Tab |
| `shift_tab` | Shift+Tab |
| `escape` | Escape |
| `space` | 空格 |
| `arrow_up` | 方向↑ |
| `arrow_down` | 方向↓ |
| `arrow_left` | 方向← |
| `arrow_right` | 方向→ |
| `paste` | 粘贴 |
| `copy` | 复制 |
| `cut` | 剪切 |
| `undo` | 撤销 |
| `selectAll` | 全选 |
| `redo` | 重做 |
| `save` | 保存 |
| `interrupt` | 中断 |
| `zoomIn` | 放大 |
| `zoomOut` | 缩小 |
| `reset` | 重置缩放 |
| `slash` | 输入斜杠文本 |
| `at` | 输入 @ 文本 |
| `dictation` | 语音输入（按住） |
| `dictation_toggle` | 语音输入（切换） |
| `handoff` | 多机切换 |
| `memo_record` | 随手记（开始 / 结束） |
| `keyboard_toggle` | 虚拟键盘（打开 / 收起） |
| `aida_toggle` | AIDA（叫出 / 收起） |
| `computers` | 选一台电脑 |
| `media_play` | 播放 / 暂停 |
| `media_next` | 下一曲 |
| `media_prev` | 上一曲 |
| `volume_up` | 音量加 |
| `volume_down` | 音量减 |
| `volume_mute` | 静音 |
| `screenshot_full` | 截取全屏 |
| `screenshot_area` | 截取区域 |
| `pad_up` | 界面↑ |
| `pad_down` | 界面↓ |
| `pad_left` | 界面← |
| `pad_right` | 界面→ |
| `pad_confirm` | 确认 |
| `pad_back` | 返回 |
| `pad_primary` | 主操作 |
| `pad_options` | 更多 |
| `pad_prevTab` | 上一个页签 |
| `pad_nextTab` | 下一个页签 |
| `pad_prevSection` | 上一个小分页 |
| `pad_nextSection` | 下一个小分页 |
| `pad_home` | 首页 |
| `pad_move` | 移动焦点 |
| `pad_scroll` | 滚动界面 |

## Base slots

| Slot | Label | Allowed actions |
| --- | --- | --- |
| `cross` | 叉键 |  |
| `circle` | 圆键 |  |
| `square` | 方键 |  |
| `triangle` | 三角键 |  |
| `create` | Create |  |
| `options` | Options 键短按 |  |
| `optionsHold` | Options 键长按 |  |
| `l1` | L1 |  |
| `r1` | R1 |  |
| `l2` | L2 |  |
| `r2` | R2 |  |
| `l3` | L3 |  |
| `r3` | R3 按下 |  |
| `home` | PS |  |
| `touchpad` | 触控板短按 |  |
| `touchpadHold` | 触控板长按 |  |
| `up` | 十字键↑ |  |
| `down` | 十字键↓ |  |
| `left` | 十字键← |  |
| `right` | 十字键→ |  |

## Macro slots (L1 layer)

| Slot | Label | Allowed actions |
| --- | --- | --- |
| `cross` | 叉键 |  |
| `circle` | 圆键 |  |
| `square` | 方键 |  |
| `triangle` | 三角键 |  |
| `create` | Create |  |
| `options` | Options 键短按 |  |
| `l3` | L3 |  |
| `up` | 十字键↑ |  |
| `down` | 十字键↓ |  |
| `left` | 十字键← |  |
| `right` | 十字键→ |  |
| `r1` | R1 |  |
| `r2` | R2 |  |
| `r3` | R3 按下 |  |
| `rightStickUp` | 右摇杆↑ |  |
| `rightStickDown` | 右摇杆↓ |  |

## System gestures

| Entry |
| --- |
| `{"action":"system_desktop","default":"seq:r3>r2Full","description":"锁住或解锁手柄。至少留一个手势。","label":"手柄锁","required":true}` |
| `{"action":"system_sticks","default":"seq:l3>l2Full","description":"锁定摇杆光标与滚动。至少留一个。","label":"摇杆锁","required":true}` |
| `{"action":"system_returnArm","armKeys":["up","down","left","right","cross","circle","square","triangle"],"default":"seq:l1>down","description":"按住 L1 按它，R2 扣到底发回车。","label":"回车保险"}` |
| `{"action":"system_showApp","default":"hold:home@0.6","description":"调出 DS Control；在前台则缩小。","label":"显示 / 收起 DS Control"}` |
| `{"action":"system_webHints","default":"double:l1","description":"在任何 App 里标出能按的地方。","label":"直达点击"}` |
| `{"action":"system_wheel:main","default":"chord:l2Full+r2Full","description":"按住一组打开，松手执行所选水滴。","label":"打开装备栏"}` |

