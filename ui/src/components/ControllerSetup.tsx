import { useMemo, useRef, useState } from 'react'
import { ChevronDown } from 'lucide-react'
import { Button, Drawer, Hint, Inline, Moment, Notice, OpenRow, Rows, Segmented } from '../blocks'
import { xboxControl } from '../bridge'
import { gestureSentence } from '../core/combos'
import { acceptsFamily, useControllerPreference, useXbox, useXboxPaused, type ControllerPreference } from '../core/controllerFamily'
import { same } from '../core/profiles'
import type { WheelSlot } from '../core/wheel'
import type { DSControlModel } from '../hooks/useDSControl'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import { revertXboxExpansion, xboxExpansion, type XboxExpansionItem } from '../setup/xboxExpansion'
import { slotNames } from '../wheel/wheels'
import { actionLabel } from './input-icons'

declare global { interface Window { __dsXboxPlan?: XboxExpansionItem[] } }

const choices = ['auto', 'xbox', 'dualsense'] as const
type Plan = 'basic' | 'plus'
const label = (mode: ControllerPreference) => mode === 'auto' ? t('controller.mode.auto.name')
  : mode === 'xbox' ? t('xbox.name.xbox') : t('xbox.name.dualsense')

/** The label changes only when the host has accepted a global revision. */
export function XboxPlanButton({ model }: { model: DSControlModel }) {
  const cue = usePadCue(), config = model.envelope?.config, items = window.__dsXboxPlan
  const active = useMemo(() => config && items?.some(item => !same(config, revertXboxExpansion(config, [item]))),
    [config, items])
  return <Button aria-haspopup="dialog" disabled={model.busy} title={t('controller.plan.label')}
    onClick={() => model.leaveKeys(() => { cue('open'); model.setControllerSetup(true) })}>
    {t(active ? 'controller.plan.plus.name' : 'controller.plan.basic.name')}<ChevronDown size={14} aria-hidden="true" />
  </Button>
}

/** One entry stays available even while the requested family is offline.
 * The selector never assigns the identity of one device to another. */
export function ControllerSetup({ model, onClose }: { model: DSControlModel; onClose: () => void }) {
  const mode = useControllerPreference(), xbox = useXbox(), paused = useXboxPaused()
  const { snapshot, busy } = model
  const incompatible = !!snapshot?.memo?.recording || !!snapshot?.recording?.active ||
    snapshot?.connection.state === 'handedBack'
  const cue = usePadCue()
  const connected = snapshot?.connection.state === 'connected' && acceptsFamily(snapshot.controller, mode)
  const stopped = xbox && paused && connected
  const status = stopped ? t('controller.mode.blocked.status') : incompatible ? t('controller.mode.locked.status')
    : mode === 'auto' ? t(connected ? 'controller.mode.auto.status' : 'controller.plan.offline.status')
      : connected ? t('controller.mode.manual.status') : t('controller.mode.wait.status')
  return <Drawer title={t('controller.setup.title')} onClose={onClose}>
    <Segmented label={t('controller.mode.label')} value={mode} disabled={busy || incompatible || stopped}
      options={choices.map(value => ({ value, label: label(value) }))}
      onChange={value => {
        if (mode === value) return
        cue('activate')
        xboxControl(`family:${value}`)
      }} />
    <Hint tone={stopped || incompatible || (!connected && mode !== 'auto') ? 'warning' : undefined}>{status}</Hint>
    {stopped && connected && <Button onClick={() => { cue('activate'); xboxControl('resume') }}>{t('app.xbox.resume.action')}</Button>}
    {xbox && <PlanEditor model={model} />}
    <Inline spread>
      {xbox && <Button kind="quiet" disabled={!connected || busy || incompatible || stopped}
        title={t('xbox.alternate.open.hint')} onClick={() => {
          cue('open'); onClose(); xboxControl('open')
        }}>{t('xbox.alternate.action')}</Button>}
      <Button onClick={() => { cue('close'); onClose() }}>{t('action.close.action')}</Button>
    </Inline>
    {xbox && <Hint>{t('xbox.alternate.open.hint')}</Hint>}
  </Drawer>
}

function PlanEditor({ model }: { model: DSControlModel }) {
  const { envelope, busy, stale, dirty } = model
  const cue = usePadCue()
  const [selected, select] = useState<Plan | null>(null)
  const [error, setError] = useState('')
  const saving = useRef(false)
  const [receipt, setReceipt] = useState(() => window.__dsXboxPlan ?? [])
  // Compare each individual addition with the current global revision. A
  // renamed or rebound item becomes the user's own and is never removed.
  const plan = useMemo(() => {
    if (!envelope) return null
    const active = receipt.filter(item => !same(envelope.config, revertXboxExpansion(envelope.config, [item])))
    const base = revertXboxExpansion(envelope.config, active)
    const plus = active.length ? { config: envelope.config, items: active } : xboxExpansion(envelope)
    return { base, plus, expanded: active.length > 0 }
  }, [envelope, receipt])
  if (!envelope || !plan || stale) return <Notice>{t(stale ? 'xbox.quick.stale.status' : 'topbar.loading.status')}</Notice>
  const current = plan.expanded ? 'plus' : 'basic'
  const preview = selected ?? current
  const items = plan.plus.items
  const changing = current !== preview
  const canApply = changing && items.length > 0 && !busy && !dirty
  const apply = async () => {
    if (!canApply || saving.current) return
    saving.current = true
    setError('')
    try {
      const failure = await model.applyControllerPlan(envelope.config, preview === 'plus' ? plan.plus.config : plan.base, () => {
        const next = preview === 'plus' ? items : []
        window.__dsXboxPlan = next
        xboxControl(`plan:${JSON.stringify(next)}`)
        setReceipt(next)
        select(null)
      })
      setError(failure ?? '')
      cue(failure ? 'deny' : 'activate')
    } finally { saving.current = false }
  }
  const activeName = plan.expanded ? t('controller.plan.plus.name') : t('controller.plan.basic.name')
  return <>
    <Inline spread>
      <Segmented label={t('controller.plan.label')} value={preview} disabled={busy} options={[
        { value: 'basic', label: t('controller.plan.basic.name') }, { value: 'plus', label: t('controller.plan.plus.name') },
      ]} onChange={value => { cue('activate'); select(value); setError('') }} />
      <Hint>{t('controller.plan.active.status', { name: activeName })}</Hint>
    </Inline>
    {dirty && <Notice>{t('controller.plan.dirty.status')}</Notice>}
    {error && <Notice>{error}</Notice>}
    {preview === 'basic' && !changing ? <Hint>{t('controller.plan.base.text')}</Hint>
      : !items.length ? <Moment compact label={t('controller.plan.label')} title={t('controller.plan.empty.status')}
          sentence={t('controller.plan.scope.text')} />
      : <>
        <Hint>{t(preview === 'basic' ? 'controller.plan.restore.text' : 'controller.plan.scope.text')}</Hint>
        <Inline spread>
          <Hint>{t(!changing ? 'controller.plan.added.label' : preview === 'basic' ? 'controller.plan.remove.label' : 'controller.plan.preview.label')}</Hint>
          {changing && <Button disabled={!canApply} onClick={() => void apply()}>
            {t(preview === 'plus' ? 'controller.plan.apply.action' : 'controller.plan.restore.action')}
          </Button>}
        </Inline>
        <Rows>{items.map(item => <OpenRow key={item.kind + item.input}
          title={item.kind === 'key' ? t('controller.plan.key.label', { key: gestureSentence(item.input) }) :
            t('controller.plan.wheel.label', { slot: slotNames[item.input as WheelSlot] })}
          value={actionLabel(item.action, envelope.catalog)} />)}</Rows>
        {preview === 'plus' && items.some(item => item.kind === 'wheel') && <Hint>{t('controller.plan.wheel.text')}</Hint>}
      </>}
  </>
}
