import { isXbox } from '../core/controllerFamily'
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { FolderOpen, Image as ImageIcon, ImagePlus } from 'lucide-react'
import { openSettings } from '../settings/registry'
import type { DSControlModel } from '../hooks/useDSControl'
import type { Catalog, Config } from '../contracts'
import { nativeBridge, type BridgeClient } from '../bridge'
import { slotLayout, slotPan, slotPosition, type WheelSlot } from '../core/wheel'
import {
  cancelKeyOf, confirmKeyGlyph, confirmKeys, defaultLook, lookBounds, mainWheel, timingBounds, titleMax, wheelEvents,
  type WheelCells, type WheelCommands, type WheelDroplet, type WheelEvent, type WheelLook, type WheelSpec, type WheelTiming,
} from '../contracts/wheel'
import { decodeOpenAction, encodeOpenAction, selectedAction, selectionFromAction, validOpenTarget, type BindingSelection } from '../bindings'
import { ActionPicker, makeSelection, selectionSummary } from '../components/ActionPicker'
import { InstalledAppPicker } from '../components/InstalledAppPicker'
import {
  AddButton, Button, Card, DeleteButton, Drawer, FigureSide, Hint, Inline, Notice, OpenRow, OptionGroup, Row, Rows, Sections, Segmented, SettingsColumn, Slider, SwatchField, TextField,
  palette, SelectHead, useSlab, type Choice, type SlabPlace,
} from '../blocks'
import { windowLayout } from '../shell/windowLayout'
import { useWindowLayout } from '../shell/useWindowLayout'
import { type DropletCell } from './Droplets'
import { WheelRing } from './Ring'
import { SymbolGrid } from './SymbolGrid'
import { SymbolGlyph, defaultSymbol, folderSymbol } from './symbol'
import {
  appCells, appsWithWheels, cellsWrites, deleteWrites, dropletAt, dropletProblem, effectiveCells, globalCells, levelAt,
  folderTrail, newWheelName, putDroplet, renameWrites, settingsWrites, shrinkProblem, slotLabel, slotNames, specOf, spokenPath, visiblePath, titleProblem, wheelNames, wheelTitle, type DropletPath,
} from './wheels'
import './wheel-view.css'
import { computerCells, computerPlaces, computersAction, computersSymbol, isComputers } from './computers'
import { currentLanguage, sourceLanguage, t } from '../i18n'

/**
 * REFIT: the slab comes in from the left and stops past the wheel (design.md §3.11 装备栏: its right edge is the wheel's
 * right end + 60), sized for the window: the wheel is on it and the rows of 「这一格」 and 「这个轮」 are on 底.
 */
export const wheelSlab: SlabPlace = (frame, lean) => windowLayout(frame.width, frame.height, lean).wheel.slab
/** The window layout counts from the page area's top left; the figure's box starts under the section bar, inside the page's inset. */
const barHeight = 56, pageInset = 16
/** What the page has open over it: one drawer at a time. */
type Open = 'cell' | 'spec' | 'scope'
/** Marks 「no valid target to open」 among the droplet's problems (the others are texts). */
const openMissing = 'open'
type Writes = [string, unknown][]

/** Plays one of the wheel's voice-coil events from the page (what each feels like on the controller). */
function useCue(client: BridgeClient) {
  return (name: WheelEvent, pan = 0) => {
    if (client.isActive) void client.request<WheelCommands['wheelEvent']['result']>('wheelEvent', { name, pan }).catch(() => undefined)
  }
}
/** What a droplet is, in two or three words: a folder, an app it opens, or an action. */
const kindOf = (held: WheelDroplet) => isComputers(held) ? t('wheel.kind.computers.name') : held.folder ? t('wheel.kind.folder.name') : held.action && decodeOpenAction(held.action) !== null ? t('wheel.kind.open.name') : t('wheel.kind.action.name')
/** Pictures of image droplets, as data URLs, fetched once per path. */
function useImages(client: BridgeClient, paths: string[]) {
  const [urls, setUrls] = useState<Record<string, string>>({})
  const asked = useRef(new Set<string>())
  const key = paths.join('\n')
  useEffect(() => {
    for (const path of paths) {
      if (asked.current.has(path) || !client.isActive) continue
      asked.current.add(path)
      void client.request<WheelCommands['wheelImage']['result']>('wheelImage', { path })
        .then(result => setUrls(previous => ({ ...previous, [path]: result.url }))).catch(() => undefined)
    }
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  return [urls, (path: string, url: string) => setUrls(previous => ({ ...previous, [path]: url }))] as const
}
const imagePaths = (cells: WheelCells): string[] => Object.values(cells).flatMap(cell => cell ? [...(cell.image ? [cell.image] : []), ...imagePaths(cell.folder ?? {})] : [])
const drawn = (cell: WheelDroplet, urls: Record<string, string>): DropletCell => ({ symbol: cell.image ? undefined : cell.symbol, name: cell.name, image: cell.image ? urls[cell.image] : undefined })

/**
 * TSK-WHEEL R7 / CFG-WHEEL: the 装备栏 tab, laid out as the approved mock (REFIT). The section bar is the wheels themselves
 * (the main one opens with L2 + R2, others by a gesture) with the droplets' scope at its end; the wheel stands on the slab,
 * each cell a stop; beside it two groups of rows, 「这一格」 (the cell the focus is on) and 「这个轮」. Every edit is one drawer
 * deep. Everything applies at once (规范 1.2).
 */
export function WheelView({ model, client = nativeBridge }: { model: DSControlModel; client?: BridgeClient }) {
  const [name, setName] = useState(mainWheel)
  const [app, setApp] = useState<string | null>(null)
  const [folders, setFolders] = useState<DropletPath>([])
  const [editing, setEditing] = useState<WheelSlot | null>(null)
  const [preview, setPreview] = useState<DropletCell | null>(null)
  const [open, setOpen] = useState<Open | null>(null)
  const [pickingApp, setPickingApp] = useState(false)
  const [message, setMessage] = useState<string | null>(null)
  const [renaming, setRenaming] = useState('')
  const cue = useCue(client)
  useSlab(wheelSlab)
  const measured = useWindowLayout()
  const draft = model.fullDraft
  const all = draft ? effectiveCells(draft, wheelNames(draft).includes(name) ? name : mainWheel, app) : {}
  const [urls, keepUrl] = useImages(client, imagePaths(all))
  if (!draft || !model.envelope) return null
  const names = wheelNames(draft), wheel = names.includes(name) ? name : mainWheel
  // HOP-WHEEL: inside a 「多机切换」 droplet are the computers of 设置 › 多机切换, where they stand there; nothing is changed here.
  const computers = model.snapshot?.handoff?.computers ?? []
  const inComputers = folders.length > 0 && isComputers(dropletAt(all, folders))
  const spec = inComputers ? { ...specOf(draft, wheel), slots: computerPlaces(computers.length) } : specOf(draft, wheel), places = slotLayout(spec.slots)
  const size = (measured ?? windowLayout(1180, 684, { l: 0, r: 0 }, spec.slots)).wheel
  const cellSize = windowLayout(measured?.W ?? 1180, measured?.P ?? 684, { l: 0, r: 0 }, spec.slots).wheel.slot
  const stageLeft = measured?.X0 ?? 0
  const level = inComputers ? {} : levelAt(all, folders), own = app ? appCells(draft, app, wheel) : null
  const folderCell = folders.length ? dropletAt(all, folders) : undefined
  const shownCells: Partial<Record<WheelSlot, DropletCell>> = inComputers ? computerCells(computers) : Object.fromEntries(Object.entries(level).map(([slot, cell]) => [slot, drawn(cell!, urls)]))
  const close = () => { setOpen(null); setPreview(null) }
  const reset = () => { setFolders([]); setEditing(null); setPreview(null); setMessage(null); setOpen(null) }
  // One cell is always chosen: where the focus last was, else the first place that holds a droplet.
  const empty = !Object.keys(all).length
  const chosen = editing && places.includes(editing) ? editing : places.find(slot => shownCells[slot]) ?? places[0]
  const cell = level[chosen], computer = shownCells[chosen]
  const title = wheelTitle(draft, wheel)
  if (open === 'cell' && preview && (preview.symbol || preview.image)) shownCells[chosen] = preview
  const choose = (slot: WheelSlot) => { if (slot === chosen && editing) return; setEditing(slot); setPreview(null); cue('wheel-pick', slotPan(slot, spec.slots)) }

  /** Applies writes in order; false (and why, on the page) if the app refused them. */
  const apply = async (writes: Writes): Promise<boolean> => {
    if (!writes.length) return true
    const results = await Promise.all(writes.map(([path, value]) => model.applyParameter(path, value)))
    const ok = results.every(Boolean)
    setMessage(ok ? null : model.error?.message ?? t('settings.rejected.error'))
    return ok
  }
  const changeSpec = async (next: WheelSpec) => {
    const problem = next.slots !== spec.slots || next.depth < spec.depth ? shrinkProblem(draft, wheel, next) : null
    if (problem) { setMessage(problem); return }
    if (next.slots !== spec.slots || next.depth !== spec.depth) { setFolders([]); setEditing(null); setPreview(null) }
    await apply(settingsWrites(draft, wheel, next))
  }
  const addWheel = async () => {
    const next = newWheelName(draft)
    if (!next) { setMessage(t('wheel.max.error')); return }
    if (await apply([[`wheels.${next}`, {}]])) { setName(next); reset(); cue('wheel-open') }
  }
  const deleteWheel = async () => {
    if (!await model.confirmDiscard(t('wheel.delete.question', { name: title }))) return
    if (await apply(deleteWrites(draft, wheel))) { setName(mainWheel); reset(); cue('wheel-cancel') }
  }
  /** Renames the wheel shown (its title only). A refused name stays in the field. */
  const rename = async (typed: string) => {
    setRenaming(typed)
    const problem = titleProblem(typed)
    if (problem) { setMessage(problem); return }
    cue(await apply(renameWrites(draft, wheel, typed)) ? 'wheel-fire' : 'wheel-cancel')
  }
  const go = (next: DropletPath) => {
    cue(next.length > folders.length ? 'wheel-folder' : 'wheel-back')
    setFolders(next); setEditing(null); setPreview(null)
  }
  const appsShown = [...new Set([...appsWithWheels(draft), ...(app ? [app] : [])])]
  // ST-02: the open folders' names; what is written never adds the cell's direction, only what is spoken does.
  const trail = folderTrail(all, folders)
  const inheritedHere = own !== null && !!cell && !dropletAt(own, [...folders, chosen])
  const scopeName = app ? model.appName(app) : t('wheel.scope.global.name')

  const page = <FigureSide minHeight={Math.max(0, size.top + size.D - barHeight)} sideLeft={size.sideLeft - stageLeft - pageInset} sideWidth={size.sideW} figure={
    <WheelRing size={size.D} cell={cellSize} left={size.left - stageLeft - pageInset} top={size.top - barHeight} slots={spec.slots} places={places} cells={shownCells} chosen={chosen}
      labelOf={slot => slotLabel(trail, slot, shownCells[slot]?.name)}
      onChoose={choose} onOpen={slot => { choose(slot); if (inComputers) openSettings('handoff'); else setOpen('cell') }}
      hub={empty ? t('wheel.empty.title') : inComputers ? computer?.name ?? t('wheel.cell.empty.title') : cell ? cell.name : t('wheel.cell.empty.title')}
      sub={empty ? t('wheel.empty.status') : cell ? kindOf(cell) : folderCell ? folderCell.name : undefined}
      onBack={folders.length ? () => go(folders.slice(0, -1)) : undefined} backLabel={t('wheel.back.action')} />} side={<>
      {app && <Hint>{t('wheel.app.hint', { name: model.appName(app) })}{model.dirty ? t('wheel.app.dirty.hint') : ''}</Hint>}
      <OptionGroup title={t('wheel.cell.group.title')}>
        {/* ST-02: left the droplet's name (under its folders), right what it is and ›; an empty place offers to add one. */}
        {!inComputers && <OpenRow title={<><span className="sr-only">{t('wheel.cell.where.label', { slot: slotNames[chosen] })}</span>{visiblePath(trail, cell?.name)}</>}
          value={cell ? [kindOf(cell), ...(inheritedHere ? [t('wheel.droplet.global.status')] : [])].join(' · ') : t('wheel.cell.add.action')} onOpen={() => setOpen('cell')} />}
        {cell?.folder && folders.length + 1 <= spec.depth && <OpenRow title={t('wheel.folder.open.action')} value={t('wheel.folder.count.status', { count: Object.keys(cell.folder).length })} onOpen={() => go([...folders, chosen])} />}
        {isComputers(cell) && <OpenRow title={t('wheel.computers.open.action')} value={t('handoff.host.count.label', { count: computers.length })} onOpen={() => go([...folders, chosen])} />}
        {(inComputers || isComputers(cell)) && <OpenRow title={t('wheel.computers.edit.action')} value={t('wheel.computers.where.label')} onOpen={() => openSettings('handoff')} />}
        {folders.length > 0 && <OpenRow title={t('wheel.back.action')} onOpen={() => go(folders.slice(0, -1))} />}
      </OptionGroup>
      <OptionGroup title={t('wheel.ring.group.title')}>
        {/* UI-0.6.1: its name, how it works and how it looks are one drawer (they were three rows). */}
        <OpenRow title={t('wheel.page.settings.name')} value={title} onOpen={() => { setRenaming(title); setMessage(null); setOpen('spec') }} />
        {wheel !== mainWheel && <OpenRow title={t('wheel.delete.action')} tone="danger" onOpen={() => void deleteWheel()} />}
      </OptionGroup>
      <Notice tone="error">{open ? null : message}</Notice>
    </>} />

  return <section aria-label={t('wheel.title')}>
    <Sections label={t('wheel.choose.label')} value={wheel} onChange={item => { setName(item); reset() }}
      sections={names.map(item => ({ id: item, name: wheelTitle(draft, item) }))} panels={Object.fromEntries(names.map(item => [item, item === wheel ? page : null]))}
      end={<>
        <AddButton disabled={newWheelName(draft) === null} onClick={() => void addWheel()}>{t('wheel.add.action')}</AddButton>
        <Button kind="quiet" className="profile-mark" aria-haspopup="dialog" aria-label={t('wheel.scope.current.label', { name: scopeName })} onClick={() => setOpen('scope')}>
          {t('wheel.scope.label')}<b>{scopeName}</b>
        </Button>
      </>} />
    {open === 'cell' && <Drawer title={cell ? cell.name : t('wheel.droplet.new.title')} onClose={close}>
      <CellEditor key={`${wheel}.${app}.${folders.join('.')}.${chosen}`} model={model} client={client} spec={spec}
        path={[...folders, chosen]} cells={all} own={own} trail={trail} spoken={spokenPath(trail, chosen)} urls={urls} keepUrl={keepUrl}
        allowBindings={!app && wheel === mainWheel && folders.length < 2 && !(draft.wheels as Record<string, { cells?: unknown }> | undefined)?.main?.cells}
        save={(cells, macros) => apply([...(macros ? [['macros', macros] as [string, unknown]] : []), ...cellsWrites(draft, wheel, app, cells)])}
        onOpenFolder={() => { close(); go([...folders, chosen]) }} onDone={close} onPreview={setPreview} />
    </Drawer>}
    {open === 'spec' && <Drawer title={t('wheel.page.settings.name')} wide onClose={close}>
      <Notice tone="error">{message}</Notice>
      <SettingsColumn bar={app !== null && <Hint>{t('wheel.settings.locked.hint')}</Hint>}>
        <Card><Rows>
          <Row title={t('wheel.name.label')}>
            <TextField label={t('wheel.rename.label', { name: title })} value={renaming} maxLength={titleMax * 2} width="12em" onCommit={text => void rename(text)} />
          </Row>
        </Rows></Card>
        <SpecEditor spec={spec} locked={app !== null} onChange={next => void changeSpec(next)} />
        <LookEditor look={spec.look} locked={app !== null} onChange={look => void changeSpec({ ...spec, look })} />
        <TimingEditor spec={spec} locked={app !== null} onChange={next => void changeSpec(next)} cue={cue} />
      </SettingsColumn>
    </Drawer>}
    {open === 'scope' && <Drawer title={t('wheel.scope.label')} onClose={close}>
      <Rows>
        {[null, ...appsShown].map(id => <OpenRow key={id ?? ''} title={id ? model.appName(id) : t('wheel.scope.global.name')} current={id === app} onOpen={() => { setApp(id); reset() }} />)}
        <OpenRow title={t('wheel.scope.app.action')} onOpen={() => { setOpen(null); setPickingApp(true) }} />
      </Rows>
    </Drawer>}
    {pickingApp && <InstalledAppPicker model={model} title={t('wheel.scope.picker.title')} used={appsShown}
      note={t('wheel.scope.picker.hint')}
      onClose={() => setPickingApp(false)} onPick={id => { setApp(id); setPickingApp(false); reset() }} />}
  </section>
}

const pick = <const T extends string>(...options: [T, ReactNode][]): Choice<T>[] => options.map(([value, label]) => ({ value, label }))

/** A number on a slider, its range beside the title; applies when let go (and on each arrow-key step). */
function Amount({ label, value, bounds: [min, max, step], unit = '', disabled, onChange }: {
  label: string; value: number; bounds: readonly [number, number, number]; unit?: string; disabled?: boolean; onChange: (next: number) => void
}) {
  return <Row title={label} range={`${min}–${max}${unit}`}>
    <Slider label={label} value={value} min={min} max={max} step={step} unit={unit} disabled={disabled}
      format={shown => Number(shown.toFixed(2))} onCommit={next => onChange(Number(next.toFixed(2)))} />
  </Row>
}

interface EditorProps { spec: WheelSpec; locked: boolean; onChange: (next: WheelSpec) => void }

/** When a push counts (rarely changed), and what each event feels like: the last cards of the loadout's settings. */
function TimingEditor({ spec, locked, onChange, cue }: EditorProps & { cue: (name: WheelEvent, pan?: number) => void }) {
  const timing = (key: keyof WheelTiming, next: number) => {
    const timing = { ...spec.timing, [key]: next }
    // The rest zone stays inside the pick zone.
    if (key === 'pickAt' && timing.noneUnder >= next) timing.noneUnder = Math.max(timingBounds.noneUnder[0], Number((next - 0.05).toFixed(2)))
    if (key === 'noneUnder' && next >= timing.pickAt) timing.pickAt = Math.min(timingBounds.pickAt[1], Number((next + 0.05).toFixed(2)))
    onChange({ ...spec, timing })
  }
  const seconds = t('unit.seconds.label')
  return <>
    <Card title={t('wheel.settings.group.timing.title')}><Rows>
      <Amount label={t('wheel.settings.pickAt.label')} value={spec.timing.pickAt} bounds={timingBounds.pickAt} disabled={locked} onChange={next => timing('pickAt', next)} />
      <Amount label={t('wheel.settings.noneUnder.label')} value={spec.timing.noneUnder} bounds={timingBounds.noneUnder} disabled={locked} onChange={next => timing('noneUnder', next)} />
      {spec.confirm === 'release' && <Amount label={t('wheel.settings.folderAfter.label')} unit={seconds} value={spec.timing.folderAfter} bounds={timingBounds.folderAfter} disabled={locked} onChange={next => timing('folderAfter', next)} />}
      <Amount label={t('wheel.settings.backAfter.label')} unit={seconds} value={spec.timing.backAfter} bounds={timingBounds.backAfter} disabled={locked} onChange={next => timing('backAfter', next)} />
      {spec.confirm === 'click' && <Amount label={t('wheel.settings.clickTimeout.label')} unit={seconds} value={spec.timing.clickTimeout} bounds={timingBounds.clickTimeout} disabled={locked} onChange={next => timing('clickTimeout', next)} />}
    </Rows></Card>
    <Card><Rows>
      <Row title={t('wheel.settings.cues.label')}>
        {wheelEvents.map(event => <Button key={event} onClick={() => cue(event)}>{t.of('wheel.event', `${event}.name`)}</Button>)}
      </Row>
    </Rows></Card>
  </>
}

function SpecEditor({ spec, locked, onChange }: EditorProps) {
  const key = confirmKeyGlyph[spec.confirmKey], cancel = confirmKeyGlyph[cancelKeyOf(spec.confirmKey)]
  return <>
    <Card title={t('wheel.settings.group.confirm.title')}><Rows>
      <Row title={t('wheel.settings.confirm.label')} hint={t.of('wheel.confirm', `${spec.confirm}.hint`, { key, cancel })}>
        <Segmented label={t('wheel.settings.confirm.label')} value={spec.confirm} disabled={locked} onChange={confirm => onChange({ ...spec, confirm })}
          options={pick(['release', t('wheel.settings.confirm.release.name')], ['click', t('wheel.settings.confirm.click.name')])} />
      </Row>
      <Row title={t('wheel.settings.confirmKey.label')}>
        <Segmented label={t('wheel.settings.confirmKey.label')} value={spec.confirmKey} disabled={locked} onChange={confirmKey => onChange({ ...spec, confirmKey })}
          options={confirmKeys.map(item => ({ value: item, label: confirmKeyGlyph[item] }))} />
      </Row>
    </Rows></Card>
    <Card title={t('wheel.settings.group.open.title')}><Rows>
      <Row title={t('wheel.settings.open.label')} hint={spec.open === 'triggers' ? t('wheel.settings.open.triggers.hint') : undefined}>
        <Segmented label={t('wheel.settings.open.label')} value={spec.open} disabled={locked} onChange={open => onChange({ ...spec, open })}
          options={pick(['triggers', isXbox() ? t('xbox.standard.trigger.name') : 'L2 + R2'], ['gesture', t('wheel.settings.open.gesture.name')])} />
        {spec.open === 'gesture' && <Button onClick={() => openSettings('input')}>{t('wheel.settings.open.gesture.action')}</Button>}
      </Row>
      <Row title={t('wheel.settings.sticks.label')}>
        <Segmented label={t('wheel.settings.sticks.label')} value={spec.sticks} disabled={locked} onChange={sticks => onChange({ ...spec, sticks })}
          options={pick(['both', t('wheel.settings.sticks.both.name')], ['left', t('wheel.settings.sticks.left.name')], ['right', t('wheel.settings.sticks.right.name')])} />
      </Row>
    </Rows></Card>
    <Card title={t('wheel.settings.group.shape.title')}><Rows>
      <Row title={t('wheel.settings.slots.label')}>
        <Segmented label={t('wheel.settings.slots.label')} value={String(spec.slots)} disabled={locked} onChange={slots => onChange({ ...spec, slots: Number(slots) as WheelSpec['slots'] })}
          options={pick(['4', t('wheel.settings.slots.4.name')], ['6', t('wheel.settings.slots.6.name')], ['8', t('wheel.settings.slots.8.name')])} />
      </Row>
      <Row title={t('wheel.settings.depth.label')} help={{ title: t('wheel.settings.depth.label'), paragraphs: (['1', '2', '3'] as const).map(depth => ({ text: t.of('wheel.depth', `${depth}.hint`) })) }}>
        <Segmented label={t('wheel.settings.depth.label')} value={String(spec.depth)} disabled={locked} onChange={depth => onChange({ ...spec, depth: Number(depth) as WheelSpec['depth'] })}
          options={pick(['1', t('wheel.settings.depth.1.name')], ['2', t('wheel.settings.depth.2.name')], ['3', t('wheel.settings.depth.3.name')])} />
      </Row>
    </Rows></Card>
  </>
}

const colors = [...palette, { id: 'dark', value: '#2b2d42' }]
function LookEditor({ look, locked, onChange }: { look: WheelLook; locked: boolean; onChange: (look: WheelLook) => void }) {
  const set = <K extends keyof WheelLook>(key: K, value: WheelLook[K]) => {
    const next = { ...look, [key]: value }
    if (value === undefined) delete next[key]
    onChange(next)
  }
  return <>
    <Card title={t('wheel.look.group.droplet.title')}><Rows>
      <Row title={t('wheel.look.color.label')}>
        <SwatchField label={t('wheel.look.color.label')} none={t('color.default.name')} value={look.color ?? null} disabled={locked} colors={colors} onCommit={color => set('color', color ?? undefined)} />
      </Row>
      <Amount label={t('wheel.look.opacity.label')} value={look.opacity} bounds={lookBounds.opacity} disabled={locked} onChange={next => set('opacity', next)} />
      <Amount label={t('wheel.look.size.label')} unit="×" value={look.size} bounds={lookBounds.size} disabled={locked} onChange={next => set('size', next)} />
      <Amount label={t('wheel.look.border.label')} value={look.border} bounds={lookBounds.border} disabled={locked} onChange={next => set('border', next)} />
    </Rows></Card>
    <Card title={t('wheel.look.group.show.title')}
      foot={JSON.stringify(look) !== JSON.stringify(defaultLook) && <Button disabled={locked} onClick={() => onChange({ ...defaultLook })}>{t('wheel.look.reset.action')}</Button>}><Rows>
      <Row title={t('wheel.look.labels.label')}>
        <Segmented label={t('wheel.look.labels.label')} value={look.labels} disabled={locked} onChange={labels => set('labels', labels)}
          options={pick(['selected', t('wheel.look.labels.selected.name')], ['always', t('wheel.look.labels.always.name')], ['none', t('wheel.look.labels.none.name')])} />
      </Row>
      <Row title={t('wheel.look.position.label')}>
        <Segmented label={t('wheel.look.position.label')} value={look.position} disabled={locked} onChange={position => set('position', position)}
          options={pick(['cursor', t('wheel.look.position.cursor.name')], ['center', t('wheel.look.position.center.name')])} />
      </Row>
    </Rows></Card>
  </>
}

/** X1: a picture native saved from an App's own icon (`WheelImages.appIcon`), not one imported by hand. */
export const isAppIcon = (path: string) => path.startsWith('assets/wheel/app-')

function CellEditor({ model, client, spec, path, cells, own, trail, spoken, urls, keepUrl, allowBindings, save, onOpenFolder, onDone, onPreview }: {
  model: DSControlModel; client: BridgeClient; spec: WheelSpec
  path: DropletPath; cells: WheelCells; own: WheelCells | null
  /** ST-02: the open folders' names (shown under the name, then what the droplet is, or 「未设置」 for a new one), and
   *  the path with the direction, for assistive technology only. */
  trail: readonly string[]; spoken: string
  urls: Record<string, string>; keepUrl: (path: string, url: string) => void; allowBindings: boolean
  save: (cells: WheelCells, macros: Config['macros'] | null) => Promise<boolean>
  onOpenFolder: () => void; onDone: () => void; onPreview: (cell: DropletCell) => void
}) {
  const draft = model.fullDraft!, catalog = model.envelope!.catalog
  const cell = dropletAt(cells, path)
  // In an app: is this droplet the app's own, or Global's showing through?
  const inherited = own !== null && !dropletAt(own, path) && !!cell
  const canFolder = path.length < spec.depth
  const actions = [...catalog.actions.map(item => item.id).filter(id => id !== 'dictation' && id !== computersAction), ...Object.keys(draft.macros).filter(id => id.startsWith('user:'))]
  const target = { allowedActions: actions }
  const firstMacro = actions.find(id => id.startsWith('user:'))
  // TB-04: a symbol first (a new droplet wears star, a new folder folder); a picture only when one is chosen or an App gives its own.
  const [symbol, setSymbol] = useState(cell?.symbol ?? defaultSymbol)
  const [image, setImage] = useState(cell?.image ?? '')
  const opened = cell?.action ? decodeOpenAction(cell.action) : null
  const [kind, setKind] = useState<'action' | 'open' | 'folder' | 'computers'>(isComputers(cell) ? 'computers' : cell?.folder ? 'folder' : opened !== null ? 'open' : 'action')
  const [selection, setSelection] = useState<BindingSelection>(() => cell?.action && opened === null && !isComputers(cell) ? selectionFromAction(cell.action, draft)
    : firstMacro ? selectionFromAction(firstMacro, draft) : makeSelection('builtin', target, draft))
  const [openTarget, setOpenTarget] = useState(opened ?? '')
  const [pickingApp, setPickingApp] = useState(false)
  const app = model.applications.find(item => item.id === openTarget.trim())
  useEffect(() => { if (kind === 'open' && !model.applications.length) void model.listApplications() }, [kind]) // eslint-disable-line react-hooks/exhaustive-deps
  const nameFor = (which: typeof kind) => which === 'computers' ? t('settings.tab.handoff.name') : which === 'folder' ? t('wheel.kind.folder.name') : which === 'open' ? openName(openTarget, app?.name) : defaultName(selection, catalog)
  const fallback = nameFor(kind)
  const [name, setName] = useState(() => !cell || cell.name === nameFor(kind) || opened !== null && cell.name === openName(opened, undefined) ? '' : cell.name)
  const shownName = name.trim() || fallback
  const [message, setMessage] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [choosing, setChoosing] = useState(false)
  const iconButton = useRef<HTMLButtonElement>(null)
  useEffect(() => { onPreview({ symbol: image ? undefined : symbol, name: shownName, image: image ? urls[image] : undefined }) }, [symbol, image, shownName, urls[image]]) // eslint-disable-line react-hooks/exhaustive-deps
  // A new droplet that becomes a folder (or the computers) wears that kind's symbol, and the other way, until a symbol is chosen by hand.
  useEffect(() => {
    if (cell || image) return
    const wears = kind === 'folder' ? folderSymbol : kind === 'computers' ? computersSymbol : defaultSymbol
    if ([defaultSymbol, folderSymbol, computersSymbol].includes(symbol)) setSymbol(wears)
  }, [kind]) // eslint-disable-line react-hooks/exhaustive-deps
  // X1 (issue #12): choosing the App a droplet opens puts that App's own icon on it (native saves it as a droplet
  // picture). The default symbol gives way to it; a symbol or a picture chosen by hand stays (TB-04: symbols first).
  // A website or a file has no icon: nothing changes.
  const firstTarget = useRef(openTarget.trim())
  useEffect(() => {
    const wanted = openTarget.trim()
    if (kind !== 'open' || !wanted || wanted === firstTarget.current || (image ? !isAppIcon(image) : symbol !== defaultSymbol)) return
    let live = true
    client.request<WheelCommands['wheelAppIcon']['result']>('wheelAppIcon', { target: wanted }).then(result => {
      if (!live || !result.path) return
      if (result.url) keepUrl(result.path, result.url)
      setImage(result.path); setChoosing(false)
    }).catch(() => undefined)
    return () => { live = false }
  }, [kind, openTarget]) // eslint-disable-line react-hooks/exhaustive-deps

  const base = (): WheelCells => {
    if (own === null) return cells
    // An app changing a droplet inside one of Global's folders takes its own copy of that folder.
    const mine = structuredClone(own)
    if (path.length > 1 && !mine[path[0]] && cells[path[0]]) mine[path[0]] = structuredClone(cells[path[0]])
    return mine
  }
  const write = async () => {
    setBusy(true)
    try {
      const droplet: WheelDroplet = { ...(image ? { image } : { symbol }), name: shownName }
      let macros: Config['macros'] | null = null
      if (kind === 'folder') {
        if (!canFolder) throw new Error(t('wheel.folder.depth.error'))
        droplet.folder = cell?.folder ?? {}
      } else if (kind === 'computers') droplet.action = computersAction
      else if (kind === 'open') droplet.action = encodeOpenTarget(openTarget)
      else {
        const next = structuredClone(draft)
        // A shipped shortcut (复制 …) shown as its keys, unchanged: kept as the action itself, no private key plan.
        const plain = selectionFromAction(selection.action, draft)
        const unchanged = selection.category === 'keyboard' && actions.includes(selection.action) && plain.category === 'keyboard'
          && plain.mode === selection.mode && plain.keyCodes.join() === selection.keyCodes.join()
        const action = unchanged && !allowBindings ? selection.action : selectedAction(next, selection, cell?.action)
        if (action === 'none') throw new Error(t('wheel.action.missing.error'))
        if (action.startsWith('binding:') && !allowBindings) throw new Error(t('wheel.binding.error'))
        if (JSON.stringify(next.macros) !== JSON.stringify(draft.macros)) macros = next.macros
        droplet.action = action
      }
      const ok = await save(putDroplet(base(), path, droplet), macros)
      setMessage(ok ? null : model.error?.message ?? t('settings.rejected.error'))
      if (ok && !cell) onDone()
    } catch (value) { setMessage(value instanceof Error ? value.message : t('wheel.action.invalid.error')) }
    finally { setBusy(false) }
  }
  const remove = async () => {
    if (!cell) return
    const inside = cell.folder ? Object.keys(cell.folder).length : 0
    const words = own !== null ? t('wheel.droplet.revert.question', { name: cell.name }) : inside ? t('wheel.droplet.deleteFolder.question', { name: cell.name, count: inside }) : t('wheel.droplet.delete.question', { name: cell.name })
    if (!await model.confirmDiscard(words)) return
    if (await save(putDroplet(base(), path, undefined), null)) onDone()
  }
  const importImage = async () => {
    try {
      const result = await client.request<WheelCommands['wheelImportImage']['result']>('wheelImportImage', {})
      if (!result.path) return
      if (result.url) keepUrl(result.path, result.url)
      setImage(result.path); setChoosing(false); setMessage(null)
    } catch (value) { setMessage(value instanceof Error ? value.message : t('wheel.image.error')) }
  }
  const missing = dropletProblem({ symbol, image, name: shownName }) ?? (kind === 'open' && !validOpenTarget(openTarget.trim()) ? openMissing : null)
  const kinds = pick<typeof kind>(['action', t('wheel.kind.action.name')], ['open', t('wheel.kind.open.name')], ...(canFolder ? [['folder', t('wheel.kind.folder.name')] as [typeof kind, ReactNode]] : []), ['computers', t('wheel.kind.computers.name')])
  return <Card as="fieldset" wide label={cell ? cell.name : t('wheel.droplet.new.title')} hint={cell ? [...trail, kindOf(cell), ...(inherited ? [t('wheel.droplet.global.status')] : [])].join(' · ') : visiblePath(trail, undefined)}
    actions={cell && !inherited && <DeleteButton label={t('wheel.droplet.delete.label', { name: cell.name })} onClick={() => void remove()} />}
    foot={<>
      <Button kind="primary" disabled={busy || missing !== null || (own !== null && model.dirty)} onClick={() => void write()}>{cell && !inherited ? t('action.save.action') : t('action.add.action')}</Button>
      {cell?.folder && kind === 'folder' && <Button icon={<FolderOpen size={14} aria-hidden="true" />} onClick={onOpenFolder}>{t('wheel.folder.open.action')}</Button>}
      <Button onClick={onDone}>{t('action.cancel.action')}</Button>
    </>}>
    {inherited && <Hint>{t('wheel.droplet.inherited.hint')}</Hint>}
    <Rows>
      <Row title={t('wheel.name.label')}>
        <TextField live label={t('wheel.name.label')} value={name} maxLength={40} placeholder={fallback} onCommit={text => { setName(text); setMessage(null) }} />
      </Row>
      <Row title={t('wheel.kind.label')}>
        <Segmented label={t('wheel.kind.label')} value={kind} options={kinds} onChange={setKind} />
      </Row>
      {kind === 'open' && <>
        <Row title={t('wheel.kind.open.name')}>
          <SelectHead label={t('wheel.kind.open.name')} expanded={pickingApp} onOpen={() => setPickingApp(true)} placeholder={!app && !openTarget.trim()}
            shown={app ? app.name : openTarget.trim() ? t('wheel.open.change.action') : t('apps.choose.label')} />
        </Row>
        <Row title={t('wheel.open.target.label')}>
          <TextField live label={t('wheel.open.target.field.label')} value={openTarget} placeholder={t('macro.step.open.hint')} onCommit={text => { setOpenTarget(text); setMessage(null) }} />
        </Row>
      </>}
    </Rows>
    {kind === 'action' && <ActionPicker value={selection} target={target} name={spoken} config={draft} catalog={catalog} holdAllowed={false} onChange={next => { setSelection(next); setMessage(null) }} />}
    {kind === 'computers' && <Hint>{t('wheel.computers.hint', { count: model.snapshot?.handoff?.computers?.length ?? 1 })}</Hint>}
    {kind === 'folder' && <Hint>{t(path.length + 1 < spec.depth ? 'wheel.folder.nested.hint' : 'wheel.folder.flat.hint', { count: spec.slots })}{currentLanguage() !== sourceLanguage && ' '}
      {cell?.folder ? t('wheel.folder.count.status', { count: Object.keys(cell.folder).length }) : t('wheel.folder.empty.hint')}</Hint>}
    {/* UI-0.6.1: what it is called and what it does first; the icon has a good default, its library opens when asked for. */}
    <Rows>
      <Row title={t('wheel.icon.label')}>
        <button ref={iconButton} type="button" className="wheel-icon" data-pad-round="" aria-label={image ? t('wheel.icon.image.label', { image }) : t('wheel.icon.symbol.label', { name: symbol })}
          aria-expanded={choosing} onClick={() => setChoosing(open => !open)}>
          {image ? (urls[image] ? <img src={urls[image]} alt="" /> : <ImageIcon size={28} aria-hidden="true" />) : <SymbolGlyph name={symbol} size={32} />}</button>
        <Button icon={<ImagePlus size={14} aria-hidden="true" />} onClick={() => void importImage()}>{t('wheel.image.action')}</Button>
      </Row>
    </Rows>
    {choosing && <SymbolGrid value={image ? '' : symbol} onPick={next => { setSymbol(next); setImage(''); setMessage(null); setChoosing(false); iconButton.current?.focus() }}
      onClose={() => { setChoosing(false); iconButton.current?.focus() }} />}
    {pickingApp && <InstalledAppPicker model={model} title={t('wheel.open.picker.title')} used={[]}
      onClose={() => setPickingApp(false)} onPick={id => { setOpenTarget(id); setPickingApp(false); setMessage(null) }} />}
    {missing && !message && <Hint>{missing === t('wheel.droplet.symbol.error') ? t('wheel.droplet.icon.hint') : missing === openMissing ? t('wheel.open.missing.error') : missing}</Hint>}
    <Notice tone="error">{message}</Notice>
  </Card>
}

function encodeOpenTarget(target: string): string {
  const value = target.trim()
  if (!validOpenTarget(value)) throw new Error(t('wheel.open.missing.error'))
  return encodeOpenAction(value)
}

/** An 打开 droplet's name when none is typed: the app's name, else the target itself (a link without its scheme). */
export function openName(target: string, appName: string | undefined): string {
  const value = target.trim()
  return (appName ?? value.replace(/^https?:\/\//, '').replace(/\/$/, '')).slice(0, 40) || t('wheel.open.name')
}

/** What a droplet is called when no name is typed: the macro's name, the action's, or the keys it presses. */
export function defaultName(selection: BindingSelection, catalog: Catalog): string {
  if (selection.action.startsWith('user:')) return selection.action.slice(5)
  return selectionSummary(selection, catalog).replace(new RegExp(`^(${[t('macro.mode.tap.name'), t('macro.mode.hold.name'), t('action.kind.text.name')].join('|')}) · `), '').slice(0, 40)
}
