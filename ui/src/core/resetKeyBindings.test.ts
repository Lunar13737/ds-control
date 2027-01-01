import { describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import { effective, selfApp, withoutSelf } from './profiles'
import { resetKeyBindings } from './resetKeyBindings'

const self = { id: selfApp, baseSlots: [], defaults: { base: { cross: 'pad_confirm', circle: 'pad_back' } } }
const defaults: Config = {
  schemaVersion: 1, parameters: {}, atText: ' @', slashText: ' /',
  base: { cross: 'mouse_left', circle: 'mouse_right' }, macro: { square: 'copy' },
  triggers: { 'chord:l1+r1': 'aida_toggle', 'chord:r1+square': 'user:sample' },
  macros: { 'user:sample': { steps: [{ open: 'example.org' }] }, copy: { keyCodes: [55, 8] } },
}
const draft = (): Config => ({
  ...structuredClone(defaults), parameters: { cursorSpeed: 1600 }, slashText: 'text', returnGuard: 'none',
  base: { cross: 'binding:1', circle: 'mouse_right' }, macro: { square: 'user:mine' },
  triggers: { 'chord:r1+triangle': 'user:mine' },
  macros: {
    'binding:1': { keyCodes: [10] }, 'binding:2': { keyCodes: [11] }, 'binding:3': { keyCodes: [12] },
    'user:mine': { steps: [{ delay: 200 }] }, copy: { keyCodes: [8] },
  },
  apps: {
    editor: { enabled: false, base: { cross: 'binding:2' }, macro: { square: 'none' },
      triggers: { 'chord:l1+r1': 'copy' }, parameters: { cursorSpeed: 900 }, theme: 'mine', returnGuard: 'copy' },
    player: { base: { cross: 'user:mine' } },
    [selfApp]: { base: { cross: 'mouse_left' }, triggers: { 'double:r1': 'copy' } },
  },
  wheel: { up: { name: 'Key', action: 'binding:3' } },
  haptics: {
    bindings: { 'base.cross': { gain: 0.5 }, 'base.circle': { gain: 0.6 } },
    appBindings: { editor: { 'base.cross': { gain: 0.7 } }, player: { 'base.cross': { gain: 0.8 } } },
  },
})

describe('key board draft reset', () => {
  it('restores just the global bindings, supplies missing plans and leaves unrelated drafts and edited macros intact', () => {
    const before = draft(), snapshot = structuredClone(before)
    const next = resetKeyBindings(before, defaults, null, self)
    expect(before).toEqual(snapshot)
    expect(next).toEqual({
      ...before, base: defaults.base, macro: defaults.macro, triggers: defaults.triggers,
      macros: {
        'user:sample': defaults.macros['user:sample'], 'user:mine': before.macros['user:mine'], copy: before.macros.copy,
        'binding:2': before.macros['binding:2'], 'binding:3': before.macros['binding:3'],
      },
      haptics: { ...before.haptics, bindings: { 'base.circle': { gain: 0.6 } } },
    })
    expect(next.base).not.toBe(defaults.base)
    expect(next.macros['user:sample']).not.toBe(defaults.macros['user:sample'])
    expect(resetKeyBindings(next, defaults, null, self)).toBe(next)
  })

  it('preserves user changes to a shipped macro and private plans still in use elsewhere', () => {
    const before = draft()
    before.macros['user:sample'] = { steps: [{ delay: 20 }] }
    before.trash = { 'hold:triangle': { action: 'binding:1' } }
    const next = resetKeyBindings(before, defaults, null, self)
    expect(next.macros).toEqual(before.macros)
    expect(next.trash).toEqual(before.trash)
  })

  it('returns one app to inheritance and keeps the profile, its non-binding settings and all other profiles', () => {
    const before = draft(), next = resetKeyBindings(before, defaults, 'editor', self)
    expect(next.apps).toEqual({ ...before.apps, editor: { enabled: false, parameters: { cursorSpeed: 900 }, theme: 'mine', returnGuard: 'copy' } })
    const inherited = effective(next, 'editor')
    expect([inherited.base, inherited.macro, inherited.triggers]).toEqual([before.base, before.macro, before.triggers])
    expect(next.haptics).toEqual({ ...before.haptics, appBindings: { player: { 'base.cross': { gain: 0.8 } } } })
    expect(next.macros['binding:2']).toBeUndefined()
    expect(next.macros['binding:1']).toEqual(before.macros['binding:1'])
    expect(next.wheel).toEqual(before.wheel)
  })

  it('restores application navigation without writing it out as a custom profile', () => {
    const next = resetKeyBindings(draft(), defaults, selfApp, self)
    expect(next.apps?.[selfApp]).toEqual(self.defaults)
    expect(withoutSelf(next, self).apps?.[selfApp]).toBeUndefined()
  })

  it('leaves a missing selection or an unsupported self profile untouched', () => {
    const before = draft()
    expect(resetKeyBindings(before, defaults, 'missing', self)).toBe(before)
    expect(resetKeyBindings(before, defaults, selfApp, undefined)).toBe(before)
  })
})
