import { blankReminder } from '../contracts/reminders'

/** ST-09: the demo's reminders, made from the time the preview opened so there is always a next one. Each alarm
 *  rings at fixed times of day (whole days, every day), so its times are just those, in the next 24 hours. */
const demoNow = Date.now()
function demoAt(id: string, name: string, minutesFromNow: number[], more: Partial<ReturnType<typeof blankReminder>> = {}) {
  const base = Math.ceil(demoNow / 300_000) * 300_000
  const slots = [...new Set(minutesFromNow.map(m => base + m * 60_000).filter(at => at <= demoNow + 86_400_000))].sort((a, b) => a - b)
  const at = [...new Set(slots.map(ms => { const d = new Date(ms); return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}` }))].sort()
  return { ...blankReminder([]), id, name, label: name, rule: { at }, days: [1, 2, 3, 4, 5, 6, 7], window: { start: '00:00', end: '24:00' }, ...more,
    next: slots.length ? new Date(slots[0]).toISOString() : null, upcoming: slots.map(ms => ({ at: new Date(ms).toISOString(), allowed: true })) }
}
/** A reminder that comes round every `every` minutes from 09:00 to 22:00: one row in the list, however often it rings. */
function demoEvery(id: string, name: string, every: number, more: Partial<ReturnType<typeof blankReminder>> = {}) {
  const slots: number[] = []
  for (let day = 0; day < 2; day++) for (let m = 540 + every; m < 1320; m += every) {
    const at = new Date(demoNow); at.setHours(0, 0, 0, 0); at.setDate(at.getDate() + day); at.setMinutes(m)
    if (at.getTime() > demoNow && at.getTime() <= demoNow + 86_400_000) slots.push(at.getTime())
  }
  return { ...blankReminder([]), id, name, label: name, rule: { every }, days: [1, 2, 3, 4, 5, 6, 7], window: { start: '09:00', end: '22:00' }, ...more,
    next: slots.length ? new Date(slots[0]).toISOString() : null, upcoming: slots.map(ms => ({ at: new Date(ms).toISOString(), allowed: true })) }
}
import type { LightLook, LightStateDefault } from '../contracts/lights'
import { palette } from '../lights/palette'
import { inCurrentLanguage } from './language'
import type { Catalog, Config, ConfigEnvelope, Snapshot, SystemGesture } from '../contracts'

const plan = (...keyCodes: number[]) => ({ keyCodes })
const base: Config['base'] = {
  cross: 'mouse_left', circle: 'mouse_right', square: 'shift_return', triangle: 'backspace',
  create: 'shift_tab', options: 'tab', optionsHold: 'escape', l1: 'cmd_grave', r1: 'cmd_tab', l3: 'mouse_middle',
  up: 'arrow_up', down: 'arrow_down', left: 'arrow_left', right: 'arrow_right',
  l2: 'none', r2: 'none', r3: 'none', home: 'none', touchpad: 'space', touchpadHold: 'dictation',
}
const macro: Config['macro'] = {
  cross: 'paste', circle: 'cut', square: 'copy', triangle: 'handoff', create: 'selectAll',
  options: 'save', l3: 'none', up: 'interrupt', down: 'none', left: 'undo', right: 'redo',
  r1: 'slash', r2: 'at', r3: 'reset', rightStickUp: 'zoomIn', rightStickDown: 'zoomOut',
}
/** The language lock the page kept last time (in the app it comes from the configuration); 'system' when there is none. */
function storedLanguage(): string {
  try { return globalThis.localStorage?.getItem('ds-control.language') ?? 'system' } catch { return 'system' }
}

export const previewDefaults: Config = {
  schemaVersion: 1, base, macro,
  macros: {
    dictation: { keyCodes: [63], mode: 'hold' }, dictation_toggle: { keyCodes: [63], mode: 'tap' }, cmd_grave: plan(55, 50), paste: plan(55, 9),
    copy: plan(55, 8), cut: plan(55, 7), undo: plan(55, 6),
    selectAll: plan(55, 0), redo: plan(55, 56, 6), save: plan(55, 1),
    interrupt: plan(59, 8), zoomIn: plan(55, 24), zoomOut: plan(55, 27), reset: plan(55, 29),
  },
  parameters: {
    cursorSpeed: 1600, scrollSpeed: 1400, cursorDeadzone: 0.1, scrollDeadzone: 0.12,
    slowReduction: 0.8, fastIncrease: 1.5, zoomDeadzone: 0.35, zoomInterval: 0.2,
    repeatDelay: 0.4, repeatInterval: 0.05, touchpadSensitivity: 0.35, touchpadDeadzone: 1,
    touchpadAcceleration: 0, optionsHoldThreshold: 0.4, touchpadHoldThreshold: 0.3, comboWindow: 0.15, invertScroll: false,
    standReminderMinutes: 30, waterReminderMinutes: 60, workdayStart: 540, workdayEnd: 1020, reminderVolume: 100,
    swapConfirm: false, safeThreshold: 0.92, pressThreshold: 0.5,
    // TASTE-508: the rest of 设置 › 光标与按键.
    swapSticks: false, cursorStick: true, scrollStick: true, l1HoldTime: 0.25, r1HoldTime: 0.25, comboHoldTime: 0.4,
    touchpadMaxGap: 0.1, webTapTime: 0.25, webChordWindow: 0.08,
    agentStepDelay: 0.45,   // TASTE-509
    lockScreenOnLock: true,   // TASTE-511
    idleSleepMinutes: 30,   // SETTINGS-REACH
  },
  // TASTE-507: the blocks 设置 › 手柄 shows (as the native defaults).
  haptics: { enabled: true, feel: 'rubber', strength: 1, rumbleStrength: 255 },
  light: { enabled: true, brightness: 0.6, breathe: true, reactive: true, playerLEDs: true, micLED: 'pulse', lowBatteryPercent: 15 },
  handBackRules: { steam: true, gameCategory: true, steamPath: true },
  // TASTE-703: 设置 › 通用 › 语言. TASTE-905: the preview starts with the lock the page last kept (`ds-control.language`),
  // so a walkthrough can hold a language across reloads instead of always falling back to the system's.
  appearance: { shell: '#ffffff', follow: true, web: '#4b6bfb', language: storedLanguage() },
  // TASTE-510: how hard to push past the shared edge (设置 › 多机切换 › 更多).
  input: { edgePush: { distance: 220, duration: 0.25, pause: 0.3 }, desktopAtLaunch: true },
  // TASTE-511: 设置 › 通用.
  dictation: { autoSend: false, sendDelayMs: 600, hapticDelayMs: 0, micLock: false, micNotice: true, memoFeedback: true, memoLocale: 'zh_CN' },
  slashText: ' /', atText: ' @',
  triggers: { 'seq:l1+l2>left': 'media_prev', 'seq:l1+l2>up': 'volume_up', 'double:touchpad': 'dictation_toggle', 'double:r1': 'memo_record', 'seq:l1+l2>right,left,right,left': 'copy' },
}

const labels: Record<string, string> = {
  none: '停用', mouse_left: '鼠标左键', mouse_right: '鼠标右键', mouse_middle: '鼠标中键',
  return: '回车', shift_return: '换行 Shift+Return', backspace: '退格', cmd_grave: '切换窗口',
  cmd_tab: '切换应用', tab: 'Tab', shift_tab: 'Shift+Tab', escape: 'Escape', space: '空格',
  arrow_up: '方向↑', arrow_down: '方向↓', arrow_left: '方向←', arrow_right: '方向→',
  paste: '粘贴', copy: '复制', cut: '剪切', undo: '撤销', selectAll: '全选', redo: '重做', save: '保存',
  interrupt: '中断', zoomIn: '放大', zoomOut: '缩小', reset: '重置缩放', slash: '输入斜杠文本',
  at: '输入@文本', dictation: '语音输入（按住）', dictation_toggle: '语音输入（切换）', handoff: '切换控制另一台电脑', memo_record: '随手记（开始 / 结束）', aida_toggle: 'AIDA（叫出 / 收起）', keyboard_toggle: '虚拟键盘（打开 / 收起）',
  media_play: '播放/暂停', media_next: '下一首', media_prev: '上一首', volume_up: '音量+', volume_down: '音量−', volume_mute: '静音',
  screenshot_full: '截取全屏', screenshot_area: '截取区域',
}
const baseLabels: Record<string, string> = {
  cross: '✕ 叉键', circle: '○ 圆键', square: '□ 方键', triangle: '△ 三角键', create: 'Create',
  options: 'Options 短按', optionsHold: 'Options 长按', l1: 'L1', r1: 'R1', l2: 'L2', r2: 'R2',
  l3: 'L3', r3: 'R3 按下', home: 'PS', touchpad: '触控板短按', touchpadHold: '触控板长按',
  up: '十字键↑', down: '十字键↓', left: '十字键←', right: '十字键→',
}
const macroLabels: Record<string, string> = { ...baseLabels, rightStickUp: '右摇杆↑', rightStickDown: '右摇杆↓' }
const actions = Object.entries(labels).map(([id, label]) => ({ id, label }))
const keyCodes = [...new Set([...Array.from({ length: 52 }, (_, index) => index), 53,
  ...Array.from({ length: 12 }, (_, index) => 54 + index), 67, 69,
  ...Array.from({ length: 6 }, (_, index) => 71 + index), ...Array.from({ length: 30 }, (_, index) => 78 + index),
  109, 110, 111, ...Array.from({ length: 14 }, (_, index) => 113 + index)])].sort((a, b) => a - b)
const parameter = (path: string, label: string, min: number, max: number): Catalog['parameters'][number] =>
  ({ path, label, kind: 'number', min, max })
/** TASTE-508: the native 系统手势 (Configuration+Input.swift `systemCatalog`), so 设置 › 光标与按键 has them one layer in. */
const previewSystemGestures: SystemGesture[] = [
  { action: 'system_desktop', label: '手柄锁', default: 'seq:r3>r2Full', required: true, description: '锁住或解锁手柄。至少留一个手势。' },
  { action: 'system_sticks', label: '摇杆锁', default: 'seq:l3>l2Full', required: true, description: '锁定摇杆光标与滚动。至少留一个。' },
  { action: 'system_returnArm', label: '回车保险', default: 'seq:l1>down', armKeys: ['up', 'down', 'left', 'right', 'cross'], description: '按住 L1 按它，R2 扣到底发回车。' },
  { action: 'system_showApp', label: '显示 / 收起 DS Control', default: 'hold:home@0.6', description: '调出 DS Control；在前台则缩小。' },
  { action: 'system_webHints', label: '直达点击', default: 'double:l1', description: '在任何 App 里标出能按的地方。' },
  { action: 'system_wheel:main', label: '打开装备栏', default: 'chord:l2Full+r2Full', description: '按住一组打开，松手执行所选水滴。' },
]
export const previewCatalog: Catalog = {
  baseSlots: Object.keys(base).map(id => ({ id, label: baseLabels[id],
    allowedActions: actions.map(action => action.id).filter(action => action !== 'dictation' || id === 'touchpadHold') })),
  macroSlots: Object.keys(macro).map(id => ({ id, label: macroLabels[id],
    allowedActions: actions.map(action => action.id).filter(action => action !== 'dictation') })),
  actions, macroIDs: [...Object.keys(previewDefaults.macros)],
  holdUnsupportedSlots: { base: ['home', 'l1', 'l3', 'options', 'r1', 'r3', 'touchpad'], macro: ['r3'] },
  keyCodes: keyCodes.map(code => ({ code, label: String(code) })),
  parameters: [
    parameter('cursorSpeed', '光标速度', 1, 10000), parameter('scrollSpeed', '滚动速度', 1, 10000),
    parameter('cursorDeadzone', '光标摇杆死区', 0, 0.9), parameter('scrollDeadzone', '滚动摇杆死区', 0, 0.9),
    parameter('slowReduction', 'L2 减速比例', 0, 0.95), parameter('fastIncrease', 'R2 加速增量', 0, 5),
    parameter('zoomDeadzone', '缩放死区', 0.13, 0.95), parameter('zoomInterval', '缩放间隔（秒）', 0.05, 2),
    parameter('repeatDelay', '重复等待（秒）', 0.1, 2), parameter('repeatInterval', '重复间隔（秒）', 0.02, 1),
    parameter('touchpadSensitivity', '触摸板灵敏度', 0.01, 5), parameter('touchpadDeadzone', '触摸板死区', 0, 20),
    parameter('touchpadAcceleration', '触摸板加速度', 0, 3), parameter('optionsHoldThreshold', 'Options 长按时间（秒）', 0.2, 1.5), parameter('comboWindow', '组合键判定窗口（秒）', 0.03, 0.4),
    parameter('touchpadHoldThreshold', '触摸板长按时间（秒）', 0.15, 1.5),
    { path: 'swapSticks', label: '左右摇杆互换', kind: 'boolean', min: null, max: null },
    { path: 'cursorStick', label: '摇杆移动光标', kind: 'boolean', min: null, max: null },
    { path: 'scrollStick', label: '摇杆滚动', kind: 'boolean', min: null, max: null },
    parameter('l1HoldTime', 'L1 长按（秒）', 0.1, 1), parameter('r1HoldTime', 'R1 长按（秒）', 0.1, 1), parameter('comboHoldTime', '组合键长按时间（秒）', 0.2, 1.5),
    parameter('touchpadMaxGap', '触控板帧间上限（秒）', 0.03, 0.5), parameter('webTapTime', '网页 L1 单击（秒）', 0.1, 0.6),
    parameter('webChordWindow', '网页 L1+R1 同按间隔（秒）', 0.03, 0.3), parameter('agentStepDelay', 'Agent 直接档反应窗（秒）', 0.25, 2),
    { path: 'lockScreenOnLock', label: '锁定时同时锁屏', kind: 'boolean', min: null, max: null },
    { ...parameter('idleSleepMinutes', '闲置自动锁定', 0, 60), options: [0, 5, 10, 15, 30, 60] },
    { path: 'invertScroll', label: '反转滚动', kind: 'boolean', min: null, max: null },
    { ...parameter('standReminderMinutes', '起身提醒', 0, 120), options: [0, 30, 45, 60, 90, 120] },
    { ...parameter('waterReminderMinutes', '喝水提醒', 0, 120), options: [0, 30, 45, 60, 90, 120] },
    { ...parameter('workdayStart', '开工时间', 360, 720), options: Array.from({ length: 13 }, (_, i) => 360 + i * 30) },
    { ...parameter('workdayEnd', '下班时间', 900, 1380), options: Array.from({ length: 17 }, (_, i) => 900 + i * 30) },
    parameter('reminderVolume', '提醒音量', 0, 100),
    { path: 'swapConfirm', label: '叉键返回、圆键确认', kind: 'boolean', min: null, max: null },
    parameter('safeThreshold', '保险扳机阈值', 0.7, 0.98), parameter('pressThreshold', '扳机「按下」阈值', 0.2, 0.8),
  ],
  // TASTE-507: the configuration blocks' rows 设置 › 手柄 shows (a part of the native `catalog.settings`).
  settings: [
    { path: 'input.desktopAtLaunch', label: '启动时打开桌面控制', kind: 'boolean' },
    { path: 'appearance.language', label: '语言', kind: 'choice', options: [{ value: 'system', label: '跟随系统' }, { value: 'zh-Hans', label: '中文' }, { value: 'en', label: 'English' }] },
    { path: 'dictation.autoSend', label: '语音输入后自动发送', kind: 'boolean' },
    { path: 'dictation.micNotice', label: '没用手柄麦克风时提醒', kind: 'boolean' },
    { path: 'dictation.memoLocale', label: '转写语言', kind: 'choice', options: [{ value: 'zh_CN', label: '中文' }, { value: 'en_US', label: '英文' }, { value: 'ja_JP', label: '日文' }, { value: 'yue_CN', label: '粤语' }] },
    { path: 'dictation.sendDelayMs', label: '自动发送延迟（毫秒）', kind: 'number', min: 0, max: 5000, step: 100 },
    { path: 'dictation.hapticDelayMs', label: '音圈提示延迟（毫秒）', kind: 'number', min: 0, max: 2000, step: 50 },
    { path: 'input.edgePush.distance', label: '推过边缘的距离（点）', kind: 'number', min: 50, max: 2000, step: 10 },
    { path: 'input.edgePush.duration', label: '推住的时间（秒）', kind: 'number', min: 0.05, max: 2, step: 0.05 },
    { path: 'input.edgePush.pause', label: '切换后的停顿（秒）', kind: 'number', min: 0, max: 2, step: 0.05 },
    { path: 'handBackRules.steam', label: '由 Steam 启动的 App', kind: 'boolean' },
    { path: 'handBackRules.gameCategory', label: 'App Store 分类为游戏', kind: 'boolean' },
    { path: 'handBackRules.steamPath', label: 'Steam 目录内的 App', kind: 'boolean' },
    { path: 'haptics.enabled', label: '音圈反馈', kind: 'boolean' },
    { path: 'haptics.rumbleStrength', label: '音圈总强度', kind: 'number', min: 0, max: 255 },
    { path: 'haptics.materials', label: '材质', kind: 'hidden' as never },
    { path: 'slashText', label: '斜杠文本', kind: 'text', pattern: '^[ -~]{1,4}$' },
    { path: 'atText', label: '@ 文本', kind: 'text', pattern: '^[ -~]{1,4}$' },
    { path: 'light.enabled', label: '灯条', kind: 'boolean' },
    { path: 'light.breathe', label: '待机呼吸', kind: 'boolean' },
    { path: 'light.reactive', label: '说话时随音量变化', kind: 'boolean' },
    { path: 'light.brightness', label: '总亮度', kind: 'number', min: 0.05, max: 1, step: 0.05 },
    { path: 'light.followTheme', label: '跟着主题', kind: 'boolean' },
    { path: 'light.playerLEDs', label: '玩家灯', kind: 'boolean' },
    { path: 'light.micLED', label: '麦克风灯（语音或录音）', kind: 'choice', options: [{ value: 'off', label: '关' }, { value: 'on', label: '常亮' }, { value: 'pulse', label: '闪烁' }] },
    { path: 'light.lowBatteryPercent', label: '低电量阈值（%）', kind: 'number', min: 1, max: 99, step: 1 },
    { path: 'light.apps', label: '每个 App 自己的正常颜色', kind: 'lightApps' as never },
  ],
  factoryShortcuts: { 'double:touchpad': 'dictation_toggle', 'double:r1': 'memo_record', 'hold:l3+r3': 'keyboard_toggle', 'chord:l1+r1': 'aida_toggle', 'seq:l1>triangle': 'handoff', 'double:l1': 'system_webHints' },
  readOnlyGestures: [
    { id: 'l1Layer', label: 'L1 组合层', description: '按住 L1 再按别的键，或单独长按。' },
    { id: 'r1Switcher', label: 'R1 长按切换 App', description: '按住 R1，←→ 选 App，松开切换。' },
  ],
}
// TSK-PAD-NATIVE：DS Control 自己的 Profile，和 Swift 的 catalog.selfProfile 一样。
const padLabels: Record<string, string> = { pad_up: '界面↑', pad_down: '界面↓', pad_left: '界面←', pad_right: '界面→', pad_confirm: '确认', pad_back: '返回',
  pad_primary: '主操作', pad_options: '更多', pad_prevTab: '上一个页签', pad_nextTab: '下一个页签', pad_prevSection: '上一个小分页', pad_nextSection: '下一个小分页',
  pad_home: '首页', pad_move: '移动焦点', pad_scroll: '滚动界面' }
previewCatalog.actions.push(...Object.entries(padLabels).map(([id, label]) => ({ id, label })))
const padButtons = Object.keys(padLabels).filter(id => id !== 'pad_move' && id !== 'pad_scroll')
previewCatalog.selfProfile = {
  id: 'com.lunar13737.ds-control',
  defaults: { base: { cross: 'pad_confirm', circle: 'pad_back', triangle: 'pad_primary', options: 'pad_options', l1: 'pad_prevTab', r1: 'pad_nextTab', l2: 'pad_prevSection',
    r2: 'pad_nextSection', home: 'pad_home', up: 'pad_up', down: 'pad_down', left: 'pad_left', right: 'pad_right', leftStick: 'pad_move', rightStick: 'pad_scroll' } },
  baseSlots: [...previewCatalog.baseSlots.map(slot => ({ ...slot, allowedActions: [...slot.allowedActions, ...padButtons] })),
    { id: 'leftStick', label: '左摇杆', allowedActions: ['none', 'pad_move'] }, { id: 'rightStick', label: '右摇杆', allowedActions: ['none', 'pad_scroll'] }],
}
// TASTE-514: a few light states (as the native `light.states` row brings them), so the workshop's 灯光 bench has something to show.
const lamp = Object.fromEntries(palette.map(entry => [entry.id, entry.value]))
const lightLook = (over: Partial<LightLook>): LightLook => ({ color: 'inherit', effect: 'inherit', period: 4, min: 0.2, max: 1, curve: 1.4, duty: 0.5, player: 'inherit', ...over })
const lightDefaults: LightStateDefault[] = [
  { name: 'off', label: '总开关关', timed: false, look: lightLook({ color: lamp.orange, effect: 'solid', player: '00000' }) },
  { name: 'macro-hint', label: '进出宏层', timed: true, look: lightLook({ color: lamp.cyan, effect: 'solid', duration: 0.3, player: '11111' }) },
  { name: 'low-battery', label: '电量低', timed: false, look: lightLook({ color: lamp.red, effect: 'blink', period: 1, duty: 0.3 }) },
  { name: 'normal', label: '正常', timed: false, look: lightLook({ color: lamp.deepBlue, effect: 'breathe', period: 2, player: '00100' }) },
]
previewCatalog.settings = [...(previewCatalog.settings ?? []),
  { path: 'light.enabled', label: '灯条', kind: 'boolean', min: null, max: null },
  { path: 'light.priority', label: '状态优先级', kind: 'lightPriority' as never },
  { path: 'light.states', label: '每个状态的灯', kind: 'lightStates' as never, ...{ defaults: lightDefaults } },
]
// PROFILE-VIEW: three app Profiles like the maintainer's on 2026-11-28, so the Profile page has something to show.
// PF-01: the seven the 方案 board is checked with — Global changed from shipped, one key (备忘录), more than ten (剪映),
// none (微信), DS Control's interface keys, chords and sequences (Obsidian), double and hold presses (Chrome).
const previewConfig: Config = {
  ...structuredClone(previewDefaults),
  base: { ...structuredClone(previewDefaults.base), l2: 'arrow_left', r2: 'arrow_right', home: 'dictation_toggle' },
  triggers: { ...structuredClone(previewDefaults.triggers ?? {}), 'hold:triangle': 'handoff' },
  macros: { ...structuredClone(previewDefaults.macros), 'user:上一个标签页': plan(55, 56, 33), 'user:下一个标签页': plan(55, 56, 30),
    'user:新标签页': plan(55, 17), 'user:关闭标签页': plan(55, 13), 'user:重开标签页': plan(55, 56, 17) },
  apps: {
    'com.google.Chrome': { base: { l2: 'user:上一个标签页', r2: 'user:下一个标签页' },
      triggers: { 'double:circle': 'user:新标签页', 'double:triangle': 'user:关闭标签页', 'hold:triangle': 'user:重开标签页' } },
    'com.apple.Preview': { base: { create: 'save', l2: 'zoomOut', r2: 'zoomIn', r3: 'reset', square: 'copy' }, triggers: { 'double:square': 'selectAll' } },
    'com.apple.finder': { base: { l2: 'undo', r2: 'selectAll', square: 'copy', triangle: 'paste' } },
    'com.apple.Notes': { base: { r2: 'redo' }, enabled: false },
    'com.lemon.lvpro': { base: { cross: 'space', square: 'cut', triangle: 'undo', circle: 'redo', l2: 'arrow_left', r2: 'arrow_right', l1: 'copy', r1: 'paste',
      l3: 'zoomOut', r3: 'zoomIn', up: 'selectAll', down: 'save', create: 'reset' } },
    'com.tencent.xinWeChat': {},
    'md.obsidian': { triggers: { 'chord:l1+r1': 'save', 'seq:l1+l2>up,right': 'selectAll', 'chord:r1+circle': 'undo', 'double:cross': 'copy' } },
    'com.lunar13737.ds-control': { base: { cross: 'pad_confirm', circle: 'pad_back', triangle: 'pad_primary', options: 'pad_home', l1: 'pad_prevTab', r1: 'pad_nextTab', l2: 'pad_prevSection',
      r2: 'pad_nextSection', home: 'pad_options', up: 'pad_up', down: 'pad_down', left: 'pad_left', right: 'pad_right', leftStick: 'pad_move', rightStick: 'pad_scroll' } },
  },
}
export const previewEnvelope: ConfigEnvelope = {
  revision: { sessionID: 'browser-preview', counter: 1 }, config: previewConfig,
  defaults: structuredClone(previewDefaults), source: 'builtIn', diagnostics: [], startupOverrides: [],
  catalog: inCurrentLanguage(Object.assign(previewCatalog, { systemGestures: previewSystemGestures })), appearance: { shell: '#ffffff', follow: true },
}
export const previewSnapshot: Snapshot = {
  connection: { state: 'connected', transport: 'usb', deviceName: 'DualSense（预览）', hidCount: 1 },
  desktopEnabled: true, sticksEnabled: true,
  // FILTER: native sends the chain being drawn with every status (empty: no filter).
  filter: [],
  permissions: { accessibility: 'authorized', inputMonitoring: 'authorized', microphone: 'authorized' },
  startAtLogin: { state: 'off' },
  version: '前端预览', config: { revision: previewEnvelope.revision, source: 'builtIn', phase: 'idle', diagnostics: [] },
  lastRefresh: null, uiAvailable: true,
  handoff: { enabled: true, edge: 'right', peer: '书房的 Mac', peers: ['书房的 Mac', 'LUNARSTATION'], target: 'local', addresses: ['192.168.1.5'], host: '192.168.1.20,192.168.1.31,192.168.1.40',
    hosts: [{ address: '192.168.1.20', peer: '书房的 Mac' }, { address: '192.168.1.31', peer: 'LUNARSTATION' }, { address: '192.168.1.40', peer: null, problem: 'refused' }],
    computers: [
      { key: '', name: 'MacBook Pro', named: false, symbol: 'house', slot: 'up', own: true, online: true, here: true },
      { key: '192.168.1.20', name: '书房的 Mac', named: false, symbol: 'monitor', slot: 'upRight', own: false, online: true, here: false },
      { key: '192.168.1.31', name: 'LUNARSTATION', named: false, symbol: 'server', slot: 'downLeft', own: false, online: true, here: false },
      { key: '192.168.1.40', name: '客厅的电脑', named: true, symbol: 'tv', slot: 'upLeft', own: false, online: false, here: false, problem: 'refused' },
    ] },   // TASTE-510: paired, so 设置 › 多机切换 has its rows
  memo: { folder: '~/Documents/DS Control/随手记', tags: ['健康', '技术'], recording: null, feedback: true, repositories: [{ id: 'ds-control-issues', kind: 'github', host: 'github.com', path: 'Lunar13737/ds-control', label: 'GitHub · Lunar13737/ds-control', builtIn: true },
    // SHAPE-07: a label of 40 characters (the short name on the dropdown's head, the rest in its list).
    { id: 'voicecoil', kind: 'github', host: 'github.com', path: 'Lunar13737/ds-control-voicecoil', label: 'GitHub · Lunar13737/ds-control-voicecoil' }],
    tidy: { enabled: true, agent: 'claude', model: 'haiku', effort: 'low', effective: true, unconfirmed: false, instructions: '保留口语，只改错字', asking: null, last: null,
      agents: [
        { id: 'claude', available: true, reason: null, signIn: 'claude auth login',
          models: [{ id: 'haiku' }, { id: 'sonnet' }, { id: 'fable' }, { id: 'opus' }], efforts: ['low', 'medium', 'high', 'xhigh', 'max'] },
        { id: 'codex', available: false, reason: 'noSkill', signIn: 'codex login',
          models: [{ id: 'gpt-6-luna', efforts: ['low', 'medium', 'high', 'xhigh', 'max'] }, { id: 'gpt-5.6-luna', efforts: ['low', 'medium', 'high', 'xhigh', 'max'] }, { id: 'gpt-6.2-sol' }],
          efforts: ['minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'] },
        { id: 'zcode', available: false, reason: 'noPlan', models: [{ id: 'GLM-5.3-Flash' }, { id: 'GLM-5.4' }, { id: 'GLM-5.3' }, { id: 'GLM-5.2', efforts: ['off', 'high', 'max'] }], efforts: ['low', 'high', 'max'] },
        { id: 'deepseek', available: true, reason: null, models: [{ id: 'deepseek-flash' }, { id: 'deepseek-v4-pro' }], efforts: ['off', 'low', 'high', 'max'] },
      ],
      unavailable: null, notes: { 'n-run': { state: 'failed', reason: 'signIn', raise: 'ds-control-issues', agent: 'claude' } }, running: null },
    pending: [{ id: '20261116-153012', time: '11月16日 15:30', stamp: '2026-11-16 1530', seconds: 75, state: 'ready', text: '明天把麦克风锁定的真机验收补上\n顺便看一下 Voice Memo 的快捷指令', error: null, engine: '苹果识别' }] },
  haptics: { feel: 'rubber', strength: 1, feels: ['wood', 'glass', 'metal', 'rubber', 'stone', 'soft', 'motor'] },
  battery: { level: 75, charging: false },
  reminders: { workday: { start: 540, end: 1020 }, horizon: { from: new Date(demoNow).toISOString(), to: new Date(demoNow + 86_400_000).toISOString() }, items: [
    { ...demoAt('water', '喝水', [18, 198], { order: 'rotate', voices: [{ path: 'builtin:water', enabled: true }] }), lastSlot: { at: new Date(demoNow - 6_000_000).toISOString(), skipped: null } },
    { ...demoEvery('stand', '起身走走', 30, { voices: [{ path: 'builtin:stand', enabled: true }, { path: 'assets/voice/站起来走走.wav', enabled: true }, { path: 'assets/voice/伸个懒腰.wav', enabled: false }] }),
      lastSlot: { at: new Date(demoNow - 4_200_000).toISOString(), skipped: '最近 15 分钟没用手柄，当作人不在' } },
    { ...demoAt('rest', '休息一下', [198]) },
    demoAt('sleep', '准备睡觉', [468]),
    demoAt('plan', '晨间计划', [1038]),
    { ...blankReminder([]), id: 'juice', name: '电量低', label: '电量低', rule: { battery: 20, rearm: 30 }, priority: 9, next: null, upcoming: [] },
    { ...blankReminder([]), id: 'focus', name: '专注', label: '专注', rule: { after: 25, repeat: true }, next: null, upcoming: [], timer: { running: false, remaining: 900 } },
    { ...blankReminder([]), id: 'weekend', name: '周末浇花', label: '周末浇花', enabled: false, rule: { at: ['10:00'] }, days: [6, 7], next: null, upcoming: [] }],
    voice: 'kokoro', playing: null, builtinVoices: ['stand', 'water', 'battery-low', 'battery-critical'], cues: ['reminder-custom', 'reminder-stand', 'reminder-water'] },
  microphone: { enabled: false, fallback: null, current: 'pad', devices: [{ uid: 'mac', name: 'MacBook Pro 麦克风' }, { uid: 'pods', name: 'AirPods Pro' }, { uid: 'pad', name: 'DualSense Wireless Controller' }] },
}
