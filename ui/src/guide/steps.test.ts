import { describe, expect, it } from 'vitest'
import { controllerInputIds } from '../contracts'
import { t } from '../i18n'
import { after, asks, blind, chapters, edited, kept, look, nothing, parse, pieces, others, over, spell, steps, type GuideState, type Seen } from './steps'

const step = (id: string) => steps.find(one => one.id === id)!
const now = (more: Partial<GuideState> = {}): GuideState => ({ ...nothing, open: true, permissions: { microphone: 'denied' }, ...more })
/** Every step's id from the first to the last on a computer that never changes. */
const path = (state: GuideState, known = false) => {
  const first = over(steps[0], state, known) ? after(steps[0], state, known) : steps[0], ids = [first.id]
  for (let at = first; at !== steps[steps.length - 1];) { at = after(at, state, known); ids.push(at.id) }
  return ids
}
/** Whether the step is done after these states, one after another; the first is what it began in. */
const plays = (id: string, ...states: Partial<GuideState>[]) => {
  let seen: Seen = { was: now(states[0]), had: {} }
  return states.map(more => { const state = now(more); seen = look(seen, state); return step(id).done!(state, seen) })
}

describe('the steps of the first-run guide', () => {
  it('goes through everything on a new Mac, and only what is missing elsewhere', () => {
    expect(path(now())).toEqual(steps.map(one => one.id).filter(id => id !== 'language' && id !== 'driver' && id !== 'parts' && id !== 'chrome' && id !== 'update'))
    expect(path(now({ pad: true })).slice(0, 7)).toEqual(['hi', 'pair', 'on', 'perm', 'parts', 'move', 'right'])
    expect(path(now({ driver: 'missing' }))).toContain('driver')
    expect(path(now({ driver: 'ready', doubao: true, pad: true, github: 'ready', permissions: { microphone: 'authorized' } }), true)).toEqual(['hi', 'what', 'key', 'mic', 'speak', 'send', 'edit', 'apps', 'reach', 'zoom', 'memo', 'keyboard', 'more', 'agent', 'call', 'ask'])
    // The language only where it was never chosen, and then before anything is said.
    expect(path(now({ asks: true })).slice(0, 2)).toEqual(['language', 'hi']); expect(path(now({ asks: true }), true)[0]).toBe('language')
    expect(path(now({ github: 'signedOut' }))).toContain('github')
    // Only with a browser that can take it, and as long as it is not connected.
    expect(path(now({ browser: 'Google Chrome' }))).toContain('chrome'); expect(path(now({ browser: 'Google Chrome', linked: true }))).not.toContain('chrome')
    // One left from before an update is loaded again; between the two it is not there at all.
    expect(path(now({ browser: 'Google Chrome', linked: true, outdated: 'Google Chrome' }))).toContain('chrome')
    expect(plays('chrome', { linked: true, outdated: 'Google Chrome' }, { linked: false }, { linked: true })).toEqual([false, false, true])
  })
  it('begins with pairing, connected or not, and looks for it again once it can be seen', () => {
    const at = (id: string) => steps.indexOf(step(id))
    expect(steps.slice(0, 4).map(one => one.id)).toEqual(['language', 'hi', 'pair', 'on'])
    // Without Input Monitoring a Mac does not let DS Control see it.
    expect(at('pair')).toBeLessThan(at('perm')); expect(at('perm')).toBeLessThan(at('seen'))
    // Connected, both are only shown, unless it is known already; pressing the keys cuts it off, and it is waited for.
    for (const id of ['pair', 'on']) { expect(over(step(id), now({ pad: true }), false)).toBe(false); expect(over(step(id), now({ pad: true }), true)).toBe(true); expect(t.has('guide', `${id}.linked.title`)).toBe(true) }
    expect(plays('pair', { pad: true }, { pad: true }, { pad: false }, { pad: true })).toEqual([false, false, false, true])
    expect(at('home')).toBeLessThan(at('off'))
    expect(blind(now({ permissions: { inputMonitoring: 'needsRestart' } }))).toBe(true); expect(blind(now())).toBe(false)
  })
  it('asks for keys the model has, each with its words', () => {
    for (const { id, keys } of asks) {
      for (const what of ['title', 'text']) expect(t.has('guide', `parts.${id}.${what}`), id).toBe(true)
      for (const key of keys) expect(controllerInputIds).toContain(key)
    }
  })
  it('waits for something to happen now, not for what was so already', () => {
    expect(plays('home', { app: true }, { app: true }, { app: false }, { app: true })).toEqual([false, false, false, true])
    expect(plays('memo', {}, { recording: true }, { recording: false })).toEqual([false, false, true])
    // Over the app in front Reach comes and goes; another app takes the keyboard, if the guide had it.
    expect(plays('reach', {}, { picking: true }, { picking: false })).toEqual([false, false, true])
    expect(plays('apps', { front: false }, { front: true }, { front: false })).toEqual([false, false, true])
    expect(plays('call', { open: true }, { open: false }, { open: true })).toEqual([false, false, true])
    expect(plays('perm', { permissions: { a: 'authorized', b: 'needsRestart' } }, { permissions: { a: 'authorized', b: 'authorized' } })).toEqual([false, true])
  })
  it('comes back to where it was', () => {
    for (const one of steps) for (const known of [false, true]) expect(parse(kept(one, known))).toEqual({ step: one, known })
    expect(parse('gone').step).toBe(steps[0])
  })
  it('has the words of every step, and shows keys the model has', () => {
    for (const { id, done, demo, drills, chapter } of steps) {
      if (id === 'update') { for (const phase of ['offer', 'loading', 'installing', 'failed']) expect(t.has('guide', `update.${phase}.title`), phase).toBe(true) } else if (id !== 'driver' && id !== 'parts' && !drills) expect(t.has('guide', `${id}.title`), id).toBe(true)
      if (done && id !== 'ask') expect(t.has('guide', `${id}.ok.title`), id).toBe(true)
      if (demo) expect(t.has('guide', `${id}.keys.text`), id).toBe(true)
      for (const drill of drills ?? []) for (const what of ['title', 'text', 'label', 'keys.text']) expect(t.has('guide', `${id}.${drill.id}.${what}`), `${id}.${drill.id}`).toBe(true)
      if (drills) expect(t.has('guide', `${id}.ok.title`), id).toBe(true)
      expect(t.has('guide', `chapter.${chapter}.name`)).toBe(true)
      for (const beat of [...demo ?? [], ...(drills ?? []).flatMap(drill => drill.demo)]) for (const key of beat.keys) expect(controllerInputIds).toContain(key)
    }
    expect(steps.map(one => chapters.indexOf(one.chapter))).toEqual(steps.map(one => chapters.indexOf(one.chapter)).sort())
  })
  it('knows what was done to the words, and has the words of the other keys', () => {
    const drills = step('edit').drills!.map(drill => drill.id)
    const input = (inputType: string) => edited(new InputEvent('input', { inputType }))
    expect(['deleteContentBackward', 'historyUndo', 'historyRedo'].map(input)).toEqual(drills.slice(0, 3))
    // The clipboard says so itself; what it does to the box is no deletion.
    expect(['deleteByCut', 'insertFromPaste', 'insertText'].map(input)).toEqual(['', '', ''])
    expect(['copy', 'cut', 'paste'].map(type => edited(new Event(type)))).toEqual(drills.slice(4))
    for (const name of others) for (const what of ['label', 'keys.text']) expect(t.has('guide', `more.${name}.${what}`), name).toBe(true)
  })
  it('spells the voice keys as the keyboard has them', () => {
    const name = (id: string) => `<${id}>`
    expect(spell('fn', name)).toBe('Fn')
    expect(spell('rightalt+space', name)).toBe('<rightOption> + <space>')
    expect(spell('', name)).toBe('')
  })
  it('says a line without losing any of it', () => {
    for (const line of [t('guide.hi.title'), t('guide.pair.title'), 'Hold L1, then  ↓.']) expect(pieces(line).join('')).toBe(line)
  })
})
