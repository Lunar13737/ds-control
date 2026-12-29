import { afterEach, vi } from 'vitest'
import { act, cleanup, configure, fireEvent, screen, within } from '@testing-library/react'
// How long `waitFor` / `findBy…` wait for something that happens on its own time (a poll every 500 ms, a frame). The
// default 1 s ran out on a busy machine while the thing was on its way (fix-flaky-walk); a wait that never comes still
// fails, only later.
configure({ asyncUtilTimeout: 5000 })
import { BridgeClient } from '../bridge'
import { forgetSections } from '../components/Sections'
import { forgetDualSense } from '../core/dualsenseModel'
import type { Config, ConfigEnvelope, KeyFactsReply, Snapshot } from '../contracts'
import { describeKeys } from '../preview/keyFacts'
const gpuBoundary = vi.hoisted(() => ({ fail: false, disposed: 0, lost: 0, loaded: [] as Array<(gltf: { scene: import('three').Group }) => void> }))
export { gpuBoundary }
// Only the external GPU and resize-observation boundaries are substituted in jsdom.
vi.mock('three', async importOriginal => ({ ...(await importOriginal<typeof import('three')>()), WebGLRenderer: class {
  constructor() { if (gpuBoundary.fail) throw new Error('GPU unavailable') }
  domElement = document.createElement('canvas')
  setPixelRatio() {} setSize() {} setClearColor() {} clear() {} render() {} dispose() { gpuBoundary.disposed++ } forceContextLoss() { gpuBoundary.lost++ }
  shadowMap = { enabled: false }; properties = { get: () => ({}) }; getContext() { return { isContextLost: () => false } } setRenderTarget() {} setScissorTest() {} resetState() {}
} }))
vi.mock('three/examples/jsm/loaders/GLTFLoader.js', () => ({ GLTFLoader: class { load(_url: string, ready: typeof gpuBoundary.loaded[number]) { gpuBoundary.loaded.push(ready) } } }))
// A frame tells the time of its window, but `performance.now()` here counts from the start of the worker, which has run other
// files before. Every tween would stand before its start for as long as those took, drawing on each frame, and on a slow
// machine a test never got past it. In a browser the two are one clock.
const nextFrame = window.requestAnimationFrame.bind(window)
window.requestAnimationFrame = run => nextFrame(() => run(performance.now()))
class ResizeObserverBoundary { observe() {} unobserve() {} disconnect() {} }
vi.stubGlobal('ResizeObserver', ResizeObserverBoundary)
// jsdom has no modal dialogs; the page's own confirm only needs open/close.
HTMLDialogElement.prototype.showModal ??= function (this: HTMLDialogElement) { this.open = true }
HTMLDialogElement.prototype.close ??= function (this: HTMLDialogElement) { this.open = false }
window.matchMedia = query => ({ matches: false, media: query, onchange: null, addListener() {}, removeListener() {}, addEventListener() {}, removeEventListener() {}, dispatchEvent: () => false })
afterEach(() => { cleanup(); forgetSections(); forgetDualSense(); gpuBoundary.fail = false; gpuBoundary.loaded = []; gpuBoundary.disposed = 0; gpuBoundary.lost = 0; vi.useRealTimers() })
// Native boundary fixture. No project module or hook is mocked.
/**
 * `manualValidation`: the test answers `validateConfig` itself; otherwise the native side finds nothing wrong.
 * `keyFacts`: native's answer to `describeKeys` (by default the describer's stand-in).
 * `timeout`: how long a request waits for native before it is unconfirmed. By default the app's own (10 s): tests answer
 * requests by hand, and on a busy machine a short real timer ran out between a request and its answer (fix-flaky-walk).
 * A test about the timeout itself passes a short one with fake timers.
 */
export function fixture({ manualValidation = false, keyFacts, timeout }: { manualValidation?: boolean; keyFacts?: (config: Config) => KeyFactsReply; timeout?: number } = {}) {
  const revision = { sessionID: 'session', counter: 1 }
  const config = { schemaVersion: 1, base: { cross: 'mouse_left', circle: 'none' }, macro: { cross: 'copy' }, macros: { copy: { keyCodes: [55, 8] } }, parameters: { cursorSpeed: 1600, invertScroll: false }, slashText: ' /', atText: ' @' }
  const envelope: ConfigEnvelope = { revision, config, defaults: structuredClone(config), source: 'file', diagnostics: [], startupOverrides: [], catalog: {
    baseSlots: [{ id: 'cross', label: 'Cross', allowedActions: ['mouse_left', 'none'] }, { id: 'circle', label: 'Circle', allowedActions: ['mouse_left', 'none'] }],
    macroSlots: [{ id: 'cross', label: 'Cross', allowedActions: ['copy', 'none'] }],
    actions: ['mouse_left', 'copy', 'none'].map(id => ({ id, label: id })), macroIDs: ['copy'], keyCodes: [{ code: 8, label: 'C' }, { code: 0, label: 'A' }],
    parameters: [{ path: 'cursorSpeed', label: '光标速度', kind: 'number', min: 1, max: 10000 }, { path: 'invertScroll', label: '反转滚动', kind: 'boolean', min: null, max: null }],
    readOnlyGestures: [{ id: 'return', label: '回车保险', description: '需要重新武装' }]
  } }
  const snapshot: Snapshot = { connection: { state: 'connected', transport: 'usb', deviceName: 'DualSense', hidCount: 1 }, desktopEnabled: true, sticksEnabled: true, permissions: { accessibility: 'authorized', inputMonitoring: 'unknown', microphone: 'denied' }, version: 'test', config: { revision, source: 'file', phase: 'idle', diagnostics: [] }, lastRefresh: null, uiAvailable: true }
  const messages: Array<{ version: number; id: string; type: string; payload: Record<string, unknown> }> = []
  const client = new BridgeClient(message => {
    const sent = message as typeof messages[number]; messages.push(sent)
    if (sent.type === 'validateConfig' && !manualValidation) queueMicrotask(() => client.receive({ version: 1, id: sent.id, ok: true, result: { valid: true, fields: [] } }))
    // AC-COVER B2: native's describer of an app's keys, by its stand-in (pinned to the Swift one by keyFacts.test.ts).
    if (sent.type === 'describeKeys') queueMicrotask(() => client.receive({ version: 1, id: sent.id, ok: true,
      result: (keyFacts ?? (config => describeKeys(config, envelope.catalog.selfProfile?.defaults.base)))(sent.payload.config as Config) }))
  }, timeout)
  const reply = (index: number, result: unknown) => client.receive({ version: 1, id: messages[index].id, ok: true, result })
  const reject = (index: number, code: string, fields: unknown[] = []) => client.receive({ version: 1, id: messages[index].id, ok: false, error: { code, message: code, fields } })
  const initial = () => { for (let i = 0; i < messages.length; i++) { if (messages[i].type === 'getConfig') reply(i, structuredClone(envelope)); if (messages[i].type === 'getSnapshot') reply(i, structuredClone(snapshot)) } }
  return { client, messages, envelope, snapshot, reply, reject, initial }
}

/// Opens a page tab (键位/提醒/设置…), 诊断 (TASTE-402: the notice count in the top-right corner opens the notice center, diagnostics inside), or a group on the current page (PADUI
/// 第二版小分页); a group that is not on the current page is looked up on the 键位 page (手柄/组合键/宏/方案).
export function openTab(name: string) {
  if (name === '诊断') { fireEvent.click(screen.getByRole('button', { name: /^提醒中心，/ })); return }
  if (['键位', '装备栏', '随手记', '提醒', '工坊', '实验室', '设置'].includes(name)) {
    fireEvent.click(within(screen.getByRole('tablist', { name: '配置分页' })).getByRole('tab', { name })); return
  }
  // 设置页也有「手柄」组：键位页的三组只在键位页的条上找。
  const bar = ['手柄', '组合键', '宏', '方案'].includes(name) ? '[role="tablist"][aria-label="键位分组"]' : '[data-pad-sections]'
  const group = () => [...document.querySelectorAll<HTMLElement>(`${bar} [role="tab"]`)].find(tab => tab.textContent === name)
  if (!group()) openTab('键位')
  fireEvent.click(group()!)
}

/** TASTE-403: picks which profile the keys page edits, on the mark at the end of its section bar. */
export function chooseProfile(name: string | RegExp) {
  if (!screen.queryByRole('button', { name: /^方案：/ })) openTab('键位')
  fireEvent.click(screen.getByRole('button', { name: /^方案：/ }))
  fireEvent.click(within(screen.getByRole('dialog', { name: '改哪个方案' })).getByRole('button', { name }))
}

/** Lets an edit finish: card edits wait for the native check (design 13) before they reach the draft. */
export const settle = () => act(async () => { for (let i = 0; i < 5; i++) await Promise.resolve() })
/** test-slim: timeouts on a fake clock (intervals, frames and the bridge stay real), so a test steps over a slide-out
 *  or a debounce instead of sleeping through it. `vi.useRealTimers()` after each test (above) undoes it. */
export const fakeTimeouts = () => vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
/** An edit drawer slides out before it is gone (TASTE-520): step over that (after `fakeTimeouts()`). */
export const slideOut = (ms = 200) => act(async () => { vi.advanceTimersByTime(ms) })
