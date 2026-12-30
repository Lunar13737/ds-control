// PICK-GUARD: the physical confirmation's block. It only shows what the App reports (`usePhysicalConfirm`): the two
// targets and where each stick is, the two triggers against their band, the hold's progress, and how the last request
// ended, naming the check that failed. Its one control is 取消; nothing on the page can confirm.
import { useEffect, useRef, type ReactNode } from 'react'
import { t, translate } from '../i18n'
import { useXbox } from '../core/controllerFamily'
import type { ConfirmCheck, ConfirmPoint, ConfirmSubject, ConfirmUnavailable, PhysicalConfirmState } from '../contracts/physical-confirm'
import { Button } from './buttons'
import { Card, Hint, Notice } from './layout'
import { usePadCue } from '../pad/PadLayer'
import { degradeReasons } from '../theme/degrade'
import './confirmStage.css'

const checkNames: Record<ConfirmCheck, string> = {
  source: t('confirm.check.source.name'), continuity: t('confirm.check.continuity.name'), analog: t('confirm.check.analog.name'),
  tremor: t('confirm.check.tremor.name'), singleUse: t('confirm.check.singleUse.name'),
}
const detailNames: Record<string, string> = {
  remote: t('confirm.detail.remote.name'), few: t('confirm.detail.few.name'), backwards: t('confirm.detail.backwards.name'),
  gap: t('confirm.detail.gap.name'), even: t('confirm.detail.even.name'), rate: t('confirm.detail.rate.name'),
  clock: t('confirm.detail.clock.name'), constant: t('confirm.detail.constant.name'), ramp: t('confirm.detail.ramp.name'),
  periodic: t('confirm.detail.periodic.name'), simultaneous: t('confirm.detail.simultaneous.name'), zero: t('confirm.detail.zero.name'),
  gyro: t('confirm.detail.gyro.name'), accel: t('confirm.detail.accel.name'), replay: t('confirm.detail.replay.name'),
}
const subjectNames: Record<ConfirmSubject, string> = {
  left: t('confirm.left.label'), right: t('confirm.right.label'), triggers: t('confirm.triggers.label'),
  get l2() { return t('keycap.pad.l2.name') }, get r2() { return t('keycap.pad.r2.name') },
}
const unavailableText: Record<ConfirmUnavailable, string> = {
  noController: t('confirm.unavailable.noController.status'), remoteOnly: t('confirm.unavailable.remoteOnly.status'),
  forwarding: t('confirm.unavailable.forwarding.status'), busy: t('confirm.unavailable.busy.status'),
}

/** A refused hold's failed check, named with what in it failed (「没通过「连续」：中间断了」); null when `reason` is
 *  not one of the checks (an owner's own refusal, such as a proof that would not redeem). */
export function confirmFailureText(last: { reason?: string; detail?: string; subject?: string }): string | null {
  const check = checkNames[last.reason as ConfirmCheck]
  if (!check) return null
  const what = [last.subject ? subjectNames[last.subject as ConfirmSubject] : null, last.detail ? detailNames[last.detail] ?? last.detail : null]
    .filter(Boolean).join(' · ')
  return t('confirm.outcome.untrusted.error', { check, detail: what })
}

/** How the last request ended, in words; the failed check named, with what in it failed. */
export function confirmOutcomeText(last: NonNullable<PhysicalConfirmState['last']>): { text: string; error: boolean } {
  switch (last.outcome) {
    case 'confirmed': return { text: t('confirm.outcome.confirmed.status'), error: false }
    case 'cancelled':
      return { text: last.reason === 'timeout' ? t('confirm.outcome.timeout.status')
        : last.reason === 'controllerLost' ? t('confirm.outcome.controllerLost.status') : t('confirm.outcome.cancelled.status'), error: false }
    case 'unavailable': return { text: unavailableText[last.reason as ConfirmUnavailable] ?? t('confirm.outcome.cancelled.status'), error: true }
    case 'untrusted': return { text: confirmFailureText(last) ?? t('confirm.outcome.untrusted.error', { check: last.reason ?? '', detail: last.detail ?? '' }), error: true }
  }
}

const R = 40
const polar = (degrees: number, radius: number) => {
  const a = degrees * Math.PI / 180
  return [Math.sin(a) * radius, -Math.cos(a) * radius] as const
}
/** The target: a wedge ±tolerance around its direction, from the magnitude asked for out to the rim. */
function wedge(target: number, tolerance: number, inner: number) {
  const [x1, y1] = polar(target - tolerance, R), [x2, y2] = polar(target + tolerance, R)
  const [x3, y3] = polar(target + tolerance, inner), [x4, y4] = polar(target - tolerance, inner)
  return `M${x1},${y1} A${R},${R} 0 0 1 ${x2},${y2} L${x3},${y3} A${inner},${inner} 0 0 0 ${x4},${y4} Z`
}

function Dial({ label, target, point, inRange, gesture }: {
  label: string; target?: number; point: ConfirmPoint; inRange: boolean; gesture: PhysicalConfirmState['gesture']
}) {
  const inner = gesture.magnitude * R
  const [ax, ay] = target === undefined ? [0, 0] : polar(target, inner - 8)
  return <figure className="b-confirm-dial" data-in={inRange || undefined}>
    <svg viewBox="-50 -50 100 100" role="img" aria-label={label}>
      <circle className="b-confirm-rim" r={R} />
      <circle className="b-confirm-reach" r={inner} />
      {target !== undefined && <>
        <path className="b-confirm-target" d={wedge(target, gesture.tolerance, inner)} />
        <line className="b-confirm-arrow" x1={0} y1={0} x2={ax} y2={ay} />
      </>}
      <circle className="b-confirm-dot" cx={point.x * R} cy={-point.y * R} r={5} />
    </svg>
    <figcaption>{label}</figcaption>
  </figure>
}

function TriggerBar({ label, value, inRange, band }: { label: string; value: number; inRange: boolean; band: [number, number] }) {
  const percent = Math.round(value * 100)
  return <div className="b-confirm-trigger" data-in={inRange || undefined}>
    <span>{label}</span>
    <div className="b-confirm-track" role="meter" aria-label={label} aria-valuemin={0} aria-valuemax={100} aria-valuenow={percent}>
      <span className="b-confirm-band" style={{ left: `${band[0] * 100}%`, width: `${(band[1] - band[0]) * 100}%` }} />
      <span className="b-confirm-fill" style={{ width: `${Math.min(100, Math.max(0, percent))}%` }} />
    </div>
  </div>
}

/** The last seconds that tick on the voice coil (TASTE-208). */
export const COUNTDOWN_TICKS = 5

/** The time left, always shown: seconds and a bar that drains. In the last five seconds each second ticks on the voice
 *  coil (a detent), so the hand feels the time running out without looking; nothing at the first sight of the timer. */
function Countdown({ remaining, timeout }: { remaining: number; timeout: number }) {
  const seconds = Math.ceil(remaining)
  const share = timeout > 0 ? Math.min(1, Math.max(0, remaining / timeout)) : 0
  const cue = usePadCue()
  const shown = useRef<number | null>(null)
  useEffect(() => {
    const before = shown.current
    shown.current = seconds
    if (before !== null && seconds < before && seconds > 0 && seconds <= COUNTDOWN_TICKS) cue('detent')
  }, [seconds, cue])
  return <div className="b-confirm-countdown" role="timer" aria-label={t('confirm.countdown.label')} data-low={share < 0.34 || undefined}>
    <span>{t('confirm.remaining.status', { seconds })}</span>
    <span className="b-confirm-countdown-track"><span style={{ width: `${share * 100}%` }} /></span>
  </div>
}

/** The confirmation's face. `onCancel` only while a request waits; `actions` for the page's own entry (the Lab's 试一次). */
/** The two dials and the two trigger bars. */
function Instruments({ shown, targets }: { shown: Pick<PhysicalConfirmState, 'sticks' | 'triggers' | 'inRange' | 'gesture'>; targets?: PhysicalConfirmState['targets'] }) {
  return <>
    <div className="b-confirm-sticks">
      <Dial label={t('confirm.left.label')} target={targets?.left} point={shown.sticks.left} inRange={shown.inRange.left} gesture={shown.gesture} />
      <Dial label={t('confirm.right.label')} target={targets?.right} point={shown.sticks.right} inRange={shown.inRange.right} gesture={shown.gesture} />
    </div>
    <div className="b-confirm-triggers">
      <TriggerBar label={subjectNames.l2} value={shown.triggers.l2} inRange={shown.inRange.l2} band={shown.gesture.band} />
      <TriggerBar label={subjectNames.r2} value={shown.triggers.r2} inRange={shown.inRange.r2} band={shown.gesture.band} />
    </div>
  </>
}

/** Where the sticks and triggers rest before anything is asked (the stage shows the dials from the start). */
const resting: Pick<PhysicalConfirmState, 'sticks' | 'triggers' | 'inRange' | 'gesture'> = {
  sticks: { left: { x: 0, y: 0 }, right: { x: 0, y: 0 } }, triggers: { l2: 0, r2: 0 },
  inRange: { left: false, right: false, l2: false, r2: false }, gesture: { magnitude: 0, tolerance: 0, band: [0, 0] },
}

export function PhysicalConfirmPad({ state, onCancel, actions, title, hint, reveal, countdown, stage }: {
  state: PhysicalConfirmState | null; onCancel: () => void; actions?: ReactNode; title?: string
  /** One line under the title while nothing is asked (the lab: that the trial confirms nothing). */
  hint?: string
  /** blocks-bench-lab: standing in the middle of the slab (the Lab's trial), not a card: the slab's colours, a big
   *  title, the two dials and the trigger bars shown from the start (where the sticks are, before anything is asked),
   *  everything centred, `actions` under them. Not 警: nothing is at stake. In a `CardGrid` it takes the whole row; the
   *  page puts the slab behind it (`centredSlab`). */
  stage?: boolean
  /** The time left stays in view while the hold runs (a time-limited warning), not only before it starts. */
  countdown?: boolean
  /** Scrolls itself into view when it appears and when a request starts: where it opens below the fold. While a request
   *  waits the sticks are the confirmation's, so the page cannot be scrolled with the controller (maintainer, 2026-11-30). */
  reveal?: boolean
}) {
  const card = useRef<HTMLElement>(null)
  const xbox = useXbox()
  const active = !!state?.active
  // TASTE-905: with reduced motion the card jumps into view (CSS's reduced-motion rule does not reach a scroll asked for in code).
  useEffect(() => { if (reveal) card.current?.scrollIntoView?.({ block: 'nearest', behavior: degradeReasons().includes('reduced') ? 'auto' : 'smooth' }) }, [reveal, active])
  const heading = title ?? (state?.prompt ? translate(state.prompt) : t('confirm.title'))
  // Motion is part of the native proof. Never suggest that sticks and triggers
  // alone can satisfy it, even if a request was open at the moment of a swap.
  if (xbox) return <Card ref={card} className="b-confirm" wide={stage} data-stage={stage ? '' : undefined} title={heading}
    foot={(active || !stage) && <Button onClick={onCancel}>{t('action.cancel.action')}</Button>}>
    <Notice>{t('xbox.setup.imu.hint')}</Notice>
  </Card>
  if (!state && !stage) return <Card ref={card} className="b-confirm" title={heading} actions={actions}><Notice>{t('confirm.waiting.status')}</Notice></Card>
  if (!state) return <Card ref={card} className="b-confirm" wide data-stage="" title={heading} hint={hint} foot={actions}>
    <Instruments shown={resting} />
    <Notice>{t('confirm.waiting.status')}</Notice>
  </Card>
  const last = state.last ? confirmOutcomeText(state.last) : null
  const holding = state.active && state.progress > 0
  const timed = countdown && state.active
  const status = state.active
    ? holding ? t('confirm.holding.status') : timed ? null : t('confirm.remaining.status', { seconds: Math.ceil(state.remaining) })
    : state.unavailable ? unavailableText[state.unavailable] : null
  const cancel = state.active ? <Button onClick={onCancel}>{t('action.cancel.action')}</Button> : undefined
  return <Card ref={card} className="b-confirm" data-active={state.active || undefined} wide={stage} data-stage={stage ? '' : undefined} title={heading}
    hint={state.active ? t('confirm.gesture.hint') : hint} actions={stage ? undefined : actions}
    foot={stage ? (cancel || actions ? <>{cancel}{actions}</> : undefined) : cancel}>
    {timed && <Countdown remaining={state.remaining} timeout={state.timeout ?? state.remaining} />}
    {/* Between requests the App may send no sticks at all: they rest in the middle. */}
    {(state.active || stage) && <Instruments shown={state.active ? state : { ...resting, sticks: state.sticks ?? resting.sticks, triggers: state.triggers ?? resting.triggers }} targets={state.active ? state.targets : undefined} />}
    {state.active && <>
      <div className="b-confirm-progress" role="progressbar" aria-label={t('confirm.progress.label')} aria-valuemin={0} aria-valuemax={100}
        aria-valuenow={Math.round(state.progress * 100)}>
        <span style={{ width: `${state.progress * 100}%` }} />
      </div>
    </>}
    {status && <Notice>{status}</Notice>}
    {!state.active && last && <Notice tone={last.error ? 'error' : undefined}>{last.text}</Notice>}
    {!state.active && !last && !status && <Hint>{t('confirm.idle.hint')}</Hint>}
  </Card>
}
