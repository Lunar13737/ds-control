// DS Control (TSK-VIMIUM): the background bridge (background_scripts/ds_bridge.js) with a fake chrome API.
import { beforeEach, describe, expect, it, vi } from 'vitest'
globalThis.dsBridgeTesting = true
const { createBridge, HOST_NAME } = await import('../background_scripts/ds_bridge.js')

const listeners = () => { const list = []; return { addListener: (f) => list.push(f), fire: (...a) => list.forEach((f) => f(...a)), list } }

let chrome, sent, page, tabs, bridge, port

const flush = () => new Promise((r) => setTimeout(r, 0))

beforeEach(() => {
  sent = []
  tabs = [
    { id: 11, index: 0, windowId: 1, active: false },
    { id: 12, index: 1, windowId: 1, active: true },
    { id: 13, index: 2, windowId: 1, active: false },
  ]
  page = vi.fn(async (tabId, message) => ({ ok: true, result: { count: 2, tabId, echo: message.command } }))
  port = { onMessage: listeners(), onDisconnect: listeners(), postMessage: (m) => sent.push(m) }
  chrome = {
    runtime: { connectNative: vi.fn(() => port), onMessage: listeners(), lastError: null },
    tabs: {
      query: vi.fn(async (q) => (q.active ? tabs.filter((t) => t.active) : tabs.filter((t) => t.windowId === q.windowId))),
      sendMessage: vi.fn((...a) => page(...a)),
      update: vi.fn(async (id) => { tabs.forEach((t) => { t.active = t.id === id }) }),
      create: vi.fn(async () => ({})),
      goBack: vi.fn(async () => {}),
      goForward: vi.fn(async () => {}),
      onActivated: listeners(),
    },
  }
  bridge = createBridge({ chrome, version: '2.4.2.1', setTimeout: (f) => f })
  bridge.start()
})

const request = async (id, command, args = {}) => {
  port.onMessage.fire({ type: 'request', id, command, args })
  for (let i = 0; i < 5; i++) await flush()
  return sent.find((m) => m.type === 'reply' && m.id === id)
}

describe('ds_bridge', () => {
  it('connects to the DS Control host and says hello, again whenever the app comes back', () => {
    expect(chrome.runtime.connectNative).toHaveBeenCalledWith(HOST_NAME)
    expect(HOST_NAME).toBe('com.dscontrol.web_bridge')
    expect(sent).toEqual([{ type: 'hello', v: 1, extension: '2.4.2.1' }])
    port.onMessage.fire({ type: 'host.connected' })
    expect(sent).toHaveLength(2)
  })

  it('sends page commands to the top frame of the active tab and relays the reply', async () => {
    const reply = await request(1, 'hints.open')
    expect(chrome.tabs.sendMessage).toHaveBeenCalledWith(12, { handler: 'dsGamepad', command: 'hints.open', args: {} }, { frameId: 0 })
    expect(reply).toEqual({ type: 'reply', id: 1, ok: true, result: { count: 2, tabId: 12, echo: 'hints.open' } })
    expect(bridge.hintsTab).toBe(12)
  })

  it('a page without the content script is "unavailable"', async () => {
    page = vi.fn(async () => { throw new Error('Could not establish connection') })
    expect(await request(2, 'hints.open')).toMatchObject({ ok: false, error: 'unavailable' })
  })

  it('opens a link in a background tab next to this one', async () => {
    page = vi.fn(async () => ({ ok: true, result: { openInNewTab: 'https://x.test/' } }))
    await request(3, 'hints.activate', { newTab: true })
    expect(chrome.tabs.create).toHaveBeenCalledWith({ url: 'https://x.test/', index: 2, openerTabId: 12, active: false })
  })

  it('switches to the neighbouring tab and opens markers there; a wall at the end', async () => {
    await request(4, 'hints.open')
    const left = await request(5, 'tab.select', { offset: -1 })
    expect(chrome.tabs.update).toHaveBeenCalledWith(11, { active: true })
    expect(page).toHaveBeenCalledWith(12, expect.objectContaining({ command: 'hints.close' }), { frameId: 0 })
    expect(left.result).toMatchObject({ count: 2, tabId: 11, moved: true })
    expect(bridge.hintsTab).toBe(11)
    const wall = await request(6, 'tab.select', { offset: -1 })
    expect(wall.result).toEqual({ count: 0, moved: false })
  })

  it('opens the markers in the neighbouring tab in the colour the app sent', async () => {
    await request(20, 'hints.open', { color: '#ffd166' })
    await request(21, 'tab.select', { offset: -1, color: '#ffd166' })
    expect(page).toHaveBeenCalledWith(11, expect.objectContaining({ command: 'hints.open', args: { color: '#ffd166' } }), { frameId: 0 })
  })

  it('goes back in history after closing the markers', async () => {
    await request(7, 'hints.open')
    await request(8, 'history.go', { delta: -1 })
    expect(chrome.tabs.goBack).toHaveBeenCalledWith(12)
    expect(bridge.hintsTab).toBeNull()
  })

  it('forwards events only from the tab with markers, and closes on a tab change', async () => {
    await request(9, 'hints.open')
    bridge.onPageMessage({ handler: 'dsGamepadEvent', event: 'hints.refreshed', data: { snapped: true } }, { tab: { id: 13 } })
    expect(sent.filter((m) => m.type === 'event')).toEqual([])
    bridge.onPageMessage({ handler: 'dsGamepadEvent', event: 'hints.refreshed', data: { snapped: true } }, { tab: { id: 12 } })
    expect(sent.filter((m) => m.type === 'event')).toEqual([{ type: 'event', event: 'hints.refreshed', data: { snapped: true } }])
    bridge.onActivated({ tabId: 13 })
    expect(sent.at(-1)).toEqual({ type: 'event', event: 'hints.closed', data: { reason: 'tab-changed' } })
    expect(bridge.hintsTab).toBeNull()
  })

  it('leaves Vimium\'s own messages alone', () => {
    expect(bridge.onPageMessage({ handler: 'getCurrentTabUrl' }, { tab: { id: 12 } })).toBe(false)
    expect(sent.filter((m) => m.type === 'event')).toEqual([])
  })

  it('reconnects with a growing delay when the host goes away', () => {
    const delays = []
    const local = createBridge({ chrome, version: 'x', setTimeout: (f, ms) => { delays.push(ms); if (delays.length < 3) f() } })
    local.start()
    port.onDisconnect.list.at(-1)()   // reconnects at once (fake timer), onto a fresh listener
    port.onDisconnect.list.at(-1)()
    expect(delays.slice(0, 2)).toEqual([1000, 2000])
  })

  it('B2: stamps tabId on page.status/elements.list and rejects mismatched expectedTabId', async () => {
    const status = await request(30, 'page.status')
    expect(status.result.tabId).toBe(12)
    const listed = await request(31, 'elements.list')
    expect(listed.result.tabId).toBe(12)

    const mismatch = await request(32, 'hints.activate', { id: '1:0', expectedTabId: 99 })
    expect(mismatch).toMatchObject({ ok: false, error: 'tab-changed' })

    await request(33, 'hints.open', { expectedTabId: 12 })
    expect(bridge.hintsTab).toBe(12)
    await request(34, 'hints.activate', { id: '1:0', expectedTabId: 12, keepOverlay: true })
    expect(bridge.hintsTab).toBe(12)
  })

  it('aggregates visible iframe elements, translates coordinates to top viewport, and routes hints.activate / element.input / page.read to child frameId', async () => {
    chrome.webNavigation = {
      getAllFrames: vi.fn(async ({ tabId }) => (
        tabId === 12
          ? [
              { frameId: 0, parentFrameId: -1, url: 'https://app.test/checkout' },
              { frameId: 4, parentFrameId: 0, url: 'https://pay.test/embed' },
            ]
          : [{ frameId: 0, parentFrameId: -1, url: 'https://other.test/' }]
      )),
    }

    const childActions = []
    page = vi.fn(async (tabId, message, opts) => {
      const frameId = opts?.frameId ?? 0
      if (frameId === 0) {
        if (message.command === 'elements.list') {
          return {
            ok: true,
            result: {
              generation: 3,
              viewport: { width: 1200, height: 800, window: { left: 0, width: 1200 }, screen: { left: 0, width: 1440 } },
              frame: { innerWidth: 1200, innerHeight: 800 },
              items: [
                { id: '3:0', nodeId: 1, kind: 'button', label: 'Back', rect: { left: 20, top: 20, width: 80, height: 30 } },
              ],
              notices: [],
              open: false,
            },
          }
        }
        if (message.command === 'frames.list') {
          return {
            ok: true,
            result: {
              frames: [
                { index: 0, src: 'https://pay.test/embed', name: 'payment', rect: { left: 200, top: 150, width: 500, height: 300 } },
              ],
            },
          }
        }
        if (message.command === 'page.status') {
          return {
            ok: true,
            result: {
              url: 'https://app.test/checkout',
              title: 'Checkout',
              viewport: { width: 1200, height: 800, window: { left: 0, width: 1200 }, screen: { left: 0, width: 1440 } },
            },
          }
        }
        if (message.command === 'page.read') {
          return { ok: true, result: { url: 'https://app.test/checkout', title: 'Checkout', lines: [{ kind: 'heading', text: 'Checkout', inPanel: false }], panelLines: 0 } }
        }
        if (message.command === 'hints.open') {
          return { ok: true, result: { count: 1 + (message.args?.externalItems?.length ?? 0), externalReceived: message.args?.externalItems ?? [] } }
        }
        if (message.command === 'hints.close') {
          return { ok: true, result: { closed: true } }
        }
      }
      if (frameId === 4) {
        if (message.command === 'elements.list') {
          return {
            ok: true,
            result: {
              generation: 1,
              items: [
                { id: '1:0', nodeId: 7, kind: 'input', label: 'Card Number', rect: { left: 30, top: 40, width: 220, height: 32 } },
                // Offscreen inside iframe -> clipped out!
                { id: '1:1', nodeId: 8, kind: 'button', label: 'Hidden Below', rect: { left: 30, top: 450, width: 100, height: 28 } },
              ],
              notices: ['3DS verification ready'],
            },
          }
        }
        if (message.command === 'page.read') {
          return { ok: true, result: { lines: [{ kind: 'field', text: 'Card Number', inPanel: false }] } }
        }
        if (message.command === 'element.input' || message.command === 'hints.activate') {
          childActions.push({ frameId, command: message.command, args: message.args })
          return {
            ok: true,
            result: {
              activated: { id: '1:0', nodeId: 7, kind: 'input', label: 'Card Number', rect: { left: 30, top: 40, width: 220, height: 32 }, valuePreview: '4242' },
              selected: { id: '1:0', nodeId: 7, kind: 'input', label: 'Card Number', rect: { left: 30, top: 40, width: 220, height: 32 }, valuePreview: '4242' },
              focused: true,
              enteredLength: 4,
              fillStatus: 'exact',
              valuePreview: '4242',
            },
          }
        }
      }
      return { ok: false, error: 'unavailable' }
    })

    const listed = await request(40, 'elements.list', { refresh: true })
    expect(listed.ok).toBe(true)
    expect(listed.result.items).toHaveLength(2)
    // Subframe element translated into top-frame viewport: 200+30=230, 150+40=190, unified ID 3:1, namespaced nodeId 4_000_007
    expect(listed.result.items[1]).toMatchObject({
      id: '3:1',
      nodeId: 4000007,
      kind: 'input',
      label: 'Card Number',
      rect: { left: 230, top: 190, width: 220, height: 32 },
    })
    expect(listed.result.notices).toEqual(['3DS verification ready'])

    // hints.open receives translated externalItems so top-frame Shadow DOM draws unclipped rings
    const opened = await request(41, 'hints.open', { keepGeneration: true, onlyIds: ['3:1'], selectedId: '3:1' })
    expect(opened.result.externalReceived).toHaveLength(1)
    expect(opened.result.externalReceived[0].id).toBe('3:1')

    // element.input for 3:1 routes directly to child frameId 4 with local id '1:0' and translates reply rect back
    const inputted = await request(42, 'element.input', { id: '3:1', mode: 'fill', text: '4242' })
    expect(childActions).toEqual([
      { frameId: 4, command: 'element.input', args: { id: '1:0', mode: 'fill', text: '4242', keepOverlay: false } },
    ])
    expect(inputted.result.activated.id).toBe('3:1')
    expect(inputted.result.activated.rect).toEqual({ left: 230, top: 190, width: 220, height: 32 })

    // page.read merges child-frame readable lines
    const readReply = await request(43, 'page.read')
    expect(readReply.result.lines.map((l) => l.text)).toEqual(['Checkout', 'Card Number'])

    // Subframe unified handle ('3:1') stays stable even when top-frame adds a new button ('3:2') on refresh!
    const origPage = page
    page = vi.fn(async (tabId, message, opts) => {
      const frameId = opts?.frameId ?? 0
      if (frameId === 0 && message.command === 'elements.list') {
        return {
          ok: true,
          result: {
            generation: 3,
            viewport: { width: 1200, height: 800, window: { left: 0, width: 1200 }, screen: { left: 0, width: 1440 } },
            frame: { innerWidth: 1200, innerHeight: 800 },
            items: [
              { id: '3:0', nodeId: 1, kind: 'button', label: 'Back', rect: { left: 20, top: 20, width: 80, height: 30 } },
              { id: '3:2', nodeId: 2, kind: 'button', label: 'Promo Code', rect: { left: 120, top: 20, width: 100, height: 30 } },
            ],
            notices: [],
            open: false,
          },
        }
      }
      return origPage(tabId, message, opts)
    })
    const relisted = await request(44, 'elements.list', { refresh: true })
    expect(relisted.result.items.find((i) => i.label === 'Card Number')?.id).toBe('3:1')
  })

  // One top frame (generation 5) with one child iframe; `frames` sets what getAllFrames and frames.list return.
  const twoFrames = ({ allFrames, slots, locate }) => {
    chrome.webNavigation = { getAllFrames: allFrames }
    const calls = []
    page = vi.fn(async (tabId, message, opts) => {
      const frameId = opts?.frameId ?? 0
      calls.push({ frameId, command: message.command, args: message.args })
      if (frameId === 0) {
        if (message.command === 'elements.list') {
          return { ok: true, result: {
            generation: 5, items: [], notices: [],
            viewport: { width: 1000, height: 700 },
            frame: { screenX: 100, screenY: 50, outerWidth: 1000, outerHeight: 780, innerWidth: 1000, innerHeight: 700 },
          } }
        }
        if (message.command === 'page.read') return { ok: true, result: { lines: [{ kind: 'text', text: 'Top', inPanel: false }], viewport: { width: 1000, height: 700 } } }
        if (message.command === 'frames.list') return { ok: true, result: { frames: slots } }
        if (message.command === 'hints.close') return { ok: true, result: {} }
        return { ok: false, error: 'unexpected' }
      }
      if (message.command === 'elements.list') {
        return { ok: true, result: { generation: 1, items: [{ id: '1:0', nodeId: 3, kind: 'button', label: 'Pay', rect: { left: 10, top: 10, width: 80, height: 30 } }], notices: [] } }
      }
      if (message.command === 'page.read') return { ok: true, result: { lines: [{ kind: 'text', text: 'Inner', inPanel: false }] } }
      if (message.command === 'element.locate') return locate
      if (message.command === 'element.resolve') {
        return { ok: true, result: { item: { id: '1:0', kind: 'button', label: 'Pay', rect: { left: 10, top: 10, width: 80, height: 30 } } } }
      }
      return { ok: false, error: 'unexpected' }
    })
    return calls
  }

  it('names a frame list it could not get as skippedFrames instead of reading only the top frame silently', async () => {
    twoFrames({ allFrames: vi.fn(async () => { throw new Error('No tab with id') }), slots: [] })
    const listed = await request(60, 'elements.list')
    expect(listed.result.skippedFrames).toEqual([{ frameId: '*', reason: 'getAllFrames failed: No tab with id' }])
    const read = await request(61, 'page.read')
    expect(read.result.lines.map((l) => l.text)).toEqual(['Top'])
    expect(read.result.skippedFrames).toHaveLength(1)
  })

  it('reports a frame placed by guess (no <iframe> with its URL) as guessedFrames, and page.read needs no page.status', async () => {
    const calls = twoFrames({
      allFrames: vi.fn(async () => [{ frameId: 0, parentFrameId: -1, url: 'https://a.test/' }, { frameId: 7, parentFrameId: 0, url: 'https://b.test/x' }]),
      slots: [{ index: 0, src: '', rect: { left: 100, top: 200, width: 400, height: 300 } }],
    })
    const listed = await request(62, 'elements.list')
    expect(listed.result.guessedFrames).toEqual([{ frameId: 7, url: 'https://b.test/x', reason: expect.stringContaining('first unmatched box') }])
    expect(listed.result.items[0]).toMatchObject({ id: '5:0', rect: { left: 110, top: 210 } })
    const read = await request(63, 'page.read')
    expect(read.result.lines.map((l) => l.text)).toEqual(['Top', 'Inner'])
    expect(calls.some((c) => c.command === 'page.status')).toBe(false)
  })

  it('routes element.locate on a child-frame id to that frame and turns its point into a top-frame screen point', async () => {
    const calls = twoFrames({
      allFrames: vi.fn(async () => [{ frameId: 0, parentFrameId: -1, url: 'https://a.test/' }, { frameId: 7, parentFrameId: 0, url: 'https://b.test/x' }]),
      slots: [{ index: 0, src: 'https://b.test/x', rect: { left: 100, top: 200, width: 400, height: 300 } }],
      locate: { ok: true, result: { id: '1:0', rect: { left: 10, top: 10, width: 80, height: 30 }, viewportPoint: { x: 50, y: 25 }, realClick: { x: 1, y: 1 } } },
    })
    await request(64, 'elements.list')
    const located = await request(65, 'element.locate', { id: '5:0' })
    expect(calls.at(-1)).toEqual({ frameId: 7, command: 'element.locate', args: { id: '1:0', keepOverlay: false } })
    expect(calls.some((c) => c.command === 'hints.close')).toBe(false)
    // 100+50, 200+25 in the top viewport; screen = (100 + 0 + 150, 50 + 80 + 225)
    expect(located.result).toMatchObject({ viewportPoint: { x: 150, y: 225 }, realClick: { x: 250, y: 355 }, rect: { left: 110, top: 210 } })
  })

  it('routes element.resolve on a child-frame id to that frame and answers the item in top-frame terms', async () => {
    const calls = twoFrames({
      allFrames: vi.fn(async () => [{ frameId: 0, parentFrameId: -1, url: 'https://a.test/' }, { frameId: 7, parentFrameId: 0, url: 'https://b.test/x' }]),
      slots: [{ index: 0, src: 'https://b.test/x', rect: { left: 100, top: 200, width: 400, height: 300 } }],
    })
    await request(68, 'elements.list')
    const resolved = await request(69, 'element.resolve', { id: '5:0' })
    expect(calls.at(-1)).toEqual({ frameId: 7, command: 'element.resolve', args: { id: '1:0', keepOverlay: false } })
    expect(calls.some((c) => c.command === 'hints.close')).toBe(false)
    expect(resolved.result.item).toMatchObject({ id: '5:0', label: 'Pay', rect: { left: 110, top: 210 } })
  })

  it('refuses a child-frame click point outside the frame’s visible part as offscreen', async () => {
    twoFrames({
      allFrames: vi.fn(async () => [{ frameId: 0, parentFrameId: -1, url: 'https://a.test/' }, { frameId: 7, parentFrameId: 0, url: 'https://b.test/x' }]),
      slots: [{ index: 0, src: 'https://b.test/x', rect: { left: 100, top: 600, width: 400, height: 300 } }],
      locate: { ok: true, result: { id: '1:0', viewportPoint: { x: 50, y: 250 }, realClick: { x: 1, y: 1 } } },
    })
    await request(66, 'elements.list')
    const located = await request(67, 'element.locate', { id: '5:0' })
    expect(located).toMatchObject({ ok: false, error: 'offscreen', frameClipped: true })
    expect(located.by).toBeUndefined()
  })

  it('classifies restricted browser pages vs uninjected http/https tabs cleanly', async () => {
    page = vi.fn(async () => { throw new Error('Receiving end does not exist') })

    tabs[1].url = 'chrome://extensions/'
    expect(await request(50, 'page.read')).toEqual({
      type: 'reply',
      id: 50,
      ok: false,
      error: 'restricted-url',
    })

    tabs[1].url = 'https://chromewebstore.google.com/detail/foo'
    expect(await request(51, 'elements.list')).toEqual({
      type: 'reply',
      id: 51,
      ok: false,
      error: 'restricted-url',
    })

    tabs[1].url = 'http://localhost:3000/orders'
    expect(await request(52, 'page.read')).toEqual({
      type: 'reply',
      id: 52,
      ok: false,
      error: 'no-content-script',
      detail: 'Receiving end does not exist',
    })
  })
})
