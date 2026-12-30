// CFG-HAPTIC · 手柄 tab: which voice-coil cue each event plays (design 2.5). One row per event, grouped as design 4.4:
// the cue (built-in or yours), on / off (desktop on / off always sound), its strength, a try, and 「在 Workshop 里编辑」
// that comes back with the new cue bound to the event. Writes `haptics.events`; every action has its own cue.
import { useRef, useState } from 'react'
import { Play, Wand2 } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { EventSetting } from '../contracts/haptics'
import { IconButton, Notice, Row, Rows, Select, Slider, Switch } from '../blocks'
import { t } from '../i18n'
import { More } from '../pad/More'
import { useBridge } from '../workshop/bridge'
import { useOpenWorkshop } from '../workshop/navigation'
import { haptic, hapticEvent } from './bridge'
import { useCatalog, useHapticsConfig } from './HapticStudio'
import { cueName, eventGroups, eventName, groupOf } from './model'
import './haptics.css'

const failure = (value: unknown) => value instanceof Error ? value.message : String(value)

export function EventTable({ model }: { model: DSControlModel }) {
  const client = useBridge(), openWorkshop = useOpenWorkshop()
  const [catalog, catalogError] = useCatalog(client)
  const { cues, materials, events, voicing } = useHapticsConfig(model)
  const [problem, setProblem] = useState<string | null>(null)
  const [previewProblem, setPreviewProblem] = useState<string | null>(null)
  const preview = useRef(0)
  if (catalogError) return <Notice tone="error">{t('haptics.events.load.error', { reason: catalogError })}</Notice>
  if (!catalog) return null

  const write = async (event: string, setting: EventSetting) => {
    const clean: EventSetting = { ...setting }
    const fallback = catalog.events.find(e => e.name === event)?.cue
    if (clean.cue === fallback) delete clean.cue
    if (clean.enabled !== false) delete clean.enabled
    if (clean.gain === undefined || clean.gain === 1) delete clean.gain
    const next = { ...events }
    if (Object.keys(clean).length) next[event] = clean; else delete next[event]
    try {
      if (!await model.applyParameter('haptics.events', next)) throw new Error(model.error?.message ?? t('settings.rejected.error'))
      setProblem(null); hapticEvent(client, 'bind')
    } catch (value) { setProblem(failure(value)) }
  }
  const tryEvent = (cue: string, gain: number) => {
    const current = ++preview.current
    const report = (message: string | null) => { if (preview.current === current) setPreviewProblem(message) }
    void haptic(client, 'hapticPreview', { name: cue, cues, materials, voicing, gain })
      .then(result => report(result.played ? null : t('haptics.studio.silent.error')), value => report(failure(value)))
  }
  const edit = (event: string, cue: string) => openWorkshop?.({
    tool: 'haptic', open: cue, name: cues[cue] ? cue : `${event}-mine`, purpose: t('haptics.events.workshop.hint', { name: eventName(event) }),
    onDone: result => write(event, { ...events[event], cue: result.path }),
  })
  const builtIn = catalog.cues.map(cue => cue.name)
  const mine = Object.keys(cues).sort()
  const grouped = [...eventGroups.map(group => group.id), 'other'].map(id => [id, catalog.events.filter(e => groupOf(e.name) === id)] as const)
    .filter(([, list]) => list.length)

  return <div className="haptic-events" aria-label={t('haptics.events.title')}>
    {problem && <Notice tone="error">{problem}</Notice>}
    {previewProblem && <Notice tone="error">{previewProblem}</Notice>}
    {grouped.map(([id, list]) => <More key={id} label={t('haptics.events.group.label', { name: t.of('haptics.group', `${id}.name`), count: list.length })}>
      <Rows>{list.map(entry => {
        const setting = events[entry.name] ?? {}, called = eventName(entry.name)
        const cue = setting.cue ?? entry.cue
        const enabled = entry.alwaysOn || setting.enabled !== false
        const gain = setting.gain ?? 1
        return <Row wide key={entry.name} title={<span title={entry.name} data-off={!enabled || undefined}>{called}</span>}>
          <Select label={t('haptics.events.cue.label', { name: called })} value={cue} onValueChange={next => void write(entry.name, { ...setting, cue: next })}>
            {mine.map(name => <option key={`mine:${name}`} value={name}>{t('haptics.events.mine.name', { name: cues[name].label ?? name })}</option>)}
            {builtIn.map(name => <option key={name} value={name}>{name === entry.cue ? t('haptics.events.default.name', { name: cueName(name) }) : cueName(name)}</option>)}
          </Select>
          <Switch label={t('haptics.events.switch.label', { name: called })} checked={enabled} disabled={entry.alwaysOn} onChange={on => void write(entry.name, { ...setting, enabled: on })} />
          <IconButton label={t('haptics.events.try.label', { name: called })} icon={<Play size={14} aria-hidden="true" />} onClick={() => tryEvent(cue, gain)} />
          {openWorkshop && <IconButton label={t('haptics.events.edit.label', { name: called })} icon={<Wand2 size={14} aria-hidden="true" />}
            onClick={() => { hapticEvent(client, 'copy'); edit(entry.name, cue) }} />}
          <Slider label={t('haptics.events.gain.label', { name: called })} min={catalog.limits.eventGain[0]} max={catalog.limits.eventGain[1]} step={0.05} value={gain} disabled={!enabled}
            format={value => value.toFixed(2)} onCommit={next => void write(entry.name, { ...setting, gain: next })} />
        </Row>
      })}</Rows>
    </More>)}
  </div>
}
