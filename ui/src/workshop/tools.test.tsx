// ST-12 · 音圈、扳机、灯光、滤镜 on the edit canvas, driven through the whole App with the controller only (the bridge's
// `pad` events): edit, try, save and give up in each; opening something else over unsaved work asks; turning to another
// tool stops what was on the controller for a trial; the filter chain is turned on, reordered, put back and read back.
import { act } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import { accessibleName, mountApp, pageStops, stageFixture, standing, unreached, walkDown, type PadRig } from '../test/padRig'
import { settingValue } from '../settings/SettingRows'
import { currentChain, setCurrentChain } from '../filter/current'
import { t } from '../i18n'

const settle = async (ms = 60) => { await act(async () => { await new Promise(resolve => setTimeout(resolve, ms)) }) }
let rig: PadRig
afterEach(() => { rig.client.dispose(); setCurrentChain([]) })

async function open(section: string) {
  const native = stageFixture()
  native.snapshot.connection = { ...native.snapshot.connection, state: 'connected' }
  rig = await mountApp(native)
  await rig.open('工坊', section); rig.mode()
  await rig.pad('down'); await settle()   // the first press only shows the focus ring (spec 5.8)
  return native
}
const stop = (name: string) => {
  const found = pageStops().find(element => accessibleName(element).startsWith(name))
  if (!found) throw new Error(`no stop ${name}: ${pageStops().map(accessibleName).join(' | ')}`)
  return found
}
/** Stands on a stop (the walk test proves ↓ reaches every one) and presses keys on the controller. */
const on = async (element: HTMLElement, ...keys: Parameters<PadRig['pad']>[0][]) => { act(() => element.focus()); for (const key of keys) await rig.pad(key) }
const press = (name: string) => on(stop(name), 'confirm')
const off = (name: string) => stop(name).matches(':disabled, [aria-disabled="true"]')
const sent = (type: string) => rig.messages.filter(message => message.type === type)
const cues = () => sent('workshopEvent').map(message => message.payload.name)
const page = () => document.querySelector<HTMLElement>('[data-pad-section]:not([hidden]) [data-layout="canvas"]')!
const giveUp = t('workshop.discard.action')
const stored = (native: ReturnType<typeof stageFixture>, path: string) => settingValue(native.envelope.config, path) as Record<string, never> | undefined

describe('ST-12: every tool is one edit canvas with its numbers beside it', () => {
  for (const [section, inside] of [['音圈', '.haptic-lanes'], ['扳机', '.trigger-curve'], ['灯光', '.light-picture'], ['滤镜', '.controller-scene-shell']] as const) it(section, async () => {
    await open(section)
    expect(page().querySelector(`.b-editcanvas ${inside}`)).toBeTruthy()
    expect(page().querySelector('.b-editcanvas-side')).toBeTruthy()
    expect(page().querySelector('.b-editcanvas-foot .b-action-row[data-spread]')).toBeTruthy()
  })
})

describe('ST-12: 音圈 with the controller', () => {
  it('move a point, hear it, give up; move it again and save', async () => {
    const native = await open('音圈')
    const lane = page().querySelector<HTMLElement>('.haptic-lane-amp')!
    const before = lane.getAttribute('aria-label')
    await on(lane, 'confirm', 'down', 'back')
    expect(lane.getAttribute('aria-label')).not.toBe(before)
    await settle(400)
    expect(sent('hapticPreview')).toHaveLength(1)   // the hand feels the change once it settles
    await press(giveUp)
    expect(lane.getAttribute('aria-label')).toBe(before)
    expect(off(giveUp)).toBe(true)
    expect(cues().at(-1)).toBe('workshop-undo')
    await settle(400)
    expect(sent('hapticPreview')).toHaveLength(1)   // giving up only redraws: one press, one cue
    await press(t('haptics.studio.play.action'))
    expect(sent('hapticPreview')).toHaveLength(2)
    await on(lane, 'confirm', 'down', 'back')
    await press(t('action.save.action')); await settle()
    expect(Object.keys(stored(native, 'haptics.cues') ?? {})).toEqual(['wood'])
    expect(off(giveUp)).toBe(true)
  })
  it('a change still waiting to play is not played over another tool', async () => {
    await open('音圈')
    await on(page().querySelector<HTMLElement>('.haptic-lane-amp')!, 'confirm', 'down', 'back')
    await rig.pad('nextSection'); await settle(400)
    expect(sent('hapticPreview')).toHaveLength(0)
  })
})

describe('ST-12: 扳机 with the controller', () => {
  const lifted = async () => { await on(page().querySelector<HTMLElement>('.trigger-curve')!, 'confirm', 'up') }
  it('preserves a trigger draft during an Xbox connection without offering incompatible previews', async () => {
    await open('扳机')
    const curve = page().querySelector<HTMLElement>('.trigger-curve')!
    const family = (xbox: boolean) => act(() => { window.dispatchEvent(new CustomEvent('ds-xbox', { detail: xbox })) })
    const tab = (name: string) => [...document.querySelectorAll<HTMLElement>('[data-pad-sections] [role="tab"]')].find(item => item.textContent === name)
    try {
      await lifted()
      await rig.pad('back')
      expect(off(giveUp)).toBe(false)
      const before = curve.getAttribute('aria-label')
      family(true)
      await settle()
      expect(tab(t('workshop.tool.trigger.name'))).toBeUndefined()
      expect(tab(t('workshop.tool.light.name'))).toBeUndefined()
      expect(curve.closest('[hidden]')).toBeTruthy()
      act(() => { tab(t('workshop.tool.haptic.name'))!.click() })
      expect(document.body.textContent).toContain(t('xbox.workshop.haptic.hint'))
      await rig.pad('nextTab')
      await settle()
      expect(document.body.textContent).toContain(t('workshop.unsaved.question', { tool: '扳机' }))
      await rig.pad('back')
      family(false)
      await settle()
      expect(tab(t('workshop.tool.trigger.name'))).toBeTruthy()
      expect(document.querySelector('.trigger-curve')).toBe(curve)
      expect(curve.getAttribute('aria-label')).toBe(before)
    } finally { family(false) }
  })

  it('pick up the curve (on both triggers), move a point, put it down, give up; again and save', async () => {
    const native = await open('扳机')
    const curve = page().querySelector<HTMLElement>('.trigger-curve')!, before = curve.getAttribute('aria-label')
    await lifted()
    expect(sent('triggerAudition').at(-1)!.payload).toMatchObject({ l2: { type: 'forceCurve' }, r2: { type: 'forceCurve' } })
    await rig.pad('back')
    expect(sent('triggerAudition').at(-1)!.payload).toEqual({ l2: null, r2: null })
    await press(giveUp)
    expect(curve.getAttribute('aria-label')).not.toBe('')
    expect(before).toContain('2.0')
    expect(curve.getAttribute('aria-label')).toContain('2.0')
    expect(off(giveUp)).toBe(true)
    await lifted(); await rig.pad('back')
    await press(t('trigger.save.action')); await settle()
    expect(Object.keys(stored(native, 'triggerEffects.library') ?? {})).toEqual(['effect-1'])
  })
  it('a page turn while it is picked up takes the effect off both triggers', async () => {
    await open('扳机')
    await lifted()
    await rig.pad('nextTab'); await settle()
    expect(sent('triggerAudition').at(-1)!.payload).toEqual({ l2: null, r2: null })
  })
})

describe('ST-12: 灯光 with the controller', () => {
  const effect = () => page().querySelector('.b-editcanvas-hint')!.textContent
  it('change the effect (shown on the controller at once), give up, change it again and save', async () => {
    const native = await open('灯光')
    expect(sent('lightPreview').at(-1)!.payload.look).toMatchObject({ effect: 'breathe' })
    await press(t('light.effect.solid.name'))
    expect(effect()).toBe(t('light.effect.solid.name'))
    expect(sent('lightPreview').at(-1)!.payload.look).toMatchObject({ effect: 'solid' })
    await press(giveUp)
    expect(effect()).toBe(t('light.effect.breathe.name'))
    await press(t('light.effect.solid.name'))
    await press(t('light.save.action', { name: '正常' })); await settle()
    expect(stored(native, 'light.states')).toMatchObject({ normal: { effect: 'solid', color: '#004dff' } })
    expect(off(giveUp)).toBe(true)
  })
  it('turning to another tool gives the controller its own light back', async () => {
    await open('灯光')
    await rig.pad('nextSection'); await settle()
    expect(sent('lightPreview').at(-1)!.payload.look).toBeNull()
  })
})

describe('ST-12: 滤镜 with the controller', () => {
  const ids = () => currentChain().map(step => step.id)
  it('layers on one by one, reordered, read back as written, then put back as it was', async () => {
    const native = await open('滤镜')
    expect(off(t('filter.restore.action'))).toBe(true)
    await press(t('filter.comic.name')); await press(t('filter.oil.name')); await settle()
    expect(ids()).toEqual(['comic', 'oil'])
    await press(t('filter.step.later.action')); await settle()
    expect(ids()).toEqual(['oil', 'comic'])
    expect((native.snapshot.filter as unknown as { id: string }[]).map(step => step.id)).toEqual(['oil', 'comic'])
    await press(t('filter.oil.name')); await settle()
    expect(ids()).toEqual(['comic'])
    await press(t('filter.restore.action')); await settle()
    expect(ids()).toEqual([])
    expect(native.snapshot.filter).toEqual([])
  })
  it('↓ reaches every layer: its order buttons and its numbers', async () => {
    rig = await mountApp(stageFixture()); await rig.open('工坊', '滤镜'); rig.mode()   // a fresh walk: nothing remembered on the page
    act(() => setCurrentChain([{ id: 'comic', params: {} }, { id: 'oil', params: {} }]))
    const height = window.innerHeight
    Object.defineProperty(window, 'innerHeight', { configurable: true, value: 100_000 })
    try { expect(unreached((await walkDown(rig)).seen)).toEqual([]) }
    finally { Object.defineProperty(window, 'innerHeight', { configurable: true, value: height }) }
  })
  it('a number being dragged when the page is turned is not left on', async () => {
    const native = await open('滤镜')
    await press(t('filter.comic.name')); await settle()
    const slider = page().querySelector<HTMLElement>('.b-editcanvas-side [role="slider"], .b-editcanvas-side input[type="range"]')!
    const before = JSON.stringify(currentChain())
    await on(slider, 'confirm', 'left')
    expect(JSON.stringify(currentChain())).not.toBe(before)
    await rig.pad('nextSection'); await settle()
    // What is drawn is what is stored: `{ id, params }` on the page, flat in config.json.
    expect(native.snapshot.filter).toEqual(currentChain().map(step => ({ id: step.id, ...step.params })))
  })
})

describe('ST-12: opening something else over unsaved work asks first', () => {
  it('灯光: another state asks; 「不」 keeps the change', async () => {
    await open('灯光')
    await press(t('light.effect.solid.name'))
    await press(t('light.state.label'))
    const option = [...document.querySelectorAll<HTMLElement>('[role="option"]')].find(item => item.textContent?.includes('提醒中'))!
    act(() => option.click()); await settle()
    expect(document.body.textContent).toContain(t('workshop.unsaved.question', { tool: '灯光' }))
    await rig.pad('back'); await settle()
    expect(page().querySelector('.b-editcanvas-title')!.textContent).toBe('正常')
    expect(page().querySelector('.b-editcanvas-hint')!.textContent).toBe(t('light.effect.solid.name'))
    expect(standing()).toBeTruthy()
  })
})
