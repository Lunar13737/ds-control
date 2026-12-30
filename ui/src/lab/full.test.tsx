// ST-13 · 实验室全屏与骰子保真 (STAGE tasks.md ST-13, acceptance F7). Going full screen, putting the options away, turning
// small pages and coming back keep the one scene: the same canvas element (`useStageHost`), the same 3D view (never
// disposed and rebuilt), the same simulated dice where they lay, the same history and settings, and one loop per scene.
// Only the GPU boundary is substituted (test/setup.ts); the bridge is a stand-in for the App (labRead / labCapture).
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { BridgeClient } from '../bridge'
import { BridgeProvider } from '../workshop/bridge'
import { gpuBoundary } from '../test/setup'
import type { LabSampleRow } from '../contracts/lab'
import { DiceWorld } from './dice/physics'
import { Stroke } from './scene'
import { LabView } from './LabView'
import { t } from '../i18n'

const OFF = t('lab.trigger.off.name')

/** The App's side: what `labRead` answers next, and every request the page made. */
function app() {
  const sent: { type: string; payload: Record<string, unknown> }[] = []
  const state = { capturing: true, transport: 'usb' as string | null, samples: [] as LabSampleRow[] }
  const client = {
    isActive: true,
    request: async (type: string, payload: Record<string, unknown> = {}) => {
      sent.push({ type, payload })
      if (type === 'labRead') { const samples = state.samples; state.samples = []; return { capturing: state.capturing, samples, dropped: 0, transport: state.transport } }
      if (type === 'labCapture') return { capturing: !!payload.on }
      if (type === 'labEvent') return { played: true }
      if (type === 'physicalConfirmState') return { active: false, sticks: { left: { x: 0, y: 0 }, right: { x: 0, y: 0 } }, triggers: { l2: 0, r2: 0 }, inRange: { left: false, right: false, l2: false, r2: false }, progress: 0, remaining: 0, gesture: { magnitude: 0.8, tolerance: 20, band: [0.4, 0.8] } }
      if (type === 'physicalConfirmTrial') return { started: true }
      return {}
    },
  } as unknown as BridgeClient
  return { client, sent, state }
}

/** A report lying still (1 g down the face), with the touchpad and L2 as given. */
const row = (more: Partial<{ r2: number; l2: number; touch: [number, number] | null; shake: number }> = {}): LabSampleRow =>
  [0, more.shake ?? 0, 0, 0, 0, 0, 1, more.r2 ?? 0, 0, 0, 0, 0, more.touch?.[0] ?? 0, more.touch?.[1] ?? 0, more.touch ? 1 : 0, more.l2 ?? 0]

// Frames by hand: each pending callback is kept with its name (the experiment's `loop`, a stage's `tick`), so a test can
// say how many loops run.
let pending = new Map<number, FrameRequestCallback>(), next = 1, clock = 0
beforeEach(() => {
  pending = new Map(); next = 1; clock = 0
  vi.spyOn(window, 'requestAnimationFrame').mockImplementation(callback => { const id = next++; pending.set(id, callback); return id })
  vi.spyOn(window, 'cancelAnimationFrame').mockImplementation(id => { pending.delete(id) })
  vi.spyOn(performance, 'now').mockImplementation(() => clock)
  Element.prototype.setPointerCapture ??= () => undefined
})
afterEach(() => { vi.restoreAllMocks() })

const loops = (name: string) => [...pending.values()].filter(callback => callback.name === name).length
/** One frame (16 ms), and what the App answers in it. */
async function frames(count = 1) {
  for (let index = 0; index < count; index++) {
    clock += 16
    const now = [...pending.entries()]; pending = new Map([...pending].filter(([id]) => !now.some(([seen]) => seen === id)))
    await act(async () => { for (const [, callback] of now) callback(clock); await Promise.resolve(); await Promise.resolve() })
  }
}

/** Every simulated box the dice page makes; the dice are the first one's bodies. */
function worlds() {
  const made: DiceWorld[] = []
  const advance = DiceWorld.prototype.advance
  const spy = vi.spyOn(DiceWorld.prototype, 'advance').mockImplementation(function (this: DiceWorld, seconds, drives) { if (!made.includes(this)) made.push(this); return advance.call(this, seconds, drives) })
  return { made, spy }
}
/** The dropdown block: its head, then the option. */
function pick(where: HTMLElement, label: string, option: string) {
  act(() => { fireEvent.click(within(where).getByRole('combobox', { name: label })) })
  act(() => { fireEvent.click(screen.getByRole('option', { name: option })) })
}
const pose = (world: DiceWorld) => world.bodies.map(body => [...body.p.toArray(), ...body.q.toArray()])

function lab() {
  const bridge = app()
  const view = render(<BridgeProvider client={bridge.client}><LabView /></BridgeProvider>)
  const open = (name: string) => act(() => { fireEvent.click(screen.getByRole('tab', { name })) })
  /** The page's own scene (the full screen's dialog stands inside the page's DOM too). */
  const own = (name: string) => page(name).querySelector<HTMLElement>('.b-scene:not([data-full])')!
  const page = (name: string) => view.container.querySelector<HTMLElement>(`section.lab-body-panel[aria-label="${name}"]`)!
  const dialog = () => document.querySelector<HTMLDialogElement>('dialog.b-full')
  const press = (name: string, within_: HTMLElement = document.body) => act(() => { fireEvent.click(within(within_).getByRole('button', { name })) })
  return { ...bridge, view, open, page, own, dialog, press }
}

describe('ST-13 掷骰子：全屏、收起、切页都是同一个场景', () => {
  it('moves the one canvas into full screen and back, mid-throw, with the dice where they were', async () => {
    const box = worlds()
    const { open, page, own, dialog, press } = lab()
    open('掷骰子')
    await frames(3)
    const stage = page('掷骰子').querySelector<HTMLElement>('.lab-stage')!
    const canvas = stage.querySelector('canvas')!
    expect(canvas).toBeTruthy()
    const world = box.made[0]
    const throws = vi.spyOn(world, 'toss'), resets = vi.spyOn(world, 'reset')
    // A throw, and full screen while the dice are still in the air.
    press('掷一次', page('掷骰子'))
    await frames(4)
    expect(world.settled).toBe(false)
    const before = pose(world)
    press('全屏', page('掷骰子'))
    const full = dialog()!
    expect(full).toBeTruthy()
    // The same element, the same canvas, now in the full screen's frame; the page's frame is empty meanwhile.
    expect(full.querySelector('.lab-stage')).toBe(stage)
    expect(stage.querySelector('canvas')).toBe(canvas)
    expect(own('掷骰子').querySelector('.lab-stage')).toBeNull()
    // Nothing was thrown again or reset; the dice are where they were until the next frame moves them.
    expect(pose(world)).toEqual(before)
    expect(throws).toHaveBeenCalledTimes(1)
    expect(resets).not.toHaveBeenCalled()
    // One simulation loop, one view: going full screen started no second one and disposed nothing.
    expect(loops('loop')).toBe(1)
    expect(loops('tick')).toBeLessThanOrEqual(1)
    expect(gpuBoundary.disposed).toBe(0)
    await frames(2)
    expect(box.made).toEqual([world])
    // Out again (the sheet's 退出全屏): back in the page's frame, still the same canvas.
    press('退出全屏', full)
    expect(dialog()).toBeNull()
    expect(own('掷骰子').querySelector('.lab-stage')).toBe(stage)
    expect(stage.querySelector('canvas')).toBe(canvas)
    // And in once more.
    press('全屏', page('掷骰子'))
    expect(dialog()!.querySelector('canvas')).toBe(canvas)
    expect(loops('loop')).toBe(1)
    expect(resets).not.toHaveBeenCalled()
    expect(gpuBoundary.disposed).toBe(0)
  })

  it('keeps the material, the box, the history and the physics across full screen and putting the options away', async () => {
    const box = worlds()
    const { open, page, own, dialog, press, view } = lab()
    open('掷骰子')
    await frames(2)
    const stage = page('掷骰子').querySelector<HTMLElement>('.lab-stage')!
    const side = () => within(page('掷骰子'))
    pick(page('掷骰子'), '骰子材质', '蓝宝石')
    pick(page('掷骰子'), '盒子材质', '木头')
    const world = box.made[0]
    const tuning = { ...world.tuning }
    // A throw comes to rest: one line of history.
    press('掷一次', page('掷骰子'))
    for (let index = 0; index < 600 && !world.settled; index++) await frames(1)
    await frames(2)
    expect(world.settled).toBe(true)
    const history = () => (document.querySelector<HTMLTextAreaElement>('textarea[aria-label="历史读数"]')?.value ?? '')
    const lines = history()
    expect(lines).not.toBe('')
    const rest = pose(world)
    // Options away: the column leaves the DOM, the scene stays; the section bar has the way back and 全屏.
    press('收起选项', view.container)
    expect(page('掷骰子').querySelector('.b-scene[data-folded]')).toBeTruthy()
    expect(page('掷骰子').querySelector('.b-scene-side')).toBeNull()
    expect(own('掷骰子').querySelector('.lab-stage')).toBe(stage)
    // Full screen from the bar: the options are the sheet there, with what was chosen.
    press('全屏', view.container.querySelector<HTMLElement>('.b-sections-end')!)
    const full = within(dialog()!)
    expect(full.getByRole<HTMLSelectElement>('combobox', { name: '骰子材质' }).value).toBe('sapphire')
    expect(full.getByRole<HTMLSelectElement>('combobox', { name: '盒子材质' }).value).toBe('wood')
    expect(full.getByRole<HTMLTextAreaElement>('textbox', { name: '历史读数' }).value).toBe(lines)
    expect(dialog()!.querySelector('.lab-stage')).toBe(stage)
    await frames(3)
    expect(pose(world)).toEqual(rest)
    expect(world.tuning).toEqual(tuning)
    press('退出全屏', dialog()!)
    press('展开选项', view.container)
    expect(side().getByRole<HTMLSelectElement>('combobox', { name: '骰子材质' }).value).toBe('sapphire')
    expect(history()).toBe(lines)
    expect(box.made).toEqual([world])
    expect(gpuBoundary.disposed).toBe(0)
  })

  it('turning small pages stops the loop and releases the capture; turning back carries on with the same dice', async () => {
    const box = worlds()
    const { open, page, own, dialog, press, sent } = lab()
    open('掷骰子')
    await frames(2)
    const stage = page('掷骰子').querySelector<HTMLElement>('.lab-stage')!
    const world = box.made[0]
    press('掷一次', page('掷骰子'))
    await frames(3)
    press('全屏', page('掷骰子'))
    // Another small page mid-throw (L2 / R2 on the bar, or a click): full screen ends, the loop and the capture stop.
    const before = sent.length
    open('物理确认')
    expect(dialog()).toBeNull()
    expect(loops('loop')).toBe(0)
    expect(sent.slice(before)).toContainEqual({ type: 'labCapture', payload: { on: false } })
    const away = pose(world)
    await frames(3)
    expect(pose(world)).toEqual(away)
    // Back: the same element and world, one loop, the touchpad taken again.
    open('掷骰子')
    await frames(2)
    expect(own('掷骰子').querySelector('.lab-stage')).toBe(stage)
    expect(box.made).toEqual([world])
    expect(loops('loop')).toBe(1)
    expect(sent.some(one => one.type === 'labCapture' && one.payload.on && one.payload.touch)).toBe(true)
    expect(gpuBoundary.disposed).toBe(0)
  })

  it('the touchpad, the mouse and L2 + R2 reach the same world in full screen; a lost controller lets go and a found one carries on', async () => {
    const box = worlds()
    const { open, page, dialog, press, state } = lab()
    open('掷骰子')
    await frames(2)
    const world = box.made[0]
    press('全屏', page('掷骰子'))
    const touches = vi.spyOn(world, 'touch')
    // A finger on the touchpad: a point of the floor.
    state.samples = [row({ touch: [0.5, -0.5] })]
    await frames(2)
    expect(touches.mock.calls.some(([point]) => point !== null && point.x > 0 && point.y < 0)).toBe(true)
    // L2 + R2 held: the drive says weightless (上抛).
    state.samples = [row({ l2: 0.9, r2: 0.9 })]
    await frames(2)
    expect(box.spy.mock.calls.some(([, drives]) => drives?.some(drive => drive.floatHeld))).toBe(true)
    // The mouse held down on the box is a finger too (full screen's frame).
    const arena = dialog()!.querySelector<HTMLElement>('[data-arena="dice"]')!
    act(() => { fireEvent.pointerDown(arena, { button: 0, clientX: 10, clientY: 10, pointerId: 1 }) })
    act(() => { fireEvent.pointerUp(arena, { pointerId: 1 }) })
    // Lost (no transport): every input lets go — no finger, no float — and 握姿校平 waits for a controller.
    state.samples = [row({ touch: [0.2, 0.2], l2: 0.9, r2: 0.9 })]
    await frames(1)
    state.transport = null
    await frames(2)
    expect(touches.mock.calls.at(-1)?.[0]).toBeNull()
    expect(box.spy.mock.calls.at(-1)?.[1]?.some(drive => drive.floatHeld)).toBe(false)
    for (let index = 0; index < 70; index++) await frames(1)
    expect(within(dialog()!).getByRole('switch', { name: '握姿校平' })).toHaveProperty('disabled', true)
    // Found again: samples flow, the same world goes on.
    state.transport = 'bluetooth'
    state.samples = [row()]
    await frames(2)
    expect(within(dialog()!).getByRole('switch', { name: '握姿校平' })).toHaveProperty('disabled', false)
    expect(box.made).toEqual([world])
    expect(loops('loop')).toBe(1)
  })
})

describe('ST-13 空中作画：全屏和收起不重画', () => {
  it('keeps the canvas, the pen and the trigger feel; one loop', async () => {
    const { open, page, own, dialog, press, view } = lab()
    open('空中作画')
    await frames(2)
    const stage = page('空中作画').querySelector<HTMLElement>('.lab-stage')!
    const canvas = stage.querySelector('canvas')!
    expect(canvas).toBeTruthy()
    pick(page('空中作画'), 'R2 手感', OFF)
    press('收起选项', view.container)
    expect(own('空中作画').querySelector('.lab-stage')).toBe(stage)
    press('全屏', view.container.querySelector<HTMLElement>('.b-sections-end')!)
    expect(dialog()!.querySelector('canvas')).toBe(canvas)
    expect(within(dialog()!).getByRole<HTMLSelectElement>('combobox', { name: 'R2 手感' }).value).toBe('off')
    expect(loops('loop')).toBe(1)
    press('退出全屏', dialog()!)
    expect(own('空中作画').querySelector('canvas')).toBe(canvas)
    expect(gpuBoundary.disposed).toBe(0)
  })
})

describe('ST-13 物理确认：独立的安全试验', () => {
  it('only asks for a trial that confirms nothing, and has no options to put away', async () => {
    const { open, sent, press, view } = lab()
    open('物理确认')
    expect(view.container.querySelector('.b-sections-end')).toBeNull()
    await act(async () => { await Promise.resolve() })
    press('试一次')
    await act(async () => { await Promise.resolve() })
    const confirm = sent.filter(one => one.type.startsWith('physicalConfirm')).map(one => one.type)
    expect(confirm).toContain('physicalConfirmTrial')
    expect(new Set(confirm)).toEqual(new Set(['physicalConfirmState', 'physicalConfirmTrial']))
  })
})

describe('Xbox Lab with only a stick and trigger stream', () => {
  beforeEach(() => { window.__dsXbox = true })
  afterEach(() => { delete window.__dsXbox })
  const xboxRow = (time: number, lx = 0, ly = 0, rt = 0, rx = 0, ry = 0, lt = 0): LabSampleRow =>
    [time, 0, 0, 0, 0, 0, 0, rt, lx, ly, rx, ry, 0, 0, 0, lt]

  it('draws a stroke without calibration, pressure changes width, and disconnect lifts the pen', async () => {
    const ink = vi.spyOn(Stroke.prototype, 'add')
    const { open, state, sent, page } = lab()
    open('空中作画')
    await frames(2)
    expect(screen.queryByRole('tab', { name: '物理确认' })).toBeNull()
    expect(screen.queryByRole('button', { name: '重新校准' })).toBeNull()
    expect(page('空中作画').textContent).toContain(t('xbox.lab.air.speed.label'))
    expect(sent.filter(call => call.type === 'labCapture' && call.payload.on).map(call => call.payload.effect)).toEqual(['off'])
    state.samples = [xboxRow(0), xboxRow(0.01, 1, 0, 0.2), xboxRow(0.02, 1, 0, 1)]
    await frames(2)
    expect(ink).toHaveBeenCalledTimes(2)
    expect(ink.mock.calls[1][1]).toBeGreaterThan(ink.mock.calls[0][1])
    expect(ink.mock.calls[1][0].distanceTo(ink.mock.calls[0][0])).toBeGreaterThan(0)
    const strokes = () => sent.filter(call => call.type === 'labEvent' && String(call.payload.name).startsWith('lab-stroke')).map(call => call.payload.name)
    expect(strokes()).toEqual(['lab-stroke-start'])
    state.transport = null
    await frames(2)
    expect(strokes()).toEqual(['lab-stroke-start', 'lab-stroke-end'])
    state.transport = 'bluetooth'
    state.samples = [xboxRow(0.03, 1, 0, 1)]
    await frames(2)
    expect(ink).toHaveBeenCalledTimes(2)
    state.samples = [xboxRow(0.04), xboxRow(0.05, 0, 1, 0.5)]
    await frames(2)
    expect(ink).toHaveBeenCalledTimes(3)
    expect(strokes().at(-1)).toBe('lab-stroke-start')
    const canvas = page('空中作画').querySelector('canvas')
    act(() => { window.dispatchEvent(new CustomEvent('ds-xbox', { detail: false })) })
    expect(screen.getByRole('tab', { name: '物理确认' })).toBeTruthy()
    expect(page('空中作画').querySelector('canvas')).toBe(canvas)
    expect(loops('loop')).toBe(1)
  })

  it('flicks and nudges dice, holds them with both triggers and releases on loss', async () => {
    const box = worlds()
    const { open, sent, state } = lab()
    open('掷骰子')
    await frames(2)
    expect(screen.queryByRole('switch', { name: '握姿校平' })).toBeNull()
    expect(sent.some(call => call.type === 'labCapture' && call.payload.touch)).toBe(false)
    const world = box.made[0], toss = vi.spyOn(world, 'toss')
    state.samples = [xboxRow(0), xboxRow(0.01, 1), xboxRow(0.02, 1, 0, 0, 0.8, -0.6)]
    await frames(2)
    expect(toss).toHaveBeenCalledTimes(1)
    expect(world.finger!.p.x).toBeGreaterThan(0)
    expect(world.finger!.p.y).toBeLessThan(0)
    state.samples = [xboxRow(0.03), xboxRow(0.04, 0, 0, 0.9, 0, 0, 0.8)]
    await frames(3)
    expect(toss).toHaveBeenCalledTimes(2)
    expect(world.gravity).toBe(0)
    state.transport = null
    await frames(2)
    expect(world.gravity).toBeGreaterThan(0)
    expect(world.finger).toBeNull()
    expect(sent.filter(call => call.type === 'labEvent' && call.payload.name === 'lab-dice-throw')).toHaveLength(2)
  })
})
