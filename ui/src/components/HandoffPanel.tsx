// Several computers, one controller (设置 › 多机切换): the computers and where each stands on the wheel, the pairing
// passphrase, and the ways to switch.
import { useEffect, useRef, useState, type ReactNode } from 'react'
import { slotInput, type Handoff, type HandoffEdge, type HandoffProblem, type HopComputer } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import {
  AddButton, Button, ChoiceRow, CopyButton, DeleteButton, FieldError, Hint, Inline, LayerRow, OpenRow, OptionGroup, Row, Rows, SettingsColumn, TextField,
  closeLayer, openLayer, useLeaveLayer, type ContextItem, type HelpTopic,
} from '../blocks'
import { InputLabel } from './input-icons'
import { usePadCue } from '../pad/PadLayer'
import { t } from '../i18n'
import { about } from '../settings/context'
import { openSettings } from '../settings/open'
import { useOptionPage } from '../settings/optionPage'
import { slotLayout, type WheelSlot } from '../core/wheel'
import { mainWheel } from '../contracts/wheel'
import { computerCells, computerPlaces, computersWrites, hasComputers, mostComputers, moved } from '../wheel/computers'
import { WheelRing } from '../wheel/Ring'
import { SymbolGlyph } from '../wheel/symbol'
import { SymbolGrid } from '../wheel/SymbolGrid'
import { specOf } from '../wheel/wheels'
import '../wheel/wheel-view.css'
import '../settings/diagrams'

const edges: ReadonlyArray<readonly [HandoffEdge, string]> = [['none', t('handoff.edge.none.name')], ['left', t('handoff.edge.left.name')], ['right', t('handoff.edge.right.name')], ['top', t('handoff.edge.top.name')], ['bottom', t('handoff.edge.bottom.name')]]
/** HANDOFF-RECONNECT: what the state line says, and what to do, for each reason two computers do not link. */
const problemText: Record<HandoffProblem, readonly [string, string]> = {
  passphrase: [t('handoff.problem.passphrase.status'), t('handoff.problem.passphrase.hint')],
  refused: [t('handoff.problem.refused.status'), t('handoff.problem.refused.hint')],
  unreachable: [t('handoff.problem.unreachable.status'), t('handoff.problem.unreachable.hint')],
  denied: [t('handoff.problem.denied.status'), t('handoff.problem.denied.hint')],
  cipher: [t('handoff.problem.cipher.status'), t('handoff.problem.cipher.hint')],
}
const minimumPassphrase = 8
/** 20 characters from an unambiguous alphabet: about 98 bits, so the passphrase cannot be guessed from a captured handshake. */
export const newPassphrase = (): string => {
  const alphabet = 'abcdefghjkmnpqrstuvwxyz23456789', bytes = crypto.getRandomValues(new Uint8Array(20))
  return Array.from(bytes, (byte, index) => (index > 0 && index % 5 === 0 ? '-' : '') + alphabet[byte % alphabet.length]).join('')
}

/** TSK-TEACH R7: a short manual (「这是什么？」); most people have one computer and can skip it, so it is help: Options on
 *  the first group's rows, or the ? by its name. */
export const handoffManual = (): HelpTopic => ({ title: t('handoff.help.title'), diagram: 'macs', paragraphs: [
  { name: t('handoff.manual.what.title'), text: t('handoff.manual.what.status') },
  { name: t('handoff.manual.setup.title'), text: t('handoff.manual.setup.status') },
  { name: t('handoff.manual.go.title'), text: t('handoff.manual.go.status') },
  { name: t('handoff.manual.many.title'), text: t('handoff.manual.many.status') },
  { name: t('handoff.manual.back.title'), text: t('handoff.manual.back.status') },
  { name: t('handoff.manual.settings.title'), text: t('handoff.manual.settings.status') },
] })

/** A computer's row, by its place: the row stays the same one while its address is changed. */
const rowOf = (slot: WheelSlot) => `handoff.computer.${slot}`
/** The one this controller is connected to is where 「回主控机」 goes; while another drives this one, it is not that. */
const stateOf = (computer: HopComputer, handoff: Handoff): string =>
  computer.own ? t(handoff.target === 'controlled' ? 'handoff.computer.this.status' : 'handoff.computer.main.status')
    : !handoff.enabled ? t('handoff.state.off.status')
      : computer.online ? t('connection.connected.status')
        : computer.problem || computer.peerVersion != null ? t('handoff.state.apart.status') : t('handoff.state.searching.label')
/** What is worth knowing about it: why it does not link and what to do, else what its place does. */
function aboutOf(computer: HopComputer, handoff: Handoff): ContextItem {
  if (computer.own) return { about: t(handoff.target === 'controlled' ? 'handoff.computer.driven.hint' : 'handoff.computer.own.hint') }
  if (computer.online) return { about: t('handoff.computer.online.hint') }
  if (handoff.enabled && computer.peerVersion != null) return { about: t('handoff.state.version.status', { peer: computer.peerVersion, own: handoff.version ?? '?' }) }
  if (handoff.enabled && computer.problem) return { about: problemText[computer.problem][0], meta: problemText[computer.problem][1] }
  return { about: t('handoff.computer.off.hint') }
}
/** Only found on the network: there is no address to change, and it is gone by itself once it is off. */
const found = (computer: HopComputer) => computer.key.startsWith('=')

type Store = (computers: Parameters<DSControlModel['setComputers']>[0]) => Promise<boolean>

/** The passphrase, always at hand: hidden until asked for, copied without showing it. The page asks the native side for it
 *  only when one of the two is pressed, and forgets it once hidden. */
function Phrase({ model, title, setting }: { model: DSControlModel; title: string; setting?: string }) {
  const [seen, setSeen] = useState<string | null>(null)
  const cue = usePadCue()
  const show = async () => {
    if (seen !== null) { setSeen(null); cue('close'); return }
    const phrase = await model.handoffPassphrase()
    setSeen(phrase); cue(phrase === null ? 'deny' : 'open')
  }
  return <Row setting={setting} title={title}>
    <span className="input-chord">{seen ?? '•••••'}</span>
    <Button kind="quiet" onClick={() => { void show() }}>{t(seen === null ? 'handoff.show.action' : 'handoff.hide.action')}</Button>
    <CopyButton worded text={model.handoffPassphrase} of={t('handoff.passphrase.label')} />
  </Row>
}

/** One computer: what it is called, its symbol, its address and its place. */
function ComputerLayer({ computer, computers, own, store, onMove }: { computer: HopComputer; computers: readonly HopComputer[]; own: readonly string[]; store: Store; onMove: () => void }) {
  const [choosing, setChoosing] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const icon = useRef<HTMLButtonElement>(null)
  const cue = usePadCue(), leave = useLeaveLayer()
  const change = (part: Partial<HopComputer>) => store(computers.map(item => item.key === computer.key ? { ...item, ...part } : item))
  const rename = async (text: string) => { const name = text.trim(); cue(await change({ name, named: name !== '' }) ? 'activate' : 'deny') }
  const dial = async (text: string) => {
    const key = text.trim()
    const wrong = !key ? t('handoff.host.refused.error') : own.includes(key) ? t('handoff.host.own.error') : computers.some(item => item.key === key) ? t('handoff.host.listed.error') : null
    const saved = !wrong && await change({ key })
    setError(wrong ?? (saved ? null : t('handoff.host.refused.error'))); cue(saved ? 'activate' : 'deny')
  }
  return <>
    <Rows>
      <Row title={t('wheel.name.label')}><TextField label={t('wheel.name.label')} value={computer.name} maxLength={20} width="12em" onCommit={text => { void rename(text) }} /></Row>
      <Row title={t('wheel.icon.label')}>
        <button ref={icon} type="button" className="wheel-icon" data-pad-round="" aria-label={t('wheel.icon.symbol.label', { name: computer.symbol })} aria-expanded={choosing} onClick={() => setChoosing(open => !open)}>
          <SymbolGlyph name={computer.symbol} size={28} /></button>
      </Row>
      {!computer.own && !found(computer) && <Row title={t('handoff.computer.address.label')}>
        <TextField label={t('handoff.computer.address.label')} value={computer.key} width="12em" autoComplete="off" spellCheck={false} onCommit={text => { void dial(text) }} />
      </Row>}
      <Row title={t('handoff.computer.place.label')}><Button onClick={onMove}>{t('handoff.computer.move.action')}</Button></Row>
      {!computer.own && !found(computer) && <Row title={t('handoff.computer.remove.label')}>
        <DeleteButton of={computer.name} onClick={() => { void store(computers.filter(item => item.key !== computer.key)).then(saved => { cue(saved ? 'activate' : 'deny'); if (saved) leave() }) }} />
      </Row>}
    </Rows>
    {error && <FieldError>{error}</FieldError>}
    {choosing && <SymbolGrid value={computer.symbol} onClose={() => { setChoosing(false); icon.current?.focus() }}
      onPick={symbol => { void change({ symbol }).then(saved => cue(saved ? 'activate' : 'deny')); setChoosing(false); icon.current?.focus() }} />}
  </>
}

/** A new one, in the order it is done: the passphrase, the other computer, its address. `at`: the empty place pressed for it. */
function AddLayer({ model, handoff, computers, at: pressed, store, onLeave }: { model: DSControlModel; handoff: Handoff; computers: readonly HopComputer[]; at: WheelSlot | null; store: Store; onLeave: () => void }) {
  const [at] = useState(pressed), [typed, setTyped] = useState('')
  const [refused, setRefused] = useState(false)
  const cue = usePadCue(), leave = useLeaveLayer()
  const own = handoff.addresses ?? []
  const left = useRef(onLeave); left.current = onLeave
  useEffect(() => () => left.current(), [])
  // Several pasted at once are taken too.
  const typedOnes = [...new Set(typed.split(/[\s,;\u3001\uff0c\uff1b]+/).filter(Boolean))]
  const fresh = typedOnes.filter(address => !computers.some(computer => computer.key === address))
  const error = fresh.some(address => own.includes(address)) ? t('handoff.host.own.error')
    : typedOnes.length > 0 && fresh.length === 0 ? t('handoff.host.listed.error')
      : computers.length + Math.max(1, fresh.length) > mostComputers ? t('handoff.host.most.error', { max: mostComputers })
        : refused ? t('handoff.host.refused.error') : null
  const add = async () => {
    if (!fresh.length || error) return
    const added = fresh.map((key, index) => ({ key, name: key, named: false, symbol: 'laptop', slot: index === 0 ? at : null }))
    const saved = await store([...computers, ...added] as Parameters<Store>[0])
    setRefused(!saved); cue(saved ? 'activate' : 'deny')
    if (saved) leave()
  }
  const generate = async () => { cue(await model.setHandoff(newPassphrase(), handoff.edge) ? 'activate' : 'deny') }
  return <>
    <Rows titleWidth={112}>
      {handoff.enabled ? <Phrase model={model} title={t('handoff.add.copy.label')} />
        : <Row title={t('handoff.add.generate.label')}><Button onClick={() => { void generate() }}>{t('handoff.generate.action')}</Button></Row>}
      <Row title={t('handoff.add.there.label')} wide><Hint>{t('handoff.add.there.hint')}</Hint></Row>
      <Row title={t('handoff.add.address.label')} wide>
        <TextField live autoComplete="off" spellCheck={false} label={t('handoff.host.label')} placeholder={t('handoff.host.example.hint')} value={typed}
          onCommit={text => { setTyped(text); setRefused(false) }} onEnter={() => { void add() }} />
        <AddButton disabled={!fresh.length || error !== null} onClick={() => { void add() }}>{t('action.add.action')}</AddButton>
      </Row>
    </Rows>
    {error && <FieldError>{error}</FieldError>}
  </>
}

/** The passphrase set for the first time, or changed: another one leaves every other computer behind, so that is said
 *  first and asked once more. */
function PhraseLayer({ model, handoff, others, onChanged }: { model: DSControlModel; handoff: Handoff; others: number; onChanged: () => void }) {
  const [typed, setTyped] = useState('')
  const cue = usePadCue(), leave = useLeaveLayer()
  const losing = handoff.enabled && others > 0
  const save = async (phrase: string) => {
    if (losing && phrase && !await model.confirmDiscard(t('handoff.change.question', { count: others }))) return
    const saved = await model.setHandoff(phrase, handoff.edge)
    cue(saved ? 'activate' : 'deny')
    if (saved) { onChanged(); leave() }
  }
  return <>
    {losing && <Hint>{t('handoff.change.hint', { count: others })}</Hint>}
    <Inline>
      {/* live: the button waits for eight characters as they are typed. */}
      <TextField live autoComplete="off" spellCheck={false} label={t(handoff.enabled ? 'handoff.change.field.label' : 'handoff.passphrase.label')} width="18em" value={typed} onCommit={setTyped}
        placeholder={t(handoff.enabled ? 'handoff.passphrase.length.hint' : 'handoff.passphrase.new.hint')} />
      <Button kind="quiet" onClick={() => setTyped(newPassphrase())}>{t('handoff.generate.action')}</Button>
    </Inline>
    <Inline>
      <Button kind="primary" disabled={typed.trim().length < minimumPassphrase} onClick={() => { void save(typed) }}>{t(handoff.enabled ? 'handoff.change.action' : 'handoff.connect.action')}</Button>
      {handoff.enabled && <Button kind="quiet" onClick={() => { void save('') }}>{t('handoff.disable.action')}</Button>}
    </Inline>
  </>
}

/** The computers as a wheel on the slab, each where it is pushed to. The mouse drags one to another place; the controller
 *  picks one up in its layer (「挪位置」) and presses the place it goes to. */
function Board({ size, computers, handoff, chosen, held, onChoose, onHeld, onMove, onAdd }: {
  size: number; computers: readonly HopComputer[]; handoff: Handoff; chosen: WheelSlot; held: WheelSlot | null
  onChoose: (slot: WheelSlot) => void; onHeld: (slot: WheelSlot | null) => void; onMove: (from: WheelSlot, to: WheelSlot) => void; onAdd: (slot: WheelSlot) => void
}) {
  const box = useRef<HTMLDivElement>(null), slots = computerPlaces(computers.length)
  const at = (slot: WheelSlot) => computers.find(computer => computer.slot === slot)
  const from = useRef<Element | null>(null)
  useEffect(() => {
    if (!held) return
    from.current = document.activeElement
    box.current?.querySelector<HTMLElement>(`[data-slot="${held}"]`)?.focus()
  }, [held])
  const giveUp = () => { onHeld(null); if (from.current instanceof HTMLElement) from.current.focus() }
  const open = (slot: WheelSlot) => {
    if (held) { if (held === slot) giveUp(); else { onHeld(null); onMove(held, slot) } return }
    if (at(slot)) openLayer(rowOf(slot)); else onAdd(slot)
  }
  const shown = at(chosen)
  return <div ref={box} data-pad-escape={held ? '' : undefined} onKeyDown={event => { if (event.key === 'Escape' && held) { event.preventDefault(); event.stopPropagation(); giveUp() } }}>
    <WheelRing size={size} cell={Math.round(Math.min(84, size * (slots === 8 ? .16 : .19)))} left={0} top={0} slots={slots} places={slotLayout(slots)} cells={computerCells(computers)} chosen={chosen}
      labelOf={slot => at(slot)?.name ?? t('handoff.add.label')} onChoose={onChoose} onOpen={open} onMove={onMove}
      hub={shown ? shown.name : t('handoff.computer.empty.title')} sub={shown ? stateOf(shown, handoff) : t('handoff.add.label')} />
  </div>
}

/** TASTE-510 · 设置 › 多机切换: an 「选项 + 情境」 page whose slab holds the wheel of computers (HOP-WHEEL), with what the
 *  context panel would say in a line under it. How hard to push past the edge is under 「不常用」. */
export function HandoffPanel({ model }: { model: DSControlModel }) {
  const handoff = model.snapshot?.handoff
  const [chosen, setChosen] = useState<WheelSlot | null>(null)
  const [held, setHeld] = useState<WheelSlot | null>(null)
  const [adding, setAdding] = useState<WheelSlot | null>(null)
  const [changes, setChanges] = useState(0)
  const cue = usePadCue()
  const built = useOptionPage(model)
  // HANDOFF-RECONNECT: a new reason it does not link, or the link coming up, is felt as well as read.
  const heard = useRef<string | null>(null)
  const problem = handoff?.enabled && !handoff.peer ? handoff.problem ?? null : null
  // HOP-MANY: each further computer that links is felt too.
  const linked = handoff?.peer ? handoff.peers?.length ?? 1 : 0
  const count = useRef(0)
  useEffect(() => {
    const now = linked ? 'linked' : problem, more = linked > count.current
    count.current = linked
    if (more) cue('activate')
    else if (now !== heard.current && heard.current !== null && now && now !== 'linked') cue('deny')
    heard.current = now
  }, [problem, linked, cue])
  // The focus on a computer's row (or in its layer) shows where it stands.
  useEffect(() => {
    const follow = (event: FocusEvent) => {
      const target = event.target as Element
      const row = target.closest<HTMLElement>('[data-setting]')?.dataset.setting ?? target.closest<HTMLElement>('[data-layer-of]')?.dataset.layerOf
      if (row?.startsWith(rowOf('' as WheelSlot))) setChosen(row.slice(rowOf('' as WheelSlot).length) as WheelSlot)
    }
    document.addEventListener('focusin', follow); return () => document.removeEventListener('focusin', follow)
  }, [])
  // A native build without handoff: an empty page (still the settings layout, so the tab is a page like the others).
  if (!handoff?.computers || !model.draft || !model.fullDraft || !model.envelope || !built) return <SettingsColumn name={t('settings.tab.handoff.name')}>{null}</SettingsColumn>
  const { items, more, rest } = built
  const computers = handoff.computers, others = computers.length - 1
  const peers = handoff.peers?.length ? handoff.peers : handoff.peer ? [handoff.peer] : []
  const link = handoff.controllerLink === 'bluetooth' ? t('handoff.link.bluetooth.label') : handoff.controllerLink === 'usb' ? t('handoff.link.usb.label') : ''
  const state = !handoff.enabled ? t('handoff.state.off.status') : !handoff.peer && handoff.peerVersion != null ? t('handoff.state.version.status', { peer: handoff.peerVersion, own: handoff.version ?? '?' }) : problem ? problemText[problem][0] : !handoff.peer ? t('handoff.state.searching.status')
    : handoff.target === 'remote' ? t('handoff.state.remote.status', { link, peer: handoff.peer }) : handoff.target === 'controlled' ? t('handoff.state.controlled.status', { peer: handoff.peer, link }) : t('handoff.state.connected.status', { peer: peers.join(t('list.separator.label')) })
  const slots = Object.entries(model.draft.macro).filter(([slot, action]) => action === 'handoff' && slotInput[slot]).map(([slot]) => slot)
  const warn = !handoff.peer && (handoff.peerVersion != null || problem)
  // The row says it in a word; the slab says the state in full, then what to do about it (a problem, this computer not listening).
  const brief = peers.length > 1 ? t('handoff.state.many.status', { count: peers.length }) : handoff.peer ? t('connection.connected.status') : warn ? t('handoff.state.apart.status') : t('handoff.state.searching.label')
  const todo = [problem && problemText[problem][1], handoff.listening === false && t('handoff.listening.off.status'),
    !handoff.peer && handoff.firewall === 'ask' && t('handoff.firewall.ask.status'),
    handoff.firewall === 'blocked' && t('handoff.firewall.blocked.status')].filter(Boolean)
  for (const computer of computers) items[rowOf(computer.slot)] = aboutOf(computer, handoff)
  items['handoff.add'] = { about: about('handoff.add') }
  items['handoff.link'] = { about: state, meta: todo.length ? todo.map((line, index) => <span key={index}>{line}</span>) : undefined }
  for (const key of ['handoff.passphrase', 'handoff.change', 'handoff.wheel', 'handoff.next', 'handoff.home', 'handoff.edge', 'handoff.address']) items[key] = { about: about(key) }

  const store: Store = async next => { setHeld(null); return model.setComputers(next) }
  const move = (from: WheelSlot, to: WheelSlot) => {
    // What a layer shows is by place: the two that change places close theirs.
    setChosen(to); closeLayer(rowOf(from)); closeLayer(rowOf(to))
    void store(moved(computers, from, to)).then(saved => cue(saved ? 'activate' : 'deny'))
  }
  // 「多机切换」 in the loadout: put there once (the page of loadouts then shows it), else only shown.
  const config = model.fullDraft, placed = hasComputers(config), writes = placed ? [] : computersWrites(config, specOf(config, mainWheel).slots)
  const enter = async () => {
    if (writes === null) { cue('deny'); openSettings('wheel'); return }
    for (const [path, value] of writes) if (!await model.applyParameter(path, value)) { cue('deny'); return }
    cue(placed ? 'open' : 'activate'); openSettings('wheel')
  }
  const chord = (twice: boolean): ReactNode => slots.length === 0 ? t('handoff.key.none.label') : slots.map(slot => <span className="input-chord" key={slot}>
    <InputLabel id="leftShoulder" />+<InputLabel id={slotInput[slot]} />{twice && t('handoff.key.twice.label')}</span>)
  const at = chosen && slotLayout(computerPlaces(computers.length)).includes(chosen) ? chosen : computers.find(computer => computer.own)?.slot ?? 'up'
  const here = computers.find(computer => computer.slot === at), full = computers.length >= mostComputers
  const edgePush = more('more.handoff', (model.envelope.catalog.settings ?? []).filter(entry => entry.path.startsWith('input.edgePush.')).map(entry => entry.path))
  const says = held ? t('handoff.computer.drop.hint') : here ? <>{items[rowOf(here.slot)].about}{items[rowOf(here.slot)].meta !== undefined && <small>{items[rowOf(here.slot)].meta}</small>}</>
    : full ? t('handoff.host.most.error', { max: mostComputers }) : t('handoff.computer.empty.hint')
  const page = <>
    <OptionGroup title={t('handoff.computers.title')} help={handoffManual()}>
      {computers.map(computer => <LayerRow key={computer.slot} setting={rowOf(computer.slot)} title={computer.name} value={<span role="status">{stateOf(computer, handoff)}</span>}>
        <ComputerLayer computer={computer} computers={computers} own={handoff.addresses ?? []} store={store} onMove={() => setHeld(computer.slot)} />
      </LayerRow>)}
      <LayerRow setting="handoff.add" title={t('handoff.add.label')}>
        <AddLayer model={model} handoff={handoff} computers={computers} at={adding} store={store} onLeave={() => setAdding(null)} />
      </LayerRow>
      {handoff.enabled && <OpenRow setting="handoff.link" title={t('handoff.reconnect.action')} value={<span role="status">{brief}</span>}
        onOpen={() => { cue('open'); void model.reconnectHandoff().then(done => { if (!done) cue('deny') }) }} />}
    </OptionGroup>
    <OptionGroup title={t('handoff.phrase.title')}>
      {handoff.enabled && <Rows titleWidth={96}><Phrase key={changes} model={model} setting="handoff.passphrase" title={t('handoff.passphrase.label')} /></Rows>}
      <LayerRow setting="handoff.change" title={t(handoff.enabled ? 'handoff.change.label' : 'handoff.passphrase.label')} value={handoff.enabled ? undefined : t('handoff.state.off.status')}>
        <PhraseLayer model={model} handoff={handoff} others={others} onChanged={() => setChanges(changes + 1)} />
      </LayerRow>
    </OptionGroup>
    <OptionGroup title={t('handoff.how.title')}>
      <OpenRow setting="handoff.wheel" title={t('handoff.wheel.label')} value={t(placed ? 'handoff.wheel.in.status' : writes ? 'handoff.wheel.put.action' : 'handoff.wheel.full.status')} onOpen={() => { void enter() }} />
      <OpenRow setting="handoff.next" title={t('handoff.next.label')} value={chord(false)} />
      <OpenRow setting="handoff.home" title={t('handoff.home.label')} value={chord(true)} />
      <ChoiceRow setting="handoff.edge" title={t('handoff.edge.label')} value={handoff.edge}
        options={edges.map(([edge, label]) => ({ value: edge, label }))} onChange={next => { void model.setHandoff(null, next) }} />
      {edgePush}
    </OptionGroup>
    {/* What the other computer asks for, one press: nobody selects an address by hand. */}
    {!!handoff.addresses?.length && <OptionGroup title={t('handoff.copy.title')}><Rows>
      {handoff.addresses.map(address => <Row key={address} setting="handoff.address" title={t('handoff.address.label')}><CopyButton text={address} show of={address} /></Row>)}
    </Rows></OptionGroup>}
    {rest()}
  </>
  return <SettingsColumn name={t('settings.tab.handoff.name')} context={items} board={{ says, first: warn || todo.length ? 'handoff.link' : undefined, draw: size =>
    <Board size={size} computers={computers} handoff={handoff} chosen={at} held={held} onChoose={setChosen} onHeld={setHeld} onMove={move}
      onAdd={slot => { if (full) { cue('deny'); return } setAdding(slot); openLayer('handoff.add') }} /> }}>{page}</SettingsColumn>
}
