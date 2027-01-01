import { useXbox, isXbox } from '../core/controllerFamily'
import { hasTouchZone, isXboxStop } from '../core/xboxGestures'
import { computersAction } from '../wheel/computers'
import { useEffect, useRef, useState } from 'react'
import type { ControllerInputId } from '../contracts'
import { Circle, Delete, Lock, RotateCcw } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { BindingSelection } from '../bindings'
import { comboKey, comboLabel, comboLists, inputName, parseCombo, pathKey, touchRegions, type Gesture } from '../core/combos'
import { ActionPicker, makeSelection, selectionSummary } from './ActionPicker'
import { selectionFromAction } from '../bindings'
import { BindingCards, BindingEditor, bindingText, useBindingApps, type BindingItem } from './BindingCards'
import { ControllerWorkspace, ResetViewButton, useControllerStand } from './ControllerWorkspace'
import { DiffMark, boardCompact, glyphOf, inputOf, labelReading, shortName, useKeyScope } from './KeyOverview'
import { differences, type Scope } from '../core/keyScope'
import { usePadCue } from '../pad/PadLayer'
import { physicalInput } from '../core/controllerSurfaces'
import { TrashButton, TrashList } from './CardTools'
import { AddButton, Button, Card, DeleteButton, DeleteIcon, Drawer, FieldError, Hint, IconButton, Inline, Moment, Notice, OverviewFigure, Row, Rows, Segmented, Select, useSlabGeometry, type HelpTopic, type KeyLabel } from '../blocks'
import { t } from '../i18n'

const buttons = ['cross', 'circle', 'square', 'triangle', 'l1', 'r1', 'l3', 'create', 'options', 'home', 'up', 'down', 'left', 'right']
const sticks = ['leftStickUp', 'leftStickDown', 'leftStickLeft', 'leftStickRight', 'rightStickUp', 'rightStickDown', 'rightStickLeft', 'rightStickRight']
const zones = ['touchpadQ1', 'touchpadQ2', 'touchpadQ3', 'touchpadQ4', 'touchpadLeft', 'touchpadRight', 'touchpad']
const kinds: Record<Gesture, string> = { seq: t('combos.kind.seq.name'), chord: t('combos.kind.chord.name'), hold: t('combos.kind.hold.name'), double: t('combos.kind.double.name'), tap: t('combos.kind.touchpad.name') }
/** Design 13: how to press each kind while recording. */
const howTo: Record<Gesture, string> = {
  seq: t('combos.kind.seq.hint'),
  chord: t('combos.kind.chord.hint'),
  hold: t('combos.kind.hold.hint'),
  double: t('combos.kind.double.hint'),
  tap: t('combos.kind.touchpad.hint'),
}
/** TASTE-701: how to press each kind is help (Options or the ? on the row), not a line under it. */
const kindsHelp = (): HelpTopic => ({ title: t('combos.kind.label'),
  paragraphs: (Object.keys(howTo) as Gesture[]).filter(kind => !isXbox() || kind !== 'tap').map(kind => ({ name: t('help.lead.label', { name: kinds[kind] }), text: howTo[kind] })) })
/**
 * FACTORY: the shortcuts every install has (double touchpad, double R1, double L1, both sticks, L1 + △), as one help
 * layer: Options on a factory card, or its ?. Each line names the combo and what it does now.
 */
export function factoryHelp(model: DSControlModel): HelpTopic {
  const { catalog } = model.envelope!, config = model.fullDraft!
  return { title: t('combos.factory.title'), paragraphs: [
    { text: t('combos.factory.help.hint') },
    ...Object.entries(catalog.factoryShortcuts ?? {}).map(([key, action]) => ({ name: t('help.lead.label', { name: comboLabel(key) }),
      text: selectionSummary(selectionFromAction(action, config), catalog) })),
  ] }
}
/** A combo (its path: `triggers.<key>`, or `macro.<slot>` for L1 + a key) still on its factory action: the card says so. */
export const isFactory = (model: DSControlModel, path: string) => {
  const action = model.envelope?.catalog.factoryShortcuts?.[pathKey(path)], [section, rest] = path.split(/\.(.*)/s)
  const now = section === 'macro' ? model.fullDraft?.macro?.[rest] : section === 'triggers' ? model.fullDraft?.triggers?.[rest] : undefined
  return !!action && now === action
}
/** NAMES: a system gesture still on its factory input (L1 twice → 直达点击) is marked the same way in 系统手势. */
export const isFactoryGesture = (model: DSControlModel, key: string, action: string) => model.envelope?.catalog.factoryShortcuts?.[key] === action
const prefixes = [['l1', 'l2'], ...buttons.map(id => [id])]
/** Built-in gestures, by what you press. Shown locked: they take part in the conflict check but can't change. */
const lockedInputs: Record<string, string> = { get l1Layer() { return t('combos.builtin.l1.name') }, get r1Switcher() { return t('combos.builtin.r1.name') } }

/** Design 12: every controller input except a plain press, as the same cards as 按键, plus recording, trash and locked built-ins. */
export function CombosPanel({ model, back }: { model: DSControlModel
  /** The drawer it is in: an app's editor opens a step deeper, back to it. */
  back?: string }) {
  const [recording, setRecording] = useState<{ from?: string } | null>(null)
  const [trashOpen, setTrashOpen] = useState(false)
  if (!model.fullDraft || !model.envelope) return null
  const { items, trash, target, builtIn } = comboItems(model, from => setRecording({ from }))
  const { fullDraft: draft, envelope: { catalog } } = model
  return <BindingCards model={model} title={t('combos.title')} items={items} back={back}
    tools={<>
      <AddButton kind="primary" onClick={() => setRecording({})}>{t('combos.new.action')}</AddButton>
      <TrashButton open={trashOpen} count={trash.length} onClick={() => setTrashOpen(open => !open)} />
    </>}
    top={<>
      {recording && <ComboRecorder model={model} from={recording.from} target={target} onClose={() => setRecording(null)} />}
      {trashOpen && <div data-wide=""><TrashList entries={trash.map(key => ({ key, label: comboLabel(key), removable: !builtIn(key) }))} editedAt={draft.editedAt}
        onRestore={model.restoreCombo} onForget={key => void model.forgetCombo(key)} /></div>}
    </>}
    bottom={<>
      {catalog.readOnlyGestures.map(gesture => <Card key={gesture.id} label={t('combos.builtin.label', { name: gesture.label })}
        title={<><Lock size={14} aria-hidden="true" /> {lockedInputs[gesture.id] ?? gesture.label}</>} hint={lockedInputs[gesture.id] ? gesture.label : undefined}><Hint>{gesture.description}</Hint></Card>)}
      {/* CFG-INPUT: 手柄锁, 摇杆锁, 回车保险, PS, 直达点击 and 装备栏 are bound in 设置 › 系统手势. */}
      <div data-wide=""><Hint>{t('combos.system.hint')}</Hint></div>
    </>} />
}

/** Every combo as a card of the shared bindings (an L1 slot in use, then each trigger), the trash, and what is built in. */
function comboItems(model: DSControlModel, rerecord: (path: string) => void) {
  const draft = model.fullDraft!, { catalog, defaults } = model.envelope!
  const macroSlots = catalog.macroSlots.map(slot => slot.id)
  const actions = [...catalog.actions.map(item => item.id).filter(id => id !== 'dictation' && id !== computersAction), ...Object.keys(draft.macros).filter(id => id.startsWith('user:'))]
  const target = { allowedActions: actions }
  const { paths, trash } = comboLists(draft, defaults, macroSlots)
  const builtIn = (key: string) => key.startsWith('seq:l1>') || Object.hasOwn(defaults.triggers ?? {}, key)
  const items = paths.filter(path => !isXbox() || !hasTouchZone(path)).map(path => {
    const key = pathKey(path), label = comboLabel(key), slot = path.startsWith('macro.') ? catalog.macroSlots.find(item => `macro.${item.id}` === path) : undefined
    const factory = isFactory(model, path)
    return { path, label, name: label, search: factory ? `${key} ${label} ${t('combos.factory.status')}` : `${key} ${label}`, target: slot ?? target,
      note: factory ? t('combos.factory.status') : undefined, help: factory ? factoryHelp(model) : undefined,
      holdAllowed: !!slot && !catalog.holdUnsupportedSlots?.macro?.includes(slot.id),
      tools: <>
        <Button aria-label={t('combos.rerecord.label', { name: label })} icon={<Circle size={13} aria-hidden="true" />} onClick={() => rerecord(path)}>{t('combos.rerecord.action')}</Button>
      </>,
      onRemove: () => void model.deleteCombo(path),
      // 手柄 Options：和行尾按钮同样的操作（规范 4.2）。
      options: [
        { label: t('combos.rerecord.action'), icon: <Circle size={14} aria-hidden="true" />, onSelect: () => rerecord(path) },
        { label: t('combos.trash.action'), icon: <DeleteIcon />, onSelect: () => void model.deleteCombo(path) },
      ] }
  })
  return { items, trash, target, builtIn }
}

/** Which key a combo is drawn at on the overview: the key pressed (after the held prefix), sticks and touchpad regions as one. */
export function comboKeyOf(path: string): string {
  if (path.startsWith('macro.')) return path.slice('macro.'.length).replace(/^rightStick(Up|Down|Left|Right)$/, 'rightStick').replace(/^leftStick(Up|Down|Left|Right)$/, 'leftStick')
  const input = parseCombo(pathKey(path)).inputs[0] ?? ''
  return /^touchpad/.test(input) ? 'touchpad' : /^(leftStick|ls)[A-Z]/.test(input) ? 'leftStick' : /^(rightStick|rs)[A-Z]/.test(input) ? 'rightStick'
    : input === 'l2Full' ? 'l2' : input === 'r2Full' ? 'r2' : input
}
const comboLeft = ['l2', 'l1', 'create', 'up', 'left', 'right', 'down', 'touchpad', 'l3', 'leftStick']
const comboRight = ['r2', 'r1', 'options', 'triangle', 'circle', 'square', 'cross', 'home', 'r3', 'rightStick']

/**
 * TASTE-502 · 键位 · 组合键: the same overview as 手柄 (TASTE-501). Each key's label says what its combos do; Enter opens
 * the key's drawer with each combo (its action, 重录, 移到回收站). Under the labels: 新组合键, and 全部组合, the full list
 * with its search, order, trash and the built-in gestures.
 * ST-07 (STAGE §4.1): on the same board as 手柄 (ST-06): the labels two straight columns, the result of the key pointed at
 * under the controller, the same scope switch (`model.profile`); in an app the labels mark its own combos (◆), stopped
 * ones (⊘) and the inherited ones quieter, in 全局 ◇N for the apps that set their own.
 */
export function ComboOverview({ model }: { model: DSControlModel }) {
  const [open, setOpen] = useState<string | null>(null)
  const [recording, setRecording] = useState<{ from?: string } | null>(null)
  const [all, setAll] = useState(false)
  // The label with the focus: its part lights on the model.
  const [pointed, setPointed] = useState<string | null>(null)
  // The key the result under the controller is about: the last one pointed at (kept while the focus is on the row below).
  const [shownKey, setShownKey] = useState<string | null>(null)
  const apps = useBindingApps(model)
  const cue = usePadCue()
  const { scope, app, setScope } = useKeyScope(model)
  const geometry = useSlabGeometry()
  const stand = useControllerStand(0, true)
  if (!model.fullDraft || !model.envelope) return null
  const { items, target } = comboItems(model, from => setRecording({ from }))
  const byKey = new Map<string, BindingItem[]>()
  for (const item of items) { const key = comboKeyOf(item.path); byKey.set(key, [...byKey.get(key) ?? [], item]) }
  const keys = [...comboLeft, ...comboRight]
  const read = (key: string) => comboReading(model, byKey.get(key) ?? [], scope)
  const label = (key: string): KeyLabel => {
    const input = inputOf(key), { text, mark, quiet } = read(key)
    return { id: key, glyph: glyphOf(key), text, mark, quiet, anchor: input ? stand.anchor(input) : undefined }
  }
  // A combo on a key the overview does not draw (one this file does not know yet) is still reached: on the shorter side.
  const extra = [...byKey.keys()].filter(key => !keys.includes(key))
  const left = [...comboLeft, ...extra.filter((_, i) => i % 2 === 0)].map(label), right = [...comboRight, ...extra.filter((_, i) => i % 2 === 1)].map(label)
  const keyName = (key: string) => key === 'leftStick' ? t('app.config.catalog.leftStick.name') : key === 'rightStick' ? t('app.config.catalog.rightStick.name') : inputName(key)
  const title = (key: string) => t('combos.key.title', { key: keyName(key) })
  const pick = (input: ControllerInputId) => { const key = keys.find(each => { const own = inputOf(each); return own && physicalInput(own) === physicalInput(input) }); if (key) setOpen(key) }
  const point = (key: string | null) => { setPointed(key); if (key) setShownKey(key) }
  const mine = open ? byKey.get(open) ?? [] : []
  const scopeName = scope ? model.appName(scope) : t('profile.global.name')
  const result = shownKey ? (() => {
    const { text, source, count } = read(shownKey)
    return <>
      <small>{t('keys.result.line', { key: keyName(shownKey), layer: t('combos.title'), source: count ? source : scopeName })}</small>
      <strong data-empty={count ? undefined : ''}>{text}</strong>
    </>
  })() : <>
    <small>{t('keys.result.scope.line', { layer: t('combos.title'), scope: scopeName })}</small>
    <strong>{t('combos.overview.count.status', { count: items.length })}</strong>
  </>
  const scopes = app ? [{ value: '', label: t('profile.global.name') }, { value: app, label: shortName(model.appName(app)), name: model.appName(app), title: model.appName(app) }] : null
  // 重录 from a key's drawer is a step deeper (inside it, 「‹ <key>」 back); 新组合键 is a drawer of its own.
  const recorder = recording && <Drawer title={recording.from ? t('combos.rerecord.of.title', { combo: comboLabel(pathKey(recording.from)) }) : t('combos.new.action')}
    back={open ? title(open) : undefined} onClose={() => setRecording(null)}>
    <ComboRecorder model={model} from={recording.from} target={target} onClose={() => setRecording(null)} />
  </Drawer>
  return <>
    <OverviewFigure board compact={boardCompact(geometry, Math.max(left.length, right.length))} label={t('combos.overview.label')}
      figure={<ControllerWorkspace model={model} stand={stand} onPick={pick} pointed={pointed ? inputOf(pointed) ?? null : null} open={open ? inputOf(open) ?? null : null}
        caption={<div className="keys-result" aria-live="off">{result}</div>} />}
      left={left} right={right} empty={t('combos.overview.empty.status')} onOpen={setOpen} onPoint={point}
      below={<>
        <AddButton kind="primary" onClick={() => setRecording({})}>{t('combos.new.action')}</AddButton>
        <Button onClick={() => setAll(true)}>{t('combos.all.action')}</Button>
        {scopes && <Segmented label={t('keys.scope.label')} value={scope ?? ''} options={scopes}
          onChange={next => { setScope(next || null); cue('select') }} />}
        <ResetViewButton stand={stand} />
      </>} />
    {open && <Drawer key={open} title={title(open)} onClose={() => setOpen(null)}>
      {mine.map(item => <Card key={item.path} as="div" title={item.label} hint={item.note} help={item.help} actions={<>
        <Button aria-label={t('combos.rerecord.label', { name: item.name })} icon={<Circle size={13} aria-hidden="true" />} onClick={() => setRecording({ from: item.path })}>{t('combos.rerecord.action')}</Button>
        <DeleteButton label={t('handback.remove.label', { name: item.name })} onClick={() => void model.deleteCombo(item.path)} />
      </>}>
        <BindingEditor model={model} item={item} prefix={t('combos.title')} apps={apps} back={title(open)} />
      </Card>)}
      {/* TASTE-521: a key without combos — the moment, and its one action records one. */}
      {!mine.length && <Moment compact label={t('combos.key.empty.title')} title={t('combos.key.empty.title')} sentence={t('combos.key.empty.hint')}>
        <AddButton kind="primary" onClick={() => setRecording({})}>{t('combos.new.action')}</AddButton>
      </Moment>}
      {recording && recorder}
    </Drawer>}
    {recording && !open && recorder}
    {all && <Drawer title={t('combos.all.action')} onClose={() => setAll(false)}><CombosPanel model={model} back={t('combos.all.action')} /></Drawer>}
    {apps.picker}
  </>
}

/**
 * ST-07: what a key's label says on 组合键 in `scope` (ST-06's `labelReading` for each combo on it): one combo its
 * action (未设置 when it has none, never 无组合: the combo is there); several how many, marked when any of them is the
 * app's own (◆) or stopped (⊘); in 全局 ◇N, the apps that set any of them their own. `source` is the one combo's.
 */
export function comboReading(model: DSControlModel, items: BindingItem[], scope: Scope) {
  // A combo that does nothing here says 未设置, as 手柄's labels do.
  const none = t('keys.overview.empty.status')
  if (!items.length) return { text: t('combos.overview.empty.status'), quiet: true, source: '', count: 0 }
  if (items.length === 1) {
    const { text, mark, quiet, source } = labelReading(model, items[0], scope)
    return { text: text || none, mark, quiet, source, count: 1 }
  }
  const text = t('combos.overview.count.status', { count: items.length })
  const readings = items.map(item => labelReading(model, item, scope).reading)
  if (!scope) {
    const apps = new Set(differences(model.fullDraft!, items.map(item => item.path), null).map(each => each.app)).size
    return { text, mark: apps ? <DiffMark state="set" apps={apps} /> : undefined, source: t('profile.global.name'), count: items.length }
  }
  const own = readings.some(reading => reading.state === 'own'), off = readings.every(reading => reading.state === 'off')
  return { text, mark: off ? <DiffMark state="off" /> : own ? <DiffMark state="own" /> : undefined, quiet: !own && !off,
    source: own ? model.appName(scope) : t('binding.app.follows.status'), count: items.length }
}
/** Design 13: pick the kind first, then record it on the controller (or click it), then pick an action. */
function ComboRecorder({ model, from, target, onClose }: { model: DSControlModel; from?: string; target: { allowedActions: string[] }; onClose: () => void }) {
  const [kind, setKind] = useState<RecordKind>(() => from ? parseCombo(pathKey(from)).gesture : 'seq')
  const [key, setKey] = useState<string | null>(null)
  const [message, setMessage] = useState<string | null>(null)
  const [selection, setSelection] = useState<BindingSelection>(() => makeSelection('keyboard', target, model.fullDraft!))
  const done = async () => {
    const error = await model.placeCombo(key!, from ? null : selection, from)
    if (error) setMessage(error); else onClose()
  }
  return <Card wide label={from ? t('combos.rerecord.title') : t('combos.new.action')}>
    <RecordStep model={model} kind={kind} onKind={setKind} value={key} onChange={next => { setKey(next); setMessage(null) }} />
    {key && !from && <ActionPicker value={selection} target={target} name={t('combos.new.action')} config={model.fullDraft!} catalog={model.envelope!.catalog} holdAllowed={false} onChange={setSelection} />}
    <Inline>
      {key && <Button kind="primary" onClick={() => void done()}>{from ? t('combos.replace.action') : t('action.add.action')}</Button>}
      <Button onClick={() => { model.cancelRecording(); onClose() }}>{t('action.cancel.action')}</Button>
    </Inline>
    <FieldError>{message}</FieldError>
  </Card>
}

/** What a recording is of: a combo kind, or (PROFILE-VIEW §5, an app's 添加) one key pressed once. */
export type RecordKind = Gesture | 'press'

/**
 * The recording half of 新组合键, shared with the Profile page's 添加: the kind, then the input pressed on the controller
 * (or clicked), shown with its touchpad region. `value` is the trigger key (`tap:cross` for a key pressed once).
 * `press` lists the keys a single press may set and adds the kind 按一下.
 */
export function RecordStep({ model, kind, onKind, value, onChange, press }: {
  model: DSControlModel; kind: RecordKind; onKind: (kind: RecordKind) => void; value: string | null; onChange: (key: string | null) => void; press?: string[]
}) {
  const [message, setMessage] = useState<string | null>(null)
  const [manual, setManual] = useState(false)
  const [waiting, setWaiting] = useState(false)
  const xbox = useXbox()
  const started = useRef<number | null>(null)
  const recording = model.snapshot?.recording
  const named = { ...press && { press: t('profile.add.press.name') }, ...kinds } as Record<RecordKind, string>
  // With 按一下 among them they are not all combos: 按法, as the Profile page calls a way of pressing.
  const label = press ? t('profile.add.kind.label') : t('combos.kind.label')
  const record = async () => {
    onChange(null); setMessage(null); setManual(false)
    started.current = recording?.id ?? 0
    // 按一下 has no kind of its own natively: unguided, one short press records as `tap:<key>`.
    const ok = await model.startRecording(kind === 'press' ? undefined : kind)
    setWaiting(ok)
    if (!ok) setMessage(t('combos.disconnected.status'))
  }
  useEffect(() => () => model.cancelRecording(), []) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (!waiting || !recording || started.current === null || recording.id <= started.current || recording.active) return
    setWaiting(false)
    // 按一下 takes one key of `press`, pressed once; anything else recorded is said, not taken.
    const trigger = recording.trigger, fits = kind !== 'press' || !!trigger?.startsWith('tap:') && !!press?.includes(trigger.slice(4))
    if (trigger && xbox && isXboxStop(trigger)) setMessage(t('xbox.stop.reserved.error'))
    else if (trigger && fits) onChange(trigger)
    else setMessage(trigger ? t('profile.add.press.error') : recording.error ?? t('gesture.cancelled.status'))
  }, [recording, waiting]) // eslint-disable-line react-hooks/exhaustive-deps
  // A touch region has no Xbox counterpart. A Share tap already has a base slot.
  useEffect(() => {
    if (xbox && (kind === 'tap' || value && hasTouchZone(value))) {
      if (waiting) { model.cancelRecording(); setWaiting(false) }
      onKind('seq'); onChange(null); setManual(false)
    }
  }, [xbox, kind, value]) // eslint-disable-line react-hooks/exhaustive-deps
  const zone = !xbox && value && /^(tap|hold|double):touchpadQ\d$/.test(value) ? value.split(':') : null
  const pick = <Button onClick={() => { if (waiting) { model.cancelRecording(); setWaiting(false) } setManual(true) }}>{t('combos.pick.action')}</Button>
  return <>
    <Rows><Row title={label} hint={kind === 'press' ? t('profile.add.press.hint') : undefined} help={kindsHelp()}>
      <Segmented label={label} value={kind} disabled={waiting} onChange={id => { onKind(id); onChange(null); setMessage(null); setManual(false) }}
        options={(Object.keys(named) as RecordKind[]).filter(id => !xbox || id !== 'tap').map(id => ({ value: id, label: named[id] }))} />
    </Row></Rows>
    {waiting && <Notice><Circle size={12} aria-hidden="true" /> {t('combos.recording.status', { kind: named[kind] })}</Notice>}
    {!manual && <Inline>
      {!waiting && <Button kind={value ? 'secondary' : 'primary'} icon={value ? <RotateCcw size={14} aria-hidden="true" /> : <Circle size={14} aria-hidden="true" />} onClick={() => void record()}>{t(value ? 'combos.rerecord.action' : 'combos.record.action')}</Button>}
      {pick}
    </Inline>}
    {manual && <ManualInput key={String(xbox)} gesture={kind} press={press} onPick={next => { onChange(next); setManual(false); setMessage(null) }} />}
    {value && <Rows>
      <Row title={t('combos.recorded.label')}><strong>{kind === 'press' ? t('profile.add.pressed.status', { key: comboLabel(value) }) : comboLabel(value)}</strong></Row>
      {zone && <Row title={t('combos.touchpad.label')}>
        <Select label={t('combos.touchpad.label')} value={zone[1]} onValueChange={next => onChange(`${zone[0]}:${next}`)}>
          {(touchRegions[`touchpadQ${value.slice(-1)}`] ?? touchRegions.touchpadQ1).map(id => <option key={id} value={id}>{inputName(id)}</option>)}
        </Select>
      </Row>}
    </Rows>}
    <FieldError>{message}</FieldError>
  </>
}

/** Clicking instead of pressing, for when no controller is at hand. */
function ManualInput({ gesture, press, onPick }: { gesture: RecordKind; press?: string[]; onPick: (key: string) => void }) {
  const [prefix, setPrefix] = useState('l1+l2')
  const [inputs, setInputs] = useState<string[]>([])
  const xbox = useXbox()
  const choices = gesture === 'press' ? press ?? [] : gesture === 'seq' ? [...buttons, ...sticks].filter(id => !prefix.split('+').includes(id)) : gesture === 'chord' ? buttons
    : gesture === 'tap' ? zones.filter(id => id !== 'touchpad') : [...buttons, ...(xbox ? ['touchpad'] : zones)]
  const one = gesture === 'press' || gesture === 'hold' || gesture === 'double' || gesture === 'tap'
  const pick = (id: string) => setInputs(current => one ? [id] : gesture === 'seq' ? [...current, id].slice(0, 16)
    : current.includes(id) ? current.filter(item => item !== id) : [...current, id].slice(0, 4))
  const ordered = gesture === 'chord' ? [...inputs].sort((a, b) => buttons.indexOf(a) - buttons.indexOf(b)) : inputs
  const key = inputs.length ? comboKey({ gesture: gesture === 'press' ? 'tap' : gesture, prefix: prefix.split('+'), inputs: ordered }) : null
  const stop = xbox && key && isXboxStop(key)
  const ready = !stop && (gesture === 'chord' ? inputs.length >= 2 : inputs.length >= 1)
  return <>
    {gesture === 'seq' && <Rows><Row title={t('combos.prefix.label')}>
      <Select label={t('combos.prefix.label')} value={prefix} onValueChange={next => { setPrefix(next); setInputs([]) }}>
        {prefixes.map(keys => <option key={keys.join('+')} value={keys.join('+')}>{t('combo.hold.status', { input: keys.map(inputName).join('+') })}</option>)}
      </Select>
    </Row></Rows>}
    <Inline label={gesture === 'seq' ? t('combos.pick.next.hint') : t('combos.pick.hint')}>
      {choices.map(id => <Button key={id} aria-pressed={inputs.includes(id)} onClick={() => pick(id)}>{inputName(id)}</Button>)}
      {gesture === 'seq' && <IconButton label={t('combos.pick.undo.label')} icon={<Delete size={14} aria-hidden="true" />} disabled={!inputs.length} onClick={() => setInputs(current => current.slice(0, -1))} />}
    </Inline>
    {stop && <FieldError>{t('xbox.stop.reserved.error')}</FieldError>}
    <Inline><Button kind="primary" disabled={!ready} onClick={() => key && onPick(key)}>{key ? t('combos.use.action', { combo: comboLabel(key) }) : t('combos.pick.first.hint')}</Button></Inline>
  </>
}
