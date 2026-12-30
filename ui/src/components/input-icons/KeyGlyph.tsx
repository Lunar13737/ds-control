// TASTE-206: every key hint is an icon, and it is the key that actually does the thing.
// - `KeyGlyph glyph="confirm"`: a role (确认、返回、主操作…). With the controller it is ✕ (○ when the player swapped them),
//   on the keyboard 回车; it follows the pad layer's input mode, so a swap or picking up the controller redraws every hint.
// - `PadKey id="cross"`: one physical button, for things that are about that button and not a role (the agent's
//   confirmation pad, a combo). It never swaps.
// - `KeyText`: a dictionary line with `{key:<role>}` / `{pad:<button>}` in it, the tokens drawn as icons.
//   `keyWords` gives the same line as plain words for aria labels and titles.
// The shapes are drawn here in `currentColor`, so they take the text colour of wherever they sit (and the theme).
import { Fragment, type ReactNode } from 'react'
import type { Glyph } from '../../pad/controls'
import { useInputMode, type InputMode } from '../../pad/inputMode'
import { t } from '../../i18n'
import { isXbox, useXbox } from '../../core/controllerFamily'
import { xboxPath, xboxStickPath, type StickMotion } from './xboxGlyph'
import './keys.css'
import keyTable from './keys.json'

export const padKeys = ['cross', 'circle', 'square', 'triangle', 'l1', 'r1', 'l2', 'r2', 'l3', 'r3', 'rs', 'options', 'create', 'touchpad', 'ps', 'up', 'down', 'left', 'right'] as const
export const boardKeys = ['enter', 'esc', 't', 'o', 'q', 'e', 'c', 'bracketLeft', 'bracketRight', 'up', 'down', 'left', 'right', 'shift', 'cmdS'] as const
export type PadKeyId = typeof padKeys[number]
export type BoardKeyId = typeof boardKeys[number]
type Cap = { pad: PadKeyId } | { board: BoardKeyId }

// KEY-ICONS: role → key and key → icon come from `keys.json`, the one table the app's native overlays read too
// (Sources/DSConfig/PadKeys+Table.swift is generated from it).
const onPad = keyTable.roles.pad as Record<Glyph | 'menu' | 'escape', PadKeyId[]>
const onBoard = keyTable.roles.board as Record<Glyph, BoardKeyId[]>
const swapped = keyTable.roles.swapped as Partial<Record<Glyph, PadKeyId[]>>
export const isGlyph = (name: string): name is Glyph => Object.hasOwn(onBoard, name)
export const isPadKey = (name: string): name is PadKeyId => (padKeys as readonly string[]).includes(name)

/** The keys that do `glyph` right now. */
export function capsOf(glyph: Glyph, mode: InputMode): Cap[] {
  if (mode.source !== 'pad') return onBoard[glyph].map(board => ({ board }))
  return ((mode.swapConfirm ? swapped[glyph] : undefined) ?? onPad[glyph]).map(pad => ({ pad }))
}

const nameOf = (cap: Cap) => 'pad' in cap ? t.of('keycap.pad', `${cap.pad}.name`) : t.of('keycap.board', `${cap.board}.name`)

// Drawn on a 16-unit square.
const shapes: Partial<Record<PadKeyId | BoardKeyId, ReactNode>> = {
  cross: <path d="M4.6 4.6 11.4 11.4M11.4 4.6 4.6 11.4" />,
  circle: <circle cx="8" cy="8" r="4.1" />,
  square: <rect x="4.3" y="4.3" width="7.4" height="7.4" />,
  triangle: <path d="M8 3.8 12.4 11.4H3.6Z" />,
  up: <path d="M4.6 10 8 6.6 11.4 10" />,
  down: <path d="M4.6 6 8 9.4 11.4 6" />,
  left: <path d="M10 4.6 6.6 8 10 11.4" />,
  right: <path d="M6 4.6 9.4 8 6 11.4" />,
  options: <path d="M4 5.2h8M4 8h8M4 10.8h8" />,
  // KBD-SHIFT: ⇧, the Mac keyboard's shift (the floating keyboard's L2 is Shift).
  shift: <path d="M8 3.4 12.8 8.4H10.2V12.6H5.8V8.4H3.2Z" />,
}
const round = new Set<string>(['cross', 'circle', 'square', 'triangle'])

/** REFIT (design.md §3.12 按键图标): a controller key is drawn with the preset icon set (`public/input-icons/playstation`,
 *  the same pictures the action summaries use), not with a shape made here. The icon is a mask filled with the text
 *  colour, so it follows the theme and the focus slice. PS has no picture in the set and stays a lettered cap. */
const presetIcons: Partial<Record<string, string>> = Object.fromEntries(Object.entries(keyTable.keys).flatMap(([id, key]) => 'icon' in key ? [[id, key.icon]] : []))
export const presetIconOf = (id: PadKeyId): string | undefined => isXbox() ? undefined : presetIcons[id] && `${import.meta.env.BASE_URL}input-icons/playstation/${presetIcons[id]}.svg`

function CapView({ cap, motion }: { cap: Cap; motion?: StickMotion }) {
  const xbox = useXbox()
  const id = 'pad' in cap ? cap.pad : cap.board, shape = shapes[id]
  const name = xbox && motion ? t.of('app.config.catalog', `${motion}.name`) : nameOf(cap)
  const path = xbox && 'pad' in cap ? (motion ? xboxStickPath(motion) : xboxPath(cap.pad)) : undefined
  if (path) return <span className="padicon" data-key={id} data-xbox="" role="img" aria-label={name} title={name}>
    <svg viewBox="0 0 24 24" aria-hidden="true"><path d={path} /></svg>
  </span>
  const preset = 'pad' in cap ? presetIconOf(cap.pad) : undefined
  if (preset) return <span className="padicon" data-key={id} role="img" aria-label={name} title={name} style={{ maskImage: `url("${preset}")`, WebkitMaskImage: `url("${preset}")` }} />
  return <span className="keycap" data-key={id} data-round={'pad' in cap && round.has(id) ? '' : undefined} role="img" aria-label={name} title={name}>
    {shape ? <svg viewBox="0 0 16 16" aria-hidden="true">{shape}</svg> : <span aria-hidden="true">{name}</span>}
  </span>
}

/** The key (or keys: ← → is two) that does `glyph` right now. */
export function KeyGlyph({ glyph }: { glyph: Glyph }) {
  const caps = capsOf(glyph, useInputMode())
  return caps.length === 1 ? <CapView cap={caps[0]} /> : <span className="keycaps">{caps.map((cap, i) => <CapView key={i} cap={cap} />)}</span>
}

/** One physical controller button, whatever the swap. */
export function PadKey({ id, motion }: { id: PadKeyId; motion?: StickMotion }) {
  return <CapView cap={{ pad: id }} motion={motion} />
}

/** One key of the Mac keyboard (KBD-SHIFT: ⇧ beside L2 on the floating keyboard, where L2 is Shift). */
export function BoardKey({ id }: { id: BoardKeyId }) {
  return <CapView cap={{ board: id }} />
}

const token = /\{(key|pad):(\w+)\}/g

/** A dictionary line with `{key:<role>}` and `{pad:<button>}` tokens drawn as key icons. */
export function KeyText({ text }: { text: string }) {
  const parts: ReactNode[] = []
  let at = 0
  for (const match of text.matchAll(token)) {
    parts.push(text.slice(at, match.index))
    const [, kind, name] = match
    parts.push(kind === 'key' && isGlyph(name) ? <KeyGlyph glyph={name} /> : kind === 'pad' && isPadKey(name) ? <PadKey id={name} /> : match[0])
    at = match.index + match[0].length
  }
  parts.push(text.slice(at))
  return <>{parts.map((part, i) => <Fragment key={i}>{part}</Fragment>)}</>
}

/** The same line in plain words (叉键、回车…), for aria labels, titles and anything that cannot hold an icon. */
export function keyWords(text: string, mode: InputMode): string {
  return text.replace(token, (whole, kind: string, name: string) =>
    kind === 'key' && isGlyph(name) ? capsOf(name, mode).map(nameOf).join(' ') : kind === 'pad' && isPadKey(name) ? nameOf({ pad: name }) : whole)
}

/** `keyWords` with the current input mode. */
export function useKeyWords(): (text: string) => string {
  useXbox()
  const mode = useInputMode()
  return text => keyWords(text, mode)
}
