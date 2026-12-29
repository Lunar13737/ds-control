// UNIFY (maintainer 2026-11-25): install the browser extension from inside the app, guided.
// Chrome does not let a program install an unpacked extension, so 「安装到 Chrome」 opens Chrome's extensions page and
// shows the extension's folder in Finder (AppBridge+WebExtension.swift); this card then says the two things left to
// do and notices when the extension has connected. Every step has its voice-coil cue.
import { useEffect, useRef, useState } from 'react'
import { Puzzle } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { Button, Card, Inline, Notice, Row, Rows, Steps, SwatchField } from '../blocks'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import { useBridge } from '../workshop/bridge'
import { useUndo } from '../pad/undo'
import { changeText, settingValue } from '../settings/SettingRows'

export interface WebExtensionStatus { connected: boolean; version: string | null; outdated?: boolean; browser: boolean; folder: string | null; openedBrowser?: boolean; shownFolder?: boolean }
/** How often the card asks whether the extension has connected, while it is guiding. */
export const pollMilliseconds = 2000

/** The selection's colour in the page when the configuration has none (the app's accent). */
export const defaultWebColor = '#4b6bfb'
const colorPath = 'appearance.web'

/** 选中框颜色（`appearance.web`）: the selection's colour in the page. Changes at once; the next web selection uses it. */
export function webColor(model: DSControlModel) {
  return String(settingValue(model.fullDraft ?? model.draft, colorPath) ?? settingValue(model.envelope?.defaults, colorPath) ?? defaultWebColor)
}

/** TASTE-508: the colour's own option row (设置 › 光标与按键 has it in the list; the card has it under the status). */
export function WebColorRow({ model, hint }: { model: DSControlModel; hint?: boolean }) {
  const offer = useUndo()
  const color = webColor(model)
  const setColor = (next: string) => {
    if (next === color) return
    void model.applyParameter(colorPath, next)
    offer(changeText(t('extension.color.label'), color, next), () => void model.applyParameter(colorPath, color))
  }
  return <Row title={t('extension.color.label')} hint={hint ? t('extension.color.hint') : undefined} setting={colorPath} error={model.field(colorPath)}>
    <SwatchField label={t('extension.color.label')} value={color} onCommit={setColor} />
  </Row>
}

/** `bare` (TASTE-508, one layer in on 设置 › 光标与按键): no card, no title or sentence (the layer and the context panel
 *  have them), no colour row (the page lists it). */
export function WebExtensionCard({ model, bare }: { model?: DSControlModel; bare?: boolean }) {
  const client = useBridge(), cue = usePadCue()
  const [status, setStatus] = useState<WebExtensionStatus | null>(null)
  const [guiding, setGuiding] = useState(false)
  const [problem, setProblem] = useState<string | null>(null)
  /** What is being guided: the extension loaded again after an update, not installed. */
  const [renewing, setRenewing] = useState(false)
  const wasReady = useRef(false)
  const ask = (action: 'status' | 'install' | 'update') => client.request<WebExtensionStatus>('webExtension', { action })

  useEffect(() => {
    if (client.isActive) void ask('status').then(setStatus).catch(() => undefined)
  }, [client]) // eslint-disable-line react-hooks/exhaustive-deps
  const ready = !!status?.connected && !status.outdated
  // While guiding, keep asking until the extension says hello, the new one after an update.
  useEffect(() => {
    if (!guiding || ready) return
    const timer = setInterval(() => { void ask('status').then(setStatus).catch(() => undefined) }, pollMilliseconds)
    return () => clearInterval(timer)
  }, [guiding, ready]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (ready && !wasReady.current && guiding) cue('activate')
    wasReady.current = ready
  }, [ready, guiding, cue])

  const update = !!status?.outdated
  const install = async () => {
    setProblem(null)
    try {
      const answer = await ask(update ? 'update' : 'install')
      setStatus(answer)
      if (!answer.openedBrowser) { setProblem(t('extension.noBrowser.error')); cue('deny'); return }
      if (!update && !answer.shownFolder) { setProblem(t('extension.noFolder.error')); cue('deny'); return }
      setGuiding(true); setRenewing(update); cue('open')
    } catch (error) { setProblem(error instanceof Error ? error.message : String(error)); cue('deny') }
  }
  if (!status) return null
  const button = <Button kind={ready ? 'secondary' : 'primary'} size="default" icon={<Puzzle size={14} aria-hidden="true" />} onClick={() => void install()}>
    {t(update ? 'extension.reload.action' : guiding || status.connected ? 'extension.again.action' : 'extension.install.action')}</Button>
  const body = <>
    <Rows><Row title={t('extension.status.label')}>
      <span role="status">{update ? t('extension.outdated.status', { version: status.version }) : status.connected ? t('extension.connected.status', { version: status.version }) : t('extension.disconnected.status')}</span>
    </Row>
    {model && !bare && <WebColorRow model={model} hint />}</Rows>
    {(update || guiding && renewing && !ready) && <Notice>{t('extension.reload.status')}</Notice>}
    {guiding && !ready && !renewing && <>
      <Steps title={t('extension.steps.title')} items={[t('extension.step.developer.status'), t('extension.step.drag.status')]} />
      <Notice>{t('extension.waiting.status')}</Notice>
    </>}
    {guiding && ready && <Notice>{t('extension.done.status')}</Notice>}
    {problem && <Notice tone="error">{problem}</Notice>}
  </>
  if (bare) return <>{body}<Inline>{button}</Inline></>
  return <Card title={t('extension.title')} help={{ title: t('extension.title'), paragraphs: [{ text: t('extension.hint') }] }} data-extension={status.connected ? 'connected' : 'disconnected'} foot={button}>
    {body}
  </Card>
}
