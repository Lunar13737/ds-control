import { inputName } from '../core/combos'
import { same } from '../core/profiles'
import { forwardRef, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { ArrowDown, ArrowUp, FlaskConical } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { isKeyPlan, type Catalog, type KeyPlan, type Macro, type MacroStep } from '../contracts'
import { ActionRow, AddButton, Button, Card, DeleteButton, FieldError, Hint, IconButton, Inline, IntegerField, ListDetail, Moment, Notice, OpenRow, Row, Rows, Segmented, Select, TextField, listDetailSlab } from '../blocks'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import { allMacKeyboardCodes, MacKeyboardPicker } from './MacKeyboardPicker'
import { CardSearch, CardSort, TrashButton, TrashList, sortCards, useOrder } from './CardTools'
import { ShortcutLabel, keySymbol } from './input-icons'

const stepKinds = ['key', 'delay', 'text', 'open'] as const
type StepKind = typeof stepKinds[number]
const kindName = (kind: StepKind) => t.of('macro.step', `${kind}.name`)
const kindOf = (step: MacroStep) => Object.keys(step)[0] as StepKind
const blank = (kind: StepKind): MacroStep =>
  kind === 'key' ? { key: { keyCodes: [] } } : kind === 'delay' ? { delay: 200 } : kind === 'text' ? { text: '' } : { open: '' }

/**
 * One shortcut: tap a chord of physical keys, or keep a single key held while the input is held. Steps only tap.
 * The way (a segmented choice) and the key picker; the caller puts them in its row.
 */
function KeyControls({ name, plan, catalog, hold = true, onChange }: { name: string; plan: KeyPlan; catalog: Catalog; hold?: boolean; onChange: (plan: KeyPlan) => void }) {
  const mode = plan.mode ?? 'tap', keys = plan.keyCodes
  const toggle = (code: number) => {
    const next = keys.includes(code) ? keys.filter(item => item !== code) : [...keys, code]
    onChange({ ...plan, keyCodes: next })
  }
  return <>
    {hold && <Segmented label={t('macro.mode.label', { name })} value={mode} onChange={value => onChange({ ...plan, keyCodes: value === 'hold' ? [keys.at(-1) ?? 49] : keys, mode: value })}
      options={(['tap', 'hold'] as const).map(value => ({ value, label: t.of('macro.mode', `${value}.name`) }))} />}
    {mode === 'hold'
      ? <MacKeyboardPicker name={name} value={keys[0] ?? null} allowedCodes={catalog.keyCodes.map(key => key.code)} holdMode onChange={code => onChange({ ...plan, keyCodes: [code], mode })} />
      : <MacKeyboardPicker name={name} value={null} values={keys} allowedCodes={allMacKeyboardCodes} multiple onChange={toggle} />}
  </>
}
const keysTitle = (plan: KeyPlan) => t(plan.mode === 'hold' ? 'macro.keys.hold.label' : 'macro.keys.label')

/** A user macro's steps, run in order; pressing its binding again stops the rest. A lone key step may be held. One row a step. */
function MacroSteps({ id, steps, catalog, onChange }: { id: string; steps: MacroStep[]; catalog: Catalog; onChange: (steps: MacroStep[]) => void }) {
  const set = (index: number, step: MacroStep) => onChange(steps.map((item, i) => i === index ? step : item))
  const move = (index: number, by: number) => { const next = [...steps]; [next[index], next[index + by]] = [next[index + by], next[index]]; onChange(next) }
  return <Rows label={t('macro.steps.label', { name: id })}>
    {steps.map((step, index) => {
      const kind = kindOf(step), name = t('macro.step.label', { name: id, index: index + 1 })
      return <Row key={index} title={t('macro.step.title', { index: index + 1 })}>
        <Select label={t('macro.step.kind.label', { name })} value={kind} onValueChange={next => set(index, blank(next as StepKind))}>
          {stepKinds.map(value => <option key={value} value={value}>{kindName(value)}</option>)}
        </Select>
        {'key' in step && <KeyControls name={name} plan={step.key} catalog={catalog} hold={steps.length === 1} onChange={key => set(index, { key })} />}
        {'delay' in step && <IntegerField label={t('macro.step.delay.label', { name })} value={step.delay} min={10} max={10000} step={10} unit={t('unit.ms.label')} onCommit={delay => set(index, { delay })} />}
        {'text' in step && <TextField live label={t('macro.step.text.label', { name })} value={step.text} placeholder={t('macro.step.text.hint')} onCommit={text => set(index, { text })} />}
        {'open' in step && <TextField live label={t('macro.step.open.label', { name })} value={step.open} placeholder={t('macro.step.open.hint')} onCommit={open => set(index, { open })} />}
        <Inline>
          <IconButton label={t('list.moveUp.label', { name })} icon={<ArrowUp size={14} aria-hidden="true" />} disabled={index === 0} onClick={() => move(index, -1)} />
          <IconButton label={t('list.moveDown.label', { name })} icon={<ArrowDown size={14} aria-hidden="true" />} disabled={index === steps.length - 1} onClick={() => move(index, 1)} />
          <DeleteButton label={t('macro.step.delete.label', { name })} onClick={() => onChange(steps.filter((_, i) => i !== index))} />
        </Inline>
      </Row>
    })}
    {steps.length < 64 && <Row title={t(steps.length ? 'macro.step.another.label' : 'macro.step.first.label')}>
      {stepKinds.map(kind => <AddButton key={kind} aria-label={t('macro.step.add.label', { name: id, kind: kindName(kind) })}
        onClick={() => onChange([...steps.map(step => 'key' in step ? { key: { keyCodes: step.key.keyCodes, ...(step.key.asRead ? { asRead: step.key.asRead } : {}) } } : step), blank(kind)])}>{kindName(kind)}</AddButton>)}
    </Row>}
  </Rows>
}

/** The two voice keys: each sends its own key, so each is edited on its own and never changes how it is pressed. */
const voiceKeys = new Set(['dictation', 'dictation_toggle'])

/** Design 14: one macro is a list of steps; a single key (tapped or held) is stored as `keyCodes`, as before. */
const toSteps = (plan: Macro): MacroStep[] => isKeyPlan(plan) ? [{ key: plan }] : plan.steps
const fromSteps = (steps: MacroStep[]): Macro => steps.length === 1 && 'key' in steps[0] ? { ...steps[0].key, mode: steps[0].key.mode ?? 'tap' } : { steps }
// A tap can be implicit on disk. Merely restoring the original keys should not
// leave an unsaved macro because of this or the bridge's asRead metadata.
const content = (plan: Macro) => toSteps(plan).map(step =>
  'key' in step ? { key: step.key.keyCodes, mode: step.key.mode ?? 'tap' } : step)
const ready = (steps: MacroStep[]) => steps.length > 0 && steps.every(step => 'key' in step ? step.key.keyCodes.length > 0 : 'text' in step ? !!step.text : 'open' in step ? !!step.open.trim() : true)
function testResult(steps: MacroStep[], result: { failedStep: number | null } | { error: string }): string {
  if ('error' in result) return result.error
  if (result.failedStep === null) return t('macro.test.done.status', { count: steps.length })
  if (result.failedStep < 0) return t('macro.test.stopped.status')
  const step = steps[result.failedStep], index = result.failedStep + 1
  return 'open' in step ? t('macro.test.open.error', { index, target: step.open })
    : 'key' in step || 'text' in step ? t('macro.test.key.error', { index }) : t('macro.test.aborted.error', { index })
}

/** A macro's summary, the value of its row in the list: the keys it sends (keycaps), how it is held, or how many steps. */
function MacroKeys({ plan }: { plan: Macro }) {
  if (!isKeyPlan(plan)) return <>{plan ? t('macro.summary.steps.status', { count: plan.steps.length }) : t('macro.summary.none.status')}</>
  if (!plan.keyCodes.length) return <>{t('macro.summary.noKeys.status')}</>
  return <><ShortcutLabel plan={plan} />{plan.mode === 'hold' && <> {t('macro.summary.hold.status')}</>}</>
}

/** The chosen macro, on the slab. Edits stay here until 保存 (checked, then in effect at once); 测试 runs what it shows. */
const MacroCard = forwardRef<HTMLElement, { model: DSControlModel; id: string | null; plan: Macro; title?: string; note?: string; onDone?: (saved?: string) => void }>(
  function MacroCard({ model, id, plan, title, note, onDone }, ref) {
  const { catalog } = model.envelope!, user = id === null || id.startsWith('user:')
  const [edited, setEdited] = useState<Macro | null>(id === null ? plan : null)
  const [name, setName] = useState('')
  const [message, setMessage] = useState<{ text: string; alert: boolean } | null>(null)
  const [busy, setBusy] = useState(false)
  const saving = useRef(false)
  const cue = usePadCue()
  const fresh = t('macro.new.title')
  const current = edited ?? plan, steps = toSteps(current), label = id === null ? fresh : id
  const dirty = !!name.trim() || edited !== null && !same(content(plan), content(edited))
  const change = (next: Macro) => { if (!saving.current) { setEdited(next); setMessage(null) } }
  const run = async (task: () => Promise<{ text: string; alert: boolean } | null>) => { setBusy(true); try { setMessage(await task()) } finally { setBusy(false) } }
  const discard = () => {
    if (saving.current) return
    setEdited(null); setName(''); setMessage(null); onDone?.()
  }
  const failed = (text: string) => { setMessage({ text, alert: true }); cue('deny'); return false }
  const save = async (): Promise<boolean> => {
    if (busy || saving.current) return false
    if (!ready(steps) || id === null && !name.trim()) return failed(t('keys.switch.macro.invalid.error'))
    saving.current = true; setBusy(true)
    try {
      const error = await model.saveMacro(id, current, name)
      if (error) return failed(error)
      setEdited(null); setMessage(null); onDone?.(id ?? `user:${name.trim()}`)
      return true
    } catch {
      return failed(t('model.failed.error'))
    } finally { saving.current = false; setBusy(false) }
  }
  // Keep one registered editor across status ticks and confirmation renders,
  // but use the very latest keys, steps and name when the user answers.
  const editor = useRef({ save, discard })
  const register = model.registerKeyEditor
  useLayoutEffect(() => { editor.current = { save, discard } })
  useLayoutEffect(() => {
    if (!dirty) return
    register({ save: () => editor.current.save(), discard: () => editor.current.discard(), busy: () => saving.current })
    return () => register(null)
  }, [dirty, register])
  const test = () => run(async () => ({ text: testResult(steps, await model.testMacro(current)), alert: false }))
  const held = id === null ? [] : (['base', 'macro'] as const).flatMap(group =>
    Object.entries(model.draft![group]).filter(([slot, action]) => action === id && catalog.holdUnsupportedSlots?.[group].includes(slot))
      .map(([slot]) => `${t(group === 'base' ? 'macro.slot.base.label' : 'macro.slot.macro.label')} ${inputName(slot)}`))
  return <Card ref={ref} as="fieldset" label={id === null ? fresh : title} title={id === null ? fresh : title}
    actions={id?.startsWith('user:') && <DeleteButton label={t('macro.delete.label', { name: title ?? id })} disabled={busy} onClick={() => model.leaveKeys(() => void model.deleteMacro(id))} />}
    foot={<ActionRow label={id === null ? fresh : title}>
      {(edited || id === null) && <>
        <Button kind="primary" size="default" disabled={busy || !ready(steps) || id === null && !name.trim()} onClick={() => void save()}>{t(id === null ? 'action.done.action' : 'action.save.action')}</Button>
        <Button size="default" disabled={busy} onClick={discard}>{t('action.cancel.action')}</Button>
      </>}
      <Button size="default" aria-label={t('macro.test.label', { name: title ?? label })} disabled={busy || !ready(steps)} icon={<FlaskConical size={14} aria-hidden="true" />} onClick={() => void test()}>{t('macro.test.action')}</Button>
    </ActionRow>}>
    {id === null && <Rows><Row title={t('macro.new.name.hint')}>
      <TextField live autoFocus disabled={busy} label={t('macro.new.name.label')} value={name} onCommit={next => { setName(next); setMessage(null) }} placeholder={t('macro.new.name.hint')} />
    </Row></Rows>}
    {user
      ? <MacroSteps id={label} steps={steps} catalog={catalog} onChange={next => change(fromSteps(next))} />
      : <Rows><Row title={keysTitle(current as KeyPlan)}>
        <KeyControls name={label} plan={current as KeyPlan} catalog={catalog} hold={!voiceKeys.has(label)} onChange={change} />
      </Row></Rows>}
    {message && <Notice tone={message.alert ? 'error' : undefined}>{message.text}</Notice>}
    {note && <Hint>{note}</Hint>}
    {!isKeyPlan(current) && <Hint>{t('macro.steps.hint')}</Hint>}
    {isKeyPlan(current) && current.mode === 'hold' && held.length > 0 && <FieldError>{t('macro.hold.error', { slots: held.join(t('list.separator.label')) })}</FieldError>}
    {id !== null && model.fields.filter(field => field.path.startsWith(`$.macros.${id}.`)).map(field => <FieldError key={field.path}>{field.message}</FieldError>)}
  </Card>
})

/** The list's share of this sub-page (UI-0.6.1: a macro is a few rows, so the list has the larger side, as on 提醒); the
 *  slab stands behind the detail (`listDetailSlab`). */
const macroListShare = 0.56
export const macroSlab = listDetailSlab({ share: macroListShare })

/** TASTE-503: the macros sub-page of 键位. The list on the left (one option row a macro), the chosen one on the slab. */
export function MacroShortcuts({ model }: { model: DSControlModel }) {
  const [creating, setCreating] = useState(false)
  const [trashOpen, setTrashOpen] = useState(false)
  const [search, setSearch] = useState('')
  const [order, setOrder] = useOrder()
  const [chosen, setChosen] = useState<string | null>(null)
  const [jump, setJump] = useState(0)
  const card = useRef<HTMLElement | null>(null)
  // ✕ on a row: the focus goes into the macro it opened.
  useEffect(() => {
    if (!jump) return
    card.current?.querySelector<HTMLElement>('button:not(:disabled), [tabindex="0"], input, select')?.focus({ preventScroll: true })
  }, [jump])
  if (!model.draft || !model.envelope) return null
  const { draft } = model, { catalog } = model.envelope
  const heading = t('macro.title')
  const title = (id: string) => id.startsWith('user:') ? id.slice(5) : voiceKeys.has(id) ? t.of('macro.voice', `${id}.title`) : catalog.actions.find(action => action.id === id)?.label ?? id
  const matches = (id: string, query: string) => {
    const plan = draft.macros[id]
    if (id.startsWith('binding:') || !plan) return false
    const searchable = [id, title(id), ...toSteps(plan).flatMap(step => 'key' in step ? step.key.keyCodes.map(code => keySymbol(code).label) : 'text' in step ? [step.text] : 'open' in step ? [step.open] : [])]
    return searchable.join(' ').toLocaleLowerCase().includes(query.trim().toLocaleLowerCase())
  }
  const macros = [...new Set([...catalog.macroIDs, ...Object.keys(draft.macros)])].filter(id => matches(id, search))
  const sorted = sortCards(macros, order, title, id => draft.editedAt?.[`macros.${id}`])
  const trash = Object.keys(draft.trash ?? {}).filter(key => key.startsWith('macros.'))
  // On entry, and when the chosen one is filtered out or deleted: the first in the list.
  const shown = chosen && sorted.includes(chosen) ? chosen : sorted[0] ?? null
  const selected = creating || trashOpen ? null : shown
  const open = (id: string) => {
    const enter = () => { setChosen(id); setCreating(false); setTrashOpen(false); setJump(count => count + 1) }
    if (selected === id) enter()
    else model.leaveKeys(enter)
  }
  const filter = (next: string) => {
    if (selected && !matches(selected, next)) model.leaveKeys(() => setSearch(next))
    else { if (selected) setChosen(selected); setSearch(next) }
  }
  // model.focus also reports a validation attempt or a write failure. Only a
  // successful creation / restore may replace the editor with another macro.
  const created = (saved?: string) => { if (saved) setChosen(saved); setCreating(false); setSearch('') }
  const restore = async (key: string) => {
    const error = await model.restoreMacro(key)
    if (!error) { setChosen(key.slice('macros.'.length)); setTrashOpen(false); setSearch('') }
    return error
  }
  const remove = (id: string) => {
    const erase = () => void model.deleteMacro(id)
    if (id === selected) model.leaveKeys(erase)
    else erase()
  }
  const list = <Rows label={heading}>
    {sorted.map(id => <OpenRow key={id} title={title(id)} value={<MacroKeys plan={draft.macros[id]!} />} onOpen={() => open(id)} current={!creating && !trashOpen && id === shown}
      options={id.startsWith('user:') ? [{ label: t('action.delete.action'), onSelect: () => remove(id) }] : undefined} />)}
    {macros.length === 0 && <Moment compact label={t('macro.empty.title')} title={t('macro.empty.title')} sentence={t('macro.empty.hint')} />}   {/* TASTE-521 */}
  </Rows>
  const detail = trashOpen
    ? <TrashList entries={trash.map(key => ({ key, label: key.slice('macros.user:'.length), removable: true }))} editedAt={draft.editedAt}
      onRestore={restore} onForget={key => void model.forgetMacro(key)} />
    : creating ? <MacroCard ref={card} model={model} id={null} plan={{ steps: [] }} onDone={created} />
    : shown ? <MacroCard ref={card} key={shown} model={model} id={shown} plan={draft.macros[shown]!} title={title(shown)}
      note={voiceKeys.has(shown) ? t.of('macro.voice', `${shown}.hint`) : undefined} />
    : null
  return <section aria-label={heading}>
    <ListDetail listShare={macroListShare} detailOn="slab" list={list} detail={detail} bar={<>
      <CardSearch title={heading} value={search} onChange={filter} placeholder={t('macro.search.hint')} />
      <CardSort title={heading} order={order} onChange={next => { if (selected) setChosen(selected); setOrder(next) }} sorts={['name', 'time']} />
      <AddButton kind="primary" onClick={() => model.leaveKeys(() => { setCreating(true); setTrashOpen(false) })} disabled={creating}>{t('macro.add.action')}</AddButton>
      <TrashButton open={trashOpen} count={trash.length} onClick={() => model.leaveKeys(() => setTrashOpen(!trashOpen))} />
    </>} />
  </section>
}
