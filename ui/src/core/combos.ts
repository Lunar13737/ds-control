import type { Config } from '../contracts'
import { removeLayer, writeLayer } from './profiles'
import { t } from '../i18n'
import { padSymbol } from '../components/input-icons/xboxCap'

/**
 * Design 12: a combo is any controller input other than a plain press, written as a trigger key
 * (`hold:cross`, `chord:cross+circle`, `seq:l1+l2>up,up`, `tap:touchpadQ2`). Holding L1 then one key
 * is the built-in L1 layer, stored as `macro.<key>`; everything else lives in `triggers`.
 */
export type Gesture = 'tap' | 'hold' | 'double' | 'chord' | 'seq'
/** CFG-INPUT: `seconds` is a hold of a group (`hold:lsDown+rsDown@1.0`), held together that long. */
export interface Combo { gesture: Gesture; prefix: string[]; inputs: string[]; seconds?: number }

const names: Record<string, string> = {
  leftStickUp: t('combo.input.leftStickUp.name'), leftStickDown: t('combo.input.leftStickDown.name'), leftStickLeft: t('combo.input.leftStickLeft.name'), leftStickRight: t('combo.input.leftStickRight.name'),
  rightStickUp: t('combo.input.rightStickUp.name'), rightStickDown: t('combo.input.rightStickDown.name'), rightStickLeft: t('combo.input.rightStickLeft.name'), rightStickRight: t('combo.input.rightStickRight.name'),
  get touchpad() { return t('combo.input.touchpad.name') }, touchpadLeft: t('combo.input.touchpadLeft.name'), touchpadRight: t('combo.input.touchpadRight.name'),
  touchpadQ1: t('combo.input.touchpadQ1.name'), touchpadQ2: t('combo.input.touchpadQ2.name'), touchpadQ3: t('combo.input.touchpadQ3.name'), touchpadQ4: t('combo.input.touchpadQ4.name'),
  get l2Full() { return t('combo.input.l2Full.name') }, get r2Full() { return t('combo.input.r2Full.name') },
  // CFG-INPUT: a stick pushed to the edge (`parameters.stickEdge`), only in a hold of a group.
  lsUp: t('combo.input.lsUp.name'), lsDown: t('combo.input.lsDown.name'), lsLeft: t('combo.input.lsLeft.name'), lsRight: t('combo.input.lsRight.name'),
  rsUp: t('combo.input.rsUp.name'), rsDown: t('combo.input.rsDown.name'), rsLeft: t('combo.input.rsLeft.name'), rsRight: t('combo.input.rsRight.name'),
}
const directions: Record<string, string> = { Up: t('direction.up.name'), Down: t('direction.down.name'), Left: t('direction.left.name'), Right: t('direction.right.name') }
/** A stick pushed to the edge: `lsDown`. In a hold the half-way names (`leftStickDown`) are read as these. */
export const isStickEdge = (id: string) => /^[lr]s(Up|Down|Left|Right)$/.test(id)

/**
 * CFG-INPUT: one bound gesture said as a sentence for its card, without its time (the card shows that beside it):
 * 「按住 R3，再按 R2 扣到底」「两个摇杆都向下推到底」「按住 ✕ + 左摇杆向左推到底」.
 */
export function gestureSentence(key: string): string {
  const combo = parseCombo(key)
  if (combo.gesture !== 'hold' || combo.seconds === undefined && combo.inputs.length === 1 && !isStickEdge(combo.inputs[0]))
    return combo.gesture === 'hold' ? t('combo.hold.status', { input: inputName(combo.inputs[0]) }) : comboLabel(key)
  const sticks = combo.inputs.filter(isStickEdge), rest = combo.inputs.filter(id => !isStickEdge(id))
  const both = sticks.length === 2 && sticks[0].slice(2) === sticks[1].slice(2) ? t('combo.bothSticks.status', { direction: directions[sticks[0].slice(2)] }) : null
  const parts = [...rest.map(inputName), ...(both ? [both] : sticks.map(inputName))]
  return rest.length === 0 ? parts.join(t('list.comma.label')) : t('combo.holdAll.status', { inputs: parts.join(' + ') })
}
export const inputName = (id: string) => padSymbol(id) ?? (Object.hasOwn(names, id) ? names[id] : id)
/** Quadrant → the regions holding it, smallest first: what a recorded touch may be widened to. */
export const touchRegions: Record<string, string[]> = {
  touchpadQ1: ['touchpadQ1', 'touchpadRight', 'touchpad'], touchpadQ2: ['touchpadQ2', 'touchpadLeft', 'touchpad'],
  touchpadQ3: ['touchpadQ3', 'touchpadLeft', 'touchpad'], touchpadQ4: ['touchpadQ4', 'touchpadRight', 'touchpad'],
}

export function parseCombo(key: string): Combo {
  const [gesture, rest = ''] = key.split(/:(.*)/s) as [Gesture, string]
  if (gesture === 'hold' && rest.includes('@')) {
    const [body, seconds] = rest.split('@')
    return { gesture, prefix: [], inputs: body.split('+'), seconds: Number(seconds) }
  }
  const body = rest
  if (gesture !== 'seq') return { gesture, prefix: [], inputs: body.split('+') }
  const [prefix, steps = ''] = body.split('>')
  return { gesture, prefix: prefix.split('+'), inputs: steps.split(',') }
}
export const comboKey = ({ gesture, prefix, inputs, seconds }: Combo) =>
  gesture === 'seq' ? `seq:${prefix.join('+')}>${inputs.join(',')}`
    : `${gesture}:${inputs.join('+')}${gesture === 'hold' && seconds !== undefined ? `@${seconds.toFixed(1)}` : ''}`
/** CFG-INPUT: how long a group may be held for (seconds, in tenths). */
export const holdSeconds = { min: 0.3, max: 3, step: 0.1 }
/** The same hold with another time, clamped and rounded to a tenth. */
export function withSeconds(key: string, seconds: number): string {
  const combo = parseCombo(key), tenths = Math.round(Math.min(holdSeconds.max, Math.max(holdSeconds.min, seconds)) * 10) / 10
  return comboKey({ ...combo, seconds: tenths })
}

export function comboLabel(key: string): string {
  const { gesture, prefix, inputs, seconds } = parseCombo(key), shown = inputs.map(inputName)
  switch (gesture) {
    // TSK-TEACH R6: no arrow between the prefix and the steps, so it is never read as a direction step.
    case 'seq': return t('combo.seq.status', { prefix: prefix.map(inputName).join('+'), keys: shown.join(' ') })
    case 'chord': return shown.join(' + ')
    case 'hold': return seconds !== undefined ? t('combo.holdSeconds.status', { keys: shown.join('+'), seconds: seconds.toFixed(1) }) : t('combo.long.status', { key: shown[0] })
    case 'double': return t('combo.double.status', { key: shown[0] })
    default: return shown[0]
  }
}

/** Where a combo is stored, or why it is not a combo. */
export function comboPath(key: string, macroSlots: string[]): string | { error: string } {
  const { gesture, prefix, inputs, seconds } = parseCombo(key)
  if (gesture === 'seq' && prefix.join() === 'l1')
    return inputs.length === 1 && macroSlots.includes(inputs[0]) ? `macro.${inputs[0]}` : { error: t('combo.l1.error') }
  if (gesture === 'hold' && seconds === undefined && inputs.length === 1 && (inputs[0] === 'options' || inputs[0] === 'touchpad')) return `base.${inputs[0]}Hold`
  if (gesture === 'tap' && !inputs[0].startsWith('touchpad') || key === 'tap:touchpad') return { error: t('combo.tap.error') }
  return `triggers.${key}`
}
/** The trigger key for a stored combo path (`macro.cross` → `seq:l1>cross`). */
export function pathKey(path: string): string {
  const [section, rest] = path.split(/\.(.*)/s)
  if (section === 'macro') return `seq:l1>${rest}`
  if (section === 'base') return `hold:${rest.replace(/Hold$/, '')}`
  return rest
}

const read = (tree: unknown, path: string) =>
  path.split(/\.(.*)/s).slice(0, 2).reduce<unknown>((node, part) => node && typeof node === 'object' ? (node as Record<string, unknown>)[part] : undefined, tree) as string | undefined
function write(config: Config, path: string, value: string | undefined): void {
  const [section, key] = path.split(/\.(.*)/s) as ['base' | 'macro' | 'triggers', string]
  const table = { ...config[section] } as Record<string, string>
  if (value === undefined) delete table[key]; else table[key] = value
  config[section] = table as never
}
const appValues = (config: Config, path: string) => Object.fromEntries(Object.entries(config.apps ?? {})
  .map(([app, layer]) => [app, read(layer, path)]).filter((entry): entry is [string, string] => entry[1] !== undefined))

/** Whether a card already holds `path`, in Global or any app. */
export function hasCombo(config: Config, path: string): boolean {
  const value = read(config, path)
  return value !== undefined && value !== 'none' || Object.keys(appValues(config, path)).length > 0
}
export function putCombo(config: Config, path: string, action: string): Config {
  const next = structuredClone(config); write(next, path, action); return next
}
/** Moves a combo, with its per-app actions, from `from` to `to` (re-recording its input). */
export function moveCombo(config: Config, from: string, to: string): Config {
  let next = structuredClone(config)
  const global = read(next, from), apps = appValues(next, from)
  write(next, from, from.startsWith('triggers.') ? undefined : 'none')
  write(next, to, global ?? 'none')
  for (const [app, value] of Object.entries(apps)) next = writeLayer(removeLayer(next, app, from), app, to, value)
  return next
}

/** Design 12.5: a deleted combo keeps its Global and per-app actions in `trash` until restored. */
export function trashCombo(config: Config, defaults: Config, path: string): Config {
  let next = structuredClone(config)
  const key = pathKey(path), action = read(next, path) ?? 'none', apps = appValues(next, path)
  if (action !== 'none' || Object.keys(apps).length) next.trash = { ...next.trash, [key]: Object.keys(apps).length ? { action, apps } : { action } }
  // A built-in combo stays switched off so it does not come back; one the user added is simply gone.
  write(next, path, path.startsWith('triggers.') && !Object.hasOwn(defaults.triggers ?? {}, key) ? undefined : 'none')
  for (const app of Object.keys(apps)) next = removeLayer(next, app, path)
  return next
}
export function restoreCombo(config: Config, defaults: Config, key: string, macroSlots: string[]): Config {
  const path = comboPath(key, macroSlots)
  if (typeof path !== 'string') return config
  let next = structuredClone(config)
  const entry = next.trash?.[key] ?? { action: read(defaults, path) ?? 'none' }
  write(next, path, entry.action ?? 'none')
  for (const [app, value] of Object.entries(entry.apps ?? {})) next = writeLayer(next, app, path, value)
  if (next.trash) { delete next.trash[key]; if (!Object.keys(next.trash).length) delete next.trash }
  return next
}
export function forgetCombo(config: Config, key: string): Config {
  const next = structuredClone(config)
  if (next.trash) { delete next.trash[key]; if (!Object.keys(next.trash).length) delete next.trash }
  return next
}

/** Combos shown as cards, and the ones in the trash (kept entries plus built-in ones switched off). */
export function comboLists(config: Config, defaults: Config, macroSlots: string[]) {
  const live = (value: string | undefined) => value !== undefined && value !== 'none'
  const appKeys = (section: 'macro' | 'triggers') => Object.values(config.apps ?? {}).flatMap(layer => Object.keys(layer[section] ?? {}))
  const paths = [
    ...macroSlots.filter(slot => live(config.macro[slot]) || appKeys('macro').includes(slot)).map(slot => `macro.${slot}`),
    // A combo the user added stays a card while switched off; a built-in one switched off is in the trash.
    ...[...new Set([...Object.keys(config.triggers ?? {}).filter(key => live(config.triggers![key]) || !Object.hasOwn(defaults.triggers ?? {}, key)), ...appKeys('triggers')])].map(key => `triggers.${key}`),
  ]
  const shown = new Set(paths.map(pathKey))
  const builtIn = [
    ...macroSlots.filter(slot => live(defaults.macro[slot])).map(slot => `seq:l1>${slot}`),
    ...Object.keys(defaults.triggers ?? {}).filter(key => live(defaults.triggers![key])),
  ]
  // Deleted macros (`macros.user:…`) wait in the same trash but are listed on the macro page.
  const trash = [...new Set([...Object.keys(config.trash ?? {}).filter(key => !key.startsWith('macros.')), ...builtIn])].filter(key => !shown.has(key))
  return { paths, trash }
}

/**
 * CFG-INPUT: Global `input.gestures` holds only what differs from the built-in system gestures (a removed one is written
 * `none`). These read it as the full list of bound gestures and write a list back in that form.
 */
export function systemBindings(config: Config, catalog: { action: string; default: string }[]): [string, string][] {
  const stored = ((config.input as Record<string, unknown> | undefined)?.gestures ?? {}) as Record<string, string>
  // Cards with no built-in gesture (a second wheel) have an empty `default`.
  const all: Record<string, string> = { ...Object.fromEntries(catalog.filter(item => item.default).map(item => [item.default, item.action])), ...stored }
  return Object.entries(all).filter(([, action]) => action !== 'none')
}
export function systemGesturesObject(bound: [string, string][], catalog: { action: string; default: string }[]): Record<string, string> {
  const result: Record<string, string> = {}, live = new Map(bound)
  for (const item of catalog) if (item.default && live.get(item.default) !== item.action) result[item.default] = 'none'
  for (const [key, action] of bound) if (catalog.find(item => item.default && item.default === key)?.action !== action) result[key] = action
  return result
}
