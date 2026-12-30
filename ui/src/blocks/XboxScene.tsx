import { memo, useId, type ReactNode } from 'react'
import { t } from '../i18n'
import { BLACK, WHITE, best, isHex } from '../theme/color'
import './xbox-scene.css'

export interface XboxSceneInput {
  buttons: string[]
  lx: number
  ly: number
  rx: number
  ry: number
  lt: number
  rt: number
}

export const xboxRest: XboxSceneInput = { buttons: [], lx: 0, ly: 0, rx: 0, ry: 0, lt: 0, rt: 0 }
export const xboxFrame = { width: 800, height: 560 }

const axis = (v: number) => Number.isFinite(v) ? Math.max(-1, Math.min(1, v)) : 0
const mirror = 'translate(800 0) scale(-1 1)'
const sides = ['left', 'right'] as const
const directions = ['up', 'right', 'down', 'left']
const thresholds = [.20, .50, .92]

// Each half is a pair of nesting moulds, with a small lip under the grips. Reuse the
// whole mould between reports. Only the caps, toggles and travel indicators move.
const outline = `M400 93 C323 93 271 87 212 84 Q162 81 137 111
  C98 156 48 277 28 390 C11 483 34 525 73 527
  C109 530 134 490 171 443 Q198 407 245 404
  Q400 399 555 404 Q602 407 629 443 C666 490 691 530 727 527
  C766 525 789 483 772 390 C752 277 702 156 663 111
  Q638 81 588 84 C529 87 477 93 400 93 Z`

const Body = memo(function Body({ id }: { id: string }) {
  return <>
    <defs>
      <pattern id={id} width="8" height="8" patternUnits="userSpaceOnUse">
        <path d="M2 1v.6M6 5v.6" stroke="var(--x-rim)" strokeWidth="2" strokeLinecap="round" />
        <path d="M2 3h.1M6 7h.1" stroke="var(--x-top)" strokeWidth="2" strokeLinecap="round" />
      </pattern>
    </defs>
    <path d={outline} fill="var(--x-rim)" stroke="var(--x-top)" strokeWidth="3" />
    <path d={outline} fill="var(--x-edge)" transform="translate(0 -4)" />
    <path d={outline} fill="var(--x-shell)" transform="translate(0 -11)" />
    {sides.map(side => <g key={side} transform={side === 'right' ? mirror : undefined}>
      {/* Side flange, dimpled grip, inner return and a hairline parting seam. */}
      <path fill="var(--x-side)" d="M134 104 C99 171 85 238 75 313
        Q42 508 94 511 C79 521 57 519 42 502 C-11 446 65 190 134 104Z" />
      <path fill={`url(#${id})`} d="M112 149 Q86 227 72 318 Q44 486 79 512
        C-14 511 39 273 112 149Z" />
      <path fill="var(--x-side)" d="M56 512 C120 526 147 394 212 370
        C250 357 247 389 400 385 V397 L250 402
        Q196 403 167 443 Q96 541 56 512Z" />
      <path fill="var(--x-edge)" d="M101 506 C163 443 150 377 219 358
        C163 388 171 427 119 490 Z" />
      <path fill="var(--x-top)" d="M65 420 C64 330 97 165 150 107
        Q175 85 246 91 L206 88 Q157 86 135 120 C87 205 63 347 65 420Z" />
      <path fill="none" stroke="var(--x-rim)" strokeWidth="1.5" opacity=".6"
        d="M139 100 Q75 214 60 383 Q52 492 84 515" />
      <path fill="none" stroke="var(--x-top)" strokeWidth="3"
        d="M69 327 Q98 147 152 105 Q172 86 221 90 L399 102" />
      <path fill="var(--x-top)" d="M151 116 Q170 94 229 96 Q174 109 128 154 Z" />
    </g>)}
    <path d="M248 397 Q400 389 552 397 L534 402 H266Z" fill="var(--x-side)" />
    <path d="M331 397v3h9v-3h-9m129 0v3h9v-3h-9" fill="var(--x-rim)" />
    <path d="M376 399h48" stroke="var(--x-dark)" strokeWidth="4" strokeLinecap="round" />
  </>
})

function Shoulder({ right, held, value, claimed }: {
  right: boolean; held: boolean; value: number; claimed: boolean
}) {
  const v = Math.max(0, axis(value))
  const origin = right ? 464 : 120
  const rail = 216
  const hot = v >= .20
  return <>
    <g transform={right ? mirror : undefined}>
      <g data-channel={right ? 'rt' : 'lt'} data-value={v} className="xbox-motion" style={{ transform: `translateY(${v * 6}px)` }}>
        <path d="M157 87 Q164 44 195 44 H237 Q259 44 270 85 L241 91Z"
          fill={hot ? 'var(--acid)' : 'var(--x-edge)'} stroke="var(--x-dark)" strokeWidth="4" />
        <path d="M187 51h56" stroke="var(--x-top)" strokeWidth="3" strokeLinecap="round" />
      </g>
      <g data-channel={right ? 'rb' : 'lb'} data-down={held} className="xbox-motion" style={{ transform: `translateY(${held ? 3 : 0}px)` }}>
        <path d="M111 153 Q107 117 137 86 Q170 53 270 62 Q312 65 315 97Z"
          fill="var(--x-dark)" stroke="var(--x-top)" strokeWidth="3" />
        <path d="M118 127 Q142 54 267 66 Q301 67 311 91 Q160 86 118 127Z"
          fill={held ? 'var(--acid)' : 'var(--x-gunmetal)'} />
        <path d="M150 85 Q180 61 253 66" stroke="var(--x-top)" opacity=".45" fill="none" strokeWidth="2" />
      </g>
    </g>
    {/* Trigger readout in screen space. Thresholds stay in ascending order on both sides. */}
    <g transform={`translate(${origin} 30)`}>
      <text x="-31" y="6" fill="var(--on-slab)" fontSize="21">{right ? 'RT' : 'LT'}</text>
      <text x={rail + 32} y="6" fill={hot ? 'var(--acid)' : 'var(--on-slab)'} fontSize="20">
        {v.toFixed(2)}
      </text>
      <rect x="0" y="-5" width={rail} height="10" fill="var(--on-slab)" opacity=".26" />
      <rect className="xbox-motion" style={{ transform: `scaleX(${v})` }}
        x="0" y="-5" width={rail} height="10" fill={hot ? 'var(--acid)' : 'var(--on-slab)'} />
      {thresholds.map(n => <g key={n} transform={`translate(${n * rail} 0)`}>
        <text y="-15" fontSize="15" fill={v >= n ? 'var(--acid)' : 'var(--on-slab)'}>{n.toFixed(2)}</text>
        <path d="M0 -9V9" stroke="var(--on-slab)" strokeWidth="2" />
        {v >= n && <path d="M-5 11H5L0 5Z" fill="var(--acid)" />}
      </g>)}
    </g>
    <g transform={`translate(${right ? 711 : 89} 92)`}>
      <path d={right ? 'M-22 0H-42L-67 -14' : 'M22 0H42L67 -14'}
        stroke={held || claimed ? 'var(--acid)' : 'var(--on-slab)'} strokeWidth="2" fill="none" />
      <text y="6" fontSize="21" fill={held || claimed ? 'var(--acid)' : 'var(--on-slab)'}>{right ? 'RB' : 'LB'}</text>
      {held && <path d="M-25 0l-7 -6v12Z M25 0l7 -6v12Z" fill="var(--acid)" />}
      {claimed && <path d="M-17 13H17" stroke="var(--acid)" strokeWidth="4" />}
    </g>
  </>
}

// A press has two independent cues: a high-contrast ring and a depressed face.
// The notch survives even if the theme's accent matches a printed key legend.
function PressRing({ r }: { r: number }) {
  return <g fill="none">
    <circle r={r} stroke="var(--x-dark)" strokeWidth="9" />
    <circle r={r} stroke="var(--acid)" strokeWidth="5" />
    <path d={`M-7 ${-r - 8}h14l-7 10Z`} fill="var(--x-dark)" stroke="var(--acid)" strokeWidth="2" />
  </g>
}

function Stick({ cx, cy, x, y, down, right }: {
  cx: number; cy: number; x: number; y: number; down: boolean; right: boolean
}) {
  const length = Math.hypot(x, y)
  const dead = right ? .12 : .10
  const active = length > dead
  const scale = 1 / Math.max(1, length)
  const dx = x * scale
  const dy = -y * scale
  return <g transform={`translate(${cx} ${cy}) scale(.965)`} data-channel={right ? 'r3' : 'l3'} data-down={down}>
    <circle r="70" cy="2" fill="var(--x-top)" />
    <circle r="68" fill="var(--x-edge)" />
    <circle r="65" fill="var(--x-rim)" />
    <circle r="63" cy="1" fill="var(--x-dark)" />
    <circle r="57" cy="4" fill="var(--x-core)" />
    <circle r="54" fill="none" stroke="var(--x-gunmetal)" strokeWidth="3" />
    {down && <PressRing r={70} />}
    {/* The knob travels inside its socket. The small polar plot on it uses full
        raw throw, before dead zone or sensitivity, so tiny drift stays visible. */}
    <g className="xbox-motion" style={{ transform: `translate(${dx * 17}px, ${dy * 17}px) scale(${down ? .91 : 1})` }}>
      <circle r="48" cy="3" fill="var(--x-dark)" />
      <circle r="47" cy="-2" fill="var(--x-gunmetal)" stroke="var(--x-dark)" strokeWidth="2.5" />
      <circle r="43" cy="-2" stroke="var(--x-knit)" strokeDasharray="1.8 2.4" strokeWidth="6" fill="none" />
      <circle r="38" cy="-2" fill="var(--x-dark)" stroke="var(--x-core)" strokeWidth="3" />
      <circle r="36" fill="var(--x-core)" />
      <circle r="32" fill="none" stroke={active ? 'var(--acid)' : 'var(--x-knit)'} strokeWidth="1.5" />
      <path d="M-32 0h9M32 0h-9M0 -32v9M0 32v-9" stroke="var(--x-side)" strokeWidth="2" />
      <circle r={dead * 32} fill="none" stroke="var(--x-top)" strokeWidth="1.5" />
      <path d={`M0 0L${dx * 32} ${dy * 32}`} stroke="var(--acid)" strokeWidth="3" />
      <circle r={active ? 5 : 1.5} fill={active ? 'var(--acid)' : 'var(--x-top)'}
        className="xbox-motion" style={{ transform: `translate(${dx * 32}px, ${dy * 32}px)` }} />
    </g>
  </g>
}

function DPad({ held, media }: { held: Set<string>; media: boolean }) {
  return <g transform="translate(297 317)">
    <circle r="66" cy="2" fill="var(--x-top)" />
    <circle r="64" fill="var(--x-edge)" />
    <circle r="61" fill="var(--x-rim)" />
    <circle r="59" fill="var(--x-dark)" stroke={media ? 'var(--acid)' : 'var(--x-core)'} strokeWidth="3" />
    <path d="M-22 -51H22L51 -22V22L22 51H-22L-51 22V-22Z" fill="var(--x-gunmetal)" />
    <path d="M-21 -51H21L51 -21V21L21 51H-21L-51 21V-21Z" fill="var(--x-core)" transform="translate(0 -3)" />
    {directions.map((button, i) => {
      const down = held.has(button)
      return <g key={button} transform={`translate(0 -3) rotate(${i * 90})`} data-channel={button} data-down={down}>
        <path d="M16 -50L23 -48L48 -23L50 -16L37 -14L16 -16Z" fill={i < 2 ? 'var(--x-gunmetal)' : 'var(--x-knit)'} />
        <path d="M16 -16L34 -34L48 -21L38 -14Z" fill="var(--x-dark)" opacity=".22" />
        <path d="M-16 -51H16V-17L12 -12H-12L-16 -17Z"
          fill={down ? 'var(--acid)' : i === 2 ? 'var(--x-gunmetal)' : 'var(--x-core)'} />
        <path d="M-14 -50H14" stroke="var(--x-knit)" strokeWidth="2" />
        {down && <path d="M-9 -31L0 -41L9 -31" stroke="var(--x-dark)" strokeWidth="4" fill="none" />}
      </g>
    })}
  </g>
}

const face = [
  { key: 'a', x: 0, y: 59 }, { key: 'b', x: 59, y: 0 },
  { key: 'x', x: -59, y: 0 }, { key: 'y', x: 0, y: -59 },
]
function Face({ held, media }: { held: Set<string>; media: boolean }) {
  return <g transform="translate(597 207)">
    {face.map(({ key, x, y }) => {
      const down = held.has(key)
      return <g key={key} transform={`translate(${x} ${y})`} data-channel={key} data-down={down}>
        <circle r="32" cy="3" fill="var(--x-top)" />
        <circle r="32" fill="var(--x-edge)" />
        <circle r="30" fill="var(--x-rim)" />
        <circle r="28" fill="var(--x-dark)" stroke={media ? 'var(--acid)' : 'var(--x-dark)'} strokeWidth="2" />
        {down && <PressRing r={33} />}
        <g className="xbox-key">
          <circle r="26" fill="var(--x-core)" stroke="var(--x-gunmetal)" strokeWidth="2" />
          <path d="M-22 -5Q-18 -23 0 -24Q12 -24 19 -14Q-1 -19 -22 -5Z" fill="var(--x-knit)" opacity=".5" />
          <path d="M-15 17Q1 30 19 12" stroke="var(--x-gunmetal)" strokeWidth="2" fill="none" />
          <text y="11" fill={`var(--x-${key})`} fontSize="33">{key.toUpperCase()}</text>
        </g>
      </g>
    })}
  </g>
}

function Center({ held }: { held: Set<string> }) {
  return <>
    <g transform="translate(400 150)" data-channel="guide" data-down={held.has('guide')}>
      <circle r="39" cy="1" fill="var(--x-top)" />
      <circle r="38" fill="var(--x-edge)" />
      <circle r="35" fill="var(--x-gunmetal)" />
      {held.has('guide') && <PressRing r={39} />}
      <g className="xbox-key">
        <circle r="33" fill="var(--x-dark)" />
        <circle r="26" fill="var(--x-top)" />
        <path d="M-17 -20Q-9 -22 0 -17Q9 -22 17 -20Q7 -16 3 -11
          Q23 11 17 21Q15 9 0 -5Q-15 9 -17 21Q-23 11 -3 -11Q-7 -16 -17 -20Z" fill="var(--x-dark)" />
      </g>
    </g>
    {['view', 'menu'].map((key, i) => <g key={key} transform={`translate(${i ? 458 : 342} 215)`}
      data-channel={key} data-down={held.has(key)}>
      <circle r="22" cy="1" fill="var(--x-top)" />
      <circle r="21" fill="var(--x-rim)" />
      {held.has(key) && <PressRing r={25} />}
      <g className="xbox-key">
        <circle r="18" fill="var(--x-shell)" stroke="var(--x-top)" strokeWidth="1.5" />
        <path d={i ? 'M-9 -7H9M-9 0H9M-9 7H9' : 'M-7 3H-10V-8H4V-5M-4 -2H10V8H-4Z'}
          fill="none" stroke="var(--x-legend, var(--x-dark))" strokeWidth="2.5" />
      </g>
    </g>)}
    <g transform="translate(400 267)" data-channel="share" data-down={held.has('share')}>
      <rect x="-30" y="-15" width="60" height="32" rx="16" fill="var(--x-rim)" />
      {held.has('share') && <rect x="-33" y="-18" width="66" height="36" rx="18" fill="var(--acid)"
        stroke="var(--x-dark)" strokeWidth="3" />}
      <g className="xbox-key">
        <rect x="-27" y="-13" width="54" height="26" rx="13" fill="var(--x-shell)" stroke="var(--x-top)" strokeWidth="1.5" />
        <path d="M-9 -1V7H9V-1M0 3V-8M-5 -3L0 -8L5 -3" fill="none" stroke="var(--x-legend, var(--x-dark))" strokeWidth="2.5" />
      </g>
    </g>
  </>
}

/** A self-contained local model. Hardware legends keep their physical colours.
 * The board, its readouts and the active light use the surrounding theme. */
export function XboxScene({ liveInput: s, layer, shellColor, teachStop = false, children }: {
  liveInput: XboxSceneInput
  layer: string
  shellColor?: string
  teachStop?: boolean
  /** Optional labels for a binding, in the same coordinate space as the model. */
  children?: ReactNode
}) {
  const id = useId().replace(/[^a-zA-Z0-9_-]/g, '')
  const painted = shellColor && isHex(shellColor) && shellColor.toLowerCase() !== WHITE
  const coating = painted ? { ['--x-shell' as string]: shellColor, ['--x-legend' as string]: best(shellColor, [BLACK, WHITE]) } : undefined
  const held = new Set(s.buttons)
  const media = layer === 'media'
  const status = held.size ? t('xbox.model.status', { buttons: [...held].join(' + ').toUpperCase() }) : ''
  return <svg className="b-xbox-scene" viewBox={`0 0 ${xboxFrame.width} ${xboxFrame.height}`} role="img" style={coating} data-painted={painted || undefined}
    aria-label={`${t('xbox.model.label')} ${status}`.trim()} data-layer={layer}>
    <path d={outline} fill="var(--ink)" opacity=".22" transform="translate(0 18)" />
    <Shoulder right={false} value={s.lt} held={held.has('lb')} claimed={layer === 'lb' || media} />
    <Shoulder right value={s.rt} held={held.has('rb')} claimed={layer === 'rb'} />
    <Body id={id} />
    <Stick cx={201} cy={206} x={axis(s.lx)} y={axis(s.ly)} down={held.has('l3')} right={false} />
    <Stick cx={503} cy={319} x={axis(s.rx)} y={axis(s.ry)} down={held.has('r3')} right />
    <DPad held={held} media={media} />
    <Face held={held} media={media} />
    <Center held={held} />
    {children}
    {teachStop && (['view','menu'] as const).map((key,i) => {
      const x = i ? 458 : 342
      const label = i ? 506 : 294
      const down = held.has(key)
      return <g key={key} data-stop-key={key}>
        <path d={`M${label} 143 L${x} 173 V185`} fill="none" stroke="var(--x-dark)" strokeWidth="4"/>
        <circle cx={x} cy="215" r="30" fill="none" stroke="var(--x-dark)" strokeWidth="8"/>
        <circle cx={x} cy="215" r="30" fill="none" stroke={down ? 'var(--acid)' : 'var(--slab)'} strokeWidth="5"/>
        <rect x={label-54} y="102" width="108" height="42" rx="8" fill={down ? 'var(--acid)' : 'var(--x-dark)'}/>
        <text x={label} y="131" fontSize="24" fill={down ? 'var(--on-acid)' : 'var(--x-top)'}>
          {t(i ? 'xbox.setup.menu.name' : 'xbox.setup.view.name')}
        </text>
      </g>
    })}
  </svg>
}
