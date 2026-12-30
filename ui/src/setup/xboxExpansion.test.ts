import { describe, expect, it } from 'vitest'
import type { ConfigEnvelope } from '../contracts'
import { slotLayout } from '../core/wheel'
import { fixture } from '../test/setup'
import { dropletProblem, globalCells } from '../wheel/wheels'
import { revertXboxExpansion, xboxExpansion } from './xboxExpansion'

const safe = ['copy', 'paste', 'undo', 'redo', 'selectAll', 'cmd_tab', 'zoomIn', 'zoomOut']
const actions = [...safe, 'cmd_grave', 'keyboard_toggle', 'none', 'return', 'cut', 'backspace']
function shipped(): ConfigEnvelope {
  const { client, envelope } = fixture()
  client.dispose()
  const slot = (id: string) => ({ id, label: id, allowedActions: [...actions] })
  envelope.catalog.baseSlots = ['r3', 'l2', 'r2', 'home'].map(slot)
  envelope.catalog.macroSlots = ['l3', 'down'].map(slot)
  envelope.catalog.actions = actions.map(id => ({ id, label: id }))
  envelope.catalog.factoryShortcuts = { 'hold:l3+r3': 'keyboard_toggle', 'double:r1': 'memo_record', 'chord:l1+r1': 'aida_toggle' }
  const { config } = envelope
  config.base = { cross: 'mouse_left', circle: 'mouse_right', triangle: 'backspace', create: 'shift_tab', options: 'tab',
    l1: 'cmd_grave', r1: 'cmd_tab', l3: 'mouse_middle', r3: 'none', l2: 'none', r2: 'none', home: 'none', touchpadHold: 'dictation' }
  config.macro = { down: 'none', l3: 'none', r3: 'reset', cross: 'paste', triangle: 'handoff' }
  config.triggers = { ...envelope.catalog.factoryShortcuts, 'double:touchpad': 'dictation_toggle' }
  config.input = { gestures: { 'seq:r3>r2Full': 'system_desktop', 'seq:l3>l2Full': 'system_sticks',
    'seq:l1>down': 'system_returnArm', 'chord:l2Full+r2Full': 'system_wheel:main', 'hold:home@0.6': 'system_showApp' } }
  config.macros.cmd_grave = { keyCodes: [55, 50] }
  envelope.defaults = structuredClone(config)
  return envelope
}

describe('optional Xbox Global additions', () => {
  it('fills only existing direct slots and six empty places, retaining unrelated custom settings', () => {
    const envelope = shipped(), { config } = envelope
    config.triggers!['chord:r1+triangle'] = 'user:jump'
    config.macros['user:jump'] = { steps: [{ open: 'com.example.agent' }] }
    config.trash = { 'double:triangle': { action: 'copy' } }
    config.appearance = { shell: 'blue' }
    config.apps = { 'example.editor': { base: { r3: 'save' }, macro: { l3: 'copy' }, triggers: { 'double:triangle': 'none' } } }
    const before = structuredClone(envelope)
    const result = xboxExpansion(envelope)
    expect(envelope).toEqual(before)
    expect(result.items.filter(item => item.kind === 'key').map(item => [item.input, item.action])).toEqual([
      ['tap:r3', 'cmd_grave'], ['seq:l1>l3', 'keyboard_toggle'],
    ])
    expect(result.config).toEqual({
      ...config, base: { ...config.base, r3: 'cmd_grave' }, macro: { ...config.macro, l3: 'keyboard_toggle' }, wheel: result.config.wheel,
    })
    expect(result.items.filter(item => item.kind === 'wheel').map(item => item.action)).toEqual(safe.slice(0, 6))
    expect(slotLayout(6).map(slot => result.config.wheel![slot]?.action)).toEqual(safe.slice(0, 6))
    expect(xboxExpansion({ ...envelope, config: result.config })).toEqual({ config: result.config, items: [] })
    expect(revertXboxExpansion(result.config, result.items)).toEqual(config)
  })

  it.each([4, 6, 8])('keeps an existing folder, an app overlay and every other wheel on a %i-place layout', count => {
    const envelope = shipped(), { config } = envelope
    const up = { name: 'folder', symbol: 'folder', folder: { down: { name: 'custom', symbol: 'star', action: 'save' } } }
    config.wheels = { main: { slots: count, look: { size: 1 }, confirm: 'click', cells: { up } }, extra: { cells: { down: up } } }
    Object.assign(config, { apps: { a: { wheels: { main: { cells: { down: { name: 'local', symbol: 'star', action: 'undo' } } } } } } })
    const result = xboxExpansion(envelope)
    const cells = globalCells(result.config, 'main')
    expect(cells.up).toEqual(up)
    expect(result.config.apps).toEqual(config.apps)
    expect(result.config.wheel).toBeUndefined()
    expect(result.config.wheels).toEqual({ ...config.wheels, main: { ...config.wheels.main as object, cells } })
    expect(result.items.filter(item => item.kind === 'wheel').map(item => item.input)).toEqual(slotLayout(count).slice(1))
    expect(Object.values(cells).every(cell => cell && !dropletProblem(cell))).toBe(true)
    expect(xboxExpansion({ ...envelope, config: result.config }).items).toEqual([])
    expect(revertXboxExpansion(result.config, result.items)).toEqual(config)
  })

  it('respects explicit and inherited bindings, custom gestures, deleted combos and per-app triggers', () => {
    for (const change of [
      (e: ConfigEnvelope) => { e.config.base.r3 = 'save'; e.config.macro.l3 = 'copy' },
      (e: ConfigEnvelope) => { delete e.config.base.r3; e.defaults.base.r3 = 'save'; e.defaults.macro.l3 = 'copy' },
      (e: ConfigEnvelope) => { e.config.input = { gestures: { 'hold:l1+r3@0.5': 'system_desktop', 'hold:l3+triangle@0.6': 'system_sticks' } } },
      (e: ConfigEnvelope) => { e.config.trash = { 'hold:r3+square': { action: 'undo' }, 'seq:l1>l3': { action: 'copy' } } },
      (e: ConfigEnvelope) => { e.config.apps = { a: { triggers: { 'hold:l3+r3': 'save' } } } },
      (e: ConfigEnvelope) => { e.catalog.baseSlots = []; e.catalog.macroSlots[0].allowedActions = ['none'] },
    ]) {
      const envelope = shipped()
      change(envelope)
      const result = xboxExpansion(envelope)
      expect(result.items.some(item => item.kind === 'key')).toBe(false)
      expect(result.config.base).toEqual(envelope.config.base)
      expect(result.config.macro).toEqual(envelope.config.macro)
    }
  })

  it('does not duplicate droplets or activate edited, unavailable or unsupported commands', () => {
    const envelope = shipped(), { config, catalog } = envelope
    config.wheel = { down: { name: 'named', symbol: 'star', action: 'copy' } }
    config.macros.paste = { keyCodes: [55, 12] }
    config.macros.cmd_grave = { keyCodes: [36] }
    catalog.keysElsewhere = ['undo']
    catalog.actions = catalog.actions.filter(action => ['redo', 'copy', 'paste', 'undo', 'cmd_grave', 'return', 'cut'].includes(action.id))
    expect(xboxExpansion(envelope).items.map(item => item.action)).toEqual(['redo'])
    catalog.actions = []
    expect(xboxExpansion(envelope)).toEqual({ config, items: [] })
  })

  it('avoids matching an app override that native would otherwise drop as equal to Global', () => {
    const envelope = shipped(), { config } = envelope
    const up = { symbol: 'copy', name: 'copy', action: 'copy' }
    const app = { base: { r3: 'cmd_grave' }, macro: { l3: 'keyboard_toggle' }, wheels: { main: { cells: { up } } } }
    config.apps = { editor: app }
    const result = xboxExpansion(envelope)
    expect(result.items.every(item => item.kind === 'wheel')).toBe(true)
    expect(result.config.wheel!.up?.action).not.toBe('copy')
    expect(result.config.wheel!.upRight?.action).toBe('copy')
    expect(result.config.apps).toEqual(config.apps)
    expect(revertXboxExpansion(result.config, result.items)).toEqual(config)
  })

  it('preserves sparse keys and an intentionally stored empty main wheel on undo', () => {
    const envelope = shipped(), { config } = envelope
    delete config.base.r3
    delete config.macro.l3
    config.wheel = {}
    const result = xboxExpansion(envelope)
    expect(result.items).toHaveLength(8)
    expect(revertXboxExpansion(result.config, result.items)).toStrictEqual(config)
  })

  it('undo keeps later customizations, even icon-only and name-only changes', () => {
    const envelope = shipped()
    const { config, items } = xboxExpansion(envelope)
    config.base.r3 = 'escape'
    config.wheel!.up!.symbol = 'star'
    config.wheel!.down!.name = 'Personal'
    config.wheel!.upLeft!.action = 'save'
    const restored = revertXboxExpansion(config, items)
    expect(restored.base.r3).toBe('escape')
    expect(restored.macro.l3).toBe('none')
    expect(restored.wheel).toEqual({ up: config.wheel!.up, down: config.wheel!.down, upLeft: config.wheel!.upLeft })
    expect(Object.keys(config.wheel!)).toHaveLength(6)
    expect(revertXboxExpansion(restored, items)).toEqual(restored)
  })
})
