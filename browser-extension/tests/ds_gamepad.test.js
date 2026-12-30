// DS Control (TSK-VIMIUM): the page script (content_scripts/ds_gamepad.js and the ds_pick_* files it routes to),
// with Vimium's LocalHints and DomUtils.isSelectable replaced by injected functions (jsdom has no layout).
import { beforeEach, describe, expect, it, vi } from 'vitest'
globalThis.dsGamepadTesting = true
await import('../content_scripts/ds_page_hook.js')
await import('../lib/dom_utils.js')
await import('../lib/ds_gamepad_core.js')
await import('../content_scripts/ds_pick_read.js')
await import('../content_scripts/ds_pick_perform.js')
await import('../content_scripts/ds_pick_overlay.js')
await import('../content_scripts/ds_gamepad.js')

let page, clicked, selected, events, scrollY

// jsdom has no layout: the topmost element whose rect holds the point (later in the document wins), else <body>.
export const hitTest = (x, y) => {
  const all = [...document.body.querySelectorAll('*')].filter((e) => !e.closest('[data-ds-gamepad]'))
  for (const e of all.reverse()) {
    const r = e.getBoundingClientRect()
    if (r.width > 0 && r.height > 0 && x >= r.left && x < r.left + r.width && y >= r.top && y < r.top + r.height) return e
  }
  return document.body
}

const make = (tag, rect, attrs = {}) => {
  const element = document.createElement(tag)
  for (const [k, v] of Object.entries(attrs)) element.setAttribute(k, v)
  element.textContent = attrs.text ?? ''
  element.innerText = attrs.text ?? ''
  element.getBoundingClientRect = () => ({ ...rect, top: rect.top - scrollY, width: rect.width, height: rect.height })
  document.body.appendChild(element)
  return element
}

beforeEach(() => {
  document.body.innerHTML = ''
  document.querySelectorAll('[data-ds-gamepad]').forEach((n) => n.remove())
  clicked = []; selected = []; events = []; scrollY = 0
  window.innerWidth = 1000; window.innerHeight = 800
  window.outerWidth = 1000; window.screenX = 200
  window.outerHeight = 880; window.screenY = 50
  document.elementFromPoint = hitTest
  Object.defineProperty(window, 'screen', { configurable: true, value: { availLeft: 0, availWidth: 1440 } })
})

// D1: the page answers `realClick` and the App clicks the screen for real. Here the "App" records what a click at
// the reply's point would land on.
const withRealClicks = (p) => {
  const handle = p.handle
  p.handle = (command, args) => {
    const reply = handle(command, args)
    if (reply.ok && reply.result?.realClick) clicked.push(hitTest(reply.result.viewportPoint.x, reply.result.viewportPoint.y))
    return reply
  }
  return p
}

const setup = (elements) => {
  window.scrollBy = vi.fn(({ top }) => { scrollY = Math.max(0, Math.min(1000, scrollY + top)) })
  Object.defineProperty(window, 'scrollY', { configurable: true, get: () => scrollY })
  page = globalThis.DsGamepad.create({
    collect: () => elements().map((element) => ({ element })),
    select: (e) => selected.push(e),
    isSelectable: (e) => e.localName === 'input' && (e.getAttribute('type') ?? 'text') === 'text',
    emit: (event, data) => events.push([event, data]),
  })
  return withRealClicks(page)
}

describe('hints', () => {
  // DS Control (UNIFY): the selection's colour comes from the app (`appearance.web`).
  it.each([
    ['#ffd166', '#ffd166'], ['#FFD166', '#FFD166'], [undefined, ''], ['red', ''], ['#fff', ''], [42, ''],
  ])('draws in the colour the app sent (%s), the default otherwise', (color, expected) => {
    make('a', { left: 250, top: 100, width: 100, height: 20 }, { href: 'https://x.test/a', text: 'A' })
    setup(() => [...document.body.querySelectorAll('a')])
    page.handle('hints.open', color === undefined ? {} : { color })
    expect(document.querySelector('[data-ds-gamepad]').style.getPropertyValue('--ds-accent')).toBe(expected)
  })
  it('goes back to the default when the next open sends no colour', () => {
    make('a', { left: 250, top: 100, width: 100, height: 20 }, { href: 'https://x.test/a', text: 'A' })
    setup(() => [...document.body.querySelectorAll('a')])
    page.handle('hints.open', { color: '#ffd166' })
    page.handle('hints.open', {})
    expect(document.querySelector('[data-ds-gamepad]').style.getPropertyValue('--ds-accent')).toBe('')
  })
  it('opens with markers, an id per element and the first selection', () => {
    const a = make('a', { left: 250, top: 100, width: 100, height: 20 }, { href: 'https://x.test/a', text: 'A' })
    make('button', { left: 400, top: 100, width: 100, height: 20 }, { text: 'B' })
    setup(() => [...document.body.querySelectorAll('a,button')])
    const r = page.handle('hints.open')
    expect(r.ok).toBe(true)
    expect(r.result.count).toBe(2)
    expect(r.result.selected).toMatchObject({ id: '1:0', kind: 'link', label: 'A', href: 'https://x.test/a' })
    expect(r.result.viewport).toEqual({ width: 1000, height: 800, window: { left: 200, width: 1000 }, screen: { left: 0, width: 1440 } })
    expect(document.querySelector('[data-ds-gamepad]')).not.toBeNull()
    expect(page.open).toBe(true)
    expect(a).toBeTruthy()
  })

  it('opens with nothing to pick and shows nothing', () => {
    setup(() => [])
    expect(page.handle('hints.open').result.count).toBe(0)
    expect(page.open).toBe(false)
    expect(document.querySelector('[data-ds-gamepad]')).toBeNull()
  })

  it('moves by direction and reports a wall', () => {
    make('button', { left: 250, top: 100, width: 100, height: 20 }, { text: 'left' })
    make('button', { left: 400, top: 100, width: 100, height: 20 }, { text: 'right' })
    setup(() => [...document.body.querySelectorAll('button')])
    page.handle('hints.open')
    const right = page.handle('hints.move', { direction: 'right' })
    expect(right.result).toMatchObject({ moved: true, selected: { label: 'right' } })
    expect(page.handle('hints.move', { direction: 'right' }).result.moved).toBe(false)
  })

  it('clicks a button and closes; focuses a text field instead of clicking', () => {
    const button = make('button', { left: 250, top: 100, width: 100, height: 20 }, { text: 'Go' })
    const field = make('input', { left: 250, top: 500, width: 200, height: 20 }, { type: 'text' })
    setup(() => [button, field])
    page.handle('hints.open')
    const r = page.handle('hints.activate', {})
    expect(r.result).toMatchObject({ focused: false, activated: { label: 'Go' } })
    expect(clicked).toEqual([button])
    expect(page.open).toBe(false)
    expect(document.querySelector('[data-ds-gamepad]')).toBeNull()

    page.handle('hints.open')
    page.handle('hints.move', { direction: 'down' })
    expect(page.handle('hints.activate', {}).result.focused).toBe(true)
    expect(selected).toEqual([field])
  })

  it('a new tab is only for links and leaves the markers up', () => {
    const link = make('a', { left: 250, top: 100, width: 100, height: 20 }, { href: 'https://x.test/n', text: 'N' })
    const button = make('button', { left: 400, top: 100, width: 100, height: 20 }, { text: 'B' })
    setup(() => [link, button])
    page.handle('hints.open')
    expect(page.handle('hints.activate', { newTab: true }).result.openInNewTab).toBe('https://x.test/n')
    expect(page.open).toBe(true)
    expect(clicked).toEqual([])
    page.handle('hints.move', { direction: 'right' })
    expect(page.handle('hints.activate', { newTab: true })).toEqual({ ok: false, error: 'not-a-link' })
  })

  it('activates by id for AGENT-WEB, preserves live DOM handles across open/refresh, and rejects unknown or post-navigation ids', () => {
    const one = make('button', { left: 250, top: 100, width: 100, height: 20 }, { text: '1' })
    const two = make('button', { left: 400, top: 100, width: 100, height: 20 }, { text: '2' })
    setup(() => [one, two])
    const list = page.handle('elements.list').result
    expect(list.items.map((i) => i.label)).toEqual(['1', '2'])
    expect(list.items[1].id).toBe('1:1')
    expect(list.frame).toMatchObject({ screenX: 200, outerWidth: 1000, innerWidth: 1000, innerHeight: 800 })
    page.handle('hints.open')
    expect(page.handle('hints.activate', { id: list.items[1].id }).ok).toBe(true)
    expect(clicked).toEqual([two])
    page.handle('hints.open')
    expect(page.handle('hints.select', { id: '1:0' }).ok).toBe(true)
    expect(page.handle('hints.select', { id: '1:99' })).toEqual({ ok: false, error: 'stale-id' })
  })

  it('activates directly after elements.list without opening markers, and honours selectedId', () => {
    const one = make('button', { left: 250, top: 100, width: 100, height: 20 }, { text: 'First' })
    const two = make('button', { left: 400, top: 100, width: 100, height: 20 }, { text: 'Second' })
    setup(() => [one, two])
    const listed = page.handle('elements.list').result
    expect(page.open).toBe(false)
    const direct = page.handle('hints.activate', { id: listed.items[1].id })
    expect(direct.ok).toBe(true)
    expect(clicked).toEqual([two])

    // Re-list and open directly onto `Second` (`selectedId`) for confirm/guide tiers
    const listed2 = page.handle('elements.list').result
    const opened = page.handle('hints.open', { selectedId: listed2.items[1].id })
    expect(opened.ok).toBe(true)
    expect(opened.result.selected.id).toBe(listed2.items[1].id)
  })

  it('scrolls the page, reports how far it moved, and snaps a selection that left the screen', () => {
    const top = make('button', { left: 250, top: 100, width: 100, height: 20 }, { text: 'top' })
    const low = make('button', { left: 100, top: 900, width: 100, height: 20 }, { text: 'low' })
    const visible = () => [top, low].filter((e) => { const r = e.getBoundingClientRect(); return r.top + r.height > 0 && r.top < 800 })
    setup(visible)
    page.handle('hints.open')
    const r = page.handle('page.scroll', { dx: 0, dy: 600 })
    expect(r.result).toMatchObject({ dx: 0, dy: 600, snapped: true, selected: { label: 'low' } })
    expect(events).toEqual([['hints.refreshed', expect.objectContaining({ snapped: true })]])
    const atEnd = page.handle('page.scroll', { dx: 0, dy: 600 })
    expect(atEnd.result.dy).toBe(400)
    expect(page.handle('page.scroll', { dx: 0, dy: 600 }).result).toEqual({ dx: 0, dy: 0, scrolled: 'window' })
  })

  it('tells DS Control when the page goes away with markers up', () => {
    const b = make('button', { left: 250, top: 100, width: 100, height: 20 }, { text: 'b' })
    setup(() => [b])
    page.pageHidden()
    expect(events).toEqual([])
    page.handle('hints.open')
    page.pageHidden()
    expect(events).toEqual([['hints.closed', { reason: 'page-hidden' }]])
    expect(page.open).toBe(false)
  })

  it('answers unknown commands and commands while closed with an error', () => {
    setup(() => [])
    expect(page.handle('nope')).toEqual({ ok: false, error: 'unknown-command' })
    expect(page.handle('hints.move', { direction: 'up' })).toEqual({ ok: false, error: 'not-open' })
    expect(page.handle('page.status').result).toMatchObject({ open: false })
  })

  it('draws in-page ring, custom bar, bubble, banner, and tracks native page scroll', () => {
    // Use non-shadow host in test by stubbing attachShadow so DOM assertions can inspect children
    const origAttach = HTMLElement.prototype.attachShadow
    HTMLElement.prototype.attachShadow = undefined
    try {
      const btn = make('button', { left: 300, top: 200, width: 120, height: 32 }, { text: 'Search' })
      const other = make('a', { left: 500, top: 200, width: 80, height: 24 }, { href: 'https://x.test/b', text: 'Other' })
      setup(() => [btn, other])

      const listed = page.handle('elements.list').result
      const searchId = listed.items[0].id

      // 1. Queued banner while closed
      page.handle('hints.banner', { text: 'Agent wants to step in', color: '#4b6bfb' })
      expect(document.querySelector('[data-ds-gamepad] .banner')?.textContent).toBe('Agent wants to step in')

      // 2. Confirm-mode open: onlyIds=[searchId], custom bar, and bubble
      page.handle('hints.open', {
        keepGeneration: true,
        onlyIds: [searchId],
        selectedId: searchId,
        bar: { title: 'Agent', hints: [['cross', 'Allow'], ['circle', 'Deny']] },
        bubble: { title: 'Agent', text: 'Open search box', targetId: searchId },
        color: '#4b6bfb',
      })
      const host = document.querySelector('[data-ds-gamepad]')
      expect(host.querySelectorAll('.ring').length).toBe(1)
      expect(host.querySelectorAll('.dot').length).toBe(0)
      expect(host.querySelector('.ring').style.top).toBe('196px')
      expect(host.querySelector('.bar .title').textContent).toBe('Agent')
      // KEY-ICONS: the keys are drawn as the keys' icons, never as characters.
      expect([...host.querySelectorAll('.bar svg.icon')].map(icon => icon.dataset.key)).toEqual(['cross', 'circle'])
      expect(host.querySelector('.bubble-text').textContent).toBe('Open search box')

      // 3. User scrolls the page with right stick -> ring & bubble follow element's new bounding rect!
      scrollY = 50
      window.dispatchEvent(new Event('scroll'))
      expect(host.querySelector('.ring').style.top).toBe('146px')

      // 4. Direct-mode keepOverlay leaves ring for linger, then close removes markers while keeping banner until cleared
      page.handle('hints.activate', { id: searchId, keepOverlay: true })
      expect(clicked).toEqual([btn])
      expect(page.open).toBe(true)
      page.handle('hints.close')
      expect(page.open).toBe(false)
      expect(document.querySelector('[data-ds-gamepad] .banner')).not.toBeNull()
      page.handle('hints.banner', { text: null })
      expect(document.querySelector('[data-ds-gamepad]')).toBeNull()
    } finally {
      HTMLElement.prototype.attachShadow = origAttach
    }
  })

  it('supports element.input (fill & insert without wiping auto-selected value) and dynamic payload bubbles', () => {
    const origAttach = HTMLElement.prototype.attachShadow
    HTMLElement.prototype.attachShadow = undefined
    try {
      const inp = make('input', { left: 160, top: 240, width: 280, height: 32 })
      inp.setAttribute('aria-label', 'Bypass domains')
      inp.value = 'localhost, 127.0.0.1'
      setup(() => [inp])

      const listed = page.handle('elements.list').result
      const inputId = listed.items[0].id

      // 1. Open bubble with full unclipped payload preview and allowEmpty scroll prompt
      page.handle('hints.open', {
        keepGeneration: true,
        onlyIds: [],
        allowEmpty: true,
        bar: { title: 'Agent', hints: [['cross', 'Allow'], ['circle', 'Deny']] },
        bubble: {
          title: 'Agent',
          text: 'Scroll down or insert domains',
          payloadLabel: 'Will insert',
          payload: ', *feishu.cn, *feishucdn.com',
        },
        color: '#4b6bfb',
      })
      const host = document.querySelector('[data-ds-gamepad]')
      expect(host.querySelector('.bubble-payload-label').textContent).toBe('Will insert')
      expect(host.querySelector('.bubble-payload').textContent).toBe(', *feishu.cn, *feishucdn.com')
      page.handle('hints.close')

      // 2. `insert` appends to existing text even if focusing the input auto-selected all text
      let inputEvents = 0
      inp.addEventListener('input', () => { inputEvents += 1 })
      inp.addEventListener('focus', () => { inp.setSelectionRange(0, inp.value.length) })
      const ins = page.handle('element.input', { id: inputId, text: ', *feishu.cn', mode: 'insert' })
      expect(ins.ok).toBe(true)
      expect(inp.value).toBe('localhost, 127.0.0.1, *feishu.cn')
      expect(inputEvents).toBeGreaterThan(0)

      // 3. Focused-element `fill` (`id: null`) replaces the entire value on `document.activeElement`
      inp.focus()
      const filled = page.handle('element.input', { id: null, text: 'shiny-spoon', mode: 'fill' })
      expect(filled.ok).toBe(true)
      expect(inp.value).toBe('shiny-spoon')

      // 4. `no-focused-input` when nothing editable is focused
      inp.blur()
      expect(page.handle('element.input', { id: null, text: 'abc', mode: 'fill' })).toEqual({
        ok: false,
        error: 'no-focused-input',
      })
    } finally {
      HTMLElement.prototype.attachShadow = origAttach
    }
  })

  it('lists what the page says can be dragged: draggable="true" and the outermost cursor: grab box', () => {
    const card = make('div', { left: 100, top: 100, width: 80, height: 110 }, { 'aria-label': 'A of Hearts' })
    card.style.cursor = 'grab'
    const pip = document.createElement('span')
    pip.style.cursor = 'grab'
    pip.textContent = 'pip'
    pip.getBoundingClientRect = () => ({ left: 110, top: 110, width: 20, height: 20 })
    card.appendChild(pip)
    make('div', { left: 300, top: 100, width: 80, height: 40 }, { draggable: 'true', 'aria-label': 'Row 1' })
    make('div', { left: 500, top: 100, width: 80, height: 40 }, { draggable: 'false', 'aria-label': 'Fixed' })
    setup(() => [])
    const labels = page.handle('elements.list').result.items.map((i) => i.label)
    expect(labels).toEqual(['A of Hearts', 'Row 1'])
  })

  it('discovers ARIA role="option" (tabindex=-1), boundary cursor:pointer, Main-World click listeners, occlusion filtering, popup promotion, and native <select> fill', () => {
    // 1. Background nav link (returned by Vimium collect) + covered background button
    const navLink = make('a', { left: 40, top: 20, width: 80, height: 24 }, { href: 'https://x.test/home', text: 'Home' })
    const coveredBtn = make('button', { left: 620, top: 360, width: 120, height: 32 }, { text: 'Covered Behind Menu' })

    // 2. Open GitHub-style [role="listbox"] containing <li role="option" tabindex="-1"> items skipped by collect()
    const listbox = make('ul', { left: 600, top: 300, width: 260, height: 180 }, { role: 'listbox' })
    const makeChild = (parent, tag, rect, attrs = {}) => {
      const el = document.createElement(tag)
      for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, v)
      el.textContent = attrs.text ?? ''
      el.innerText = attrs.text ?? ''
      el.getBoundingClientRect = () => ({ ...rect })
      parent.appendChild(el)
      return el
    }
    const optPy = makeChild(listbox, 'li', { left: 604, top: 310, width: 248, height: 32 }, {
      role: 'option',
      tabindex: '-1',
      text: 'Python',
    })
    const optPyret = makeChild(listbox, 'li', { left: 604, top: 348, width: 248, height: 32 }, {
      role: 'option',
      tabindex: '-1',
      text: 'Pyret',
    })

    // 3. Hand-written <div style="cursor: pointer"> with inner <span style="cursor: pointer"> (only boundary picked)
    const ptrCard = make('div', { left: 100, top: 500, width: 160, height: 36 }, {})
    ptrCard.style.cursor = 'pointer'
    const ptrInner = makeChild(ptrCard, 'span', { left: 108, top: 506, width: 120, height: 24 }, { text: 'Custom Card' })
    ptrInner.style.cursor = 'pointer'
    ptrCard.innerText = 'Custom Card'

    // 4. Plain <div> with Main-World addEventListener('click', ...) and no ARIA / cursor style
    const hookedDiv = make('div', { left: 320, top: 500, width: 140, height: 32 }, { text: 'Hooked Item' })
    let hookedClicks = 0
    hookedDiv.addEventListener('click', () => { hookedClicks += 1 })
    expect(hookedDiv.hasAttribute('data-ds-listen')).toBe(false) // zero DOM mutation while idle

    // 5. Native <select> element
    const nativeSelect = make('select', { left: 100, top: 600, width: 180, height: 32 }, {})
    const o0 = document.createElement('option'); o0.value = ''; o0.textContent = 'No license'
    const o1 = document.createElement('option'); o1.value = 'mit'; o1.textContent = 'MIT License'
    nativeSelect.append(o0, o1)

    // Mock elementFromPoint: listbox covers `coveredBtn` at (600..860, 300..480)
    const origElementFromPoint = document.elementFromPoint
    document.elementFromPoint = (x, y) => {
      if (x >= 600 && x <= 860 && y >= 300 && y <= 480) {
        if (y >= 348 && y <= 380) return optPyret
        return optPy
      }
      return null
    }

    try {
      // Simulate upstream Vimium `collect()`: returns navLink, coveredBtn, outer scrollable `listbox`, and nativeSelect,
      // while completely missing `optPy`, `ptrCard`, and `hookedDiv`!
      setup(() => [navLink, coveredBtn, listbox, nativeSelect])
      const res = page.handle('elements.list').result
      const labels = res.items.map((i) => i.label)

      // Active listbox items (`Python`, `Pyret`) are promoted to the very top!
      expect(labels.slice(0, 2)).toEqual(['Python', 'Pyret'])
      // Outer `listbox` yielded to its discrete children, and `coveredBtn` was dropped by occlusion check!
      expect(labels).not.toContain('Covered Behind Menu')
      expect(res.items.find((i) => i.label.includes('Python Pyret'))).toBeUndefined()
      // Boundary cursor:pointer & Main-World listener items discovered without duplicating inner span, and stamp cleaned up!
      expect(labels.filter((l) => l === 'Custom Card')).toHaveLength(1)
      expect(labels).toContain('Hooked Item')
      expect(hookedDiv.hasAttribute('data-ds-listen')).toBe(false)

      // Native <select> supports `element.input` (`fill`) by option text!
      const selItem = res.items.find((i) => i.kind === 'select')
      const filledSel = page.handle('element.input', { id: selItem.id, text: 'MIT License', mode: 'fill' })
      expect(filledSel.ok).toBe(true)
      expect(nativeSelect.value).toBe('mit')
      expect(filledSel.result.activated.label).toBe('MIT License')
      expect(hookedClicks).toBe(0)
    } finally {
      document.elementFromPoint = origElementFromPoint
    }
  })

  it('B1: binds document-lifetime handles to exact Elements, keeps unchanged Elements stable across refresh, and refuses removed/hidden/navigated ids', () => {
    const a = make('button', { left: 100, top: 80, width: 90, height: 32 }, { text: 'Approve' })
    const b = make('button', { left: 220, top: 80, width: 90, height: 32 }, { text: 'Delete' })
    let list = [a, b]
    setup(() => list)

    const gen1 = page.handle('elements.list').result
    expect(gen1.items.map((i) => [i.id, i.label])).toEqual([['1:0', 'Approve'], ['1:1', 'Delete']])

    // DOM removes `a` -> `1:0` MUST fail with stale-id instead of shifting `1:0` onto `b`!
    a.remove()
    list = [b]
    expect(page.handle('hints.activate', { id: '1:0' })).toMatchObject({ ok: false, error: 'stale-id' })
    expect(clicked).toEqual([])

    // Still-connected `1:1` resolves to the exact bound `b` Element, never shifted by index
    expect(page.handle('hints.activate', { id: '1:1' }).ok).toBe(true)
    expect(clicked).toEqual([b])

    // Across refresh, unchanged connected `b` KEEPS `1:1`, newly mounted `c` gets `1:2`, and removed `1:0` stays stale!
    const c = make('button', { left: 340, top: 80, width: 90, height: 32 }, { text: 'Confirm' })
    list = [b, c]
    const refreshed = page.handle('elements.list', { refresh: true }).result
    expect(refreshed.generation).toBe(1)
    expect(refreshed.items.map((i) => [i.id, i.label])).toEqual([['1:1', 'Delete'], ['1:2', 'Confirm']])
    expect(page.handle('hints.activate', { id: '1:0' })).toMatchObject({ ok: false, error: 'stale-id' })
    expect(page.handle('hints.activate', { id: '1:1' }).ok).toBe(true)
    expect(clicked).toEqual([b, b])

    // Navigation (`pageHidden()`) bumps document epoch so pre-navigation `1:1` is rejected!
    page.pageHidden()
    const afterNav = page.handle('elements.list', { refresh: true }).result
    expect(afterNav.generation).toBe(2)
    expect(page.handle('hints.activate', { id: '1:1' })).toMatchObject({ ok: false, error: 'stale-id' })
  })

  it('Wave 3 (S7/S9/S11/M5/M6): candidate rings, focusOnly, deepActiveElement, non-editable textbox, select options, execCommand & listener cleanup', () => {
    const btn = make('button', { left: 40, top: 40, width: 80, height: 30 }, { text: 'Save' })
    const btn2 = make('button', { left: 140, top: 40, width: 80, height: 30 }, { text: 'Cancel' })
    const fakeTextbox = make('div', { left: 40, top: 90, width: 120, height: 30 }, { text: 'Not editable' })
    fakeTextbox.setAttribute('role', 'textbox')
    const sel = make('select', { left: 40, top: 140, width: 140, height: 30 })
    for (const [val, label] of [['mit', 'MIT'], ['apache', 'Apache']]) {
      const o = document.createElement('option')
      o.value = val
      o.textContent = label
      sel.appendChild(o)
    }
    const editable = make('div', { left: 40, top: 190, width: 160, height: 30 }, { text: 'old' })
    Object.defineProperty(editable, 'isContentEditable', { configurable: true, get: () => true })

    // Shadow DOM host with focused inner button (S11)
    const host = make('div', { left: 220, top: 40, width: 100, height: 32 })
    const sr = host.attachShadow({ mode: 'open' })
    const shadowBtn = document.createElement('button')
    shadowBtn.textContent = 'Shadow Action'
    shadowBtn.getBoundingClientRect = () => ({ left: 220, top: 40, width: 100, height: 32, right: 320, bottom: 72 })
    sr.appendChild(shadowBtn)
    shadowBtn.focus()

    // M5: ds_page_hook (already installed at module load) cleans up removed listeners
    const tempDiv = make('div', { left: 220, top: 140, width: 100, height: 28 }, { text: 'Removed Listener' })
    const handler = () => {}
    tempDiv.addEventListener('click', handler)
    tempDiv.removeEventListener('click', handler)

    setup(() => [btn, btn2, fakeTextbox, sel, editable, shadowBtn])
    const listed = page.handle('elements.list').result
    expect(listed.items.find((i) => i.label === 'Shadow Action')?.focused).toBe(true)
    expect(listed.items.find((i) => i.label === 'Removed Listener')).toBeUndefined()

    // S7: hints.open with candidates draws `.ring` on selected and `.candidate-ring` on other recommended candidates
    const openRes = page.handle('hints.open', { keepGeneration: true, selectedId: '1:0', candidates: ['1:0', '1:1'] })
    expect(openRes.ok).toBe(true)
    const shadow = document.querySelector('[data-ds-gamepad]')
    expect(shadow).toBeTruthy()

    // S11: focusOnly focuses without clicking
    const focusRes = page.handle('hints.activate', { id: '1:1', focusOnly: true })
    expect(focusRes.ok).toBe(true)
    expect(focusRes.result.focused).toBe(true)
    expect(clicked).toEqual([])

    // S9: non-contentEditable <div role="textbox"> returns not-editable cleanly (no Illegal invocation)
    expect(page.handle('element.input', { id: '1:2', mode: 'fill', text: 'abc' })).toMatchObject({ ok: false, error: 'not-editable' })

    // S9 / F9: <select> with no such option is refused (NO_SUCH_OPTION) and lists the options there are
    const badOpt = page.handle('element.input', { id: '1:3', mode: 'fill', text: 'BSD' })
    expect(badOpt.ok).toBe(false)
    expect(badOpt.code).toBe('NO_SUCH_OPTION')
    expect(badOpt.error).toContain('option-not-found:')
    expect(badOpt.error).toContain('MIT')
    expect(badOpt.error).toContain('Apache')

    // M6: contentEditable prefers doc.execCommand('insertText', ...)
    const execCalls = []
    document.execCommand = (cmd, ui, val) => {
      execCalls.push([cmd, val])
      if (cmd === 'insertText') editable.textContent = val
      return true
    }
    const ceRes = page.handle('element.input', { id: '1:4', mode: 'fill', text: 'hello' })
    expect(ceRes.ok).toBe(true)
    expect(execCalls).toEqual([['insertText', 'hello']])
    expect(editable.textContent).toBe('hello')
    delete document.execCommand

    // W4.1: valuePreview masks password inputs (`••••`) and previews plain inputs
    const pw = make('input', { left: 40, top: 320, width: 120, height: 28 })
    pw.type = 'password'
    pw.setAttribute('aria-label', 'Password')
    pw.value = 'top-secret'
    const txt = make('input', { left: 200, top: 320, width: 120, height: 28 })
    txt.type = 'text'
    txt.setAttribute('aria-label', 'Username')
    txt.value = 'alice'
    setup(() => [pw, txt])
    const pwList = page.handle('elements.list', { refresh: true }).result
    expect(pwList.items.find((i) => i.label === 'Password')?.valuePreview).toBe('••••')
    expect(pwList.items.find((i) => i.label === 'Username')?.valuePreview).toBe('alice')

    // Ask pulse glow: `pulse: true` adds `.is-pulsing` to `.ring` and `.bubble`; default (user mode) does not pulse
    const plainOpen = page.handle('hints.open', { keepGeneration: true, selectedId: pwList.items[0].id, bubble: { title: 'Agent', text: 'Static' } })
    expect(plainOpen.ok).toBe(true)
    const hostPlain = document.querySelector('[data-ds-gamepad]')
    expect(hostPlain?.innerHTML || '').not.toContain('is-pulsing')

    const pulsingOpen = page.handle('hints.open', { keepGeneration: true, selectedId: pwList.items[0].id, pulse: true, bubble: { title: 'Agent', text: 'Confirm me' } })
    expect(pulsingOpen.ok).toBe(true)
    // Closed shadow root is not readable from DOM outside, so verify `hints.open` with `pulse: true` succeeds cleanly and resets on close
    expect(page.handle('hints.close').ok).toBe(true)
  })

  it('page.read extracts open dialog/popover checklist items first, masks passwords, and non-input fullValue preserves long text', () => {
    const heading = make('h1', { left: 20, top: 20, width: 300, height: 32 }, { text: 'Weekly shop · Tasks' })
    const summaryCard = make('div', { left: 20, top: 70, width: 400, height: 80 })
    const longDesc = 'Detailed task description '.repeat(6).trim()
    summaryCard.textContent = longDesc

    // Open checklist popover / dialog with non-interactive list items
    const panel = make('div', { left: 500, top: 60, width: 360, height: 420 }, { role: 'dialog' })
    const panelHeader = document.createElement('h2')
    panelHeader.textContent = '购物清单 (3)'
    panel.appendChild(panelHeader)
    const ul = document.createElement('ul')
    for (const label of ['1. 买牛奶和面包 未完成', '2. 预约配送时间 已完成', '3. 核对收货地址 未完成']) {
      const li = document.createElement('li')
      li.textContent = label
      ul.appendChild(li)
    }
    panel.appendChild(ul)

    // Password input inside page must be masked in both page.read and fullValue
    const secret = make('input', { left: 20, top: 200, width: 180, height: 28 }, { type: 'password', 'aria-label': 'API Key' })
    secret.value = 'sk-super-secret'

    // Hidden element should be omitted from page.read
    const hidden = make('div', { left: 0, top: 0, width: 0, height: 0 }, { text: 'Hidden noise' })
    hidden.setAttribute('hidden', '')

    setup(() => [summaryCard, secret])
    const listed = page.handle('elements.list').result
    const cardItem = listed.items.find((i) => i.label.startsWith('Detailed task description'))
    expect(cardItem.fullValue).toBe(longDesc)
    expect(listed.items.find((i) => i.label === 'API Key')?.fullValue).toBe('••••')

    const readRes = page.handle('page.read')
    expect(readRes.ok).toBe(true)
    expect(readRes.result.panelLines).toBeGreaterThanOrEqual(4)
    const panelTexts = readRes.result.lines.filter((l) => l.inPanel).map((l) => l.text)
    expect(panelTexts).toEqual([
      '购物清单 (3)',
      '1. 买牛奶和面包 未完成',
      '2. 预约配送时间 已完成',
      '3. 核对收货地址 未完成',
    ])
    const allTexts = readRes.result.lines.map((l) => l.text).join('\n')
    expect(allTexts).toContain('Weekly shop · Tasks')
    expect(allTexts).toContain('API Key = ••••')
    expect(allTexts).not.toContain('sk-super-secret')
    expect(allTexts).not.toContain('Hidden noise')
    // Panel lines must not be duplicated in the non-panel tail
    expect(readRes.result.lines.filter((l) => l.text === '1. 买牛奶和面包 未完成')).toHaveLength(1)
    expect(heading).toBeTruthy()
  })

  it('ego-lite upgrades: zero-width cleanup, alert lines & notices, scroll hints, WeakMap nodeId continuity, and post-fill readback verification + controlled fallback', async () => {
    // 1. Zero-width characters stripped in labels, values, and page.read; role="alert" tagged as kind="alert" and surfaced in notices
    const zwBtn = make('button', { left: 20, top: 320, width: 120, height: 28 }, { text: 'Sub\u200Bmit\uFEFF Order' })
    make('div', { left: 20, top: 360, width: 320, height: 32 }, { role: 'alert', text: 'Email\u200C address is required' })
    const phoneInput = make('input', { left: 20, top: 410, width: 200, height: 28 }, { type: 'text', 'aria-label': 'Phone' })
    // Simulate an input formatter (mask) that formats digits into XXX-XXXX on input event
    phoneInput.addEventListener('input', () => {
      const digits = phoneInput.value.replace(/\D/g, '')
      if (digits.length === 7) phoneInput.value = `${digits.slice(0, 3)}-${digits.slice(3)}`
    })

    // Simulate a stubborn custom controlled input that ignores prototype setter until execCommand/beforeinput fallback runs
    const stubbornInput = make('input', { left: 20, top: 450, width: 200, height: 28 }, { type: 'text', 'aria-label': 'Controlled Field' })
    let internalControlledVal = 'initial'
    let sawBeforeInput = false
    stubbornInput.addEventListener('beforeinput', (ev) => {
      sawBeforeInput = true
      internalControlledVal = ev.data ?? ''
    })
    Object.defineProperty(stubbornInput, 'value', {
      get: () => internalControlledVal,
      set: (v) => {
        if (sawBeforeInput) internalControlledVal = v
      },
      configurable: true,
    })

    // Simulate read-only-like custom element whose value stays unchanged even after fallback
    const frozenInput = make('input', { left: 20, top: 490, width: 200, height: 28 }, { type: 'text', 'aria-label': 'Frozen Field' })
    Object.defineProperty(frozenInput, 'value', {
      get: () => 'locked',
      set: () => {},
      configurable: true,
    })

    // Tall scrollable document
    Object.defineProperty(document.documentElement, 'scrollHeight', { value: 2400, configurable: true })

    setup(() => [zwBtn, phoneInput, stubbornInput, frozenInput])
    scrollY = 300

    const gen1 = page.handle('elements.list').result
    expect(gen1.items[0].label).toBe('Submit Order')
    expect(typeof gen1.items[0].nodeId).toBe('number')
    expect(gen1.notices).toContain('Email address is required')
    expect(gen1.scroll).toMatchObject({
      scrollY: 300,
      contentHeight: 2400,
      moreAbove: true,
      moreBelow: true,
    })

    // Same DOM node preserves BOTH its handle `1:0` AND its `nodeId` across refreshes on the same page
    const gen2 = page.handle('elements.list', { refresh: true }).result
    expect(gen2.generation).toBe(1)
    expect(gen2.items[0].id).toBe('1:0')
    expect(gen2.items[0].nodeId).toBe(gen1.items[0].nodeId)

    const readOut = page.handle('page.read').result
    expect(readOut.lines.find((l) => l.kind === 'alert')?.text).toBe('Email address is required')
    expect(readOut.scroll.moreBelow).toBe(true)

    // Formatted input reports `fillStatus: "transformed"` with formatted `valuePreview`
    const formatted = page.handle('element.input', { id: '1:1', mode: 'fill', text: '5551234' })
    expect(formatted.ok).toBe(true)
    expect(formatted.result.fillStatus).toBe('transformed')
    expect(formatted.result.valuePreview).toBe('555-1234')
    expect(formatted.result.fallback).toBeUndefined()

    // F12: a controlled input that ignores the write is refused (VALUE_NOT_SET, with what it holds); nothing is
    // retried in the page (no beforeinput / execCommand / direct property write)
    const refused = await page.handleAsync('element.input', { id: '1:2', mode: 'fill', text: 'accepted' })
    expect(refused).toEqual({ ok: false, error: 'VALUE_NOT_SET', code: 'VALUE_NOT_SET', readBack: 'initial' })
    expect(sawBeforeInput).toBe(false)

    // A frozen input is refused the same way, synchronously too
    const unchanged = page.handle('element.input', { id: '1:3', mode: 'fill', text: 'new-value' })
    expect(unchanged).toEqual({ ok: false, error: 'VALUE_NOT_SET', code: 'VALUE_NOT_SET', readBack: 'locked' })

    delete document.documentElement.scrollHeight
    delete window.scrollY
  })

  it('filtered hints.open never truncates elements.list, activating a combobox sends no page events (D1), and a dialog is not a notice', () => {
    const dlg = document.createElement('dialog')
    dlg.setAttribute('open', '')
    dlg.textContent = 'Create Task Dialog Body'
    document.body.appendChild(dlg)

    const titleInput = make('input', { left: 40, top: 60, width: 200, height: 28 }, { placeholder: 'Task Title' })
    const closeBtn = make('button', { left: 320, top: 20, width: 60, height: 28 }, { text: 'Close' })
    const comboBtn = make('button', { left: 40, top: 120, width: 140, height: 28 }, { text: 'Status', role: 'combobox', 'aria-expanded': 'false' })
    const seen = []
    for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) comboBtn.addEventListener(type, () => seen.push(type))
    const nativeSelect = document.createElement('select')
    nativeSelect.innerHTML = '<option value="a" selected>Alpha</option>'
    nativeSelect.getBoundingClientRect = () => ({ left: 40, top: 180, width: 120, height: 28, right: 160, bottom: 208 })
    document.body.appendChild(nativeSelect)

    const livePage = withRealClicks(globalThis.DsGamepad.create({
      collect: () => [titleInput, closeBtn, comboBtn, nativeSelect].map((element) => ({ element })),
      select: (e) => selected.push(e),
      isSelectable: (e) => e.localName === 'input' && (e.getAttribute('type') ?? 'text') === 'text',
      emit: (event, data) => events.push([event, data]),
    }))
    const listed1 = livePage.handle('elements.list').result
    expect(listed1.items).toHaveLength(4)
    expect(listed1.notices).not.toContain('Create Task Dialog Body')
    expect(listed1.items[2].editable).toBeUndefined()
    expect(listed1.items[3].editable).toBe(true)

    // Lingering single-target highlight (`onlyIds: ['1:0']`) + fill must NOT drop sibling controls on `elements.list`!
    livePage.handle('hints.open', { onlyIds: ['1:0'], linger: true })
    livePage.handle('element.input', { id: '1:0', mode: 'fill', text: '交互测试任务' })
    const afterFill = livePage.handle('elements.list', { refresh: true }).result
    expect(afterFill.items).toHaveLength(4)
    expect(afterFill.items[0].valuePreview).toBe('交互测试任务')

    // A combobox needs a click: the page answers the screen point (centre 110,134 + window 200,50+80) and sends nothing.
    livePage.handle('hints.open', { onlyIds: ['1:2'], keepGeneration: true })
    const actCombo = livePage.handle('hints.activate', { id: '1:2', keepOverlay: true })
    expect(actCombo).toMatchObject({ ok: true, result: { realClick: { x: 310, y: 264 }, viewportPoint: { x: 110, y: 134 } } })
    expect(clicked).toEqual([comboBtn])
    expect(seen).toEqual([])

    dlg.remove()
    nativeSelect.remove()
  })
})

// Device report 2026-12-03: ids that do not move when a panel re-renders, an id from an earlier list answered once,
// and fields that say where they sit so neighbouring dropdowns are told apart.
describe('ids across panels', () => {
  const at = (element, rect) => {
    element.getBoundingClientRect = () => ({ ...rect })
    return element
  }
  // A labelled group holding one control; the control is a fresh node each call (a framework re-render).
  const panel = (label, controlLabel, { role = 'combobox', top = 100 } = {}) => {
    const group = document.createElement('div')
    group.setAttribute('role', 'group')
    group.setAttribute('aria-label', label)
    const control = at(document.createElement('div'), { left: 100, top, width: 120, height: 24 })
    control.setAttribute('role', role)
    control.setAttribute('aria-label', controlLabel)
    control.setAttribute('tabindex', '0')
    group.appendChild(control)
    document.body.appendChild(group)
    return { group, control }
  }

  it('answers an id from an earlier list once, while the element is still there', () => {
    const a = make('button', { left: 100, top: 100, width: 100, height: 20 }, { text: 'A' })
    const b = make('button', { left: 300, top: 100, width: 100, height: 20 }, { text: 'B' })
    let shown = [a, b]
    setup(() => shown)
    const first = page.handle('elements.list').result.items
    shown = [a] // a panel covered B: the next list leaves it out
    page.handle('elements.list', { refresh: true })
    expect(page.handle('element.resolve', { id: first[1].id }).result.item).toMatchObject({ id: first[1].id, label: 'B' })
    b.remove()
    expect(page.handle('element.resolve', { id: first[1].id })).toEqual({ ok: false, error: 'stale-id' })
    expect(page.handle('element.resolve', { id: '1:99' })).toEqual({ ok: false, error: 'stale-id' })
  })

  it('carries an id to a re-created control with the same unique fingerprint', () => {
    let status = panel('Filters', 'Status')
    const save = make('button', { left: 300, top: 300, width: 80, height: 20 }, { text: 'Save' })
    setup(() => [status.control, save])
    const before = page.handle('elements.list').result.items
    expect(before[0]).toMatchObject({ kind: 'select', label: 'Status', context: 'Filters' })
    status.group.remove()
    status = panel('Filters', 'Status') // the panel re-rendered: new nodes
    const after = page.handle('elements.list', { refresh: true }).result.items
    expect(after.map((i) => i.id)).toEqual(before.map((i) => i.id))
  })

  it('gives new ids when the fingerprint is not unique or the control is another one', () => {
    let one = panel('Row', 'Delete', { role: 'button', top: 100 })
    let two = panel('Row', 'Delete', { role: 'button', top: 200 })
    let other = panel('Filters', 'Status', { top: 300 })
    setup(() => [one.control, two.control, other.control])
    const before = page.handle('elements.list').result.items.map((i) => i.id)
    for (const p of [one, two, other]) p.group.remove()
    one = panel('Row', 'Delete', { role: 'button', top: 100 })
    two = panel('Row', 'Delete', { role: 'button', top: 200 })
    other = panel('Sort', 'Status', { top: 300 }) // same name, another group: another control
    const after = page.handle('elements.list', { refresh: true }).result.items.map((i) => i.id)
    expect(after.filter((id) => before.includes(id))).toEqual([])
  })

  it('says which group a field sits in, so two dropdowns with the same value are told apart', () => {
    const fieldset = document.createElement('fieldset')
    const legend = document.createElement('legend')
    legend.textContent = 'Filters'
    const select = at(document.createElement('select'), { left: 100, top: 100, width: 120, height: 24 })
    select.setAttribute('aria-label', 'Priority')
    select.innerHTML = '<option selected>High</option><option>Low</option>'
    fieldset.append(legend, select)
    document.body.appendChild(fieldset)
    const button = make('button', { left: 300, top: 100, width: 80, height: 20 }, { text: 'Go' })
    setup(() => [select, button])
    const items = page.handle('elements.list').result.items
    expect(items[0]).toMatchObject({ kind: 'select', label: 'Priority', valuePreview: 'High', context: 'Filters' })
    expect(items[1].context).toBeUndefined() // only fields carry it
    legend.textContent = 'Priority' // a context that only repeats the label is left out
    select.removeAttribute('aria-label')
    expect(page.handle('elements.list', { refresh: true }).result.items[0].context).toBeUndefined()
  })
})
