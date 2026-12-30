import { readFileSync, writeFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { expect, it } from 'vitest'
import type { Config, ConfigEnvelope } from '../contracts/config'
import { plansIn, plansOut } from '../core/keyPlans'
import { withSelf, withoutSelf } from '../core/profiles'
import { fixture } from '../test/setup'
import { revertXboxExpansion, xboxExpansion, type XboxExpansionItem } from './xboxExpansion'

// Mirror the native configuration boundary in useDSControl, including its synthetic profile.
function page(raw: ConfigEnvelope): ConfigEnvelope {
  return { ...raw, config: plansIn(withSelf(raw.config, raw.catalog.selfProfile)), defaults: plansIn(raw.defaults) }
}
function send(config: Config, raw: ConfigEnvelope) {
  return plansOut(withoutSelf(config, raw.catalog.selfProfile))
}

it('preserves native key names and excludes the synthetic profile after a serialized Xbox restore', () => {
  const { client, envelope } = fixture()
  client.dispose()
  envelope.catalog.selfProfile = { id: 'org.example.self', defaults: { base: { cross: 'pad_confirm' } }, baseSlots: [] }
  const raw = JSON.parse(JSON.stringify(envelope))
  raw.config.macros.copy = raw.defaults.macros.copy = { keys: { mac: ['PrimaryLeft', 'KeyC'], win: ['ControlLeft', 'KeyC'] } }
  const expanded = xboxExpansion(page(raw))
  expect(expanded.items.map(item => item.action)).toContain('copy')
  const loaded = page({ ...raw, config: send(expanded.config, raw) })
  const restored = revertXboxExpansion(loaded.config, JSON.parse(JSON.stringify(expanded.items)))
  expect(send(restored, raw)).toEqual(raw.config)
})

// Only the opt-in Swift test creates these fresh, private fixture folders. No real config is loaded.
const folder = process.env.DS_XBOX_PLAN_DIR
const step = process.env.DS_XBOX_PLAN_STEP
if (folder && (step === 'expand' || step === 'restore')) {
  it(`cross-checks the Swift ${step} pass using the actual shipped catalog`, () => {
    expect(basename(folder)).toMatch(/^dsx-cross-[0-9a-f-]{36}$/i)
    const read = (name: string) => JSON.parse(readFileSync(join(folder, name + '.json'), 'utf8'))
    const write = (name: string, object: unknown) =>
      writeFileSync(join(folder, name + '.json'), JSON.stringify(object), { flag: 'wx', mode: 0o600 })
    const inputs: Record<string, ConfigEnvelope> = read(step)
    for (const id of ['stock', 'custom', 'overlap']) {
      const raw = inputs[id], envelope = page(raw)
      const { config } = envelope
      if (id !== 'stock') {
        expect(config.base.triangle).toBe('binding:1')
        expect(config.macros['binding:1']).toMatchObject({ keyCodes: [51] })
        expect(config.triggers?.['chord:r1+triangle']).toBe('user:jump')
        expect(config.macros['user:jump']).toEqual({ steps: [{ open: 'com.openai.codex' }] })
        expect(config.wheel?.up?.action).toBe('user:jump')
      }
      if (step === 'expand') {
        const expanded = xboxExpansion(envelope)
        expect(expanded.items.filter(item => item.kind === 'key'), id).toHaveLength(id === 'overlap' ? 0 : 2)
        expect(expanded.items.filter(item => item.kind === 'wheel'), id).toHaveLength(id === 'stock' ? 6 : 5)
        expect(expanded.config.apps).toEqual(config.apps)
        write('items-' + id, expanded.items)
        write('expand-' + id, send(expanded.config, raw))
      } else {
        const ledger: XboxExpansionItem[] = read('items-' + id)
        expect(xboxExpansion(envelope).items, id).toEqual([])
        write('restore-' + id, send(revertXboxExpansion(config, ledger), raw))
      }
    }
  })
}
