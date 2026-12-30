import { useXbox } from './core/controllerFamily'
import { useEffect, useRef, useState } from 'react'
import { Slab, SlabProvider, noSlab, useSlab, type SlabPlace } from './blocks'
import { useMeasuredLayout, WindowLayoutContext } from './shell/useWindowLayout'
import { windowLayout } from './shell/windowLayout'
import './shell/shell.css'
import { measureFlip } from './theme'
import { openSettingsEvent, settingsBar } from './settings/registry'
import { rememberSection, rememberedSection } from './components/Sections'
import type { BridgeClient } from './bridge'
import { useDSControl, type DSControlModel } from './hooks/useDSControl'
import { KeysPage } from './components/MappingsView'
import { TabBar } from './blocks/TabBar'
import { lockLanguage, restartInLanguage, startPlace, t } from './i18n'
import { RemindersView, SettingsView } from './components/SettingsView'
import { TopBar } from './components/TopBar'
import { NoticeCenter } from './notices/NoticeCenter'
import { useNotices } from './notices/useNotices'
import { ConfirmDialog } from './components/ConfirmDialog'
import { MemoDialog } from './components/MemoDialog'
import { MemosView, returnToMemoSettings } from './components/MemosView'
import { WheelView } from './wheel/WheelView'
import { PadProvider, useFooterDraft, useFooterSaid } from './pad/PadLayer'
import { BridgeProvider } from './workshop/bridge'
import { WorkshopNavigation, type WorkshopRequest } from './workshop/navigation'
import { WorkshopView, type WorkshopToolStatus } from './workshop/WorkshopView'
import { unsavedQuestion } from './workshop/unsaved'
import { LabView } from './lab/LabView'
import type { WorkshopResult } from './workshop/registry'
import { bindVoice, reminderItems } from './reminders/bindVoice'
import { generalReminders, returnToReminder, type ReturnTo } from './components/RemindersPanel'

/**
 * TASTE-401：七个页签，按使用频率（design.md §3.5）。宏并进了键位的小分页；提醒从设置里搬出来成了一页；
 * 通知不是页签，从右上角进；诊断和关于在设置 › 通用 › 维护（UI-0.6.1）。
 */
const tabs = ['keys', 'wheel', 'memo', 'reminders', 'workshop', 'lab', 'settings'] as const
type Page = typeof tabs[number] | 'diagnostics'
/** 这几页先改草稿、按「应用」才生效（1.2），△ 在这几页按「应用」（4.2）。 */
const draftPages = new Set<Page>(['keys', 'wheel'])
/**
 * Where each page wants the slab until it says so itself (a page's own `useSlab` mounts later and wins). TASTE-404: by
 * design.md §3.11 for the page area's size and the theme's lean, so dragging the window moves the slab with it.
 */
const pageSlabs: Partial<Record<Page, SlabPlace>> = {
  settings: (frame, lean) => windowLayout(frame.width, frame.height, lean).settings.slab,
  // ST-16E E-10: 通知中心 has no slab: parked, it still showed a 20px blue sliver at the right edge.
  diagnostics: noSlab,
}
function PageSlab({ page }: { page: Page }) { useSlab(pageSlabs[page] ?? null); return null }
/** Which way the new page slides in: from the right when it is further along the tabs. */
const order = (page: Page) => page === 'diagnostics' ? tabs.length : tabs.indexOf(page)

/** Where the page starts: where it was when it started again for another language, else the home page. */
const started = startPlace()
const startPage: Page = started && (tabs as readonly string[]).includes(started.page) ? started.page as Page : 'keys'
if (started?.section && startPage === 'settings') rememberSection(settingsBar, started.section)

export function App({ client }: { client?: BridgeClient }) {
  const model = useDSControl(client)
  const xbox = useXbox()
  // TASTE-703: the language lock (设置 › 通用 › 语言), as the App holds it: another language starts the page again,
  // once for each lock (`restartInLanguage`; the App's window tells the new page the lock).
  // REFIT (语言原地换): the page starts again where it was — the same page, small page and row (`startPlace`).
  const lock = model.envelope?.config.appearance?.language
  useEffect(() => {
    const locked = typeof lock === 'string' ? lock : undefined
    if (!model.envelope || !lockLanguage(locked)) return
    const row = document.activeElement?.closest<HTMLElement>('[data-setting]')?.dataset.setting ?? ''
    const section = shown.current === 'settings' ? rememberedSection(settingsBar) ?? '' : ''
    restartInLanguage(locked, undefined, [shown.current, section, row].join('/'))
  }, [lock, !!model.envelope]) // eslint-disable-line react-hooks/exhaustive-deps
  const [page, setPageNow] = useState<Page>(startPage)
  const [direction, setDirection] = useState<1 | -1>(1)
  const shown = useRef<Page>(startPage)
  // …and on the row it was on, once that row is there (the configuration arrives after the page).
  useEffect(() => {
    const setting = started?.setting
    if (!setting) return
    let tries = 0
    const timer = window.setInterval(() => {
      const row = [...document.querySelectorAll<HTMLElement>('[data-setting]')].find(element => element.dataset.setting === setting && element.offsetParent !== null)
      if (row) (row.matches('[tabindex]') ? row : row.querySelector<HTMLElement>('button, [tabindex="0"], input, select') ?? row).focus({ preventScroll: false })
      if (row || ++tries > 40) window.clearInterval(timer)
    }, 100)
    return () => window.clearInterval(timer)
  }, [])
  // A page turn: the tab plate, the content and the slab move together; the flip is timed for the budget (TASTE-106).
  const setPage = (next: Page) => {
    if (next === shown.current) return
    const turn = () => {
      setDirection(order(next) < order(shown.current) ? -1 : 1); shown.current = next; setPageNow(next)
      void measureFlip(300)
    }
    if (shown.current === 'keys') currentModel.current.leaveKeys(turn)
    else turn()
  }
  const [workshopRequest, setWorkshopRequest] = useState<WorkshopRequest | null>(null)
  // TB-01: which Workshop tools have unsaved work (their names, for the question).
  // ST-11: read when the question is due (a save takes a while), so a ref; `but`: the tool whose work was just saved.
  const workshopStatus = useRef<WorkshopToolStatus[]>([])
  const [keepWorkshopStatus] = useState(() => (status: WorkshopToolStatus[]) => { workshopStatus.current = status })
  const leaveWorkshop = async (but?: string) => {
    const unsaved = workshopStatus.current.flatMap(tool => tool.dirty && tool.id !== but ? [tool.said ?? tool.label] : [])
    return !unsaved.length || await currentModel.current.confirmDiscard(unsavedQuestion(unsaved))
  }
  /** What coming back from Workshop says on the footer. */
  const [workshopSaid, setWorkshopSaid] = useState<string | null>(null)
  const currentModel = useRef(model); currentModel.current = model
  const currentRequest = useRef(workshopRequest); currentRequest.current = workshopRequest
  const openWorkshop = (request: WorkshopRequest) => { setWorkshopSaid(null); setWorkshopRequest(request); setPage('workshop') }
  const closeWorkshop = async (result?: WorkshopResult) => {
    const request = workshopRequest
    const back = (id?: string, to?: ReturnTo) => {
      if (id) returnToReminder(id, to)
      setWorkshopRequest(null); setPage(id ? 'reminders' : 'settings')
    }
    if (!result) {
      if (await leaveWorkshop()) back(request?.reminderID, request?.open ? { edit: request.open } : 'new')
      return
    }
    // ST-11: the result is written first (it is saved, and it is what was asked for); a failure throws to the tool, which stays.
    const id = request?.reminderID && (result.reminderID ?? request.reminderID)
    if (id) await bindVoice(currentModel.current, id, result.path)
    const name = reminderItems(currentModel.current).find(item => item.id === id)?.name
    setWorkshopSaid(result.warning ? t('workshop.voice.saved.status', { warning: result.warning }) : name ? t('reminders.voice.bound.status', { name }) : null)
    // Turned to another page (or came back for something else) while it was saving: nobody is pulled away from there.
    if (shown.current !== 'workshop' || currentRequest.current !== request) return
    // Then the other tools' unsaved work, which going back would drop: asked, like every way out of Workshop. Not awaited —
    // the tool's own save is done (its cue, its state) whatever the answer. Kept: Workshop stays, the request is finished.
    void leaveWorkshop(request?.tool).then(leave => { if (leave) back(id, { voice: result.path }); else setWorkshopRequest(null) })
  }
  // Another page sends the user to a 设置 group (技能轮 → 系统手势).
  useEffect(() => {
    const open = (event: Event) => {
      const group = (event as CustomEvent<string>).detail
      if (group === 'wheel') { setPage('wheel'); return }
      if (group === 'reminders') { setPage('reminders'); return }
      if (group === 'reminders.general') { returnToReminder(generalReminders); setPage('reminders'); return }
      if (group === 'memo') { returnToMemoSettings(); setPage('memo'); return }
      rememberSection(settingsBar, group); setPage('settings')
    }
    window.addEventListener(openSettingsEvent, open); return () => window.removeEventListener(openSettingsEvent, open)
  }, [])
  const [memoDirty, setMemoDirty] = useState(false)
  // REFIT: no first-run guide over the window. A new Mac opens on the home page like any other day; what is still to
  // do (connect, allow) is in the notice centre. Native opens the window on the first launch until told it was seen.
  const unseen = !!model.snapshot && model.snapshot.firstRunSeen === false, seeFirstRun = model.seeFirstRun
  useEffect(() => { if (unseen) void seeFirstRun() }, [unseen, seeFirstRun])
  const notices = useNotices(model)
  // BELL-EXIT: the bell is a switch — pressed again (or ○ on the controller) it closes the notice centre, back to the page it was opened from.
  const beforeNotices = useRef<Page>(startPage)
  const toggleNotices = () => {
    if (page === 'diagnostics') { void choosePage(beforeNotices.current); return }
    beforeNotices.current = page; void choosePage('diagnostics')
  }
  const appBox = useRef<HTMLDivElement>(null), stageBox = useRef<HTMLDivElement>(null)
  const layout = useMeasuredLayout(appBox, stageBox)
  // Design VOICE §9: leaving the notes tab with unsaved changes asks first, like the configuration does.
  const choosePage = async (next: Page) => {
    if (page === 'workshop' && next !== page && !await leaveWorkshop()) return
    if (page === 'memo' && next !== page && memoDirty && !await model.confirmDiscard(t('memo.unsaved.question'))) return
    if (page === 'memo' && next !== page) setMemoDirty(false)
    if (next !== 'workshop') { setWorkshopRequest(null); setWorkshopSaid(null) }
    setPage(next)
  }
  // PADUI：整个界面包在手柄交互层里（焦点引擎、焦点框、底部按键提示条）。
  return <BridgeProvider client={client}><WorkshopNavigation.Provider value={openWorkshop}><PadProvider client={client}><WindowLayoutContext.Provider value={layout}><div ref={appBox} className="ds-app ds-shell" data-xbox={xbox || undefined}>
    <ConfirmDialog question={model.question} />
    <MemoDialog model={model} />
    {/* REFIT §1: one header row — the page tabs in the middle, the controller's state at the right end. */}
    <TopBar model={model} count={notices.count} onNotices={toggleNotices} noticesOpen={page === 'diagnostics'}
      tabs={<TabBar level="page" label={t('app.tabs.label')} tabs={tabs.map(id => ({ id, name: t.of('app.tab', `${id}.name`) }))} value={page} onChange={next => void choosePage(next)} />} />
    <DraftOnFooter model={model} primary={draftPages.has(page)} />
    <SlabProvider><main>
      {/* REFIT §1: what just happened is said on the footer's left end, not in a line that pushes the page down. */}
      <SaidOnFooter text={model.notice} />
      <SaidOnFooter text={workshopSaid} />
      <div ref={stageBox} className="ds-stage">
      <div className="ds-stage-slab" aria-hidden="true"><Slab /></div>
      <PageSlab page={page} />
      <div key={page} className="pad-page" data-pad-page={page} data-enter={direction < 0 ? 'back' : 'on'}>
        {page === 'keys' && <KeysPage model={model} />}
        {page === 'reminders' && <RemindersView model={model} />}
        {page === 'wheel' && <WheelView model={model} />}
        {page === 'memo' && <MemosView model={model} onDirty={setMemoDirty} />}
        {page === 'workshop' && <WorkshopView model={model} request={workshopRequest} onClose={closeWorkshop} onStatus={keepWorkshopStatus} />}
        {page === 'lab' && <LabView />}
        {page === 'settings' && <SettingsView model={model} />}
        {page === 'diagnostics' && <NoticeCenter items={notices.items} model={model} />}
      </div>
      </div>
    </main></SlabProvider>
  </div></WindowLayoutContext.Provider></PadProvider></WorkshopNavigation.Provider></BridgeProvider>
}

/** The last operation's result (「已存随手记…」): on the footer's left end, for a while. */
function SaidOnFooter({ text }: { text?: string | null }) { useFooterSaid(text || null); return null }

/** TASTE-207: unapplied changes show on the footer's left end, 「应用 N 处修改」; on the draft pages △ applies them. */
function DraftOnFooter({ model, primary }: { model: DSControlModel; primary: boolean }) {
  useFooterDraft(model.draft ? { count: model.changes, busy: model.busy, primary, onApply: () => void model.apply() } : null)
  return null
}
