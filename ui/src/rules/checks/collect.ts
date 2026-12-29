// R3-01 · 切线检查和杂色扫描：在预览页里取数（`preview.html?check=1` 时由 preview/main.tsx 装上，挂在 window.__dsChecks）。
// 跑法和清单：ui/scripts/checks.mjs（`npm run checks`）。只给预览页和测试用，不进正式包。
import { colorKeys, cssName } from '../../theme/apply'
import { ownColors } from '../ownColors'
import { intersect, judge, marginFor, sideEdges, type Box, type EdgeFinding } from './geometry'
import { colorTokens, hex, inPalette, type Rgba } from './palette'
import { measureShapes } from './shape'
import { judgeShapes, type ShapeFinding } from './shapeRules'

/** `box`：在页面上的位置，只给截图上画框用，不进清单。 */
/** `kind: 'shake'`：页面没有停下来（排版来回跳），这一种情形不量压线。 */
export interface CutItem extends Omit<EdgeFinding, 'kind'> { what: string; kind: EdgeFinding['kind'] | 'shake'; box?: Box }
export interface ColorItem { what: string; prop: string; color: string; box?: Box }
/** `shape`：形状扫描（SHAPE-01）的全部违规，开着的和关着的规则都在；哪条算失败由 shapeRules 的开关定。 */
export interface Report { slab: boolean; margin: number; cut: CutItem[]; color: ColorItem[]; shape: ShapeFinding[]; lean: number; walked: number }

// ── 主题作用域 ────────────────────────────────────────────────────────────────
// 颜色按元素所在的作用域认：作用域是带着一整套派生变量的那个元素（R3-02）。R3-02 合进来以前，只有根一个作用域。
// R3-02 定下作用域的标记以后，改这一个函数（或在页面里调 setScopeOf），扫描就按作用域认颜色。
let scopeOf = (element: Element): Element => element.closest('[data-theme-scope]') ?? document.documentElement
export const setScopeOf = (resolve: (element: Element) => Element): void => { scopeOf = resolve; palettes = new WeakMap() }

/** 作用域里的派生色：apply.ts 写的那些变量，加上影子的 `--shade`（lift.css 按明暗取字色或黑）。 */
const paletteNames = [...colorKeys.map(key => `--${cssName(key)}`), '--shade']
let palettes = new WeakMap<Element, Rgba[]>()
function paletteOf(element: Element): Rgba[] {
  const scope = scopeOf(element)
  let palette = palettes.get(scope)
  if (!palette) {
    const style = getComputedStyle(scope)
    palette = paletteNames.map(name => style.getPropertyValue(name).trim()).filter(Boolean).map(rgba).filter((c): c is Rgba => !!c)
    palettes.set(scope, palette)
  }
  return palette
}

// ── 颜色读回 ──────────────────────────────────────────────────────────────────
// 浏览器算出来的值有 rgb()、color(srgb …)、oklch() 几种写法；画到 1×1 的画布上再读回，统一成 8 位的 r g b a。
let pen: CanvasRenderingContext2D | null = null
const seen = new Map<string, Rgba | null>()
function rgba(value: string): Rgba | null {
  if (seen.has(value)) return seen.get(value)!
  pen ??= Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true })
  let out: Rgba | null = null
  if (pen) {
    pen.clearRect(0, 0, 1, 1)
    pen.fillStyle = 'rgba(0, 0, 0, 0)'
    pen.fillStyle = value
    pen.fillRect(0, 0, 1, 1)
    const [r, g, b, a] = pen.getImageData(0, 0, 1, 1).data
    out = { r, g, b, a: a / 255 }
  }
  seen.set(value, out)
  return out
}

// ── 认元素 ────────────────────────────────────────────────────────────────────
const controls = 'button, a[href], input:not([type="hidden"]), select, textarea, [contenteditable="true"], ' +
  '[role="button"], [role="switch"], [role="slider"], [role="tab"], [role="checkbox"], [role="radio"], [role="option"], [role="menuitem"], [role="combobox"], [role="textbox"]'
const own = ownColors.flatMap(entry => entry.selectors ?? []).join(', ')

const squash = (text: string, length = 16) => text.replace(/\s+/g, ' ').trim().replace(/\d+/g, '#').slice(0, length)
/** 给人看、又跨次稳定的名字：角色或标签、一个积木的类名、几个字（数字换成 #，演示数据里的时间每次不同）。 */
function describe(element: Element): string {
  const role = element.getAttribute('role') ?? element.tagName.toLowerCase()
  const className = [...element.classList].find(name => /^(b-|ds-)/.test(name)) ?? [...element.classList].find(name => !/[:[/]/.test(name)) ?? ''
  const label = squash(element.getAttribute('aria-label') ?? element.getAttribute('placeholder') ?? element.textContent ?? '')
  return `${role}${className ? `.${className}` : ''}${label ? `「${label}」` : ''}`
}
/** 这一块在哪：最近的分区名（section 的 aria-label 或设置行），让同样的字在两处时也分得开。 */
function where(element: Element): string {
  const place = element.closest('[data-setting], section[aria-label], [role="tabpanel"][aria-label], [role="dialog"][aria-label]')
  const name = place?.getAttribute('data-setting') ?? place?.getAttribute('aria-label')
  return name ? `${squash(name, 12)} › ` : ''
}

const visible = (element: Element) => element.checkVisibility({ opacityProperty: true, visibilityProperty: true })

/** 元素（文字节点时是它的父元素）被自己和祖先的滚动框、裁切裁掉以后还看得见的部分，再和页面区取交。 */
function shownBox(rect: DOMRect | Box, element: Element, area: Box): Box | null {
  let box: Box | null = intersect({ left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom }, area)
  for (let parent: Element | null = element; box && parent && parent !== document.body; parent = parent.parentElement) {
    const style = getComputedStyle(parent)
    // 滚动框、裁切（读屏用的 sr-only 是 1×1 加 clip-path，字的框会溢出来）都按它自己的框裁。
    if (style.overflowX !== 'visible' || style.overflowY !== 'visible' || style.clipPath !== 'none') box = intersect(box, parent.getBoundingClientRect())
  }
  return box && box.right - box.left >= 2 && box.bottom - box.top >= 2 ? box : null
}

// ── 切线检查 ──────────────────────────────────────────────────────────────────
/** 站在自己的底板上：往上到页面为止，有一层是不透明、按斜度切过的片（页签条，§3.13 B）。片盖在板上，字和控件碰不到板边；
 *  片自己跨过板边是设计（斜片），不算压线。 */
function onPlate(element: Element, page: Element): boolean {
  for (let up = element.parentElement; up && up !== page; up = up.parentElement) {
    const style = getComputedStyle(up)
    if (style.clipPath === 'none') continue
    const color = rgba(style.backgroundColor)
    if (color && color.a >= 0.9) return true
  }
  return false
}

function cuts(): { slab: boolean; margin: number; items: CutItem[] } {
  const margin = marginFor(window.innerWidth)
  // 图（`inert` 的一块，R3-07 的样张）里的板、字和控件不量：那是一张缩小的页面，不是这一页的排版。
  const slabs = [...document.querySelectorAll<SVGSVGElement>('svg[data-slab]')].filter(slab => visible(slab) && !slab.closest('[inert]'))
  const items: CutItem[] = []
  for (const slab of slabs) {
    const polygon = slab.querySelector('polygon')
    const frame = slab.getBoundingClientRect(), view = slab.viewBox.baseVal
    if (!polygon || !view?.width) continue
    const sx = frame.width / view.width, sy = frame.height / view.height
    const points = (polygon.getAttribute('points') ?? '').trim().split(/[\s,]+/).map(Number)
    const edges = sideEdges(points.map((v, i) => i % 2 ? frame.top + v * sy : frame.left + v * sx))
    const area: Box = { left: frame.left, top: frame.top, right: frame.right, bottom: frame.bottom }
    const page = slab.closest('main') ?? slab.parentElement!
    const report = (what: string, box: Box | null) => { if (box) for (const found of judge(box, edges, margin)) items.push({ what, ...found, box }) }

    // 控件：最外面的那一层（一行整个是按钮时报那一行，不再报行里的开关）。
    for (const control of page.querySelectorAll(controls)) {
      // FIX-1207: what stands over the page to pick its places (工坊 › 主题) is shaped by the slab, not laid out against it;
      // SHAPE-01: nor is an open popover's panel, which floats over the page (the third layer, §3.17).
      if (control.parentElement?.closest(controls) || control.closest('svg[data-slab], [inert], [data-check-over]') || !visible(control) || onPlate(control, page)) continue
      report(where(control) + describe(control), shownBox(control.getBoundingClientRect(), control, area))
    }
    // 文字节点：不在控件里的（控件里的随控件报）。指向线和板是图，不是文字，也不是控件，本来就不取。
    const walker = document.createTreeWalker(page, NodeFilter.SHOW_TEXT)
    const range = document.createRange()
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const parent = node.parentElement
      if (!parent || !node.textContent?.trim() || parent.closest(controls) || parent.closest('[inert], [data-check-over]') || !visible(parent) || onPlate(parent, page)) continue
      if (parent.closest('svg') && !parent.closest('text')) continue
      range.selectNodeContents(node)
      const boxes = [...range.getClientRects()].map(rect => shownBox(rect, parent, area)).filter((box): box is Box => !!box)
      if (!boxes.length) continue
      const box = boxes.reduce((a, b) => ({ left: Math.min(a.left, b.left), top: Math.min(a.top, b.top), right: Math.max(a.right, b.right), bottom: Math.max(a.bottom, b.bottom) }))
      const name = [...parent.classList].find(c => /^(b-|ds-)/.test(c))
      report(`${where(parent)}文字${name ? `.${name}` : ''}「${squash(node.textContent)}」`, box)
    }
  }
  // 每个元素对每条边报一次。名字一样的几个（「# 次谐波」）各报各的，清单里按名字合成一条。
  return { slab: slabs.length > 0, margin, items }
}

// ── 杂色扫描 ──────────────────────────────────────────────────────────────────
const shapes = new Set(['path', 'circle', 'rect', 'line', 'polyline', 'polygon', 'ellipse', 'text', 'use'])
const hasOwnText = (element: Element) => [...element.childNodes].some(node => node.nodeType === Node.TEXT_NODE && node.textContent?.trim())

function strays(): ColorItem[] {
  const items = new Map<string, ColorItem>()
  const check = (element: Element, prop: string, value: string) => {
    for (const token of prop.endsWith('color') || prop === 'fill' || prop === 'stroke' || prop === '::selection' ? [value] : colorTokens(value)) {
      const color = rgba(token)
      if (!color || color.a < 0.06) continue
      if (inPalette(color, paletteOf(element))) continue
      const r = element.getBoundingClientRect()
      const item = { what: where(element) + describe(element), prop, color: hex(color), box: { left: r.left, top: r.top, right: r.right, bottom: r.bottom } }
      items.set(`${item.what}|${prop}|${item.color}`, item)
    }
  }
  for (const element of document.body.querySelectorAll('*')) {
    if (!visible(element) || (own && element.closest(own)) || element.closest('[data-checks-marks]')) continue
    const rect = element.getBoundingClientRect()
    if (rect.width <= 1 || rect.height <= 1 || rect.bottom < 0 || rect.top > innerHeight || rect.right < 0 || rect.left > innerWidth) continue
    const style = getComputedStyle(element), tag = element.tagName.toLowerCase()
    const field = element instanceof HTMLInputElement || element instanceof HTMLTextAreaElement || element instanceof HTMLSelectElement
    if (hasOwnText(element) || field) check(element, 'color', style.color)
    check(element, 'background-color', style.backgroundColor)
    if (style.backgroundImage !== 'none') check(element, 'background-image', style.backgroundImage)
    for (const side of ['top', 'right', 'bottom', 'left'] as const) {
      const width = parseFloat(style.getPropertyValue(`border-${side}-width`)), kind = style.getPropertyValue(`border-${side}-style`)
      if (width > 0 && kind !== 'none' && kind !== 'hidden') check(element, 'border-color', style.getPropertyValue(`border-${side}-color`))
    }
    if (style.outlineStyle !== 'none' && parseFloat(style.outlineWidth) > 0) check(element, 'outline-color', style.outlineColor)
    if (style.boxShadow !== 'none') check(element, 'box-shadow', style.boxShadow)
    if (style.textShadow !== 'none') check(element, 'text-shadow', style.textShadow)
    if (style.filter.includes('drop-shadow')) check(element, 'filter', style.filter)
    if (element instanceof SVGElement && shapes.has(tag)) {
      if (style.fill !== 'none' && !style.fill.startsWith('url(')) check(element, 'fill', style.fill)
      if (style.stroke !== 'none' && !style.stroke.startsWith('url(') && parseFloat(style.strokeWidth) > 0) check(element, 'stroke', style.stroke)
    }
    // 原生的勾选框、单选、滑杆、进度条：没给 accent-color 时是系统强调色。
    // appearance: none 的（积木自己画的滑杆）不画系统的那一层，accent-color 用不上。
    if (((element instanceof HTMLInputElement && ['checkbox', 'radio', 'range'].includes(element.type)) || tag === 'progress') && style.appearance !== 'none') {
      if (style.accentColor === 'auto') items.set(`${describe(element)}|accent-color`, { what: where(element) + describe(element), prop: 'accent-color', color: 'system' })
      else check(element, 'accent-color', style.accentColor)
    }
  }
  // 文字选区：没有 ::selection 的规则时是系统蓝（§3.13 C 点名的一处）。
  const field = [...document.querySelectorAll('main input:not([type]), main input[type="text"], main input[type="search"], main textarea')].find(visible)
  for (const element of [document.body, field].filter((e): e is Element => !!e)) {
    const selection = getComputedStyle(element, '::selection').backgroundColor
    const color = rgba(selection)
    if (!color || color.a === 0) items.set(`${describe(element)}|::selection`, { what: element === document.body ? 'body' : describe(element), prop: '::selection', color: 'system' })
    else check(element, '::selection', selection)
  }
  return [...items.values()]
}

// ── 给跑的脚本用的 ────────────────────────────────────────────────────────────
const frames = (count: number) => new Promise<void>(done => { const step = (n: number) => n ? requestAnimationFrame(() => step(n - 1)) : done(); step(count) })
const wait = (ms: number) => new Promise(done => setTimeout(done, ms))

/** 页面此刻的样子：板的形状和每个控件的位置（取整到 1px）。 */
const shape = () => [...document.querySelectorAll('svg[data-slab] polygon'), ...document.querySelectorAll(controls)]
  .map(element => element instanceof SVGPolygonElement ? element.getAttribute('points') : (r => `${Math.round(r.left)},${Math.round(r.top)},${Math.round(r.width)}`)(element.getBoundingClientRect())).join(';')

/**
 * 等页面停下来：字体、数据、板滑到位（板滑 500ms），然后等到连着 400ms 里每一帧板和控件都没动，最多等 5 秒。
 * 返回停没停下来：有的页排版会来回跳（工坊 › 扳机，−20° 默认窗口，一张卡片每 50–100ms 换一次高度），
 * 这时量出来的位置看运气，跑的脚本把它记成「页面没有停下来」，不记那一刻的压线。
 */
export async function settle(ms = 700): Promise<boolean> {
  await document.fonts.ready; await wait(ms)
  const end = performance.now() + 5000
  while (performance.now() < end) {
    const first = shape(), until = performance.now() + 400
    let moved = false
    while (!moved && performance.now() < until) { await frames(1); moved = shape() !== first }
    if (!moved) return true
  }
  return false
}

/** 页里的第一排分页（键位的四个小分页、工坊的四项、设置的几节……）：看得见的页签。新加的一项自动跟着查。 */
const subTabs = (): HTMLElement[] => {
  const list = [...document.querySelectorAll('main [role="tablist"]')].find(visible)
  return list ? [...list.querySelectorAll<HTMLElement>('[role="tab"]')].filter(visible) : []
}
export const tabs = (): string[] => subTabs().map(tab => squash(tab.textContent ?? '', 12))
/** 顶上正在看的那一页的名字。 */
export const pageName = (): string => squash([...document.querySelectorAll('header [role="tab"][aria-selected="true"]')].find(visible)?.textContent ?? '', 12)

/** 点第 `index` 个分页，等它停下来。 */
export async function openTab(index: number): Promise<boolean> {
  // On a slow machine the page can still be the empty one when it first holds still: its tabs come with its data.
  for (let i = 0; i < 100 && !subTabs()[index]; i++) await wait(100)
  const tab = subTabs()[index]
  if (!tab) throw new Error(`no sub-tab ${index}`)
  tab.click()
  return settle(900)
}

export const run = async (settled = true): Promise<Report> => {
  const { slab, margin, items } = cuts()
  const cut: CutItem[] = settled ? items : [{ what: '页面没有停下来（排版来回跳）', edge: 'l', gap: 0, kind: 'shake' }]
  // The colours before the shapes: the shape scan walks the focus with the controller's keys, which moves the page.
  const color = strays()
  const measured = await measureShapes()
  return { slab, margin, cut, color, shape: judgeShapes(measured), lean: measured.lean, walked: measured.walked ?? 0 }
}

/** 截图用：在页面上把这次报出来的框画出来（压线红框，杂色虚线框，形状蓝框），`clear()` 拿掉。框是检查工具自己的，不算页面的颜色。 */
export function mark(report: Report): void {
  clear()
  const layer = Object.assign(document.createElement('div'), { style: 'position:fixed;inset:0;pointer-events:none;z-index:2147483647' })
  layer.dataset.checksMarks = ''
  const draw = (box: Box | undefined, style: string) => {
    if (!box) return
    const frame = document.createElement('div')
    frame.style.cssText = `position:absolute;left:${box.left - 2}px;top:${box.top - 2}px;width:${box.right - box.left + 4}px;height:${box.bottom - box.top + 4}px;${style}`
    layer.append(frame)
  }
  for (const item of report.cut) draw(item.box, `outline:2px solid ${item.kind === 'cross' ? 'red' : 'orange'}`)
  for (const item of report.color) draw(item.box, 'outline:2px dashed magenta')
  for (const item of report.shape) draw(item.box, 'outline:2px solid #0050ff')
  document.body.append(layer)
}
export const clear = (): void => { document.querySelectorAll('[data-checks-marks]').forEach(layer => layer.remove()) }

export { shapeRules } from './shapeRules'
export { walk } from './walk'
