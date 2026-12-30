// ds-pad — DualSense 办公控制:按住说话(豆包)+ 鼠标 / 滚动 / 回车 / 切窗口 / 方向键
//
// 触控板长按:语音输入宏已绑定时按下并保持用户选择的物理键，松开时释放；未绑定时不发送。其他语音键保留原双击并按住的方式。
//
// 用法:直接 `swift run ds-pad` 即可,默认配置就是日常配置:
//   触摸板点按=Space / 长按语音宏需先由用户绑定物理键 · 待机呼吸灯 · 听写时灯条随人声 · HID 直驱马达震动 · HID 直写灯条 · 桌面控制开启
//
// 可选参数(都不是必须的):
//   --button r1            语音触发键,可选 l1 r1 l2 r2 touchpad cross circle square triangle options menu
//   --touchpad-hold-threshold 0.3  触摸板长按阈值(秒)，0.15–1.5
//   --gap-ms 80            其他语音键双击的间隔(毫秒)；触控板长按不使用双击序列
//   --dry-run              只打印,不发送按键(先确认按键映射)
//   --auto-send            听写结束后自动按 Return 发送(--send-delay-ms 900 调等待时间)
//   --no-desktop           只保留语音,关闭鼠标/键盘/窗口控制
//   --agent-status-dir /绝对私有目录  监听status.json的完成/等待批准/错误通知
//   --touchpad-sensitivity 0.35 --touchpad-deadzone 1 --touchpad-acceleration 0  USB单指微调
//
//   灯条:
//   --no-light             关闭灯条反馈
//   --no-breathe           待机时不呼吸(仍会定时保活,抵消 USB 充电橙灯)
//   --idle-color purple    保留参数；固定保险状态色优先
//   --no-reactive          听写时灯条不跟随人声,改用固定节奏呼吸
//   --no-hid-light         不用 HID 直写灯条,只走 GameController
//
//   麦克风(灯条随人声):
//   --list-mics            列出可用麦克风
//   --mic "Wireless"       指定麦克风(名称包含即可;DualSense 麦克风仅 USB 可用)
//   --show-level           听写时在终端显示声音条,配合下面两项校准
//   --mic-gate 8 --mic-range 20      自动底噪模式:高于底噪 8 dB 开始亮,再高 20 dB 最亮
//   --mic-floor -58 --mic-ceil -26   手动绝对范围(dBFS),会关闭自动底噪
//
//   震动:
//   --no-haptics           关闭震动反馈
//   --haptic-backend gc    改用 CoreHaptics(走音频通道,会被豆包/麦克风截断;默认 hid 直驱马达)
//   --rumble-strength 200  hid 马达强度 0-255(默认 255)
//   --haptic-style a       gc 后端的震动样式 a–e(默认 c);--haptic-delay-ms 200 调延迟
//   --test-haptics         依次播放 5 套 CoreHaptics 样式(a–e)和 HID 马达(h)对比
//   --debug-haptics        每次马达开关都打印一行
//
//   扳机:
//   --safe-trigger damped  保险扳机用"阻尼+段落"实验效果(默认 wall 二段墙,已验证)
//
// 需要权限:系统设置 → 隐私与安全性 → 辅助功能,给运行本程序的终端打开(用于合成按键)。

import AppKit
import ApplicationServices
import Foundation
import GameController
import IOKit
import IOKit.hid
import PlatformHost

setvbuf(stdout, nil, _IOLBF, 0)
MainActor.assumeIsolated { XboxIntegration.diagnosticsIfRequested() }
let checkXboxLaunch:Bool = AppPolicy.localBuild && Configuration.launchArguments.contains("--show-xbox")
DualSenseHID.wire()
let appMode:AppMode?=AppMode.bootstrap()
// TASTE-902: Input Monitoring at launch; given later, only a new process can read the controller.
AppSystemAccess.inputMonitoringAtLaunch=CGPreflightListenEventAccess()
AppSystemAccess.trustedAtLaunch=AXIsProcessTrusted()

// MARK: - 参数
// Every global here says its type: the other files read some of them, and one the compiler has to work out through
// them does not compile, which only a Mac would tell (OneAppTests).

let args: [String] = Configuration.launchArguments
do {_ = try HIDStats.Options.parse(args)}
catch {
    FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8));exit(64)
}
if args.contains("--trigger-audition") {
    exit(TriggerAuditionCLI.run(arguments:args))
}
var usageOptions: UsageOptions
do { usageOptions = try UsageOptions.parse(args) }
catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n" + UsageOptions.helpText + "\n").utf8))
    exit(64)
}
if usageOptions.help { print(UsageOptions.helpText); exit(0) }
if let path=appMode?.defaultUsage {usageOptions.url=path}
if usageOptions.report {
    let result = UsageReport.read(url: usageOptions.url, shortMS: usageOptions.shortMS, lowCount: usageOptions.lowCount)
    print(result.text)
    exit(result.exitCode)
}
let configurationResolution:Configuration.Resolution=Configuration.startup
// CFG-CORE: what is in effect — the configuration with this launch's command-line overrides (never written back).
Configuration.live=configurationResolution.configuration.applyingLaunch(Configuration.launchArguments)
// The App says them when it opens its settings.
if appMode == nil {for message in configurationResolution.diagnostics {FileHandle.standardError.write(Data((message+"\n").utf8))}}
if configurationResolution.diagnostics.isEmpty,let path=configurationResolution.path {print("配置：\(path)（重启生效）")}
func value(of flag: String) -> String? {
    if let i = args.firstIndex(of: flag), i + 1 < args.count { return args[i + 1] }
    return nil
}
let options: LaunchOptions = LaunchOptions(arguments: args, app: appMode != nil)
let buttonName: String = options.voiceButton
let dryRun: Bool = args.contains("--dry-run")
let xboxPanel: XboxIntegration? = MainActor.assumeIsolated {
    XboxIntegration(disabled: appMode == nil || dryRun || args.contains("--no-desktop"))
}
// CFG-CORE: these settings are in the configuration (`dictation`, `light`, `haptics`); the flags above override them for
// one launch (`Configuration.launchFlags`). Read where used, so a changed configuration applies at once.
var useHaptics: Bool { Configuration.live.haptics.enabled }
var useLight: Bool { Configuration.live.light.enabled }
var agentStatus: AgentStatusRuntime?
var agentStatusDirectory: String?
do { agentStatusDirectory = try AgentStatusInput.directory(arguments: args) }
catch { print("Agent通道未启用：\(error)") }

func say(_ s: String) { print(s) }

// MARK: - 语音快捷键合成

let source: CGEventSource? = CGEventSource(stateID: .hidSystemState)
// Voice-only mode also uses the shared Return sender without Desktop.install.
Desktop.dryRun=dryRun
Desktop.coordinator.keyboard.dryRun=dryRun
if AppPolicy.localBuild { MicrophoneLock.shared.localInputOnly = true }
let appSettings:AppSettings? = appMode.map { _ in
    // CFG-CORE: the UserDefaults settings move into the configuration and local.json, once.
    return AppSettings.open(configurationResolution,arguments:args,writer:ConfigurationStore.appBuild,local:.shared,secrets:UserDefaults.standard,move:.here({path,transaction in
        let migration=SettingsMigration.run(configurationResolution.configuration,defaults:.standard,local:LocalStore.shared,
                                            fileSound:configurationResolution.diagnostics.isEmpty) {
            try ConfigurationStore.commitAtLaunch($0,over:configurationResolution.configuration,path:path,actor:.import,transaction:transaction)
        }
        if !migration.moved.isEmpty { say(L10n.t("app.main.migration.moved.status", ["separator": migration.moved.joined(separator:L10n.t("app.list.itemSeparator.name"))])) }
        if !migration.skipped.isEmpty { say(L10n.t("app.main.migration.skipped.status", ["separator": migration.skipped.joined(separator:L10n.t("app.list.itemSeparator.name"))])) }
        return migration.configuration
    }),say:{say($0)})
}
enum VoiceOutputError:Error {case construction}
// R12: the dictation key is configurable (macros.dictation, Fn by default), from the front app's layer.
let postVoiceKey:(Configuration.KeyPlan,Bool) throws -> Void={plan,down in
    if dryRun {
        let code=plan.onMac?.code ?? 0
        let key=code == Desktop.VoiceKeyOutput.functionCode ? "Fn":L10n.t("app.main.voiceKey.code.name", ["code": code])
        say(L10n.t("app.main.dryRun.key.status", ["key": key, "down": down ? L10n.t("app.main.dryRun.down.name") : L10n.t("app.main.dryRun.up.name")]))
        return
    }
    guard let event=Desktop.VoiceKeyOutput.event(plan:plan,pressed:down,source:source) else {throw VoiceOutputError.construction}
    try Desktop.submit(event)
    if connection.xboxActive { XboxOutputObservation.voice(down) }
}
let voiceKeyOutput:Desktop.VoiceKeyOutput=Desktop.VoiceKeyOutput(plan:{Desktop.session.configuration.macros["dictation"]},post:postVoiceKey)
let toggleKeyOutput:Desktop.VoiceKeyOutput=Desktop.VoiceKeyOutput(plan:{Desktop.session.configuration.macros["dictation_toggle"]},post:postVoiceKey)
// ONE-APP: what this Mac hands to the application. Speaking, the connection, the light, the coils and the handoff are put
// together in DSApp (PadSession), once for both systems.
let audioHelper: Part<AudioHelperParts> = appMode == nil || AppPolicy.localBuild ? .absent(because:"the command line and local build leave system audio untouched") : .here(.init(
    presence:{AudioHelper.shared.setPresence($0)},quietRadio:{AudioHelper.shared.quietRadio($0)},start:{ lease in
        AudioHelper.shared.log={ say("🎙 \($0)") }
        AudioHelper.shared.onLease={ lease($0,$1) }
        // BT-REPAIR: the Bluetooth audio component failed its self-check, or a repair worked.
        AudioHelper.shared.onBroken={ HapticEvents.shared.emit("audio-helper-broken") }
        AudioHelper.shared.onRepaired={ HapticEvents.shared.emit("audio-helper-repaired") }
        AudioHelper.shared.held = !AppSystemAccess().firstRunSeen() && appSettings?.store.current.appearance.language == "system"
        AudioHelper.shared.start()
    }))
VoiceLevel.shared.onError = { say("🎙 \($0)") }
VoiceLevel.shared.micNameHint = value(of: "--mic")
let appParts:AppParts=AppParts(controller:DualSenseHID.parts,voice:.init(
    hold:{try voiceKeyOutput.send($0)},holdable:{Desktop.session.configuration.macros["dictation"]?.mode == .hold},toggle:{try toggleKeyOutput.send($0)},
    meter:.init(start:{VoiceLevel.shared.start()},stop:{VoiceLevel.shared.stop()},
                level:{VoiceLevel.shared.running ? VoiceLevel.shared.level:nil},configure:{VoiceLevel.shared.apply($0)}),
    tail:{0},   // the plug-in's 40 ms and a network are within the key's own release delay
    bluetooth:appMode != nil && !AppPolicy.localBuild ? .helper(AudioHelper.shared):.none,usbMicrophone:{try HandoffMicrophone.open($0)},helper:audioHelper))
let pad:PadSession=PadSession(parts:appParts,options:options,configuration:Configuration.startup.configuration,say:say)
let connection:ConnectionRuntime=pad.connection,feedback:DesktopFeedback=pad.feedback

func releaseAndExit() {
    MainActor.assumeIsolated { xboxPanel?.finish() }
    if let appRun {
        // While the controller can still be written to: it takes its light off again.
        agentStatus?.stop()
        appRun.stop {exit(0)};return
    }
    pad.lifecycle.shutdown(release: {
        agentStatus?.stop()
        connection.stop()
    }, drain: { UsageRuntime.finish { exit(0) } })
}

// MARK: - 按键映射

guard PadFrame.voiceButtons[buttonName] != nil else {
    say(L10n.t("app.main.buttonUnknown.error", ["buttonName": buttonName]))
    exit(1)
}

// MARK: - 启动

// On Sony controllers, DS Control owns every control, so macOS's own controller shortcuts are switched
// off for all of them (PS: Launchpad / Game Overlay; Create: screenshot or screen recording; hardware 2026-11-19:
// microphone frames read as button state double-pressed Create and asked to record the screen). macOS still sees the
// input, so its idle timer keeps working (V6a). Input itself comes from HID.
GCController.shouldMonitorBackgroundEvents = true
func optOutOfSystemGesture(_ controller: GCController) {
    // The Xbox panel gives the device back to games, including system gestures.
    guard !(controller.extendedGamepad is GCXboxGamepad), controller.productCategory != GCProductCategoryXboxOne else { return }
    for element in controller.physicalInputProfile.allElements { element.preferredSystemGestureState = .disabled }
    controller.extendedGamepad?.buttonHome?.preferredSystemGestureState = .disabled
    controller.extendedGamepad?.buttonOptions?.preferredSystemGestureState = .disabled
    controller.extendedGamepad?.buttonMenu.preferredSystemGestureState = .disabled
}
NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { note in
    (note.object as? GCController).map(optOutOfSystemGesture)
}
GCController.controllers().forEach(optOutOfSystemGesture)

if !dryRun {
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    if !AXIsProcessTrustedWithOptions(opts) {
        if appMode != nil {say(L10n.t("app.main.accessibility.app.status"))}
        else {say(L10n.t("app.main.accessibility.terminal.status"))}
    }
}

if args.contains("--list-mics") {
    for d in VoiceLevel.inputDevices() { say(L10n.t("app.main.microphone.status", ["name": d.name])) }
    exit(0)
}

say(L10n.t("app.main.started.status", ["gapMs": options.gap, "dryRun": dryRun ? "(dry-run)" : ""]))

if appMode != nil && !AppPolicy.localBuild { LocalNetworkAccess.shared.start() }

if let directory = agentStatusDirectory {
    let runtime = AgentStatusRuntime(connection: connection, voice: pad.voice, coordinator: Desktop.coordinator,
        useLight: useLight, useHaptics: useHaptics,
        lightBusy: { feedback.hasHint },
        selfTesting: { feedback.testing }, render: { _ in feedback.show() }, notice: say)
    agentStatus = runtime
    feedback.notice = { runtime.kind }
    do { try runtime.start(directory: directory) }
    catch { say(L10n.t("app.main.agentChannel.error", ["error": error])); agentStatus = nil }
}

signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
let sigint: any DispatchSourceSignal = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler { releaseAndExit() }
sigint.resume()
let sigterm: any DispatchSourceSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { releaseAndExit() }
sigterm.resume()

let app: NSApplication = NSApplication.shared
// 光标/滚动由定时器推动：无可见窗口时 macOS 会启用 App Nap 降低定时器精度，表现为用一两分钟后光标卡顿。
// 声明低延迟活动以禁用 App Nap；允许系统空闲睡眠，不阻止休眠。
let responsivenessActivity: any NSObjectProtocol = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: L10n.t("app.main.activity.status"))
app.setActivationPolicy(appMode == nil ? .accessory:.regular)
let appResources:AppResources=AppResources(root:Bundle.main.resourceURL?.appendingPathComponent("ui",isDirectory:true) ?? URL(fileURLWithPath:"/nonexistent-dscontrol-ui"))
// GO-1 × GO-3: the Agent's own gate in `Desktop.submit` is the screen's lock, so a key already on its way while the screen
// locks is not sent (releases always are). Not `SessionAvailability.allowed`: that permit is renewed by the controller's
// input, so it would shut a full-auto Agent out whenever the controller is on another Mac.
Desktop.agentOutputAllowed = { SessionAvailability.shared.sessionOpenNow() }
// The App: what is made, in which order, and what stops first is DSApp's AppRun.
let appRun:AppRun? = {
    guard let settings=appSettings,let mode=appMode else {return nil}
    return AppRun(ProgramParts(
        page:.thisMac(logs:mode.logDirectory),work:.thisMac,pick:.thisMac,
        tools:ToolParts(browsers:.thisMac,microphoneLock:MicrophoneLock.shared,screens:{PlatformHost.screens.all.map(\.frame)}),menu:.thisMac(mode),guide:.thisMac(),update:.thisMac,
        surface:{AppWindowPage(NativeAppWindow(resources:appResources,webKit:AppWindowWebKit()),name:AppPolicy.appName,callbacks:$0)},panels:{
            MacAida.bringPlace(from:.standard,to:.shared,height:MacPageWindows.primaryHeight)
            return PanelParts(launchAida:{MacAida.launch(.live(),$0,$1,$2,$3,$4)},windows:MacPageWindows(resources:appResources),keyboard:.thisMac)
        },watch:{KernelFileSource(path:$0)},record:{mode.output?.record($0)},starting:{SessionAvailability.shared.start()},letGo:{}),
        session:pad,settings:settings,resources:appResources,stores:.app,say:{say($0)})
}()
// Without the App only the controller runs, and the picking.
let agentPicking:AgentPicking? = appRun == nil ? AgentPicking(.thisMac,browsers:.thisMac,session:pad):nil
let appMenu:AppMenu? = MainActor.assumeIsolated { appRun.flatMap {run in appMode.map {mode in
    AppMenu(mode:mode,model:run.menu,cleanup:releaseAndExit,openWindow:{run.page.window.show()},
        uiAvailable:{run.page.window.available},xbox:xboxPanel)
}}}
if let appMenu {app.delegate=appMenu}
if appMenu != nil && !AppPolicy.localBuild {
    AppUpdate.watch(relaunch:{_=AppSystemAccess().relaunch()},quit:{PlatformHost.quit()},log:{say($0)})
}
// The menu bar icon is all that shows, unless a restart asks for the window.
let showWindow:Bool=getenv("DS_CONTROL_SHOW_WINDOW") != nil
unsetenv("DS_CONTROL_SHOW_WINDOW")
if let appRun {
    MainActor.assumeIsolated {
        xboxPanel?.start(openMain: { appRun.page.window.show() }, showXbox: checkXboxLaunch,
                         report: checkXboxLaunch ? appMode?.logDirectory : nil)
        appRun.guide?.onChapters = { MainActor.assumeIsolated { xboxPanel?.showChapters() } }
    }
    appRun.start(usage:usageOptions,budget:.init(dataBytes:1048576),background:!(showWindow || checkXboxLaunch),
                 preferMainWindow:checkXboxLaunch)
} else {
    UsageRuntime.start(options:usageOptions,budget:nil) {
        SessionAvailability.shared.start()
        HIDStats.shared.start()
        connection.start()
    }
}
app.run()
