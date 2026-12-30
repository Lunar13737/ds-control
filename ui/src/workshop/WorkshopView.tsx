// CFG-REMIND · Workshop: the top-level page for making things the configuration uses (first: a reminder's voice). The
// tools come from `registry.ts`; this is only the shell — the tools as small pages, the intent banner, the cue for each action.
import { useEffect, useRef, useState } from 'react'
import { ArrowLeft } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { WorkshopEvent } from '../contracts/workshop'
import { Button, Hint, Inline, Moment, Notice, Sections, noSlab, useSection, useSlab } from '../blocks'
import { useXbox } from '../core/controllerFamily'
import { useBridge, workshop } from './bridge'
import type { WorkshopRequest } from './navigation'
import { workshopTools, type WorkshopContext, type WorkshopResult, type WorkshopTool } from './registry'
import './workshop.css'
import { reminderGone } from '../reminders/bindVoice'
import { t } from '../i18n'

export interface WorkshopViewProps {
  model: DSControlModel
  /** Set when another page opened Workshop for something. */
  request?: WorkshopRequest | null
  /** Back to where the request came from (with the result, when there is one). */
  onClose?: (result?: WorkshopResult) => void | Promise<void>
  /** Tests: the tools to show instead of the registry's. */
  tools?: WorkshopTool[]
  /** TB-01: the names of the tools with unsaved work, in the bar's order (empty: nothing unsaved). */
  onDirty?: (tools: string[]) => void
  /** ST-10: every tool's own state, in the bar's order (whether it is unsaved, under which name, whether it is shown). */
  onStatus?: (status: WorkshopToolStatus[]) => void
}

/** ST-10: what one tool reports. A tool's state is its own: one tool's unsaved work never shows on another. */
export interface WorkshopToolStatus { id: string; label: string; dirty: boolean; said: string | null; shown: boolean; requested: boolean }

/** ST-10: the tools' states from what they reported (`changed`), in the bar's order. */
export function toolStatus(tools: readonly WorkshopTool[], dirty: ReadonlyMap<string, string>, shown: string | undefined, request: { tool: string } | null): WorkshopToolStatus[] {
  return tools.map(tool => ({ id: tool.id, label: tool.label, dirty: dirty.has(tool.id), said: dirty.get(tool.id) ?? null,
    shown: tool.label === shown, requested: request?.tool === tool.id }))
}

export function WorkshopView({ model, request = null, onClose, tools: all = workshopTools, onDirty, onStatus }: WorkshopViewProps) {
  const client = useBridge()
  const xbox = useXbox()
  const [dirty, setDirty] = useState<ReadonlyMap<string, string>>(new Map())
  // Switching families while editing keeps an unsaved tool mounted, hidden
  // from navigation. Its normal discard check still applies when leaving.
  const available = (tool: WorkshopTool) => !xbox || !tool.dualSenseOnly
  const tools = all.filter(tool => available(tool) || dirty.has(tool.id))
  const labels = tools.filter(available).map(item => item.label)
  const title = (tool: WorkshopTool) => tool.id === 'haptic' ? t('workshop.tool.haptic.name') : tool.label
  // The tools are the page's small pages (the shared `Sections` bar: L2 / R2, [ ], or a click), like Settings and Keys.
  // Every tool stays mounted while hidden, so changing tools keeps unsaved work; only leaving Workshop asks first.
  const [section, setSection] = useSection(t('workshop.tools.label'), labels)
  // ST-12: every tool stands on the edit canvas, so there is no slab unless a tool puts one (主题: null, it draws its own).
  const shown = tools.find(item => item.label === section)
  useSlab(tools.length ? (shown && 'slab' in shown ? shown.slab ?? null : noSlab) : null)
  const requested = tools.find(item => available(item) && item.id === request?.tool)?.label
  useEffect(() => { if (requested) setSection(requested) }, [request, requested]) // eslint-disable-line react-hooks/exhaustive-deps
  const emit = (event: WorkshopEvent) => { if (client.isActive) void workshop(client, 'workshopEvent', { name: `workshop-${event}` }).catch(() => undefined) }
  // TB-01: which tools are unsaved, each under the name the question says (the tool's own, or one it gives).
  // One stable `changed` per tool: tools call it from effects, so a fresh function each render would loop.
  const reporters = useRef(new Map<string, WorkshopContext['changed']>())
  const changedFor = (tool: WorkshopTool) => {
    let report = reporters.current.get(tool.id)
    if (!report) {
      report = (value, name) => setDirty(current => {
        const said = value ? name ?? tool.label : undefined
        if (current.get(tool.id) === said) return current
        const next = new Map(current); if (said === undefined) next.delete(tool.id); else next.set(tool.id, said)
        return next
      })
      reporters.current.set(tool.id, report)
    }
    return report
  }
  // As text, so the effect runs only when the list itself changes.
  const unsaved = JSON.stringify(tools.flatMap(tool => dirty.has(tool.id) ? [dirty.get(tool.id)!] : []))
  useEffect(() => { onDirty?.(JSON.parse(unsaved) as string[]) }, [unsaved, onDirty])
  const status = JSON.stringify(toolStatus(tools, dirty, section, request))
  useEffect(() => { onStatus?.(JSON.parse(status) as WorkshopToolStatus[]) }, [status, onStatus])
  // ST-11: the reminder that asked was deleted meanwhile — said where its purpose stood, with the refusal cue, once.
  const gone = reminderGone(model, request?.reminderID)
  const wasGone = useRef(gone)
  useEffect(() => { if (gone && !wasGone.current) emit('save-failed'); wasGone.current = gone }, [gone]) // eslint-disable-line react-hooks/exhaustive-deps
  const choose = (label: string) => { if (label !== section) { setSection(label); emit('tool') } }
  const context = (tool: WorkshopTool): WorkshopContext => ({
    model, client, emit, changed: changedFor(tool),
    intent: request && tool.id === request.tool ? request : null,
    done: async result => { await request?.onDone?.(result); await onClose?.(result) },
    cancel: () => onClose?.(),
  })
  // TASTE-521: an empty page is the whole moment.
  if (labels.length === 0) return <Moment inline label={t('workshop.empty.title')} title={t('workshop.empty.title')} sentence={t('workshop.empty.status')} />
  // A tool lays itself out: the edit canvas (`SlabPanel canvas`, ST-10, ST-12) or its own page (主题); the shell only adds the bar and, when another page sent us here, the way back.
  return <div aria-label={t('app.tab.workshop.name')}>
    {/* ST-10: what the request is for is said only on the tool it is for (a voice's purpose never shows over 主题). */}
    {request && <Inline spread>
      {shown?.id === request.tool ? <Notice tone={gone ? 'error' : undefined}>{gone ? t('reminders.voice.gone.error') : request.purpose ?? t('workshop.return.hint')}</Notice> : <span />}
      <Button icon={<ArrowLeft size={14} aria-hidden="true" />} onClick={() => onClose?.()}>{t('workshop.back.action')}</Button>
    </Inline>}
    <Sections label={t('workshop.tools.label')} sections={tools.map(tool => ({ id: tool.label, name: title(tool), hidden: !available(tool) }))} value={section} onChange={choose}
      end={xbox && shown?.id === 'haptic' ? <Hint>{t('xbox.workshop.haptic.hint')}</Hint> : undefined}
      panels={Object.fromEntries(tools.map(tool => [tool.label, <section key={tool.id} aria-label={title(tool)}>{tool.render(context(tool))}</section>]))} />
  </div>
}
