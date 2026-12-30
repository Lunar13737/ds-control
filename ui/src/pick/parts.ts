// What the Agent's picking draws over other programs, one part to a window: the glow round a screen, the step strip, the
// dots (with the candidates and a drag's arrow), the ring, the hint bar, the callout bubble, the notice. Plain elements, no
// React: one page draws into all the windows (main.ts). The app says every word and place and moves the windows
// (Sources/DSApp/MarksPage.swift); a part only says how large its words made it. Nothing here is clickable.
import { mix, WHITE } from '../theme/color'
import { softEdge } from './softEdge'
import keyTable from '../components/input-icons/keys.json'
import { xboxPath } from '../components/input-icons/xboxGlyph'
import { shorten } from './shorten'

export type Box = [x: number, y: number, width: number, height: number]
type Point = [x: number, y: number]
/** `PickGlowStyle`: a rim and a glow of the accent, and how they beat; no `pulse`: steady. */
export interface GlowStyle {
  rim: number; rimAlpha: number; radius: number; opacity: number; gain: number
  pulse?: { cycle: number; keyTimes: number[]; radii: number[]; opacities: number[]; lift: number[] }
}
type Piece = { text: string } | { key: string }
/** `margin`: what a window has round its part, for the glow and the shadow. */
export interface Contents {
  edge: { size: Point; glow: GlowStyle; color: string }
  strip: { margin: number; width: number; still: boolean; color: string; why: string; warning: string; stop: Piece[]
    steps: { sign: string; color: string; text: string; times: string; faded: boolean }[] }
  marks: { color: string; dots: Point[]; candidates: Box[]; arrow?: { from: Point; to: Point } }
  ring: { box: Box; color: string; glow: GlowStyle }
  bar: { margin: number; title: string; hints: { keys: string[]; word: string }[]; label: string; labelTitle: string }
  bubble: { margin: number; screen: Point; color: string; title: string; text: string; payloadLabel: string; payload: string; glow?: GlowStyle; mark?: GlowStyle }
  banner: { margin: number; text: string }
}
export type Kind = keyof Contents

const share = (color: string, part: number) => `color-mix(in srgb, ${color} ${part * 100}%, transparent)`
const px = (value: number) => `${value}px`

/** An element with a class, its style and what is in it. */
function make<K extends keyof HTMLElementTagNameMap>(doc: Document, tag: K, name = '', style: Record<string, string> = {}, ...inside: (Node | string)[]): HTMLElementTagNameMap[K] {
  const element = doc.createElement(tag)
  if (name) element.className = name
  for (const [key, value] of Object.entries(style)) element.style.setProperty(key, value)
  element.append(...inside)
  return element
}
const icons = keyTable.keys as Record<string, { icon?: string }>
/** A controller key as its icon, in the text colour around it (keys.css). */
function keyIcon(doc: Document, key: string): HTMLElement[] {
  if (window.__dsXbox === true) {
    const outline = xboxPath(key)
    if (!outline) return []
    const svg = doc.createElementNS('http://www.w3.org/2000/svg', 'svg')
    const path = doc.createElementNS('http://www.w3.org/2000/svg', 'path')
    svg.setAttribute('viewBox', '0 0 24 24')
    path.setAttribute('d', outline)
    svg.append(path)
    const cap = make(doc, 'span', 'padicon', {}, svg)
    cap.dataset.xbox = ''
    return [cap]
  }
  const icon = icons[key]?.icon
  if (!icon) return []
  const mask = `url("${new URL(`${import.meta.env.BASE_URL}input-icons/playstation/${icon}.svg`, document.baseURI).href}")`
  return [make(doc, 'span', 'padicon', { 'mask-image': mask, '-webkit-mask-image': mask })]
}

/** The accent's glow. Two still pictures, at rest and at the height of the beat; only the second one's opacity moves, so a
 *  glow round the whole screen costs next to nothing. The same look goes on beating: a step in between does not start it again. */
type Picture = (blur: number, strength: number, edge: string, edgeAlpha: number, rim: number) => HTMLElement[]
class Glow {
  private shape = ''
  readonly element: HTMLElement
  constructor(doc: Document, private readonly picture: Picture, name = 'pick-glow') {
    this.element = make(doc, 'span', name)
  }
  show(style: GlowStyle | undefined, color: string) {
    this.element.hidden = !style
    if (!style) { this.element.replaceChildren(); this.shape = ''; return }
    const { rim, rimAlpha, radius, opacity, gain, pulse } = style, shape = JSON.stringify([rim, rimAlpha, radius, opacity, pulse, color])
    this.element.style.opacity = String(gain)
    if (shape === this.shape) return
    this.shape = shape
    this.element.replaceChildren(...this.picture(radius, opacity, color, rimAlpha, rim))
    if (!pulse) return
    const rest = pulse.opacities[0], top = Math.max(...pulse.opacities), lift = Math.max(...pulse.lift)
    for (const beat of this.picture(Math.max(...pulse.radii), top, lift > 0 ? mix(color, WHITE, lift) : color, 1, rim)) {
      beat.dataset.beat = ''
      this.element.append(beat)
      beat.animate?.(pulse.opacities.map((value, i) => ({ opacity: (value - rest) / (top - rest || 1), offset: pulse.keyTimes[i] })), { duration: pulse.cycle * 1000, iterations: Infinity })
    }
  }
}
const around = (doc: Document): Picture => (blur, strength, edge, edgeAlpha, rim) =>
  [make(doc, 'i', '', { 'box-shadow': `0 var(--glow-down, 0) ${blur * 2}px ${share('var(--glow)', strength)}, inset 0 0 0 ${rim}px ${share(edge, edgeAlpha)}` })]
const behind = (doc: Document): Picture => (blur, strength, edge, edgeAlpha) =>
  [make(doc, 'i', '', { '--edge': share(edge, edgeAlpha), filter: `drop-shadow(0 0 ${blur}px ${share('var(--glow)', strength)})` })]

type Draw<K extends Kind> = (content: Contents[K]) => HTMLElement | undefined
type Maker<K extends Kind> = (sheet: HTMLElement, doc: Document) => Draw<K>

const makers: { [K in Kind]: Maker<K> } = {
  edge(sheet, doc) {
    let glow: Glow | undefined, size: Point = [0, 0], color = ''
    return ({ size: now, glow: style, color: accent }) => {
      color = accent
      // Another screen's size: other pictures.
      if (!glow || now.join() !== size.join()) {
        size = now
        glow = new Glow(doc, (blur, strength, edge, edgeAlpha, rim) => softEdge(doc, { size, blur, color, strength, rim, edge, edgeAlpha }))
        sheet.replaceChildren(glow.element)
      }
      glow.show(style, color)
      return undefined
    }
  },

  /** Bottom left in its window: its bottom stays put and it grows upward. */
  strip(sheet, doc) {
    const words = make(doc, 'div', 'pick-strip-words'), clip = make(doc, 'div', 'pick-strip-clip', {}, words), strip = make(doc, 'div', 'pick-strip', {}, clip)
    sheet.append(strip)
    return ({ margin, width, still, color, why, warning, stop, steps }) => {
      strip.style.left = strip.style.bottom = px(margin)
      strip.style.width = px(width)
      strip.style.setProperty('--accent', color)
      const long: (() => void)[] = []
      /** Words that take at most two lines, shortened by measuring them once they stand in their place. */
      const two = (name: string, text: string, cut: 'end' | 'middle') => {
        const element = make(doc, 'span', name, {}, text)
        long.push(() => {
          const most = parseFloat(doc.defaultView!.getComputedStyle(element).lineHeight) * 2 + 1
          element.textContent = shorten(text, cut, tried => { element.textContent = tried; return element.offsetHeight <= most })
        })
        return element
      }
      const rows = steps.map(step => {
        const row = make(doc, 'div', 'pick-step', {}, make(doc, 'b', '', { color: step.color }, step.sign), two('pick-step-text', step.text, 'middle'), ...(step.times ? [make(doc, 'i', '', {}, step.times)] : []))
        if (step.faded) row.dataset.faded = ''
        return row
      })
      const halt = make(doc, 'span', 'pick-stop', {}, make(doc, 'i'), ...stop.flatMap(piece => 'text' in piece ? [make(doc, 'span', '', {}, piece.text)] : keyIcon(doc, piece.key)))
      if (why || rows.length) halt.dataset.ruled = ''
      words.replaceChildren(...(why ? [two('pick-why', why, 'end')] : []), ...(rows.length ? [make(doc, 'div', 'pick-steps', {}, ...rows)] : []), halt,
        ...(warning ? [make(doc, 'b', 'pick-warning', {}, warning)] : []))
      for (const fit of long) fit()
      // The first time it is as tall as it is; then it grows to its next height.
      if (still || !clip.style.height) strip.dataset.still = ''; else delete strip.dataset.still
      clip.style.height = px(words.offsetHeight)
      // Measured as it will be, not as it is on its way.
      return words
    }
  },

  marks(sheet, doc) {
    return ({ color, dots, candidates, arrow }) => {
      sheet.style.setProperty('--accent', color)
      sheet.replaceChildren(
        ...dots.map(([x, y]) => make(doc, 'i', 'pick-dot', { left: px(x), top: px(y) })),
        ...candidates.map(box => make(doc, 'i', 'pick-candidate', round(box))),
        ...(arrow ? [drawn(doc, arrow)] : []))
      return undefined
    }
  },

  ring(sheet, doc) {
    const glow = new Glow(doc, around(doc)), ring = make(doc, 'span', 'pick-ring', {}, glow.element)
    sheet.append(ring)
    return ({ box, color, glow: style }) => {
      for (const [key, value] of Object.entries(round(box))) ring.style.setProperty(key, value)
      ring.style.setProperty('--accent', color); ring.style.setProperty('--glow', color)
      // At rest it lies a little below; while it beats it is all round.
      ring.dataset.beats = String(!!style.pulse || style.rim > 0)
      glow.show(style, color)
      return undefined
    }
  },

  bar(sheet, doc) {
    const bar = make(doc, 'div', 'pick-island pick-bar')
    sheet.append(bar)
    return ({ margin, title, hints, label, labelTitle }) => {
      bar.style.left = bar.style.top = px(margin)
      bar.replaceChildren(make(doc, 'span', 'pick-quiet', {}, title),
        ...hints.map(hint => make(doc, 'span', 'pick-hint', {}, ...hint.keys.flatMap(key => keyIcon(doc, key)), hint.word)),
        ...(label ? [make(doc, 'span', 'pick-named', {}, ...(labelTitle ? [make(doc, 'span', 'pick-quiet', {}, labelTitle)] : []), make(doc, 'b', '', {}, label))] : []))
      return bar
    }
  },

  bubble(sheet, doc) {
    const glow = new Glow(doc, around(doc)), beat = new Glow(doc, behind(doc), 'pick-mark-glow'), mark = make(doc, 'i', 'pick-mark')
    const bubble = make(doc, 'div', 'pick-island pick-bubble')
    sheet.append(bubble)
    return ({ margin, screen, color, title, text, payloadLabel, payload, glow: style, mark: beats }) => {
      bubble.style.left = bubble.style.top = px(margin)
      bubble.style.maxWidth = px(Math.min(610, screen[0] - 32)); bubble.style.maxHeight = px(Math.max(240, Math.floor(screen[1] * 0.72)))
      bubble.style.setProperty('--accent', color); bubble.style.setProperty('--glow', color)
      if (style) bubble.dataset.beats = ''; else delete bubble.dataset.beats
      glow.show(style, color); beat.show(beats, color)
      bubble.replaceChildren(glow.element, beat.element, mark, ...(title ? [make(doc, 'b', 'pick-quiet', {}, title)] : []), ...(text ? [make(doc, 'p', '', {}, text)] : []),
        ...(payload && payloadLabel ? [make(doc, 'b', 'pick-quiet', {}, payloadLabel)] : []), ...(payload ? [make(doc, 'pre', '', {}, payload)] : []))
      return bubble
    }
  },

  banner(sheet, doc) {
    const banner = make(doc, 'div', 'pick-island pick-banner')
    sheet.append(banner)
    return ({ margin, text }) => {
      banner.style.left = banner.style.top = px(margin)
      banner.replaceChildren(make(doc, 'i'), make(doc, 'b', '', {}, text))
      return banner
    }
  },
}

/** Round an element, 4 px out on the left and top and 2 on the others. */
const round = ([x, y, width, height]: Box) => ({ left: px(x - 4), top: px(y - 4), width: px(width + 2), height: px(height + 2) })

/** GO-6: a drag's arrow: a dashed shaft and a whole head. */
function drawn(doc: Document, { from, to }: { from: Point; to: Point }): SVGElement {
  const svg = doc.createElementNS('http://www.w3.org/2000/svg', 'svg'), line = (way: string) => {
    const path = doc.createElementNS('http://www.w3.org/2000/svg', 'path')
    path.setAttribute('d', way)
    return path
  }
  const angle = Math.atan2(to[1] - from[1], to[0] - from[0])
  const heads = [5, -5].map(side => angle + side * Math.PI / 6).map(way => `M${to.join(' ')}L${to[0] + 14 * Math.cos(way)} ${to[1] + 14 * Math.sin(way)}`)
  svg.setAttribute('class', 'pick-arrow')
  svg.append(line(`M${from.join(' ')}L${to.join(' ')}`), line(heads.join('')))
  return svg
}

export class Part<K extends Kind = Kind> {
  private draw?: Draw<K>
  private shown = ''
  constructor(readonly kind: K, readonly sheet: HTMLElement) { sheet.classList.add('pick-sheet'); sheet.setAttribute('aria-hidden', 'true') }
  /** Nil: empty, and from its beginning the next time. Answers the size its words took, when that is for them to say. */
  show(content: Contents[K] | null): [number, number] | null {
    if (!content) { this.sheet.replaceChildren(); this.draw = undefined; this.shown = ''; return null }
    this.draw ??= makers[this.kind](this.sheet, this.sheet.ownerDocument)
    const text = JSON.stringify([window.__dsXbox === true, content]), same = text === this.shown
    if (!same) { this.measured = this.draw(content); this.shown = text }
    // Once more each time: a font or an icon may have come since.
    return this.measured ? [this.measured.offsetWidth, this.measured.offsetHeight] : null
  }
  private measured?: HTMLElement
}
