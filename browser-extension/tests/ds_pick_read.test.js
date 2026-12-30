// DS Control (PICK-EGO): reading never changes the page (work.md §5.1, structure rule "read-mutates"), the one
// actionability check before a real click (D1), and fallbacks named in replies. Runs Vimium's real LocalHints (the
// passive collection), so the scroll-probe path is covered too.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

globalThis.dsGamepadTesting = true
globalThis.windowIsFocused = () => true
globalThis.chrome ??= {
  runtime: { getManifest: () => ({ version: 'test' }), sendMessage: async () => ({}), onMessage: { addListener() {} }, getURL: (p) => p },
  storage: {
    local: { get: async () => ({}), set: async () => {} },
    sync: { get: async () => ({}), set: async () => {} },
    session: { get: async () => ({}), set: async () => {} },
    onChanged: { addListener() {} },
  },
}
for (const file of ['content_scripts/ds_page_hook.js', 'lib/types.js', 'lib/utils.js', 'lib/keyboard_utils.js', 'lib/dom_utils.js',
  'lib/rect.js', 'lib/handler_stack.js', 'lib/settings.js', 'content_scripts/mode.js', 'content_scripts/ui_component.js',
  'content_scripts/link_hints.js', 'content_scripts/scroller.js', 'lib/ds_gamepad_core.js', 'content_scripts/ds_pick_read.js',
  'content_scripts/ds_pick_perform.js', 'content_scripts/ds_pick_overlay.js', 'content_scripts/ds_gamepad.js']) {
  await import(/* @vite-ignore */ `../${file}`)
}
await globalThis.Settings.load()

const PRIVATE_CHANNEL = ['__ds_control_list_listeners__', '__ds_control_listeners__']
const PAGE_EVENTS = ['scroll', 'scrollend', 'focus', 'blur', 'focusin', 'focusout', 'pointerover', 'pointerdown', 'pointerup',
  'mouseover', 'mousedown', 'mouseup', 'click', 'input', 'beforeinput', 'change', 'keydown', 'select', 'selectionchange']

// A laid-out element: jsdom has no layout, so rects (and the client rects Vimium reads) are given.
const place = (el, rect) => {
  const r = { ...rect, right: rect.left + rect.width, bottom: rect.top + rect.height }
  el.getBoundingClientRect = () => r
  el.getClientRects = () => [r]
  return el
}
const add = (parent, tag, rect, attrs = {}, text = '') => {
  const el = document.createElement(tag)
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, v)
  if (text) el.textContent = text
  parent.appendChild(el)
  return place(el, rect)
}
// The topmost element of `root` whose rect holds the point (later in the tree wins).
const hitIn = (root, x, y) => {
  const all = [...root.querySelectorAll('*')].filter((e) => !e.closest('[data-ds-gamepad]'))
  for (const e of all.reverse()) {
    const r = e.getBoundingClientRect()
    if (r.width > 0 && r.height > 0 && x >= r.left && x < r.left + r.width && y >= r.top && y < r.top + r.height) return e
  }
  return null
}
const hitTest = (x, y) => hitIn(document.body, x, y) ?? document.body

let restore = []
const spy = (obj, name, fn = () => {}) => {
  const had = Object.prototype.hasOwnProperty.call(obj, name)
  const orig = obj[name]
  const mock = vi.fn(fn)
  obj[name] = mock
  restore.push(() => { if (had) obj[name] = orig; else delete obj[name] })
  return mock
}

beforeEach(() => {
  document.body.innerHTML = ''
  window.innerWidth = 1000; window.innerHeight = 800
  window.outerWidth = 1000; window.outerHeight = 880; window.screenX = 200; window.screenY = 50
  document.elementFromPoint = hitTest
  ShadowRoot.prototype.elementFromPoint = function (x, y) { return hitIn(this, x, y) }
  place(document.documentElement, { left: 0, top: 0, width: 1000, height: 800 })
})
afterEach(() => {
  restore.forEach((f) => f())
  restore = []
})

const buildPage = () => {
  const body = document.body
  add(body, 'a', { left: 10, top: 10, width: 80, height: 20 }, { href: 'https://x.test/' }, 'Home')
  // A scroll box Vimium would probe with a one-pixel scroll.
  const box = add(body, 'div', { left: 10, top: 40, width: 300, height: 100 }, { style: 'overflow-y: auto' })
  Object.defineProperty(box, 'clientHeight', { configurable: true, value: 100 })
  Object.defineProperty(box, 'scrollHeight', { configurable: true, value: 500 })
  add(box, 'button', { left: 20, top: 50, width: 80, height: 24 }, {}, 'In box')
  // An open menu (popup) with items.
  const menu = add(body, 'div', { left: 400, top: 40, width: 200, height: 120 }, { role: 'menu' })
  add(menu, 'div', { left: 404, top: 44, width: 190, height: 30 }, { role: 'menuitem', tabindex: '-1' }, 'Rename')
  add(menu, 'div', { left: 404, top: 80, width: 190, height: 30 }, { role: 'menuitem', tabindex: '-1' }, 'Duplicate')
  // A plain div with a page click listener (found through the MAIN-world hook, without stamping the DOM).
  const hooked = add(body, 'div', { left: 10, top: 200, width: 120, height: 30 }, {}, 'Hooked')
  hooked.addEventListener('click', () => {})
  // Fields.
  const field = add(body, 'input', { left: 10, top: 260, width: 200, height: 28 }, { 'aria-label': 'Name' })
  field.value = 'Ada'
  const secret = add(body, 'input', { left: 10, top: 300, width: 200, height: 28 }, { type: 'password', 'aria-label': 'Key' })
  secret.value = 'sk-secret'
  const select = add(body, 'select', { left: 10, top: 340, width: 200, height: 28 }, { 'aria-label': 'Licence' })
  select.innerHTML = '<option value="mit">MIT</option><option value="apache">Apache 2.0</option>'
  add(body, 'div', { left: 10, top: 380, width: 200, height: 28 }, { role: 'alert' }, 'Saved')
  add(body, 'iframe', { left: 500, top: 300, width: 300, height: 200 }, { src: 'https://embed.test/' })
  // Shadow DOM control.
  const host = add(body, 'div', { left: 10, top: 440, width: 120, height: 30 })
  const shadowBtn = place(document.createElement('button'), { left: 10, top: 440, width: 120, height: 30 })
  shadowBtn.textContent = 'Shadow'
  host.attachShadow({ mode: 'open' }).appendChild(shadowBtn)
  return { box, menu, hooked, field }
}

const snapshot = () => ({
  html: document.documentElement.outerHTML,
  scroll: [window.scrollX, window.scrollY, ...[...document.querySelectorAll('*')].flatMap((e) => [e.scrollTop, e.scrollLeft])],
  active: document.activeElement,
})

describe('ds_pick_read', () => {
  it('every read command leaves the DOM, scroll positions, focus and page events unchanged', () => {
    const { hooked } = buildPage()
    const page = globalThis.DsGamepad.create()
    const moves = ['scrollBy', 'scrollTo', 'scrollIntoView', 'setAttribute', 'removeAttribute'].map((m) => spy(Element.prototype, m))
    const winMoves = ['scrollBy', 'scrollTo'].map((m) => spy(window, m))
    const focusing = ['focus', 'blur'].map((m) => spy(HTMLElement.prototype, m))
    const dispatched = []
    let target = window // the realm's EventTarget.prototype (jsdom's, not Node's)
    while (!Object.prototype.hasOwnProperty.call(target, 'dispatchEvent')) target = Object.getPrototypeOf(target)
    const dispatch = target.dispatchEvent
    spy(target, 'dispatchEvent', function (event) { dispatched.push(event.type); return dispatch.call(this, event) })
    const pageEvents = []
    for (const type of PAGE_EVENTS) {
      const listener = (e) => pageEvents.push(e.type)
      window.addEventListener(type, listener, true)
      restore.push(() => window.removeEventListener(type, listener, true))
    }
    const observer = new MutationObserver(() => {})
    observer.observe(document.documentElement, { subtree: true, childList: true, attributes: true, characterData: true })
    const before = snapshot()

    const listed = page.handle('elements.list')
    expect(listed).toMatchObject({ ok: true })
    const relisted = page.handle('elements.list', { refresh: true })
    const read = page.handle('page.read')
    const frames = page.handle('frames.list')
    const status = page.handle('page.status')
    const located = listed.result.items.map((item) => page.handle('element.locate', { id: item.id }))

    expect(observer.takeRecords()).toEqual([])
    observer.disconnect()
    expect(snapshot()).toEqual(before)
    for (const m of [...moves, ...winMoves, ...focusing]) expect(m).not.toHaveBeenCalled()
    expect(pageEvents).toEqual([])
    expect(new Set(dispatched)).toEqual(new Set(PRIVATE_CHANNEL))

    // The reads did their job.
    const labels = listed.result.items.map((i) => i.label)
    expect(labels.slice(0, 2)).toEqual(['Rename', 'Duplicate']) // open popup first
    expect(labels).toEqual(expect.arrayContaining(['Home', 'In box', 'Hooked', 'Name', 'Key', 'Licence', 'Shadow']))
    expect(listed.result.items.find((i) => i.label === 'Key').valuePreview).toBe('••••')
    expect(listed.result.notices).toEqual(['Saved'])
    expect(listed.result.listenerHook).toBeUndefined()
    expect(relisted.result.items.map((i) => i.id)).toEqual(listed.result.items.map((i) => i.id))
    expect(read.result.lines.filter((l) => l.inPanel).map((l) => l.text)).toEqual(['Rename', 'Duplicate'])
    expect(read.result.lines.map((l) => l.text).join('\n')).not.toContain('sk-secret')
    expect(frames.result.frames).toHaveLength(1)
    expect(status.ok).toBe(true)
    expect(located.filter((r) => !r.ok)).toEqual([])
    expect(hooked.hasAttribute('data-ds-listen')).toBe(false)
  })

  it('passive collection judges scroll boxes from CSS; only Vimium\'s own modes nudge them', () => {
    const { box } = buildPage()
    const probe = spy(Element.prototype, 'scrollBy')
    const passive = globalThis.LocalHints.getLocalHints(false, { passive: true })
    expect(passive.some((h) => h.element === box && h.reason === 'Scroll.')).toBe(true)
    expect(probe).not.toHaveBeenCalled()
    globalThis.LocalHints.getLocalHints(false)
    expect(probe).toHaveBeenCalled()
    expect(globalThis.DomUtils.isScrollableByLayout(box)).toBe(true)
    box.style.overflowY = 'hidden'
    expect(globalThis.DomUtils.isScrollableByLayout(box)).toBe(false)
  })

  it('popups are found by standard semantics only, the same set for the list and page.read', () => {
    const tip = add(document.body, 'div', { left: 600, top: 600, width: 100, height: 30 }, { role: 'tooltip' }, 'Tip text')
    const dlg = add(document.body, 'dialog', { left: 100, top: 100, width: 300, height: 200 }, { open: '' })
    add(dlg, 'button', { left: 110, top: 110, width: 80, height: 30 }, {}, 'OK')
    add(document.body, 'button', { left: 700, top: 10, width: 80, height: 30 }, {}, 'Behind')
    const page = globalThis.DsGamepad.create()
    expect(page.handle('elements.list').result.items[0].label).toBe('OK')
    const panelText = page.handle('page.read').result.lines.filter((l) => l.inPanel).map((l) => l.text)
    expect(panelText).toEqual(expect.arrayContaining(['OK', 'Tip text']))
    expect(tip).toBeTruthy()
  })
})

describe('element.locate (D1)', () => {
  const one = (attrs = {}, rect = { left: 100, top: 100, width: 100, height: 40 }) => {
    const button = add(document.body, 'button', rect, attrs, 'Go')
    const page = globalThis.DsGamepad.create({ collect: () => [{ element: button }] })
    const id = page.handle('elements.list').result.items.find((i) => i.label === 'Go')?.id ?? '1:0'
    return { page, button, id }
  }

  it('answers the screen point of the visible centre', () => {
    const { page, id } = one()
    expect(page.handle('element.locate', { id })).toMatchObject({
      ok: true, result: { id, viewportPoint: { x: 150, y: 120 }, realClick: { x: 350, y: 250 } },
    })
  })

  it('refuses a covered element and names what covers it, without waiting', () => {
    const { page, id } = one()
    add(document.body, 'div', { left: 0, top: 0, width: 1000, height: 800 }, { id: 'veil', class: 'backdrop dim' })
    expect(page.handle('element.locate', { id })).toEqual({ ok: false, error: 'obscured', by: 'div#veil.backdrop' })
    expect(page.handle('hints.activate', { id })).toEqual({ ok: false, error: 'obscured', by: 'div#veil.backdrop' })
  })

  it.each([
    ['disabled', { disabled: '' }],
    ['disabled', { 'aria-disabled': 'true' }],
    ['hidden', { style: 'visibility: hidden' }],
  ])('refuses %s', (error, attrs) => {
    const { page, button } = one()
    for (const [k, v] of Object.entries(attrs)) button.setAttribute(k, v)
    expect(page.handle('element.locate', { id: '1:0' })).toMatchObject({ ok: false, error })
  })

  it('refuses inside inert, off screen, and gone', () => {
    const { page, button } = one()
    const wrap = document.createElement('section')
    wrap.setAttribute('inert', '')
    document.body.append(wrap)
    wrap.append(button)
    expect(page.handle('element.locate', { id: '1:0' })).toMatchObject({ ok: false, error: 'inert', by: 'section "Go"' })
    document.body.append(button)
    place(button, { left: 100, top: 900, width: 100, height: 40 })
    expect(page.handle('element.locate', { id: '1:0' })).toEqual({ ok: false, error: 'offscreen' })
    button.remove()
    expect(page.handle('element.locate', { id: '1:0' })).toEqual({ ok: false, error: 'stale-id' })
  })
})

describe('fallbacks are named in the reply', () => {
  const pageWith = (el) => globalThis.DsGamepad.create({ collect: () => [{ element: el }] })

  it('a <select> never takes the closest option: no exact match is refused with the options (F9)', () => {
    const select = add(document.body, 'select', { left: 10, top: 10, width: 200, height: 28 })
    select.innerHTML = '<option value="ca-test">Californ1a Test</option><option value="co">Colorado</option>' +
      '<option value="mit">MIT  License</option>'
    const page = pageWith(select)
    page.handle('elements.list')
    expect(page.handle('element.input', { id: '1:0', text: 'co' }).result).toMatchObject({ fillStatus: 'exact' })
    const refused = page.handle('element.input', { id: '1:0', text: 'California' })
    expect(refused).toMatchObject({ ok: false, code: 'NO_SUCH_OPTION', options: ['Californ1a Test', 'Colorado', 'MIT  License'] })
    expect(page.handle('element.input', { id: '1:0', text: 'colo' })).toMatchObject({ ok: false, code: 'NO_SUCH_OPTION' })
    expect(select.value).toBe('co')
    // Equal after trimming, collapsing spaces and case: taken, and said
    expect(page.handle('element.input', { id: '1:0', text: ' mit license ' }).result)
      .toMatchObject({ fillStatus: 'transformed', matchedOption: 'MIT  License' })
    expect(select.value).toBe('mit')
  })

  it('a NO_SUCH_OPTION refusal names at most 12 options, each clipped', () => {
    const select = add(document.body, 'select', { left: 10, top: 10, width: 200, height: 28 })
    select.innerHTML = Array.from({ length: 20 }, (_, i) => `<option value="${i}">${'x'.repeat(50)}${i}</option>`).join('')
    const page = pageWith(select)
    page.handle('elements.list')
    const refused = page.handle('element.input', { id: '1:0', text: 'none' })
    expect(refused.options).toHaveLength(13)
    expect(refused.options[12]).toBe('…')
    expect(refused.options[0]).toHaveLength(40)
    expect(refused.optionCount).toBe(20)
  })

  it('contenteditable without the editing command is refused, its text untouched (F12)', () => {
    const editor = add(document.body, 'div', { left: 10, top: 10, width: 200, height: 28 }, {}, 'old')
    Object.defineProperty(editor, 'isContentEditable', { configurable: true, get: () => true })
    const page = pageWith(editor)
    page.handle('elements.list')
    const reply = page.handle('element.input', { id: '1:0', text: 'new' })
    expect(editor.textContent).toBe('old')
    expect(reply).toMatchObject({ ok: false, error: 'VALUE_NOT_SET', code: 'VALUE_NOT_SET', why: 'no-exec-command' })
  })

  it('a controlled input that puts its old value back after the write is refused, not retried (F12)', async () => {
    const field = add(document.body, 'input', { left: 10, top: 10, width: 200, height: 28 }, { type: 'text' })
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set
    setter.call(field, 'old')
    const writes = []
    field.addEventListener('input', () => { setTimeout(() => setter.call(field, 'old'), 0) })
    Object.defineProperty(field, 'value', {
      configurable: true,
      get: () => Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').get.call(field),
      set: (v) => { writes.push(v); setter.call(field, v) },
    })
    const page = pageWith(field)
    page.handle('elements.list')
    const execCalls = []
    document.execCommand = (...a) => { execCalls.push(a); return true }
    // setTimeout(0) in the page runs before the extension's own recheck turn
    const reply = await page.handleAsync('element.input', { id: '1:0', text: 'new' })
    delete document.execCommand
    expect(reply).toEqual({ ok: false, error: 'VALUE_NOT_SET', code: 'VALUE_NOT_SET', readBack: 'old', why: 'reverted' })
    expect(execCalls).toEqual([])
    expect(writes).toEqual([])
  })

  it('a field without a native value setter says so by code', () => {
    const field = add(document.body, 'input', { left: 10, top: 10, width: 200, height: 28 }, { type: 'text' })
    let held = ''
    const saved = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')
    Object.defineProperty(HTMLInputElement.prototype, 'value', { configurable: true, get() { return held }, set: undefined })
    Object.defineProperty(field, 'value', { configurable: true, get: () => held, set: (v) => { held = v } })
    try {
      const page = pageWith(field)
      page.handle('elements.list')
      const reply = page.handle('element.input', { id: '1:0', text: 'abc' }).result
      expect(reply).toMatchObject({ fillStatus: 'exact', fallback: true, fallbackCode: 'no-native-setter', fallbackReason: 'no-native-setter' })
    } finally {
      Object.defineProperty(HTMLInputElement.prototype, 'value', saved)
    }
  })

  it('page.scroll says when the box did not move and the window scrolled instead', () => {
    const box = add(document.body, 'div', { left: 0, top: 0, width: 300, height: 100 }, { style: 'overflow-y: auto' })
    Object.defineProperty(box, 'clientHeight', { configurable: true, value: 100 })
    Object.defineProperty(box, 'scrollHeight', { configurable: true, value: 500 })
    const inner = add(box, 'button', { left: 10, top: 10, width: 80, height: 20 }, {}, 'x')
    box.scrollBy = () => {} // stuck
    let y = 0
    spy(window, 'scrollBy', ({ top }) => { y += top })
    Object.defineProperty(window, 'scrollY', { configurable: true, get: () => y })
    const page = pageWith(inner)
    page.handle('hints.open')
    const reply = page.handle('page.scroll', { dy: 120 }).result
    expect(reply).toMatchObject({ dy: 120, scrolled: 'window', fallback: true, fallbackCode: 'scroll-box-stuck',
      fallbackValues: { box: 'div' }, fallbackReason: 'scroll-box-stuck:div' })
    delete window.scrollY
  })
})

// A side panel smaller than 30% of the viewport, its own scroll box, with a field below its visible part; next to a
// big canvas that also scrolls (the box at the viewport centre).
describe('scroll areas (dsctl pick scroll --in)', () => {
  const scrolling = (el, { client, content }) => {
    let top = 0
    Object.defineProperty(el, 'clientHeight', { configurable: true, value: client })
    Object.defineProperty(el, 'scrollHeight', { configurable: true, value: content })
    Object.defineProperty(el, 'scrollTop', { configurable: true, get: () => top, set: (v) => { top = v } })
    el.scrollBy = vi.fn(({ top: dy = 0 }) => { top = Math.max(0, Math.min(content - client, top + dy)) })
    return el
  }
  const buildWorkbench = () => {
    const canvas = scrolling(add(document.body, 'div', { left: 0, top: 0, width: 700, height: 800 }, { style: 'overflow-y: auto' }),
      { client: 800, content: 2400 })
    add(canvas, 'button', { left: 300, top: 380, width: 100, height: 40 }, {}, 'Item')
    const panel = add(document.body, 'div', { left: 720, top: 560, width: 280, height: 240 })
    add(panel, 'h2', { left: 720, top: 560, width: 280, height: 36 }, {}, 'Order.Address-form 的属性')
    const body = scrolling(add(panel, 'div', { left: 720, top: 600, width: 280, height: 200 }, { style: 'overflow-y: auto' }),
      { client: 200, content: 600 })
    add(body, 'button', { left: 730, top: 610, width: 120, height: 28 }, {}, 'Run')
    const slot = add(body, 'div', { left: 730, top: 900, width: 260, height: 30 }, {}, 'address · 必填')
    const pick = add(slot, 'select', { left: 730, top: 930, width: 200, height: 28 }, { 'aria-label': '收货地区' })
    pick.innerHTML = '<option>east_region</option>'
    return { canvas, body, pick }
  }

  it('lists a small side panel with hidden content as a scroll area with moreBelow; reading scrolls nothing', () => {
    const { canvas, body } = buildWorkbench()
    const page = globalThis.DsGamepad.create()
    const moves = ['scrollBy', 'scrollTo', 'scrollIntoView'].map((m) => spy(Element.prototype, m))
    const winMoves = ['scrollBy', 'scrollTo'].map((m) => spy(window, m))
    const listed = page.handle('elements.list').result
    const read = page.handle('page.read').result
    for (const m of [...moves, ...winMoves, canvas.scrollBy, body.scrollBy]) expect(m).not.toHaveBeenCalled()
    expect(body.scrollTop).toBe(0)

    expect(listed.items.map((i) => i.label)).not.toContain('收货地区') // below the panel's visible part
    const area = listed.scrollAreas.find((a) => a.label === 'Order.Address-form 的属性')
    expect(area).toMatchObject({ moreBelow: true, moreAbove: false, pagesBelow: 2, rect: { left: 720, top: 600, width: 280, height: 200 } })
    expect(listed.scrollAreas[0].rect.width).toBe(700) // largest first
    expect(listed.items.map((i) => i.id)).not.toContain(area.id) // same id space, no clash
    // The same area, the same id, from page.read; its hidden lines name it and the way to scroll.
    expect(read.scrollAreas.find((a) => a.id === area.id)).toBeTruthy()
    const hidden = read.lines.find((l) => l.text.includes('收货地区'))
    expect(hidden).toMatchObject({ area: area.id, areaDirection: 'down' })
    expect(read.lines.find((l) => l.text === 'Run').area).toBeUndefined()
    expect(page.handle('elements.list').result.scrollAreas.map((a) => a.id)).toEqual(listed.scrollAreas.map((a) => a.id))
  })

  it('scrolls the chosen box, not the one at the centre; an element id means its nearest scroll box', () => {
    const { canvas, body, pick } = buildWorkbench()
    const page = globalThis.DsGamepad.create()
    const area = page.handle('elements.list').result.scrollAreas.find((a) => a.label.startsWith('Order'))
    page.handle('hints.open', { keepGeneration: true, onlyIds: [area.id], selectedId: area.id })
    const reply = page.handle('page.scroll', { dy: 160, in: area.id })
    expect(reply.result).toMatchObject({ dx: 0, dy: 160, scrolled: 'element', in: area.id })
    expect(body.scrollBy).toHaveBeenCalledTimes(1)
    expect(canvas.scrollBy).not.toHaveBeenCalled()
    // An element inside: the box around it.
    const run = page.handle('elements.list').result.items.find((i) => i.label === 'Run')
    expect(page.handle('page.scroll', { dy: 160, in: run.id }).result.dy).toBe(160)
    expect(canvas.scrollBy).not.toHaveBeenCalled()
    // At its edge it says so (0), and nothing else scrolls instead.
    expect(page.handle('page.scroll', { dy: 160, in: area.id }).result.dy).toBe(80)
    expect(page.handle('page.scroll', { dy: 160, in: area.id }).result).toMatchObject({ dy: 0, scrolled: 'element' })
    expect(canvas.scrollBy).not.toHaveBeenCalled()
    // Unknown ids and boxes that do not scroll are refused.
    expect(page.handle('page.scroll', { dy: 160, in: '1:999' })).toMatchObject({ ok: false, error: 'stale-id' })
    const lone = add(document.body, 'button', { left: 900, top: 10, width: 60, height: 20 }, {}, 'Lone')
    const loneId = page.handle('elements.list').result.items.find((i) => i.label === 'Lone').id
    expect(page.handle('page.scroll', { dy: 160, in: loneId })).toMatchObject({ ok: false, error: 'not-scrollable' })
    expect(lone && pick).toBeTruthy()
  })
})

// PICK-KEYS: a web terminal. Its rows are `aria-hidden` (hidden from assistive technology, shown to the person), or it
// is drawn on a canvas with a text input nobody sees. By geometry and standard markup only: no terminal library is named.
describe('text the person sees that markup hides or a canvas draws', () => {
  it('reads a large aria-hidden block of text line by line; a small one (an icon) stays out', () => {
    const body = document.body
    const term = add(body, 'div', { left: 0, top: 100, width: 800, height: 400 })
    const rows = add(term, 'div', { left: 0, top: 100, width: 800, height: 400 }, { 'aria-hidden': 'true' })
    for (const [i, text] of ['$ make test', '1779 passed, 0 failed', '$'].entries()) {
      const row = add(rows, 'div', { left: 0, top: 100 + i * 18, width: 800, height: 18 })
      add(row, 'span', { left: 0, top: 100 + i * 18, width: 200, height: 18 }, {}, text)
    }
    const button = add(body, 'button', { left: 10, top: 10, width: 120, height: 24 })
    add(button, 'span', { left: 12, top: 12, width: 20, height: 20 }, { 'aria-hidden': 'true' }, 'check_circle_outline')
    button.append('Save')
    // Hidden for real: `hidden` wins whatever its size.
    add(body, 'div', { left: 0, top: 520, width: 800, height: 200 }, { 'aria-hidden': 'true', hidden: '' }, 'never shown to anyone at all')

    const lines = globalThis.DsGamepad.create().handle('page.read').result.lines.map((l) => l.text)
    expect(lines).toEqual(expect.arrayContaining(['$ make test', '1779 passed, 0 failed', '$']))
    expect(lines.join('\n')).not.toContain('check_circle_outline')
    expect(lines.join('\n')).not.toContain('never shown')
  })

  it('a canvas that takes typing is counted for page.read and listed so it can be clicked into', () => {
    const body = document.body
    const box = add(body, 'div', { left: 0, top: 100, width: 800, height: 400 }, { 'aria-label': 'Terminal 1', role: 'region' })
    add(box, 'textarea', { left: 0, top: 100, width: 1, height: 1 }, { style: 'opacity: 0' })
    const screen = add(box, 'div', { left: 0, top: 100, width: 800, height: 400 })
    add(screen, 'canvas', { left: 0, top: 100, width: 800, height: 400 })
    add(screen, 'canvas', { left: 0, top: 100, width: 800, height: 400 }) // a second layer of the same box
    // A chart: a canvas with no text input near it. Not counted, not listed.
    add(add(body, 'div', { left: 0, top: 520, width: 400, height: 200 }), 'canvas', { left: 0, top: 520, width: 400, height: 200 })

    const page = globalThis.DsGamepad.create()
    expect(page.handle('page.read').result.canvasAreas).toBe(1)
    const drawn = page.handle('elements.list').result.items.filter((i) => i.label === 'Terminal 1')
    expect(drawn).toHaveLength(1)
    expect(drawn[0]).toMatchObject({ kind: 'other', rect: { left: 0, top: 100, width: 800, height: 400 } })
  })

  it('a page without one says nothing about canvases', () => {
    add(document.body, 'p', { left: 0, top: 0, width: 300, height: 20 }, {}, 'Plain text')
    expect(globalThis.DsGamepad.create().handle('page.read').result.canvasAreas).toBeUndefined()
  })
})
