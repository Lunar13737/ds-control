// TASTE-501 · 键位 · 手柄: the overview (design.md §3.6 总览图). The controller stands on the slab; every key it can bind
// has a label along the slab's edges saying what it does in the layer shown (单按 / 按住 L1 / 长按); a label with the focus
// draws a line to its part. Enter (or a click, on the label or the part) opens the editing drawer, which holds everything
// the old one-row-per-key list could change.
// ST-06 (STAGE §4.1): a board (整幅展示): the slab covers the page, the labels are two straight columns by hand. Under the
// controller its current result (the key pointed at, in this layer and scope, and where that comes from). The scope is the
// profile the page edits (全局 or an app, `model.profile`); switching it keeps the layer, the labels' places and the key
// shown. In an app the labels say which keys are its own (◆), stopped there (⊘) or only inherited (quieter); the count of
// differences opens their list, each row going to that key's drawer.
import { computersAction } from '../wheel/computers'
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { Ban, Diamond } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { slotInput, type ControllerInputId } from '../contracts'
import { comboLabel, parseCombo } from '../core/combos'
import { isXbox } from '../core/controllerFamily'
import { canUseViewDictation } from '../core/xboxGestures'
import { physicalInput } from '../core/controllerSurfaces'
import { Button, Drawer, Hint, OpenRow, OptionGroup, OverviewFigure, Rows, Segmented, labelsReach, useSlabGeometry, type KeyLabel } from '../blocks'
import { BindingEditor, actionText, useBindingApps, type BindingItem } from './BindingCards'
import { differences, readKey, type KeyDifference, type KeyReading, type Scope } from '../core/keyScope'
import { windowLayout } from '../shell/windowLayout'
import { ControllerWorkspace, ResetViewButton, useControllerStand } from './ControllerWorkspace'
import { ScenePalette } from './ScenePalette'
import { PadKey, isPadKey } from './input-icons/KeyGlyph'
import { usePadButton, usePadCue } from '../pad/PadLayer'
import { effective, selfApp } from '../core/profiles'
import { t } from '../i18n'
import './keys-overview.css'

export type KeyLayer = 'tap' | 'l1' | 'hold'
export const keyLayers: readonly KeyLayer[] = ['tap', 'l1', 'hold']

/** Which column a key's label stands in, top to bottom: the left thumb's keys left, the right thumb's right (PADUI §4.0). */
const leftKeys = ['l2', 'l1', 'create', 'up', 'left', 'right', 'down', 'touchpad', 'touchpadHold', 'l3', 'leftStick']
const rightKeys = ['r2', 'r1', 'options', 'optionsHold', 'triangle', 'circle', 'square', 'cross', 'home', 'r3', 'rightStick', 'rightStickUp', 'rightStickDown']
/** Keys a long press can be given as a combo (`hold:<key>`); Options and the touchpad have their own long-press slots. */
const holdKeys = ['cross', 'circle', 'square', 'triangle', 'create', 'r1', 'l3', 'home', 'up', 'down', 'left', 'right']

/** The key a binding belongs to: the slot (`base.optionsHold` → optionsHold) or the input held (`triggers.hold:cross` → cross). */
export const keyOf = (path: string): string => path.startsWith('triggers.') ? parseCombo(path.slice('triggers.'.length)).inputs[0] : path.slice(path.indexOf('.') + 1)

export const inputOf = (key: string): ControllerInputId | undefined =>
  key === 'leftStick' ? 'leftStickClick' : key === 'rightStick' ? 'rightStickClick' : slotInput[key]
export const glyphOf = (key: string) => {
  if (key === 'leftStick') return <PadKey id="l3" motion={key} />
  if (key === 'rightStick' || key === 'rightStickUp' || key === 'rightStickDown') return <PadKey id="r3" motion={key} />
  const pad = key === 'home' ? 'ps' : key.replace(/Hold$/, '')
  return isPadKey(pad) ? <PadKey id={pad} /> : null
}

/**
 * The bindings of one layer, from the page's lists: 单按 the plain keys, 按住 L1 the L1 slots, 长按 the two long-press
 * slots and one `hold:<key>` combo per key (the existing one, with its own seconds, or a new one).
 */
export function layerItems(model: DSControlModel, layer: KeyLayer, lists: { base: BindingItem[]; macro: BindingItem[] }): BindingItem[] {
  if (layer === 'tap') return lists.base.filter(item => !item.path.endsWith('Hold'))
  if (layer === 'l1') return lists.macro
  const config = model.fullDraft!, catalog = model.envelope!.catalog
  const actions = [...catalog.actions.map(item => item.id).filter(id => id !== 'dictation' && id !== computersAction), ...Object.keys(config.macros).filter(id => id.startsWith('user:'))]
  const triggers = Object.keys({ ...config.triggers, ...Object.assign({}, ...Object.values(config.apps ?? {}).map(layer => layer.triggers ?? {})) })
  const held = holdKeys.map(key => {
    const existing = triggers.find(trigger => { const combo = parseCombo(trigger); return combo.gesture === 'hold' && !combo.prefix.length && combo.inputs.length === 1 && combo.inputs[0] === key })
    const trigger = existing ?? `hold:${key}`, name = existing ? comboLabel(existing) : t('keys.hold.name', { key: comboLabel(`tap:${key}`) })
    const note = !isXbox() ? undefined : key === 'create' ? t('xbox.standard.voiceOverride.hint')
      : key === 'r1' && !existing ? catalog.readOnlyGestures.find(gesture => gesture.id === 'r1Switcher')?.description : undefined
    return { path: `triggers.${trigger}`, label: name, name, search: name, target: { allowedActions: actions }, holdAllowed: false, note }
  })
  return [...lists.base.filter(item => item.path.endsWith('Hold')), ...held]
}

/** The row under the labels (the switches), for deciding whether the columns need the short pitch. */
const belowRoom = 56

/**
 * Whether a board's label columns take the short pitch: a short window (ST-01: `pitch === 46`), or one where `rows`
 * labels at 52 would leave no room for the row under them. ST-07: 组合键 stands on the same board and asks the same.
 */
export function boardCompact(geometry: ReturnType<typeof useSlabGeometry>, rows: number): boolean {
  return !!geometry && (windowLayout(geometry.frame.width, geometry.frame.height, { l: 0, r: 0 }).keys.pitch === 46
    || labelsReach(geometry.at, rows) + belowRoom > geometry.frame.height)
}

/** How the keys page reads the scope: the one shown (and edited), the app the switch goes to, and the switch. */
export interface KeyScope {
  /** `null`: 全局. */
  scope: Scope
  /** The app the scope switch offers beside 全局: the one shown, else the last one shown, else the app in front, else the first. */
  app: string | null
  setScope: (next: Scope) => void
}
/** ST-06: the scope is `model.profile` (the same one the 方案 mark and 方案 page choose); this only remembers the last app. */
export function useKeyScope(model: DSControlModel): KeyScope {
  const apps = Object.keys(model.fullDraft?.apps ?? {}).sort((a, b) => model.appName(a).localeCompare(model.appName(b)))
  const [last, setLast] = useState<string | null>(null)
  useEffect(() => { if (model.profile) setLast(model.profile) }, [model.profile])
  const pick = (id: string | null | undefined) => id && apps.includes(id) ? id : null
  const app = pick(model.profile) ?? pick(last) ?? pick(model.frontProfile) ?? apps[0] ?? null
  return { scope: model.profile, app, setScope: model.chooseKeyProfile }
}

/** ST-06: the paths every layer of the overview shows, in the labels' order (left column, then right), for counting differences. */
export function overviewPaths(model: DSControlModel, lists: { base: BindingItem[]; macro: BindingItem[] }): { layer: KeyLayer; item: BindingItem }[] {
  return keyLayers.flatMap(layer => { const { left, right } = columns(layerItems(model, layer, lists)); return [...left, ...right].map(item => ({ layer, item })) })
}

/** The labels' two columns, by hand: a key in no column (a slot this file does not know yet) goes on the shorter side. */
function columns(items: BindingItem[]) {
  const byKey = new Map(items.map(item => [keyOf(item.path), item]))
  const column = (keys: string[]) => keys.filter(key => byKey.has(key)).map(key => byKey.get(key)!)
  const left = column(leftKeys), right = column(rightKeys)
  for (const item of items) if (!leftKeys.includes(keyOf(item.path)) && !rightKeys.includes(keyOf(item.path))) (left.length <= right.length ? left : right).push(item)
  return { left, right }
}

/** The difference marks: a shape, read as its words (its own ◆, stopped ⊘; in 全局 ◇ and how many apps set their own). */
export const DiffMark = ({ state, apps = 0 }: { state: KeyReading['state']; apps?: number }) => apps
  ? <span className="keys-diff" data-diff="apps" role="img" aria-label={t('keys.overview.apps.label', { count: apps })}><Diamond size={12} aria-hidden="true" />{apps}</span>
  : state === 'own'
  ? <span className="keys-diff" data-diff="own" role="img" aria-label={t('keys.scope.own.label')}><Diamond size={12} aria-hidden="true" /></span>
  : state === 'off' ? <span className="keys-diff" data-diff="off" role="img" aria-label={t('keys.scope.off.label')}><Ban size={14} aria-hidden="true" /></span> : null

/** What a label says in `scope`, and its mark: in 全局 the apps that set their own; in an app ◆ / ⊘, an inherited one quieter. */
export function labelReading(model: DSControlModel, item: BindingItem, scope: Scope): { text: string; mark?: ReactNode; quiet?: boolean; reading: KeyReading; source: string } {
  const config = model.fullDraft!
  // The sticks are only DS Control's: outside its own profile they say what DS Control does (as the old label did), unmarked.
  if (item.selfOnly && scope !== selfApp) {
    const reading = readKey(config, item.path, selfApp)
    return { text: actionText(model, reading.action), reading, source: model.appName(selfApp) }
  }
  const reading = readKey(config, item.path, scope), source = sourceOf(model, reading, scope)
  // These holds are supplied by the runtime, not saved as combos. Keep the
  // editable action and per-app differences intact when showing their effect.
  if (isXbox() && reading.state === 'unset' && item.path.startsWith('triggers.hold:')) {
    const { inputs } = parseCombo(item.path.slice('triggers.'.length))
    const key = inputs.length === 1 ? inputs[0] : undefined
    const fallback = key === 'create' && canUseViewDictation(effective(config, scope))
      ? t('app.config.catalog.dictation.name')
      : key === 'r1' && model.envelope!.catalog.readOnlyGestures.some(gesture => gesture.id === 'r1Switcher')
        ? t('app.config.catalog.cmd_tab.name') : undefined
    if (fallback) return {
      text: fallback, reading, source: t('combos.factory.status'), quiet: !!scope,
      mark: !scope && reading.apps ? <DiffMark state={reading.state} apps={reading.apps} /> : undefined,
    }
  }
  if (!scope) return { text: actionText(model, reading.global), reading, source, mark: reading.apps ? <DiffMark state={reading.state} apps={reading.apps} /> : undefined }
  if (reading.state === 'off') return { text: t('keys.scope.off.status'), reading, source, mark: <DiffMark state="off" /> }
  if (reading.state === 'own') return { text: actionText(model, reading.action), reading, source, mark: <DiffMark state="own" /> }
  return { text: actionText(model, reading.action), reading, source, quiet: reading.state === 'inherited' }
}

/** Where a key's result comes from, for the line over it: 全局, 全局未设, 沿用全局, or the app's own (with what 全局 does). */
function sourceOf(model: DSControlModel, reading: KeyReading, scope: Scope): string {
  const global = actionText(model, reading.global) || t('keys.overview.empty.status')
  switch (reading.state) {
    case 'unset': return scope ? t('keys.scope.unset.status') : t('keys.scope.globalUnset.status')
    case 'set': return t('profile.global.name')
    case 'inherited': return t('binding.app.follows.status')
    case 'own': return t('keys.scope.ownSource.status', { app: model.appName(scope!), global })
    case 'off': return t('keys.scope.offSource.status', { app: model.appName(scope!), global })
  }
}

/** The overview: labels on both edges, the layer switch under the controller, the drawer for the key chosen. */
export function KeyOverview({ model, lists, active = true, onAll }: {
  model: DSControlModel; lists: { base: BindingItem[]; macro: BindingItem[] }
  /** Whether this section is the one shown: only then does □ belong to it. */
  active?: boolean
  /** ST-06: every difference of a profile, combos and macros included (the 方案 section). */
  onAll?: (closeList: () => void) => void
}) {
  const [layer, setLayer] = useState<KeyLayer>('tap')
  const [open, setOpen] = useState<string | null>(null)
  // The label with the focus: its part lights on the model (the mark is the part's own shape).
  const [pointed, setPointed] = useState<string | null>(null)
  // ST-06: the key the result under the controller is about: the last one pointed at, kept while the focus goes down to
  // the switches, so switching scope or layer shows the same key's other result.
  const [shownKey, setShownKey] = useState<string | null>(null)
  const [listing, setListing] = useState(false)
  const cue = usePadCue()
  const chooseLayer = (next: KeyLayer) => {
    if (next !== layer) model.leaveKeys(() => { setLayer(next); setOpen(null) })
  }
  const { scope, app, setScope } = useKeyScope(model)
  // □ switches to the next layer (单按 → 按住 L1 → 长按 → 单按) while the overview is up; with a drawer open it keeps its own mapping.
  usePadButton('square', active && !open && !listing ? () => { chooseLayer(keyLayers[(keyLayers.indexOf(layer) + 1) % keyLayers.length]); cue('select') } : null)
  const apps = useBindingApps(model)
  const geometry = useSlabGeometry()
  // R3-09: while the appearance sheet is open the controller moves up just enough to stand clear of it.
  const [lift, setLift] = useState(0)
  const stand = useControllerStand(lift, active)
  const sheet = useRef<DOMRect | null>(null)
  const clear = () => {
    const stage = document.querySelector('.ds-stage')?.getBoundingClientRect(), panel = sheet.current
    if (!panel || !stage || !stand.rest) { setLift(0); return }
    setLift(Math.max(0, Math.round(stage.top + stand.rest.top + stand.rest.height - panel.top + 8)))
  }
  const making = (panel: DOMRect | null) => { sheet.current = panel; clear() }
  // The slab settles after a resize, later than the sheet measures itself.
  useEffect(clear, [stand.rest?.top, stand.rest?.height])   // eslint-disable-line react-hooks/exhaustive-deps -- reads the latest through refs
  const point = (id: string | null) => { setPointed(id); if (id) setShownKey(keyOf(id)) }
  const items = layerItems(model, layer, lists)
  const { left, right } = columns(items)
  const compact = boardCompact(geometry, Math.max(left.length, right.length))
  const shown = open ? items.find(item => item.path === open) : undefined
  const label = (item: BindingItem): KeyLabel => {
    const key = keyOf(item.path), input = inputOf(key), { text, mark, quiet } = labelReading(model, item, scope)
    return { id: item.path, glyph: glyphOf(key), text, mark, quiet, anchor: input ? stand.anchor(input) : undefined }
  }
  const pick = (input: ControllerInputId) => {
    const item = items.find(each => { const own = inputOf(keyOf(each.path)); return own && physicalInput(own) === physicalInput(input) })
    if (item) setOpen(item.path)
  }
  // The differences of the scope over every layer the overview shows (not only the one shown): the count and its list.
  // The sticks are DS Control's alone: they are differences only of its own profile.
  const every = overviewPaths(model, lists).filter(each => scope === selfApp || !each.item.selfOnly)
  const diffs = differences(model.fullDraft!, every.map(each => each.item.path), scope,
    ids => ids.sort((a, b) => model.appName(a).localeCompare(model.appName(b))))
  const scopeName = scope ? model.appName(scope) : t('profile.global.name')
  const layerName = t.of('keys.layer', `${layer}.name`)
  const current = shownKey ? items.find(item => keyOf(item.path) === shownKey) : undefined
  const result = current ? (() => {
    const { text, reading, source } = labelReading(model, current, scope)
    return <>
      <small>{t('keys.result.line', { key: current.name, layer: layerName, source })}</small>
      <strong data-empty={text ? undefined : ''}>{text || (reading.state === 'off' ? t('keys.scope.off.status') : t('keys.overview.empty.status'))}</strong>
    </>
  })() : <>
    <small>{t('keys.result.scope.line', { layer: layerName, scope: scopeName })}</small>
    <strong>{scope ? t('keys.diff.count.action', { count: diffs.length }) : t('keys.diff.apps.action', { count: diffs.length })}</strong>
  </>
  const listTitle = scope ? t('keys.diff.app.title', { app: scopeName }) : t('keys.diff.global.title')
  const goTo = (diff: KeyDifference) => {
    const at = every.find(each => each.item.path === diff.path)
    if (!at) return
    // Keep the calling row mounted so Back restores its focus and scroll position.
    const visit = () => { setLayer(at.layer); setShownKey(keyOf(diff.path)); setOpen(diff.path) }
    if (at.layer === layer) visit()
    else model.leaveKeys(visit)
  }
  const scopes = app ? [{ value: '', label: t('profile.global.name') }, { value: app, label: shortName(model.appName(app)), name: model.appName(app), title: model.appName(app) }] : null
  return <>
    <OverviewFigure board={active} compact={compact}
      label={t('keys.overview.label')}
      figure={<ControllerWorkspace model={model} stand={stand} onPick={pick} pointed={pointed ? inputOf(keyOf(pointed)) ?? null : null} open={open ? inputOf(keyOf(open)) ?? null : null}
        caption={<div className="keys-result" aria-live="off">{result}</div>} />}
      left={left.map(label)} right={right.map(label)} empty={t('keys.overview.empty.status')}
      onPoint={point}
      onOpen={setOpen}
      below={<>
        <Segmented label={t('keys.layer.label')} value={layer} onChange={chooseLayer}
          options={keyLayers.map(id => ({ value: id, label: t.of('keys.layer', `${id}.name`) }))} />
        {scopes && <Segmented label={t('keys.scope.label')} value={scope ?? ''} options={scopes}
          onChange={next => { setScope(next || null); cue('select') }} />}
        <Button kind="quiet" aria-haspopup="dialog" onClick={() => setListing(true)}>
          {scope ? t('keys.diff.count.action', { count: diffs.length }) : t('keys.diff.apps.action', { count: diffs.length })}</Button>
        <ScenePalette model={model} onOpen={making} />
        <ResetViewButton stand={stand} />
      </>} />
    {listing && <Drawer title={listTitle} onClose={() => setListing(false)}>
      <DiffList model={model} diffs={diffs} every={every} scope={scope} onOpen={goTo} />
      {onAll && <Button onClick={() => onAll(() => setListing(false))}>{t('keys.diff.all.action')}</Button>}
    </Drawer>}
    {shown && <Drawer key={shown.path} title={shown.name} back={listing ? listTitle : undefined} onClose={() => setOpen(null)}>
      <BindingEditor model={model} item={shown} prefix={t.of('keys.layer', `${layer}.name`)} apps={apps} back={shown.name} />
    </Drawer>}
    {apps.picker}
  </>
}

/** A Segmented option is at most 6 wide (docs/ui-rules.md §选择): a longer app name is cut there, whole in its tooltip and name. */
export const shortName = (name: string) => {
  let width = 0, out = ''
  for (const char of name) {
    width += char.charCodeAt(0) > 0xff ? 1 : 0.5
    if (width > 6) return out + '…'
    if (width <= 5) out += char // The ellipsis itself takes a full unit.
  }
  return name
}

/** ST-06: the differences, one group per layer, in the labels' order; each row its key, what it does here and what 全局 does. */
function DiffList({ model, diffs, every, scope, onOpen }: { model: DSControlModel; diffs: KeyDifference[]; every: { layer: KeyLayer; item: BindingItem }[]; scope: Scope
  onOpen: (diff: KeyDifference) => void }) {
  if (!diffs.length) return <Hint>{scope ? t('keys.diff.none.hint') : t('keys.diff.apps.none.hint')}</Hint>
  const word = (action: string) => actionText(model, action) || t('keys.overview.empty.status')
  return <>{keyLayers.map(layer => {
    const rows = diffs.filter(diff => every.some(each => each.layer === layer && each.item.path === diff.path))
    return rows.length ? <OptionGroup key={layer} title={t.of('keys.layer', `${layer}.name`)}><Rows>{rows.map(diff => {
      const item = every.find(each => each.item.path === diff.path)!.item, here = diff.reading.state === 'off' ? t('keys.scope.off.status') : word(diff.reading.action)
      return <OpenRow key={`${diff.app}|${diff.path}`} title={scope ? item.name : t('keys.diff.row.title', { key: item.name, app: model.appName(diff.app) })}
        value={t('keys.diff.row.status', { here, global: word(diff.reading.global) })} stack onOpen={() => onOpen(diff)} />
    })}</Rows></OptionGroup> : null
  })}</>
}
