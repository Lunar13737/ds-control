import { describe, expect, it, vi } from 'vitest'
import { BridgeClient, NativeError, isControllerFrame, xboxPost } from './bridge'
import { fixture } from './test/setup'
describe('native bridge transport', () => {
  it('installs a paused page interface before announcing ready and binds acknowledgements to that page', async () => {
    vi.resetModules()
    const previous = window.webkit
    Object.defineProperty(window, '__dsControlPageID', { value: 'page-current', configurable: true })
    const ready = vi.fn(() => { expect(typeof window.__dsControl?.activity).toBe('function') })
    window.webkit = { messageHandlers: { dsControlLifecycle: { postMessage: ready } } }
    try {
      const { nativeBridge } = await import('./bridge')
      expect(nativeBridge.isActive).toBe(false)
      expect(ready.mock.calls).toHaveLength(1)
      expect(ready).toHaveBeenCalledWith({ type: 'ready', pageID: 'page-current' })
      const activity = window.__dsControl!.activity
      expect(activity(true, 1, 'old-page').applied).toBe(false)
      expect(nativeBridge.isActive).toBe(false)
      expect(activity(false, 2, 'page-current')).toEqual({ pageID: 'page-current', generation: 2, active: false, applied: true })
      expect(activity(true, 1, 'page-current').applied).toBe(false)
      expect(nativeBridge.isActive).toBe(false)
      expect(activity(true, 3, 'page-current').applied).toBe(true)
      expect(nativeBridge.isActive).toBe(true)
      nativeBridge.dispose()
    } finally {
      window.webkit = previous
      Reflect.deleteProperty(window, '__dsControlPageID')
    }
  })
  it('correlates replies and sends explicit revision on both mutations', async () => {
    const f = fixture()
    const a = f.client.request('applyConfig', { expectedRevision: f.envelope.revision, config: f.envelope.config })
    const b = f.client.request('resetConfig', { expectedRevision: f.envelope.revision })
    f.reply(1, 'reset'); f.reply(0, 'apply')
    expect(await a).toBe('apply'); expect(await b).toBe('reset')
    expect(f.messages.map(message => message.payload.expectedRevision)).toEqual([f.envelope.revision, f.envelope.revision])
    expect(f.messages.every(message => message.version === 1)).toBe(true)
    f.client.dispose()
  })
  it('retains structured fields and does not resend uncertain side effects', async () => {
    vi.useFakeTimers(); const f = fixture({ timeout: 100 })
    const stale = f.client.request('applyConfig').catch(error => error)
    f.reject(0, 'STALE_REVISION', [{ path: '$.base.cross', message: 'field' }])
    expect(await stale).toMatchObject({ code: 'STALE_REVISION', fields: [{ path: '$.base.cross', message: 'field' }] })
    const timed = f.client.request('resetConfig').catch(error => error)
    await vi.advanceTimersByTimeAsync(101)
    expect(await timed).toMatchObject({ code: 'UNCONFIRMED' }); expect(f.messages).toHaveLength(2)
    f.client.dispose()
  })
  it('rejects oversized/cyclic messages, bounds pending requests and ignores malformed events', async () => {
    const f = fixture(); const event = vi.fn(); f.client.subscribe(event)
    f.client.receive({ version: 1, type: 'status', payload: {} })
    f.client.receive({ version: 1, type: 'liveInput', payload: {} }); expect(event).not.toHaveBeenCalled()
    await expect(f.client.request('applyConfig', { text: '界'.repeat(100000) })).rejects.toMatchObject({ code: 'PAYLOAD_TOO_LARGE' })
    const cycle: Record<string, unknown> = {}; cycle.self = cycle
    await expect(f.client.request('applyConfig', cycle)).rejects.toMatchObject({ code: 'INVALID_MESSAGE' })
    const pending = Array.from({ length: 64 }, () => f.client.request('getConfig').catch(error => error))
    await expect(f.client.request('getConfig')).rejects.toMatchObject({ code: 'BUSY' })
    f.client.dispose(); expect((await Promise.all(pending)).every(error => error instanceof NativeError && error.code === 'UNAVAILABLE')).toBe(true)
  })
  it('reports unavailable native transport', async () => {
    const client = new BridgeClient(() => { throw new Error('WK unavailable') })
    await expect(client.request('getConfig')).rejects.toMatchObject({ code: 'UNAVAILABLE' })
  })
  it('clears pending timeouts on pause, rejects hidden requests and ignores old lifecycle generations', async () => {
    vi.useFakeTimers(); const f = fixture({ timeout: 100 }), activity = vi.fn()
    const unsubscribe = f.client.subscribeActivity(activity)
    const pending = f.client.request('applyConfig').catch(error => error)
    expect(vi.getTimerCount()).toBe(1)
    expect(f.client.setActivity(false, 1)).toBe(true)
    expect(vi.getTimerCount()).toBe(0)
    expect(await pending).toMatchObject({ code: 'PAUSED' })
    await expect(f.client.request('getSnapshot')).rejects.toMatchObject({ code: 'PAUSED' })
    f.reply(0, 'late'); await vi.advanceTimersByTimeAsync(10000)
    expect(f.messages).toHaveLength(1)
    expect(f.client.setActivity(true, 2)).toBe(true)
    expect(f.client.setActivity(false, 1)).toBe(false)
    expect(f.client.setActivity(false, 2)).toBe(false)
    expect(f.client.setActivity(true, 2)).toBe(true)
    const resumed = f.client.request('getConfig'); f.reply(1, 'fresh')
    expect(await resumed).toBe('fresh'); expect(activity.mock.calls).toEqual([[false], [true]])
    unsubscribe(); f.client.dispose()
  })
  // TSK-PAD-NATIVE (PADUI-DESIGN spec §7.1, §7.3)
  it('passes the controller navigation field by field and drops keys once the mode is off (but for confirm / back)', () => {
    const f = fixture(); const pad = vi.fn(); const other = vi.fn()
    f.client.subscribe(other); const stop = f.client.onPad(pad)
    const send = (type: string, payload: unknown) => f.client.receive({ version: 1, type, payload })
    send('pad', { key: 'down', repeat: false })
    expect(pad).not.toHaveBeenCalled()
    send('padMode', { active: true, surface: 'window', swapConfirm: false })
    send('pad', { key: 'down', repeat: false })
    send('pad', { key: 'nextTab', repeat: true })
    send('pad', { key: 'nextSection', repeat: false })
    send('padScroll', { dx: 0, dy: -40 })
    expect(pad.mock.calls.map(([event]) => event.type)).toEqual(['padMode', 'pad', 'pad', 'pad', 'padScroll'])
    for (const [type, payload] of [
      ['pad', { key: 'square', repeat: false }], ['pad', { key: 'expand', repeat: false }], ['pad', { key: 'up' }], ['pad', { key: 'up', repeat: 1 }], ['pad', { key: 'up', repeat: false, extra: 1 }],
      ['padScroll', { dx: '1', dy: 0 }], ['padScroll', { dx: Infinity, dy: 0 }],
      ['padMode', { active: true, surface: 'chrome', swapConfirm: false }], ['padMode', { active: true, surface: 'window' }], ['padNope', {}],
    ] as const) send(type, payload)
    expect(pad).toHaveBeenCalledTimes(5)
    send('padMode', { active: false, surface: 'window', swapConfirm: true })
    send('pad', { key: 'down', repeat: false }); send('pad', { key: 'nextTab', repeat: false }); send('padScroll', { dx: 1, dy: 1 })
    expect(pad).toHaveBeenCalledTimes(6)
    expect(pad.mock.calls[5][0].payload).toEqual({ active: false, surface: 'window', swapConfirm: true })
    // UNIFY: confirm / back still come while a field is edited (the mode is off then); the pad layer decides.
    send('pad', { key: 'confirm', repeat: false }); send('pad', { key: 'back', repeat: false })
    expect(pad.mock.calls.slice(6).map(([event]) => event.payload.key)).toEqual(['confirm', 'back'])
    expect(other).not.toHaveBeenCalled()
    stop(); send('padMode', { active: true, surface: 'memoPanel', swapConfirm: false })
    expect(pad).toHaveBeenCalledTimes(8)   // nothing more after `stop()`
    f.client.dispose()
  })
  it('sends the interface requests as ordinary requests', async () => {
    const f = fixture()
    const cue = f.client.request('padCue', { cue: 'select', pan: -0.6 }); f.reply(0, {})
    await cue
    expect(f.messages[0]).toMatchObject({ type: 'padCue', payload: { cue: 'select', pan: -0.6 } })
    f.client.dispose()
  })
})

describe('standalone controller channel', () => {
  it('accepts paired frames and rejects partial or invalid samples', () => {
    const controller = { family: 'xbox', session: 'e2', link: 'bluetooth', state: 'connected' }
    const liveInput = { buttons: ['a', 'view', 'menu'], lx: -1, ly: 1, rx: 0, ry: 0, lt: 0.2, rt: 0.92 }
    expect(isControllerFrame({ controller, liveInput })).toBe(true)
    expect(isControllerFrame({ liveInput })).toBe(false)
    expect(isControllerFrame({ controller, liveInput: { ...liveInput, buttons: ['bogus'] } })).toBe(false)
    for (const rt of [-1, 2, NaN, Infinity, '1']) {
      expect(isControllerFrame({ controller, liveInput: { ...liveInput, rt } })).toBe(false)
    }
  })
  it('keeps legacy live events intact with and without a descriptor', () => {
    const f = fixture(), event = vi.fn()
    f.client.subscribe(event)
    const input = { sequence: 5, sampledAt: 8, buttons: ['cross'], sticks: { left: { x: 0, y: 0 }, right: { x: 0, y: 0 } }, triggers: { l2: 0, r2: 0 } }
    const controller = { family: 'edge', session: 'e2', link: 'usb', state: 'connected' }
    for (const payload of [input, { ...input, controller }]) {
      const envelope = { version: 1, type: 'liveInput', payload }
      f.client.receive(envelope)
      expect(event).toHaveBeenLastCalledWith(envelope)
    }
    f.client.dispose()
  })
  it('uses only its dedicated handler even if another host is present', () => {
    const previous = window.webkit, sony = vi.fn(), xbox = vi.fn()
    try {
      window.webkit = { messageHandlers: { dsControl: { postMessage: sony } } }
      xboxPost('ready')
      window.webkit.messageHandlers!.xbox = { postMessage: xbox }
      xboxPost('ready')
      xboxPost('step', '1')
      expect(sony).not.toHaveBeenCalled()
      expect(xbox.mock.calls).toEqual([[{ action: 'ready' }], [{ action: 'step', value: '1' }]])
    } finally {
      window.webkit = previous
    }
  })
})
