import { isXbox } from './controllerFamily'
import { controllerInputIds, slotInput, type ControllerInputId, type KeyFact, type KeyPattern, type LayerFacts } from '../contracts'
import { comboPath, parseCombo } from './combos'
import { t } from '../i18n'

/**
 * PROFILE-VIEW: one app's keys as a manual. Each entry is one way of pressing (one path in `base`, `macro` or
 * `triggers`) that the app sets itself; the count on the card is the number of entries. Settings, wheels and the light
 * are not keys and are left out (the maintainer, 2026-11-28). AC-COVER B2: which keys those are is native's
 * describer's answer (`useKeyFacts`); this file only puts them in reading order and on the picture.
 */
/** `press` is a plain press (not labelled); `l1` is holding L1 first (the L1 layer); `touch` a touchpad region. */
export type EntryPattern = KeyPattern
/** One way of pressing: native's fact about it (`inherited` when it is Global's plain press, listed only when every key is shown). */
export type ProfileEntry = KeyFact

/** By where the key sits: the left half top to bottom, the right half top to bottom, then the touchpad and PS. */
export const entryKeys = [
  'l2', 'l1', 'create', 'up', 'left', 'right', 'down', 'l3', 'leftStick', 'leftStickUp', 'leftStickLeft', 'leftStickRight', 'leftStickDown',
  'r2', 'r1', 'options', 'triangle', 'square', 'circle', 'cross', 'r3', 'rightStick', 'rightStickUp', 'rightStickLeft', 'rightStickRight', 'rightStickDown',
  'touchpad', 'home',
]
/** Which half of the controller a key is on: where its line goes on the card (and, later, its label on the drawing). */
export function entrySide(key: string): 'left' | 'right' | 'bottom' {
  const index = entryKeys.indexOf(key)
  return index < 0 || index >= entryKeys.indexOf('touchpad') ? 'bottom' : index < entryKeys.indexOf('r2') ? 'left' : 'right'
}
const patterns: EntryPattern[] = ['press', 'double', 'hold', 'l1', 'chord', 'seq', 'touch']
const inputIds = new Set<string>(controllerInputIds)
/** Where an entry's key is drawn on the controller: `l3` and `leftStickUp` on the left stick, `create` on Create. */
export function entryInput(key: string): ControllerInputId | undefined {
  if (key === 'leftStick') return 'leftStickClick'
  if (key === 'rightStick') return 'rightStickClick'
  return slotInput[key] ?? (inputIds.has(key) ? key as ControllerInputId : undefined)
}
const rank = (key: string) => { const index = entryKeys.indexOf(key); return index < 0 ? entryKeys.length : index }

const order = (a: ProfileEntry, b: ProfileEntry) =>
  rank(a.key) - rank(b.key) || patterns.indexOf(a.pattern) - patterns.indexOf(b.pattern) || a.path.localeCompare(b.path)

/**
 * The app's own keys (native's facts for it, `layer`), in reading order. With `all`, every plain press too: the app's
 * own, then the ones it takes from Global or, for DS Control, its shipped keys (inherited).
 */
export function profileEntries(layer: LayerFacts | undefined, all = false): ProfileEntry[] {
  return layer ? [...layer.entries, ...(all ? layer.inherited : [])].sort(order) : []
}

/** PROFILE-VIEW §5: the keys 添加 can set pressed once (an app's base slots, not their long-presses or the sticks). */
export const pressSlots = (slots: readonly string[]) => slots.filter(slot => !slot.endsWith('Hold') && Object.hasOwn(slotInput, slot))
/** §4.5: the key a click on the picture adds, pressed once: the slot of `slots` at that physical input. */
export const pressSlot = (input: ControllerInputId, slots: readonly string[]) => pressSlots(slots).find(slot => slotInput[slot] === input)
/** §5: where 添加 writes a recorded input in an app: one key pressed once (`tap:cross`) is its base slot, the rest a combo. */
export function entryPath(key: string, slots: readonly string[], macroSlots: string[]): string | { error: string } {
  const { gesture, inputs } = parseCombo(key)
  if (gesture === 'tap' && (!inputs[0].startsWith('touchpad') || isXbox() && inputs[0] === 'touchpad')) return pressSlots(slots).includes(inputs[0]) ? `base.${inputs[0]}` : { error: t('profile.add.press.error') }
  return comboPath(key, macroSlots)
}
