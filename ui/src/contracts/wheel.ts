import { t } from '../i18n'
import { isXbox } from '../core/controllerFamily'
// CFG-WHEEL · 技能轮: the `wheels` block and `apps.<id>.wheels` (Configuration+Wheel.swift), and the page's commands
// (PageBridge+Wheel.swift). Bounds mirror the app's; the app checks again on every save.
import type { WheelSlot } from '../core/wheel'

/** One droplet: a symbol (TB-04, a Lucide name in wheel/symbols.json) or an image asset (`assets/wheel/…`: an App's own icon
 *  or an imported picture), a name, and an action or (above the last level) a folder. */
export interface WheelDroplet {
  symbol?: string; image?: string; name: string; action?: string
  folder?: Partial<Record<WheelSlot, WheelDroplet>>
}
export type WheelCells = Partial<Record<WheelSlot, WheelDroplet>>

export interface WheelTiming { pickAt: number; noneUnder: number; folderAfter: number; backAfter: number; clickTimeout: number }
export interface WheelLook {
  /** `#rrggbb`; absent: the shipped near-white. */
  color?: string
  opacity: number; size: number; border: number
  labels: 'selected' | 'always' | 'none'
  position: 'cursor' | 'center'
}
export interface WheelSpec {
  /** What the page and the 系统手势 card call it (1–20 characters); absent: its name (主轮 for main). The name itself
   *  never changes, so `system_wheel:<name>` keeps working through a rename. Read it with `wheelTitle` (wheel/wheels.ts). */
  title?: string
  /** `triggers`: L2 + R2 to the end opens it (at most one wheel); `gesture`: a recorded gesture or `system_wheel:<name>`. */
  open: 'triggers' | 'gesture'
  /** `release`: letting go of a trigger runs the pick; `click`: the wheel stays, pressing the stick in use runs it too. */
  confirm: 'release' | 'click'
  /** In either mode this button runs the highlighted droplet (or opens its folder); ○ cancels (✕ when ○ confirms). */
  confirmKey: ConfirmKey
  sticks: 'both' | 'left' | 'right'
  slots: 4 | 6 | 8
  depth: 1 | 2 | 3
  timing: WheelTiming
  look: WheelLook
}
/** As written in `config.wheels.<name>`: only what differs from the defaults. */
export type StoredWheel = Partial<Omit<WheelSpec, 'timing' | 'look'>> & { timing?: Partial<WheelTiming>; look?: Partial<WheelLook>; cells?: WheelCells }

export const confirmKeys = ['cross', 'square', 'triangle', 'circle', 'l1', 'r1'] as const
export type ConfirmKey = typeof confirmKeys[number]
export const confirmKeyGlyph: Record<ConfirmKey, string> = {
  get cross() { return isXbox() ? t('keycap.pad.cross.name') : '✕' },
  get square() { return isXbox() ? t('keycap.pad.square.name') : '□' },
  get triangle() { return isXbox() ? t('keycap.pad.triangle.name') : '△' },
  get circle() { return isXbox() ? t('keycap.pad.circle.name') : '○' },
  get l1() { return t('keycap.pad.l1.name') },
  get r1() { return t('keycap.pad.r1.name') },
}
/** The button that cancels an open wheel: ○, or ✕ when ○ is the confirm key. */
export const cancelKeyOf = (key: ConfirmKey): ConfirmKey => key === 'circle' ? 'cross' : 'circle'

export const mainWheel = 'main', maxWheels = 8, titleMax = 20
export const wheelName = /^[a-z][a-z0-9-]{0,23}$/

export const defaultTiming: WheelTiming = { pickAt: 0.5, noneUnder: 0.3, folderAfter: 0.3, backAfter: 0.2, clickTimeout: 10 }
export const defaultLook: WheelLook = { opacity: 1, size: 1, border: 1, labels: 'selected', position: 'cursor' }
/** A wheel's defaults. The main wheel is the one L2 + R2 opens; a new one opens by gesture. */
export const defaultSpec = (name: string): WheelSpec =>
  ({ open: name === mainWheel ? 'triggers' : 'gesture', confirm: 'release', confirmKey: 'cross', sticks: 'both', slots: 6, depth: 2, timing: { ...defaultTiming }, look: { ...defaultLook } })

/** [min, max, step] of each number. */
export const timingBounds: Record<keyof WheelTiming, [number, number, number]> = {
  pickAt: [0.2, 0.95, 0.05], noneUnder: [0.05, 0.9, 0.05], folderAfter: [0.1, 3, 0.1], backAfter: [0.1, 3, 0.1], clickTimeout: [2, 60, 1],
}
export const lookBounds: Record<'opacity' | 'size' | 'border', [number, number, number]> = {
  opacity: [0.3, 1, 0.05], size: [0.6, 1.4, 0.05], border: [0, 4, 0.5],
}
export const colorPattern = /^#[0-9a-f]{6}$/

/** The wheel's voice-coil events (Names.wheel). */
export const wheelEvents = ['wheel-open', 'wheel-pick', 'wheel-folder', 'wheel-back', 'wheel-fire', 'wheel-cancel'] as const
export type WheelEvent = typeof wheelEvents[number]

export interface WheelCommands {
  /** A file panel for one PNG or SVG; copied into `assets/wheel/`. `path` null: the panel was cancelled. */
  wheelImportImage: { payload: Record<string, never>; result: { path: string | null; url?: string } }
  wheelImage: { payload: { path: string }; result: { url: string } }
  /** X1: an App's own icon as a droplet picture; `path` null when the target is no App on this Mac. */
  wheelAppIcon: { payload: { target: string }; result: { path: string | null; url?: string } }
  wheelEvent: { payload: { name: WheelEvent; pan?: number }; result: { played: boolean } }
}
