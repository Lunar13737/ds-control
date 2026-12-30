import { afterEach, describe, expect, it } from 'vitest'
import type { Config } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { keyWords } from '../components/input-icons/KeyGlyph'
import { labelReading, layerItems } from '../components/KeyOverview'
import { fixedNotes } from '../components/MappingInspector'
import { demoForController, steps } from '../guide/steps'
import { currentLanguage, setLanguage, t } from '../i18n'
import { fixture } from '../test/setup'
import { canUseViewDictation } from './xboxGestures'

const language = currentLanguage()
const stock = (): Config => ({
  schemaVersion: 1, base: { create: 'shift_tab', touchpadHold: 'dictation', r1: 'cmd_tab' }, macro: { r1: 'slash' },
  macros: { dictation: { keyCodes: [63], mode: 'hold' } }, triggers: { 'chord:l1+r1': 'aida_toggle' },
  parameters: {}, slashText: ' /', atText: ' @',
})

afterEach(() => {
  delete window.__dsXbox
  setLanguage(language)
})

describe('Xbox desktop gestures', () => {
  it('yields the View fallback to custom buttons, chords, sequences, system gestures and voice macros', () => {
    expect(canUseViewDictation(stock())).toBe(true)
    expect(canUseViewDictation({ ...stock(), triggers: { 'chord:r1+triangle': 'user:sample' } })).toBe(true)
    for (const key of ['hold:create', 'chord:triangle+create', 'seq:create>up', 'seq:l2>create']) {
      expect(canUseViewDictation({ ...stock(), triggers: { [key]: 'copy' } })).toBe(false)
    }
    expect(canUseViewDictation({ ...stock(), input: { gestures: { 'hold:create@0.6': 'system_showApp' } } })).toBe(false)
    expect(canUseViewDictation({ ...stock(), input: { gestures: { 'hold:create@0.6': 'none' } } })).toBe(true)
    expect(canUseViewDictation({ ...stock(), base: { ...stock().base, create: 'copy' } })).toBe(false)
    expect(canUseViewDictation({ ...stock(), base: { ...stock().base, touchpadHold: 'none' } })).toBe(false)
    expect(canUseViewDictation({ ...stock(), macros: { dictation: { keyCodes: [63], mode: 'tap' } } })).toBe(false)
  })

  it('shows default long presses only in the matching profile and never saves them as custom triggers', () => {
    const f = fixture(), config = stock()
    f.envelope.catalog.readOnlyGestures.push({ id: 'r1Switcher', label: '', description: 'Switcher' })
    config.apps = {
      editor: { base: { create: 'copy' } },
      browser: { triggers: { 'chord:circle+create': 'copy' } },
      custom: { triggers: { 'hold:create': 'mouse_left', 'hold:r1': 'mouse_left' } },
    }
    const before = structuredClone(config)
    const model = { fullDraft: config, envelope: f.envelope, appName: (id: string) => id } as DSControlModel
    window.__dsXbox = true
    const holds = layerItems(model, 'hold', { base: [], macro: [] })
    const read = (key: string, scope: string | null = null) => labelReading(model, holds.find(item => item.path === 'triggers.hold:' + key)!, scope)
    expect(read('create').text).toBe(t('app.config.catalog.dictation.name'))
    expect(read('create').source).toBe(t('combos.factory.status'))
    expect(read('create', 'editor').text).toBe('')
    expect(read('create', 'browser').text).toBe('')
    expect(read('create', 'custom').reading.action).toBe('mouse_left')
    expect(read('r1').text).toBe(t('app.config.catalog.cmd_tab.name'))
    expect(read('r1', 'custom').reading.action).toBe('mouse_left')
    window.__dsXbox = false
    expect(read('create').text).toBe('')
    expect(read('r1').text).toBe('')
    expect(config).toEqual(before)
    f.client.dispose()
  })

  it.each(['zh-Hans', 'en'])('teaches separate voice holds, simultaneous AIDA and a single RB tap in %s', language => {
    setLanguage(language)
    window.__dsXbox = true
    const demo = (id: string) => demoForController(steps.find(step => step.id === id), true)!.map(beat => beat.keys)
    expect(demo('speak')).toEqual([['view'], [], ['touchpad'], []])
    expect(demo('call')).toEqual([['leftShoulder', 'rightShoulder'], []])
    expect(demo('apps')).toEqual([['rightShoulder'], []])
    expect(keyWords(t('guide.speak.keys.text'), { source: 'pad', swapConfirm: false })).toMatch(/View.+Share/)
    expect(t('guide.ask.title')).toContain('AIDA')
    expect(fixedNotes.r1).toContain('RB')
    expect(fixedNotes.touchpadHold).toContain('View')
    window.__dsXbox = false
    expect(fixedNotes.r1).toBeUndefined()
    expect(fixedNotes.touchpadHold).toBeUndefined()
  })
})
