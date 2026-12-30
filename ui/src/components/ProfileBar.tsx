import { isXbox } from '../core/controllerFamily'
import { hasTouchZone } from '../core/xboxGestures'
import { useEffect, useMemo, useState } from 'react'
import { Copy, RotateCcw, Upload } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { isKeyPlan, slotInput, type Config, type ControllerInputId } from '../contracts'
import { decodeOpenAction, decodeTextAction } from '../bindings'
import { AddButton, Button, DeleteButton, Drawer, IconButton, ListDetail, OpenRow, Rows, Switch, listDetailSlab, useSlabGeometry, type SlabPlace } from '../blocks'
import { Tag } from '../blocks/tag'
import { ShortcutLabel, SymbolLabel, actionLabel } from './input-icons'
import { inputSymbol, slotSymbol } from './input-icons/registry'
import { InstalledAppPicker } from './InstalledAppPicker'
import { comboLabel, inputName } from '../core/combos'
import { entryInput, entrySide, profileEntries, type EntryPattern, type ProfileEntry } from '../core/profileEntries'
import { useKeyFacts, type KeyFactsState } from '../hooks/useKeyFacts'
import { physicalInput } from '../core/controllerSurfaces'
import { boardColumns, textUnits, twoLines } from '../core/callouts'
import { ControllerFigure, type Callout } from './ControllerFigure'
import { profileOff, selfApp } from '../core/profiles'
import { SetupImportButton, useSetup } from '../setup/SetupPanel'
import { KeyGlyph } from './input-icons/KeyGlyph'
import { glyphOf } from './KeyOverview'
import { t } from '../i18n'
import './profile-view.css'

/** How a key is pressed, as a tag after what it does; a plain press says nothing (design.md §3.15.4). */
const patternNames: Record<EntryPattern, string> = {
  press: '', double: t('combos.kind.double.name'), hold: t('combos.kind.hold.name'), get l1() { return t('combo.hold.status', { input: t('keycap.pad.l1.name') }) },
  chord: t('combos.kind.chord.name'), seq: t('combos.kind.seq.name'), get touch() { return t('combos.kind.touchpad.name') },
}
/** The key's icon; for a chord, a sequence or a region, how it is pressed. */
function EntryKey({ entry }: { entry: ProfileEntry }) {
  if (entry.combo) return <span className="profile-call-combo">{comboLabel(entry.combo)}</span>
  // The key cap alone where there is one (as on the 手柄 page's labels): the line already says where it is.
  const cap = glyphOf(entry.key)
  if (cap) return <span className="profile-call-key" title={inputName(entry.key)}>{cap}</span>
  return <SymbolLabel symbol={Object.hasOwn(slotInput, entry.key) ? slotSymbol(entry.key, inputName(entry.key)) : inputSymbol(entry.key, inputName(entry.key))} />
}
/**
 * What the key does, in words only (§3.15.4: no shortcut). A shortcut bound with no name of its own has nothing else to
 * say what it does, so it is that shortcut; typed text is the text, an opened target is the target. §3.15.5: two lines
 * of at most `line` characters, the press tag at the end of the second; longer words are cut, whole on hover.
 */
function EntryAction({ action, config, model, line, tag }: { action: string; config: Config; model: DSControlModel; line: number; tag?: string }) {
  const plan = action.startsWith('binding:') ? config.macros[action] : undefined
  const tagged = tag ? <> <Tag tone="soft" inline>{tag}</Tag></> : null
  if (isKeyPlan(plan)) return <span className="profile-call-text"><ShortcutLabel plan={plan} />{tagged}</span>
  const text = decodeTextAction(action), opened = decodeOpenAction(action)
  const words = text !== null ? `“${text}”` : opened ?? actionLabel(action, model.envelope!.catalog)
  return <span className="profile-call-text" title={words}>{twoLines(words, line, tag ? textUnits(tag) + 1 : 0)}{tagged}</span>
}

/** The profiles there are, Global first, then the apps by name. */
const profilesOf = (model: DSControlModel) => Object.keys(model.fullDraft?.apps ?? {}).sort((a, b) => model.appName(a).localeCompare(model.appName(b)))

/**
 * TASTE-403: which profile the keys page edits, as one mark at the right end of its section bar (「方案 全局」). It holds
 * for 手柄 and 组合键, so they say whose keys they show without a line of their own; PF-01: not on 方案, which is the
 * choosing itself. ✕ / a click opens a drawer with Global and each app's profile; choosing one closes it.
 */
export function ProfileMark({ model }: { model: DSControlModel }) {
  const [open, setOpen] = useState(false)
  const { profile } = model
  if (!model.fullDraft) return null
  const name = profile ? model.appName(profile) : t('profile.global.name')
  const choose = (id: string | null) => {
    if (id === profile) setOpen(false)
    else model.chooseKeyProfile(id, () => setOpen(false))
  }
  return <>
    <Button kind="quiet" className="profile-mark" aria-label={t('profile.mark.current.label', { name })} aria-haspopup="dialog" onClick={() => setOpen(true)}>
      {t('profile.mark.label')}<b>{name}</b>{profileOff(model.fullDraft, profile) && <Tag tone="line">{t('profile.off.status')}</Tag>}
    </Button>
    {open && <Drawer title={t('profile.choose.title')} onClose={() => setOpen(false)}>
      <Rows>{[null, ...profilesOf(model)].map(id => <OpenRow key={id ?? ''} title={id ? model.appName(id) : t('profile.global.name')} current={id === profile}
        value={profileOff(model.fullDraft, id) ? t('profile.off.status') : model.frontProfile === id ? t('profile.front.label') : undefined} onOpen={() => choose(id)} />)}</Rows>
    </Drawer>}
  </>
}

/** §3.15.5: the list 220 wide, 190 in the smallest window (a long name is cut, whole on hover and on the board); the slab stands where that list leaves it. */
const narrowWindow = 1100
export const profileListWidth = (width: number) => width < narrowWindow ? 190 : 220
type Place = Extract<SlabPlace, (...args: never[]) => unknown>
const wideSlab = listDetailSlab(220) as Place, narrowSlab = listDetailSlab(190) as Place
export const profileSlab: SlabPlace = (frame, lean) => frame.width < narrowWindow ? narrowSlab(frame, lean) : wideSlab(frame, lean)

/** The app's mark in the list: its own icon; without one its first letter on a tile (Global 全, DS Control DS). */
function AppMark({ id, name, icon }: { id: string | null; name: string; icon?: string }) {
  if (icon) return <img className="profile-app-icon" src={icon} alt="" aria-hidden="true" />
  return <span className="profile-app-mark" aria-hidden="true">{id === null ? t('profile.global.mark') : id === selfApp ? 'DS' : Array.from(name)[0]?.toUpperCase()}</span>
}

/**
 * PF-01 (design.md §3.15): every profile in one list, and on the slab the one the focus is on: its name, its round
 * actions, the controller with the keys it changes. One level: nothing opens, nothing to come back from. ✕ on a row is
 * 改键位 (this profile becomes the one the keys page edits, and the page turns to 手柄); △ exports it.
 */
export function ProfilePanel({ model, onEdit, onBoard }: { model: DSControlModel; onEdit: () => void; onBoard?: (scope: string | null) => void }) {
  const { listApplications, loadAppIcons, setProfile, profile } = model
  const [picking, setPicking] = useState<{ kind: 'new' } | { kind: 'copy'; from: string | null } | null>(null)
  // The profile on the board: the row the focus or the mouse is on, at first the one being edited.
  const [shown, setShown] = useState<string | null>(profile)
  const geometry = useSlabGeometry(), width = geometry?.frame.width ?? 1180
  // The front app can change while the window is away; the native scan itself is cached.
  useEffect(() => {
    void listApplications()
    const again = () => { void listApplications(true) }
    window.addEventListener('focus', again)
    return () => window.removeEventListener('focus', again)
  }, [listApplications])
  const config = model.fullDraft, stale = !!profile && !config?.apps?.[profile]
  useEffect(() => { if (stale) setProfile(null) }, [stale, setProfile])
  const apps = profilesOf(model), listed = apps.join('\n')
  useEffect(() => { loadAppIcons(listed ? listed.split('\n') : []) }, [listed, loadAppIcons])
  // AC-COVER B2: which keys each profile sets is native's answer for the draft; nothing is drawn until it comes.
  const facts = useKeyFacts(model)
  const board = shown && !config?.apps?.[shown] ? null : shown
  useEffect(() => onBoard?.(board), [board, onBoard])
  if (!config || !model.envelope) return null
  const profiles = apps
  const name = (id: string | null) => id ? model.appName(id) : t('profile.global.name')
  const off = (id: string | null) => profileOff(config, id)
  // Global is in use while the front app has no profile of its own, or its profile is turned off.
  const inUse = (id: string | null) => id ? model.frontProfile === id && !off(id) : !model.frontProfile || !config.apps?.[model.frontProfile] || off(model.frontProfile)
  const edit = (id: string | null) => model.chooseKeyProfile(id, onEdit)
  // Issue 32: the board is not a stop for the controller, so an app's switch is also in its row's Options menu.
  const turn = (id: string | null) => id && id !== selfApp ? t(off(id) ? 'profile.on.action' : 'profile.off.action') : null
  const hints = (id: string | null) => [`ud:${t('profile.next.action')}`, `confirm:${t('profile.edit.action')}`, turn(id) && `options:${turn(id)}`, `back:${t('pad.hint.sections.action')}`].filter(Boolean).join(';')
  const list = <Rows label={t('profile.list.label')}>
    {[null, ...profiles].map(id => <OpenRow key={id ?? ''} bare stack={inUse(id) || off(id)} current={id === board} padHints={hints(id)} options={turn(id) ? [{ label: turn(id)!, onSelect: () => void model.setProfileEnabled(id!, off(id)) }] : undefined} onPoint={() => setShown(id)} onOpen={() => edit(id)}
      title={<span className="profile-entry" data-off={off(id) || undefined}><AppMark id={id} name={name(id)} icon={id ? model.appIcons[id] : undefined} /><span className="profile-entry-name" title={name(id)}>{name(id)}</span></span>}
      value={off(id) ? <Tag tone="line">{t('profile.off.status')}</Tag> : inUse(id) ? <Tag tone="line">{t('profile.front.label')}</Tag> : undefined} />)}
  </Rows>
  return <section aria-label={t('profile.mark.label')} data-pad-keys={`primary:${t('setup.export.action')}`}>
    <ListDetail listWidth={profileListWidth(width)} detailOn="slab" list={list} bar={<>
      <AddButton onClick={() => setPicking({ kind: 'new' })}>{t('profile.new.action')}</AddButton>
      {/* CFG-SETUP: a Setup or Profile package (folder or zip) with its assets; preview first. */}
      <SetupImportButton model={model} />
    </>} detail={facts && <ProfileBoard model={model} app={board} facts={facts} inUse={inUse(board)} narrow={width < narrowWindow}
      onEdit={() => edit(board)} onCopy={() => setPicking({ kind: 'copy', from: board })} />} />
    {picking && <InstalledAppPicker model={model} title={picking.kind === 'copy' ? t('profile.copyTo.title') : t('profile.new.title')} used={[...profiles, selfApp]}
      onClose={() => setPicking(null)} onPick={app => model.leaveKeys(() => {
        if (picking.kind === 'copy') model.copyProfileTo(picking.from, app)
        else model.createProfile(app)
        setShown(app); setPicking(null)
      })} />}
  </section>
}

/**
 * PF-01 §3.15.4–6: one profile on the slab. Its name and whether it is in use; round actions at the top right; the
 * controller with only the keys this profile changes (Global: from shipped, an app: from Global, DS Control: from its
 * shipped interface keys), each with a line from what it does. Read-only, and not a stop: the controller stays on the list.
 */
function ProfileBoard({ model, app, facts, inUse, narrow, onEdit, onCopy }: {
  model: DSControlModel; app: string | null; facts: KeyFactsState; inUse: boolean; narrow: boolean; onEdit: () => void; onCopy: () => void
}) {
  const setup = useSetup(model)
  const config = model.fullDraft!, own = app === selfApp, off = profileOff(config, app)
  const name = app ? model.appName(app) : t('profile.global.name')
  const entries = profileEntries(app ? facts.layers[app] : facts.global).filter(entry => !isXbox() || !entry.combo || !hasTouchZone(entry.combo))
  const keys = entries.map(entry => entry.key).join(' ')
  const lit = useMemo(() => new Set(keys.split(' ').flatMap(key => { const input = entryInput(key); return input ? [physicalInput(input)] : [] })), [keys])
  // A key's callout stands on its half of the controller, the touchpad's and PS's in the shorter column; what is not one
  // key (a chord, a sequence) goes under the picture.
  const count = (side: 'left' | 'right') => entries.filter(entry => !entry.combo && entrySide(entry.key) === side).length
  const columns = narrow ? boardColumns.narrow : boardColumns.wide
  const shorter = count('left') < count('right') ? 'left' : 'right'
  const callouts: Callout[] = entries.map(entry => {
    const at = entrySide(entry.key), input = entry.combo ? undefined : entryInput(entry.key) as ControllerInputId | undefined
    return { id: entry.path, input, side: !input ? 'bottom' : at === 'bottom' ? shorter : at, content: <>
      <EntryKey entry={entry} />
      <EntryAction action={entry.action} config={config} model={model} line={columns.line} tag={!entry.combo && patternNames[entry.pattern] || undefined} />
    </> }
  })
  const lede = off ? t('profile.off.lede.status') : !entries.length ? undefined : t(!app ? 'profile.global.lede.status' : own ? 'profile.self.lede.status' : 'profile.app.lede.status')
  const empty = t(!app ? 'profile.global.same.status' : own ? 'profile.self.same.status' : 'profile.same.status')
  const exportIt = () => void (app ? setup.exportProfile(app) : model.exportConfig())
  return <article className="profile-board" aria-label={name} data-pad-skip="">
    <header className="profile-board-head">
      <h2 className="profile-board-name" title={name}>{name}</h2>
      {inUse && <Tag tone="solid">{t('profile.front.label')}</Tag>}
      <div className="profile-board-actions">
        {app && !own && <Switch label={t('profile.switch.label', { name })} checked={!off} onChange={on => void model.setProfileEnabled(app, on)} />}
        <Button lit icon={<KeyGlyph glyph="confirm" />} onClick={onEdit}>{t('profile.edit.action')}</Button>
        {!own && <IconButton round outlined label={t('profile.copyTo.label')} icon={<Copy size={18} aria-hidden="true" />} onClick={onCopy} />}
        <IconButton round outlined label={t('setup.export.action')} icon={<Upload size={18} aria-hidden="true" />} disabled={setup.busy}
          data-pad-primary="unwalked" data-pad-cue="detent" onClick={exportIt} />
        {own ? <IconButton round outlined label={t('profile.factory.action')} icon={<RotateCcw size={18} aria-hidden="true" />} disabled={!entries.length} onClick={() => void model.deleteProfile(selfApp)} />
          : app && <DeleteButton round of={name} onClick={() => void model.deleteProfile(app)} />}
      </div>
    </header>
    {lede && <p className="profile-board-lede">{lede}</p>}
    {setup.status && <p className="profile-board-lede" role="status">{setup.status}</p>}
    <ControllerFigure model={model} label={t('profile.entries.label', { app: name })} lit={lit} callouts={callouts} faded={off || !entries.length}
      columns={columns} />
    {!entries.length && <p className="profile-board-empty">{empty}</p>}
  </article>
}

/** Marks an item the current app layer overrides, with a way back to Global. */
export function OverrideMark({ model, path }: { model: DSControlModel; path: string }) {
  if (!model.overridden(path)) return null
  return <Button kind="quiet" title={t('profile.restore.label')} onClick={event => { event.stopPropagation(); model.revert(path) }}>{t('profile.restore.status')}</Button>
}
