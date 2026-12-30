import { inputDisplayNames, slotInput, type ControllerInputId } from '../../contracts'
import { hostCapLabel, hostName } from '../../core/hostKeys'
import { nameForCode, ownCodeBase } from '../../core/keyPlans'
import { keyLabelForKeyCode, macosKeyCodeFor, supportedKeyboardEventCodes } from '../../core/macosKeyCodes'
import { t } from '../../i18n'
import { isXbox } from '../../core/controllerFamily'
import type { PadKeyId } from './KeyGlyph'

export interface SymbolInfo { label: string; alias?: string; icon?: string; pad?: PadKeyId }
const ps = (name: string) => `playstation/${name}.svg`
const km = (name: string) => `keyboard-mouse/${name}.svg`

const controllerIcons: Partial<Record<ControllerInputId, string>> = {
  buttonA: ps('playstation_button_color_cross'), buttonB: ps('playstation_button_color_circle'),
  buttonX: ps('playstation_button_color_square'), buttonY: ps('playstation_button_color_triangle'),
  dpadUp: ps('playstation_dpad_up_outline'), dpadDown: ps('playstation_dpad_down_outline'),
  dpadLeft: ps('playstation_dpad_left_outline'), dpadRight: ps('playstation_dpad_right_outline'),
  leftShoulder: ps('playstation_trigger_l1_outline'), rightShoulder: ps('playstation_trigger_r1_outline'),
  leftTrigger: ps('playstation_trigger_l2_outline'), rightTrigger: ps('playstation_trigger_r2_outline'),
  leftStickClick: ps('playstation_button_l3_outline'), rightStickClick: ps('playstation_button_r3_outline'),
  view: ps('playstation5_button_create_outline'), menu: ps('playstation5_button_options_outline'),
  touchpad: ps('playstation5_touchpad_press'),
  leftStickUp: ps('playstation_stick_l_up'), leftStickDown: ps('playstation_stick_l_down'),
  leftStickLeft: ps('playstation_stick_l_left'), leftStickRight: ps('playstation_stick_l_right'),
  rightStickUp: ps('playstation_stick_r_up'), rightStickDown: ps('playstation_stick_r_down'),
  rightStickLeft: ps('playstation_stick_r_left'), rightStickRight: ps('playstation_stick_r_right'),
}
const aliases: Partial<Record<ControllerInputId, string>> = {
  buttonA: 'Cross', buttonB: 'Circle', buttonX: 'Square', buttonY: 'Triangle',
  dpadUp: 'D-pad Up', dpadDown: 'D-pad Down', dpadLeft: 'D-pad Left', dpadRight: 'D-pad Right',
  leftShoulder: 'L1', rightShoulder: 'R1', leftTrigger: 'L2', rightTrigger: 'R2',
  leftStickClick: 'L3 Left Stick Click', rightStickClick: 'R3 Right Stick Click',
  view: 'Create', menu: 'Options', touchpad: 'Touchpad Click',
  leftStickUp: 'Left Stick Up', leftStickDown: 'Left Stick Down', leftStickLeft: 'Left Stick Left', leftStickRight: 'Left Stick Right',
  rightStickUp: 'Right Stick Up', rightStickDown: 'Right Stick Down', rightStickLeft: 'Right Stick Left', rightStickRight: 'Right Stick Right',
}
const xboxKeys: Partial<Record<ControllerInputId, PadKeyId>> = {
  buttonA: 'cross', buttonB: 'circle', buttonX: 'square', buttonY: 'triangle',
  dpadUp: 'up', dpadDown: 'down', dpadLeft: 'left', dpadRight: 'right',
  leftShoulder: 'l1', rightShoulder: 'r1', leftTrigger: 'l2', rightTrigger: 'r2',
  leftStickClick: 'l3', rightStickClick: 'r3', view: 'create', menu: 'options',
  // The legacy "share" input in the UI contract is an alias of Create/View.
  // The Xbox Share press arrives on the shared touchpad press slot.
  touchpad: 'touchpad', share: 'create', home: 'ps',
}
export function inputSymbol(id: string, fallback = id): SymbolInfo {
  // Own-property lookup keeps unknown IDs (including Object prototype names) literal.
  if (!Object.hasOwn(inputDisplayNames, id)) return { label: fallback }
  const input = id as ControllerInputId
  if (isXbox()) return { label: inputDisplayNames[input], pad: xboxKeys[input] }
  return { label: inputDisplayNames[input], alias: aliases[input], icon: controllerIcons[input] }
}
export function slotSymbol(id: string, fallback: string): SymbolInfo {
  const input = Object.hasOwn(slotInput, id) ? slotInput[id] : undefined
  return input ? inputSymbol(input) : { label: fallback }
}
export function slotSearchText(id: string, fallback: string): string {
  const symbol = slotSymbol(id, fallback)
  return `${symbol.label} ${symbol.alias ?? ''} ${fallback} ${id}`
}
const physicalKeys = new Map<number, SymbolInfo>()
for (const code of supportedKeyboardEventCodes) {
  if (/^(Key[A-Z]|Digit[0-9])$/.test(code)) {
    const keyCode = macosKeyCodeFor(code)!
    const letter = code.replace(/^(Key|Digit)/, '')
    physicalKeys.set(keyCode, { label: letter, alias: t('key.physical.named.name', { code, keyCode }), icon: km(`keyboard_${letter.toLowerCase()}_outline`) })
  }
}
for (const [code, label, file] of [
  [48, 'Tab', 'keyboard_tab_outline'], [49, t('key.space.name'), 'keyboard_space_outline'], [53, 'Escape', 'keyboard_escape_outline'],
  [123, t('key.arrowLeft.name'), 'keyboard_arrow_left_outline'], [124, t('key.arrowRight.name'), 'keyboard_arrow_right_outline'],
  [125, t('key.arrowDown.name'), 'keyboard_arrow_down_outline'], [126, t('key.arrowUp.name'), 'keyboard_arrow_up_outline'],
] as const) physicalKeys.set(code, { label, alias: t('key.physical.name', { code }), icon: km(file) })
// Deliberate text fallbacks: key shapes alone are ambiguous across keyboard families.
for (const [code, label] of [[36, hostName(36, 'Return')], [76, t('key.keypadEnter.name')], [51, t('key.backspace.name')], [63, 'Fn'], [117, t('key.forwardDelete.name')],
  [50, t('key.grave.name')], [24, '='], [27, '−'], [115, 'Home'], [119, 'End'], [116, 'Page Up'], [121, 'Page Down']] as const) {
  physicalKeys.set(code, { label, alias: t('key.physical.name', { code }) })
}
export function keySymbol(code: number | string): SymbolInfo {
  if (typeof code !== 'number' || !Number.isSafeInteger(code)) return { label: t('key.unverified.name', { code: String(code) }) }
  // XP-104: a key a Mac lacks (the Windows key), by the name this system gives it.
  if (code >= ownCodeBase) return { label: hostCapLabel(code, nameForCode(code) ?? String(code)) }
  return physicalKeys.get(code) ?? { label: keyLabelForKeyCode(code), alias: t('key.physical.name', { code }) }
}
export const mouseSymbols: Record<string, SymbolInfo> = {
  mouse_left: { label: t('mouse.left.name'), icon: km('mouse_left_outline') },
  mouse_right: { label: t('mouse.right.name'), icon: km('mouse_right_outline') },
  mouse_middle: { label: t('mouse.middle.name') },
  scroll: { label: t('mouse.scroll.name'), icon: km('mouse_scroll_outline') },
}
