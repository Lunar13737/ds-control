import { isKeyPlan, type Config, type ConfigEnvelope } from '../contracts/config'
import { mainWheel, type StoredWheel, type WheelDroplet } from '../contracts/wheel'
import { parseCombo } from '../core/combos'
import { same } from '../core/profiles'
import { slotCounts, slotLayout, type WheelSlot } from '../core/wheel'
import { appCells, appsWithWheels, dropletProblem, globalCells, specOf } from '../wheel/wheels'

/** Keep the original absence of a field and a detached copy of the proposed
 * droplet. Undo must preserve even a rename or an icon-only change. */
export interface XboxExpansionItem {
  kind: 'key' | 'wheel'
  input: string
  action: string
  previous?: 'none'
  cell?: WheelDroplet
  existingWheel?: boolean
}

// Use only the existing direct slots: adding chord/double recognizers could
// delay a mouse press. R3 already waits for a short release without RT.
const keys = [
  { input: 'tap:r3', group: 'base', slot: 'r3', action: 'cmd_grave' },
  { input: 'seq:l1>l3', group: 'macro', slot: 'l3', action: 'keyboard_toggle' },
] as const

const droplets = [
  ['copy', 'copy'], ['paste', 'clipboard-paste'], ['undo', 'undo-2'], ['redo', 'redo-2'],
  ['selectAll', 'square-dashed'], ['cmd_tab', 'app-window'], ['zoomIn', 'plus'], ['zoomOut', 'minus'],
] as const

// Several built-in actions have editable shortcut plans. A named action
// can now run an entirely different shortcut, or only work on another OS.
function supported({ config, defaults, catalog }: ConfigEnvelope, action: string) {
  if (catalog.keysElsewhere?.includes(action)) return false
  const current = config.macros[action], stock = defaults.macros[action]
  if (current && (!isKeyPlan(current) || !isKeyPlan(stock) || current.mode === 'hold' ||
    !current.keyCodes?.length || !same(current.keyCodes, stock.keyCodes))) return false
  return catalog.actions.some(entry => entry.id === action)
}

/** Respect custom combinations in every profile, disabled entries and the
 * trash. The shipped safety sequences and two-stick keyboard already share
 * these short presses in the native recognizer. */
function reserved({ config, defaults, catalog }: ConfigEnvelope, key: typeof keys[number]) {
  const touches = (input: string) => {
    const { prefix, inputs } = parseCombo(input)
    return prefix.includes(key.slot) || inputs.includes(key.slot)
  }
  const conflicts = ([input, action]: [string, unknown]) =>
    touches(input) && !(input === 'hold:l3+r3' && action === 'keyboard_toggle') &&
    !(input === 'seq:r3>r2Full' && action === 'system_desktop') &&
    !(input === 'seq:l3>l2Full' && action === 'system_sticks')
  if (Object.keys(config.trash ?? {}).some(input => !input.startsWith('macros.') && touches(input)) ||
      Object.entries(catalog.factoryShortcuts ?? {}).some(conflicts)) return true
  return [config, defaults].some(layer =>
    Object.entries(layer.input?.gestures ?? {}).some(conflicts) ||
    [layer, ...Object.values(layer.apps ?? {})].some(profile => Object.entries(profile.triggers ?? {}).some(conflicts)))
}

/** A proposal only. Never install a macro, alter timing or write an app overlay. */
export function xboxExpansion(envelope: ConfigEnvelope): { config: Config; items: XboxExpansionItem[] } {
  const { catalog, defaults } = envelope
  const config = structuredClone(envelope.config), items: XboxExpansionItem[] = []
  for (const key of keys) {
    const { input, group, slot, action } = key
    const slots = group === 'base' ? catalog.baseSlots : catalog.macroSlots
    if (!slots.some(entry => entry.id === slot && entry.allowedActions.includes(action)) ||
        !supported(envelope, action) || reserved(envelope, key)) continue
    const previous = config[group][slot]
    if ((previous ?? 'none') !== 'none' || (defaults[group][slot] ?? 'none') !== 'none') continue
    // The native writer drops an app entry equal to Global. Never collapse
    // an existing override into the proposal: undo would lose the old one.
    if (Object.values(config.apps ?? {}).some(app => app[group]?.[slot] === action)) continue
    config[group][slot] = action
    items.push({ kind: 'key', input, action, ...(previous === 'none' ? { previous } : {}) })
  }

  const count = specOf(config, mainWheel).slots
  if (!slotCounts.includes(count)) return { config, items }
  const existingWheel = !!config.wheel, main = config.wheels?.[mainWheel] as StoredWheel | undefined
  const cells = globalCells(config, mainWheel), inherited = globalCells(defaults, mainWheel)
  const overrides = appsWithWheels(config).map(app => appCells(config, app, mainWheel))
  const empty = slotLayout(count).filter(slot => !cells[slot] && !inherited[slot])
  const used = new Set(Object.values(cells).map(cell => cell?.action))
  for (const [action, symbol] of droplets) {
    if (!empty.length) break
    if (used.has(action) || !supported(envelope, action)) continue
    const cell = { action, symbol, name: catalog.actions.find(entry => entry.id === action)!.label.trim() }
    if (dropletProblem(cell)) continue
    const at = empty.findIndex(slot => !overrides.some(app => same(app[slot], cell)))
    if (at === -1) continue
    const [input] = empty.splice(at, 1)
    cells[input] = cell
    items.push({ kind: 'wheel', input, action, cell: { ...cell }, existingWheel })
  }
  // globalCells returns the stored object in either supported representation,
  // or a fresh empty object when there is no wheel yet.
  if (!existingWheel && !main?.cells && Object.keys(cells).length) config.wheel = cells
  return { config, items }
}

/** Apply to the latest config. Restore only additions still exactly as proposed. */
export function revertXboxExpansion(current: Config, items: readonly XboxExpansionItem[]): Config {
  const config = structuredClone(current)
  const cells = globalCells(config, mainWheel)
  for (const item of items) {
    if (item.kind === 'key') {
      const key = keys.find(entry => entry.input === item.input && entry.action === item.action)
      if (!key || config[key.group][key.slot] !== key.action) continue
      if (item.previous === 'none') config[key.group][key.slot] = 'none'
      else delete config[key.group][key.slot]
    } else if (item.kind === 'wheel' && item.cell && item.action === item.cell.action) {
      const slot = item.input as WheelSlot
      if (!Object.hasOwn(cells, slot) || !same(cells[slot], item.cell)) continue
      delete cells[slot]
      if (config.wheel && !item.existingWheel && !Object.keys(cells).length) delete config.wheel
    }
  }
  return config
}
