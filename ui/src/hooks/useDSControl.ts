import { controllerCatalog } from '../core/controllerCatalog'
import { acceptsFamily, observeController, useXbox } from '../core/controllerFamily'
import type { ResetBlock } from '../contracts/reset'
import { fuseAttitude, restingAttitude, type Attitude } from '../core/attitude'
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { BridgeClient, NativeError, nativeBridge } from '../bridge'
import { copyBindings, copyProfile, profileOff, setProfileOn, effective, moveProfile, inLayer, macroUses, overridden, configFile, profileFile, readConfigFile, readProfileFile, removeLayer, removeMacro, removeProfile, selfApp, withSelf, withoutSelf, writeLayer } from '../core/profiles'
import { activeValues, sameRevision, type Config, type ConfigEnvelope, type ControllerInputId, type FieldError, type Handoff, type Macro, type HandoffEdge, type HopComputer, type Memo, type MemoNote, type MemoOriginal, type IssueAccess, MemoSummary, type MemoTidy, type Microphone, type Haptics, type InstalledApplication, type KeyFactsReply, type RefreshResult, type Reminders, type ReminderKind, type Revision, type Snapshot } from '../contracts'
import { applyBindingSelection, pruneBindings, stamp, type BindingSelection } from '../bindings'
import { comboLabel, comboPath, forgetCombo as forget, hasCombo, moveCombo, pathKey, putCombo, restoreCombo as restore, trashCombo } from '../core/combos'
import { entryPath } from '../core/profileEntries'
import { plansIn, plansOut } from '../core/keyPlans'
import { letGo, moveFeels, withFeel } from '../core/feels'
import { rebase } from '../core/rebase'
import { resetKeyBindings } from '../core/resetKeyBindings'
import { countChanges } from '../core/changes'
import { cellAt, dropWheelCell, placePath, putWheelCell, type WheelContent, type WheelPlace } from '../wheel/edit'
import { t } from '../i18n'
import { followStoredTheme, type OwnTheme } from '../theme/stored'
import { followStoredChain, storedStep } from '../filter/stored'
import type { Chain } from '../filter/model'
import { padSender } from '../pad/protocol'
import { useAppIcons } from './useAppIcons'

const clone = <T,>(value: T): T => structuredClone(value)
const asError = (value: unknown): NativeError => value instanceof NativeError ? value : new NativeError('INTERNAL_ERROR', t('model.failed.error'))

/** Asks before discarding work. The default is the page's own dialog: WKWebView shows no `window.confirm`. */
export type Confirm = (message: string) => boolean | Promise<boolean>
export interface Question { message: string; answer: (ok: boolean) => void; discard?: () => void }
export interface KeyEditor { save: () => Promise<boolean>; discard: () => void; busy?: () => boolean }

export function useDSControl(client: BridgeClient = nativeBridge, confirmWith?: Confirm) {
  const [question, setQuestion] = useState<Question | null>(null)
  const asking = useRef(false)
  // The same modal hosts destructive confirmations and three-way draft choices.
  // Only its first reply counts, including a repeated controller press.
  function ask(message: string, switching = false): Promise<'save' | 'discard' | 'cancel'> {
    if (asking.current) return Promise.resolve('cancel')
    asking.current = true
    return new Promise(resolve => {
      let answered = false
      const finish = (choice: 'save' | 'discard' | 'cancel') => {
        if (answered) return
        answered = true; asking.current = false; setQuestion(null); resolve(choice)
      }
      setQuestion({ message, answer: yes => finish(yes ? 'save' : 'cancel'),
        ...(switching && { discard: () => finish('discard') }) })
    })
  }
  const confirmDiscard: Confirm = confirmWith ?? (async message => (await ask(message)) === 'save')
  const [received, setEnvelope] = useState<ConfigEnvelope | null>(null)
  const xbox = useXbox()
  const envelope = useMemo(() => received && { ...received, catalog: controllerCatalog(received.catalog, xbox) }, [received, xbox])
  const [draft, setDraft] = useState<Config | null>(null)
  const [snapshot, setSnapshot] = useState<Snapshot | null>(null)
  // TASTE-105: wear the stored theme native sends with each status; a switch after the first plays the voice coils.
  const followTheme = useRef<ReturnType<typeof followStoredTheme> | null>(null)
  /** ST-05 (ST-15 input-spec §4): until when the next switch is the one a page just made and already played its cue for. */
  const themeCued = useRef(0)
  followTheme.current ??= followStoredTheme(() => {
    const cued = Date.now() < themeCued.current
    themeCued.current = 0
    if (!cued) padSender(client).cue('activate', 0)
  })
  useEffect(() => { followTheme.current?.(snapshot?.theme) }, [snapshot?.theme])
  // FILTER: the same for the stored chain of filters; a switch after the first plays the voice coils too.
  const followChain = useRef<ReturnType<typeof followStoredChain> | null>(null)
  followChain.current ??= followStoredChain(() => padSender(client).cue('activate', 0))
  useEffect(() => { followChain.current?.(snapshot?.filter) }, [snapshot?.filter])
  const [latestRevision, setLatestRevision] = useState<Revision | null>(null)
  const [dirty, setDirty] = useState(false)
  const [action, setAction] = useState<string | null>(null)
  const [error, setError] = useState<NativeError | null>(null)
  const [fields, setFields] = useState<FieldError[]>([])
  /** The card last touched (`base.cross`, `macros.user:x`), and why its edit was turned down, if it was. */
  const [focus, setFocus] = useState<{ path: string; message?: string } | null>(null)
  const [notice, setNotice] = useState('')
  const [refreshResult, setRefreshResult] = useState<RefreshResult | null>(null)
  /** The app whose layer the page shows and edits; null is Global. */
  const [profile, setProfile] = useState<string | null>(null)
  const [controllerSetup, setControllerSetup] = useState(false)
  const [frontProfile, setFrontProfile] = useState<string | null>(null)
  const [appearance, setAppearanceState] = useState<Appearance>(defaultAppearance)
  const [applications,setApplications] = useState<InstalledApplication[]>([])
  const [appIcons,loadAppIcons]=useAppIcons(client)
  const applicationsRequest=useRef<Promise<InstalledApplication[]> | null>(null)
  const appearanceRef = useRef(appearance)
  const [active, setActive] = useState(client.isActive)
  const [activityVersion, setActivityVersion] = useState(0)
  const validationTimer = useRef<ReturnType<typeof setTimeout> | null>(null)
  const activityTicket = useRef(0)
  const pendingParameters = useRef(new Map<string, { put: (config: Config) => Config; back: (draft: Config, applied: Config) => Config }>()), flushingParameters = useRef(false)
  const envelopeRef = useRef<ConfigEnvelope | null>(null); envelopeRef.current = envelope
  const draftRef = useRef<Config | null>(null); draftRef.current = draft
  const editTicket = useRef(0), readTicket = useRef(0), mounted = useRef(false), dirtyRef = useRef(false), actionRef = useRef(false)
  // A settings draft may already exist when Keys starts editing. Keep that
  // exact baseline so neither saving nor discarding Keys takes it with it.
  const keyStart = useRef<{ saved: Config; before: Config } | null>(null)
  const keyEditor = useRef<KeyEditor | null>(null), leaving = useRef(false)
  const registerKeyEditor = useCallback((editor: KeyEditor | null) => { keyEditor.current = editor }, [])
  const checkingKeys = useRef(new Set<Promise<string | null>>())
  const staleRef = useRef(false)
  const inputReceivedAt = useRef(0)
  const activeValuesRef = useRef<Partial<Record<ControllerInputId, number>>>({})
  const activeListeners = useRef(new Set<() => void>()), lastSequence = useRef(-1)
  const attitudeRef = useRef<Attitude>(restingAttitude), motionAt = useRef<number | null>(null)
  const subscribeActiveValues = useCallback((listener: () => void) => { activeListeners.current.add(listener); return () => { activeListeners.current.delete(listener) } }, [])
  const acceptRevision = useCallback((value: Revision) => {
    setLatestRevision(previous => previous && previous.sessionID === value.sessionID && previous.counter > value.counter ? previous : value)
  }, [])
  // TSK-PAD-NATIVE：DS Control 自己的 Profile。页面里带着出厂的界面键，发给 Swift 前去掉没改过的。
  const selfProfile = () => envelopeRef.current?.catalog.selfProfile
  // XP-104: key plans as the page edits them in here, as the App stores them out there (`core/keyPlans.ts`).
  const outgoing = (config: Config) => plansOut(withoutSelf(config, selfProfile()))
  const configRequest = async (type: string, payload: { expectedRevision?: Revision; config?: Config; blocks?: ResetBlock[] } = {}): Promise<ConfigEnvelope> => {
    const result = await client.request<ConfigEnvelope>(type, payload.config ? { ...payload, config: outgoing(payload.config) } : payload)
    return { ...result, config: plansIn(withSelf(result.config, result.catalog?.selfProfile)), ...(result.defaults ? { defaults: plansIn(result.defaults) } : {}) }
  }
  const loadConfig = useCallback(async () => {
    const read = ++readTicket.current, edit = editTicket.current
    const result = await configRequest('getConfig')
    if (!mounted.current || read !== readTicket.current || edit !== editTicket.current) return
    if (isAppearance(result.appearance)) { appearanceRef.current = { shell: result.appearance.shell, follow: result.appearance.follow }; setAppearanceState(appearanceRef.current) }
    keyStart.current = null; envelopeRef.current = result; draftRef.current = clone(result.config)
    setEnvelope(result); setDraft(draftRef.current); setDirty(false); dirtyRef.current = false
    setFields([]); setError(null); acceptRevision(result.revision)
  }, [client, acceptRevision])
  useEffect(() => {
    mounted.current = true
    // An attachment token is scoped to a single connection. A new controller can
    // restart its sequence at zero, and old samples must not light its model.
    let source: string | undefined
    let device: Snapshot['controller']
    let disconnected = false
    const clearInput = () => {
      lastSequence.current = -1
      inputReceivedAt.current = 0; activeValuesRef.current = {}
      attitudeRef.current = restingAttitude; motionAt.current = null
      for (const listener of activeListeners.current) listener()
    }
    const observeSource = (status: Snapshot) => {
      observeController(status)
      device = status.controller
      const attachment = status.controller?.session ?? ''
      const missing = status.connection.state !== 'connected' || !acceptsFamily(device)
      if (source !== attachment || disconnected !== missing) clearInput()
      source = attachment; disconnected = missing
    }
    const changedFamily = () => {
      if (!acceptsFamily(device)) { clearInput(); disconnected = true }
    }
    window.addEventListener('ds-controller-preference', changedFamily)
    const readCurrent = (): void => {
      const ticket = activityTicket.current
      if (!client.isActive) return
      if (!dirtyRef.current) void loadConfig().catch(value => {
        if (mounted.current && ticket === activityTicket.current) setError(asError(value))
      })
      void client.request<Snapshot>('getSnapshot').then(value => {
        if (!mounted.current || ticket !== activityTicket.current) return
        observeSource(value); setSnapshot(value); acceptRevision(value.config.revision); setRefreshResult(value.lastRefresh?.result ?? null)
      }).catch(value => { if (mounted.current && ticket === activityTicket.current) setError(asError(value)) })
    }
    const activity = client.subscribeActivity(value => {
      ++activityTicket.current; ++readTicket.current
      // Cancel synchronously before acknowledging native pause, rather than
      // waiting for a React effect cleanup in a later turn.
      if (validationTimer.current !== null) clearTimeout(validationTimer.current)
      validationTimer.current = null
      setActive(value)
      clearInput(); source = undefined; disconnected = false
      setActivityVersion(version => version + 1)
      if (value) readCurrent()
    })
    setActive(client.isActive); readCurrent()
    const unsubscribe = client.subscribe(event => {
      if (event.type === 'liveInput') {
        if (disconnected || !acceptsFamily(event.payload.controller) ||
            source !== undefined && (event.payload.controller?.session ?? '') !== source) return
        if (event.payload.sequence <= lastSequence.current) return
        lastSequence.current = event.payload.sequence; activeValuesRef.current = activeValues(event.payload); inputReceivedAt.current = performance.now()
        const motion = event.payload.motion, sampled = event.payload.sampledAt
        if (motion) { attitudeRef.current = fuseAttitude(attitudeRef.current, motion, motionAt.current === null ? 0 : sampled - motionAt.current); motionAt.current = sampled }
        else { attitudeRef.current = restingAttitude; motionAt.current = null }
        for (const listener of activeListeners.current) listener()
      } else {
        observeSource(event.payload); setSnapshot(event.payload); acceptRevision(event.payload.config.revision)
        if (event.payload.lastRefresh) setRefreshResult(event.payload.lastRefresh.result)
      }
    })
    const errors = client.subscribeErrors(setError)
    return () => {
      window.removeEventListener('ds-controller-preference', changedFamily)
      mounted.current = false; ++readTicket.current; ++activityTicket.current; activity(); unsubscribe(); errors()
    }
  }, [client, loadConfig, acceptRevision])
  useEffect(() => {
    if (!active || !client.isActive || !dirty || !draft) return
    const edit = editTicket.current, ticket = activityTicket.current
    const timer = setTimeout(() => {
      validationTimer.current = null
      if (!client.isActive || ticket !== activityTicket.current) return
      void client.request<{ valid: boolean; fields: FieldError[] }>('validateConfig', { config: outgoing(draft) }).then(result => {
        if (mounted.current && ticket === activityTicket.current && edit === editTicket.current) setFields(result.fields)
      }).catch(value => { if (mounted.current && ticket === activityTicket.current && edit === editTicket.current) setError(asError(value)) })
    }, 400)
    validationTimer.current = timer
    return () => { clearTimeout(timer); if (validationTimer.current === timer) validationTimer.current = null }
  }, [client, dirty, draft, active, activityVersion])
  function replaceDraft(next: Config, saved: Config): void {
    ++editTicket.current
    draftRef.current = next; setDraft(next)
    dirtyRef.current = countChanges(saved, next) > 0; setDirty(dirtyRef.current)
    setError(null)
    if (!dirtyRef.current) { setFields([]); keyStart.current = null }
  }
  function updateDraft(update: (previous: Config) => Config, keys: boolean): void {
    const previous = draftRef.current, saved = envelopeRef.current?.config
    if (!previous || !saved) return
    const next = update(previous)
    if (keys) keyStart.current ??= { saved, before: previous }
    else if (keyStart.current) keyStart.current.before = update(keyStart.current.before)
    replaceDraft(next, saved)
  }
  // AC-COVER B3: every edit of the draft lets a feel go with its function (`letGo`), as `dsctl` does.
  function change(update: (previous: Config) => Config, keys = true): void {
    updateDraft(previous => letGo(previous, update(previous), envelopeRef.current?.defaults), keys)
  }
  function edit(path: string, value: unknown): void {
    const keys = /^(base|macro|triggers|macros)\./.test(path)
    if (profile && inLayer(path)) { change(previous => writeLayer(previous, profile, path, value), keys); return }
    change(previous => {
      const next = clone(previous), parts = path.split('.')
      let target = next as unknown as Record<string, unknown>
      for (const part of parts.slice(0, -1)) target = target[part] as Record<string, unknown>
      target[parts[parts.length - 1]] = value
      return next
    }, keys)
  }
  /**
   * Design 13: an edit enters the draft only if the check finds nothing new in it; otherwise the card at `path`
   * says why, in words, and the draft stays as it was. Returns that reason.
   */
  function accept(edited: Config, path: string, applyNotice?: string): Promise<string | null> {
    const pending = validateEdit(edited, path, applyNotice)
    if (applyNotice === undefined) {
      checkingKeys.current.add(pending)
      const clear = () => { checkingKeys.current.delete(pending) }
      void pending.then(clear, clear)
    }
    return pending
  }
  async function validateEdit(edited: Config, path: string, applyNotice?: string): Promise<string | null> {
    const ticket = editTicket.current, draft = draftRef.current
    const next = draft ? letGo(draft, edited, envelope?.defaults) : edited
    const known = new Set(fields.map(item => item.message))
    let found: FieldError[] = []
    if (client.isActive) {
      try { found = (await client.request<{ valid: boolean; fields: FieldError[] }>('validateConfig', { config: outgoing(next) })).fields }
      catch (value) { found = [{ path: '$', message: asError(value).message }] }
    }
    if (!mounted.current) return t('model.failed.error')
    const reason = [...new Set(found.map(item => item.message))].filter(message => !known.has(message)).join(t('list.semicolon.label')) || null
    setFocus(reason ? { path, message: reason } : { path })
    // An immediate save stays in its editor until native accepts it. Publishing a new
    // macro as a draft first would make the same name look taken after a failed write.
    if (!reason && applyNotice !== undefined) {
      if (ticket !== editTicket.current) return t('app.appBridge.busy.error')
      // Immediate macro and wheel writes own their changes only.
      const saved = envelopeRef.current?.config
      const candidate = draft && saved ? rebase(draft, next, saved) : null
      return candidate ? mutate('applyConfig', candidate, applyNotice, [], false, next) : t('diagnostics.stale.error')
    }
    if (!reason) {
      const current = draftRef.current
      const merged = ticket === editTicket.current ? next : draft && current && rebase(draft, next, current)
      if (!merged) return refuse(path, null, t('app.appBridge.busy.error'))
      updateDraft(() => merged, true)
    }
    return reason
  }
  const refuse = (path: string, value: unknown, fallback: string) => {
    const message = value instanceof Error ? value.message : fallback
    setFocus({ path, message }); return message
  }
  /** One binding (`base.cross`, `triggers.hold:triangle`) in Global (`app` null) or an app's layer; `null` = back to Global. */
  async function editBinding(path: string, app: string | null, selection: BindingSelection | null): Promise<void> {
    if (!draft) return
    try {
      const next = applyBindingSelection(draft, path, app, selection)
      // PROFILE-VIEW §18: back to Global, the key plays Global's feel again.
      await accept(stamp(selection === null && app ? withFeel(next, path, app) : next, path), path)
    }
    catch (value) { refuse(path, value, t('model.binding.invalid.error')) }
  }
  /** PROFILE-VIEW §18: a value every Profile reads from one place (a key's feel, a trigger's resting effect), into the draft. */
  function editDraft(update: (previous: Config) => Config): void { change(update) }
  /** Design 12.5: asks, then moves a combo (with its per-app actions) to the trash. */
  async function deleteCombo(path: string): Promise<void> {
    if (!envelope || !await confirmDiscard(t('model.combo.delete.question', { combo: comboLabel(pathKey(path)) }))) return
    change(previous => pruneBindings(stamp(stamp(trashCombo(previous, envelope.defaults, path), path, null), `trash.${pathKey(path)}`)))
  }
  async function restoreCombo(key: string): Promise<string | null> {
    if (!envelope || !draft) return null
    const slots = envelope.catalog.macroSlots.map(slot => slot.id), path = comboPath(key, slots)
    if (typeof path !== 'string') return path.error
    if (hasCombo(draft, path)) return refuse(path, null, t('model.combo.exists.error', { combo: comboLabel(key) }))
    return accept(stamp(stamp(restore(draft, envelope.defaults, key, slots), path), `trash.${key}`, null), path)
  }
  async function forgetCombo(key: string): Promise<void> {
    if (await confirmDiscard(t('model.combo.forget.question', { combo: comboLabel(key) }))) change(previous => pruneBindings(stamp(forget(previous, key), `trash.${key}`, null)))
  }
  /** Puts `selection` on a new input, or moves the combo at `from` there. Returns why it can't, if it can't. */
  /** `app`: PROFILE-VIEW §5's 添加 — into that app's layer, where one key pressed once is its base slot; Global is untouched. */
  async function placeCombo(key: string, selection: BindingSelection | null, from?: string, app?: string): Promise<string | null> {
    if (!draft || !envelope) return null
    const macroSlots = envelope.catalog.macroSlots.map(slot => slot.id)
    const path = app ? entryPath(key, baseSlots(app).map(slot => slot.id), macroSlots) : comboPath(key, macroSlots)
    if (typeof path !== 'string') return path.error
    if (app) {
      try { return await accept(stamp(applyBindingSelection(draft, path, app, selection!), path), path) }
      catch (value) { return value instanceof Error ? value.message : t('wheel.action.invalid.error') }
    }
    if (from === path) return null
    // Design 13: the same input twice is refused, never written over the card that has it.
    if (hasCombo(draft, path)) return refuse(path, null, t('model.combo.existsCard.error', { combo: comboLabel(key) }))
    let next: Config
    try { next = from ? moveFeels(moveCombo(draft, from, path), from, path) : applyBindingSelection(putCombo(draft, path, 'none'), path, null, selection!) }
    catch (value) { return value instanceof Error ? value.message : t('wheel.action.invalid.error') }
    next = stamp(from ? stamp(next, from, null) : next, path)
    if (next.trash?.[key]) { delete next.trash[key]; if (!Object.keys(next.trash).length) delete next.trash }
    return accept(next, path)
  }
  /** Design 12.3: the controller stops driving the Mac until the recording ends; the status then carries the input. */
  async function startRecording(kind?: string): Promise<boolean> {
    try { return (await client.request<{ started: boolean }>('startRecording', kind ? { kind } : {})).started }
    catch (value) { setError(asError(value)); return false }
  }
  /** Design 15: the latest key log lines (pressed, released, decided, ran), oldest first, and whether it records (off by default). */
  const readKeyLog = useCallback((): Promise<{ lines: string[]; enabled: boolean }> => {
    const off = { lines: [], enabled: false }
    return client.isActive ? client.request<{ lines: string[]; enabled: boolean }>('getKeyLog').catch(() => off) : Promise.resolve(off)
  }, [client])
  const setKeyLog = (enabled: boolean): Promise<unknown> => client.request('setKeyLog', { enabled }).catch(() => null)
  function cancelRecording(): void { if (client.isActive) void client.request('cancelRecording').catch(() => undefined) }
  const listApplications=useCallback((refresh=false):Promise<InstalledApplication[]> => {
    if (refresh) applicationsRequest.current=null
    if (!applicationsRequest.current) applicationsRequest.current=client.request<{applications:InstalledApplication[];active?:string | null}>('getInstalledApplications')
      .then(result => {if (mounted.current) {setApplications(result.applications);setFrontProfile(result.active ?? null)};return result.applications})
      .catch(value => {applicationsRequest.current=null;if (mounted.current) setError(asError(value));return []})
    return applicationsRequest.current
  },[client])
  /** Design 14: the macro page's changes take effect at once: checked like a card edit, then applied. */
  async function commit(next: Config, path: string, notice: string): Promise<string | null> {
    return accept(next, path, notice)
  }
  /** Saves a macro: `name` makes a new user macro. Returns why it can't, if it can't. */
  async function saveMacro(id: string | null, plan: Macro, name = ''): Promise<string | null> {
    const draft = draftRef.current
    if (!draft) return null
    if (id === null) {
      const trimmed = name.trim(); id = `user:${trimmed}`
      if (!trimmed || trimmed.length > 40 || /[.\p{C}]/u.test(trimmed)) return t('model.macro.name.error')
      if (Object.hasOwn(draft.macros, id)) return t('model.macro.exists.error')
      if (Object.keys(draft.macros).filter(key => key.startsWith('user:')).length >= 32) return t('model.macro.full.error')
    }
    const next = clone(draft); next.macros[id] = plan
    return commit(stamp(next, `macros.${id}`), `macros.${id}`, t('model.macro.saved.status'))
  }
  /** Runs `plan` as the page shows it; says which step failed, or null when all ran. */
  async function testMacro(plan: Macro): Promise<{ failedStep: number | null } | { error: string }> {
    try { return await client.request<{ failedStep: number | null }>('testMacro', { macro: plan }) }
    catch (value) { return { error: asError(value).message } }
  }
  /** Design 14: a deleted user macro goes to the trash; the keys that used it are switched off. */
  async function deleteMacro(id: string): Promise<void> {
    const draft = draftRef.current
    if (!draft) return
    const uses = macroUses(draft, id).length
    if (!await confirmDiscard(uses ? t('model.macro.deleteUsed.question', { name: id.slice(5), count: uses }) : t('model.macro.delete.question', { name: id.slice(5) }))) return
    const next = removeMacro(draft, id), key = `macros.${id}`
    next.trash = { ...next.trash, [key]: { macro: draft.macros[id] } }
    await commit(stamp(stamp(next, key, null), `trash.${key}`), key, t('model.macro.trashed.status', { name: id.slice(5) }))
  }
  async function restoreMacro(key: string): Promise<string | null> {
    const id = key.slice('macros.'.length), entry = draft?.trash?.[key]
    if (!draft || !entry?.macro) return null
    if (Object.hasOwn(draft.macros, id)) return t('model.macro.restoreExists.error')
    const next = clone(draft); next.macros[id] = entry.macro
    return commit(stamp(stamp(forget(next, key), key), `trash.${key}`, null), key, t('model.macro.restored.status', { name: id.slice(5) }))
  }
  /** TSK-WHEEL: a droplet's change takes effect at once, like the macro page. Returns why it can't, if it can't. */
  async function saveWheelCell(place: WheelPlace, symbol: string, name: string, content: WheelContent): Promise<string | null> {
    if (!draft) return null
    let next: Config
    try { next = putWheelCell(draft, place, symbol, name, content) } catch (value) { return value instanceof Error ? value.message : t('wheel.action.invalid.error') }
    return commit(next, placePath(place), t('model.wheel.saved.status'))
  }
  async function deleteWheelCell(place: WheelPlace): Promise<void> {
    const cell = draft && cellAt(draft, place)
    if (!draft || !cell) return
    const inside = cell.folder ? Object.keys(cell.folder).length : 0
    if (!await confirmDiscard(inside ? t('wheel.droplet.deleteFolder.question', { name: cell.name, count: inside }) : t('wheel.droplet.delete.question', { name: cell.name }))) return
    await commit(dropWheelCell(draft, place), placePath(place), t('model.wheel.deleted.status', { name: cell.name }))
  }
  async function forgetMacro(key: string): Promise<void> {
    if (!draft || !await confirmDiscard(t('model.macro.forget.question', { name: key.slice('macros.user:'.length) }))) return
    await commit(stamp(forget(draft, key), `trash.${key}`, null), key, t('model.forgotten.status'))
  }
  const appName = (id: string) => applications.find(app => app.id === id)?.name ?? (id === selfApp ? 'DS Control' : id)
  /** An app picked from the installed list; one that already has a Profile is just selected. */
  function createProfile(app: string): void {
    if (!draft) return
    if (!draft.apps?.[app]) change(previous => ({ ...clone(previous), apps: { ...previous.apps, [app]: {} } }))
    setProfile(app)
  }
  /** TASTE-504: a new profile for `to`, a copy of `from` (null: Global, i.e. an empty one); then edit it. */
  function copyProfileTo(from: string | null, to: string): void {
    if (!draft || to === selfApp || from === selfApp || draft.apps?.[to]) return
    changeWhole(previous => copyProfile(previous, from, to)); setProfile(to)
  }
  /** A whole profile copied or moved, or a whole setup read: what belongs to a function comes with it, so nothing is let go. */
  function changeWhole(update: (previous: Config) => Config): void { updateDraft(update, true) }
  /** TASTE-504: the same profile used by another app; the first goes back to Global. */
  function moveProfileTo(from: string, to: string): void {
    if (!draft || from === selfApp || to === selfApp || !draft.apps?.[from] || draft.apps?.[to]) return
    changeWhole(previous => moveProfile(previous, from, to)); setProfile(to)
  }
  async function deleteProfile(id: string): Promise<void> {
    if (id === selfApp) {   // DS Control 的 Profile 删不掉，只能回到出厂的界面键
      if (!await confirmDiscard(t('model.self.reset.question'))) return
      change(previous => withSelf(removeProfile(previous, id), selfProfile())); return
    }
    if (!await confirmDiscard(t('model.profile.delete.question', { name: appName(id) }))) return
    change(previous => removeProfile(previous, id)); setProfile(null)
  }
  async function exportProfile(id: string): Promise<void> {
    if (!draft) return
    try {
      const result = await client.request<{ saved: boolean }>('exportProfile', { name: `${appName(id)}.dscontrol.json`, file: profileFile(draft, id, appName(id)) })
      if (result.saved) setNotice(t('model.profile.exported.status', { name: appName(id) }))
    } catch (value) { setError(asError(value)) }
  }
  /** Design 16: Global, every app profile, macros and the trash, as one file for another Mac. */
  async function exportConfig(): Promise<void> {
    if (!draft || !envelope) return
    try {
      const result = await client.request<{ saved: boolean }>('exportProfile', { name: t('model.export.file.name'), file: configFile(outgoing(draft), envelope.defaults) })
      if (result.saved) setNotice(t('model.exported.status'))
    } catch (value) { setError(asError(value)) }
  }
  async function importProfile(): Promise<void> {
    try {
      const result = await client.request<{ file: unknown }>('importProfile')
      if (result.file === null) return
      const whole = envelope && readConfigFile(result.file, envelope.defaults)
      if (whole) {
        if (!await confirmDiscard(t('model.import.question'))) return
        changeWhole(() => withSelf(plansIn(whole), selfProfile())); setProfile(null)   // the file's own feels and effects stay as they are in it
        setNotice(t('model.imported.status')); return
      }
      const file = readProfileFile(result.file)
      if (!file) { setError(new NativeError('INVALID_CONFIG', t('model.profile.invalid.error'))); return }
      if (draft?.apps?.[file.app] && !await confirmDiscard(t('model.profile.replace.question', { name: file.name }))) return
      change(previous => withSelf({ ...clone(previous), apps: { ...previous.apps, [file.app]: file.layer } }, selfProfile())); setProfile(file.app)
      setNotice(t('model.profile.imported.status', { name: file.name }))
    } catch (value) { setError(asError(value)) }
  }
  async function reread(): Promise<void> {
    if (dirtyRef.current && !await confirmDiscard(t('model.reload.question'))) return
    try { await loadConfig(); setNotice(t('model.reloaded.status')) } catch (value) { setError(asError(value)) }
  }
  /** A settings tab's own 恢复默认 (AC-SAFE): asks once, naming what goes back. */
  async function resetAsking(blocks: ResetBlock[]): Promise<void> {
    const names = blocks.map(block => t.of('reset.block', `${block}.name`)).join(t('list.separator.label'))
    if (!await confirmDiscard(t(dirtyRef.current ? 'model.defaults.blocksDirty.question' : 'model.defaults.blocks.question', { blocks: names }))) return
    await mutate('resetBlocks', draft, undefined, blocks, true)
  }
  /** `resetBlocks` (AC-SAFE): the chosen blocks back to the default; the 恢复默认 dialog has asked, so only a draft that is thrown away asks again. */
  async function mutate(type: 'applyConfig' | 'resetBlocks', config = draft, notice = t('model.applied.status'), blocks: ResetBlock[] = [], asked = false, keep?: Config, onCommit?: () => void): Promise<string | null> {
    const envelope = envelopeRef.current
    if (!envelope || !config || actionRef.current || flushingParameters.current) return t('app.appBridge.busy.error')
    if (keep && staleRef.current) return t('diagnostics.stale.error')
    if (type === 'resetBlocks' && !asked && dirtyRef.current && !await confirmDiscard(t('model.defaults.dirty.question'))) return null
    const edit = editTicket.current
    actionRef.current = true; setAction(type); setError(null)
    try {
      const result = await configRequest(type, { expectedRevision: envelope.revision, ...(type === 'applyConfig' ? { config } : { blocks }) })
      // The revision really changed even if another edit arrives during
      // the save. Retain the undo information for this exact write.
      onCommit?.()
      if (!mounted.current) return t('model.failed.error')
      // If a newer edit arrived while saving it must stay visible. Do not
      // navigate away from it, even if the earlier revision was accepted.
      const changed = edit !== editTicket.current
      const pending = changed ? draftRef.current : keep
      // The plan is previewed outside the draft. Only edits made against the
      // pre-submit revision belong on top of its newly committed additions.
      const next = pending ? rebase(onCommit ? envelope.config : config, pending, result.config) : result.config
      acceptRevision(result.revision)
      if (!next) { setNotice(t('diagnostics.stale.error')); return t('diagnostics.stale.error') }
      envelopeRef.current = result; setEnvelope(result)
      if (!changed) keyStart.current = null
      replaceDraft(clone(next), result.config)
      if (changed) return t('app.appBridge.busy.error')
      setNotice(type === 'resetBlocks' ? t('model.defaults.status') : notice)
      return null
    } catch (value) {
      const error = asError(value)
      if (mounted.current) { setError(error); setFields(error.fields) }
      return error.message
    }
    finally { actionRef.current = false; if (mounted.current) setAction(null) }
  }

  async function applyControllerPlan(saved: Config, proposed: Config, onCommit: () => void): Promise<string | null> {
    if (staleRef.current || saved !== envelopeRef.current?.config) return t('diagnostics.stale.error')
    if (!client.isActive || dirtyRef.current || keyEditor.current || pendingParameters.current.size ||
        checkingKeys.current.size || asking.current) return t('controller.plan.dirty.status')
    return mutate('applyConfig', proposed, t('controller.plan.updated.status'), [], false, undefined, onCommit)
  }

  /** Project only the edits made in Keys onto the current native revision.
   * The baseline moves with successful immediate settings writes. Conflicts
   * stop the switch instead of overwriting changes made outside the window. */
  function keyBaseline(): Config | null {
    const start = keyStart.current, saved = envelopeRef.current?.config
    return start && saved ? rebase(start.saved, start.before, saved) : null
  }
  async function finishKeys(): Promise<boolean> {
    if (checkingKeys.current.size && (await Promise.all([...checkingKeys.current])).some(Boolean)) return false
    if (!mounted.current || actionRef.current || flushingParameters.current || !client.isActive) return false
    const editor = keyEditor.current
    if (editor) {
      if (editor.busy?.()) return false
      const choice = await ask(t('keys.switch.macro.question'), true)
      if (choice === 'cancel' || !mounted.current || editor !== keyEditor.current || editor.busy?.()) return false
      if (choice === 'discard') editor.discard()
      else if (!await editor.save()) return false
    }
    if (!keyStart.current) return true
    const before = keyBaseline(), current = draftRef.current, saved = envelopeRef.current?.config
    if (!before || !current || !saved) { setNotice(t('diagnostics.stale.error')); return false }
    if (!countChanges(before, current)) { keyStart.current = null; return true }
    const choice = await ask(t('keys.switch.question'), true)
    if (choice === 'cancel' || !mounted.current) return false
    if (current !== draftRef.current || saved !== envelopeRef.current?.config || actionRef.current || !client.isActive) {
      setNotice(t('app.appBridge.busy.error')); return false
    }
    if (choice === 'discard') {
      keyStart.current = null; setFocus(null); setFields([]); setNotice('')
      replaceDraft(before, saved)
      return true
    }
    const candidate = rebase(before, current, saved)
    const failure = candidate ? await mutate('applyConfig', candidate, t('model.applied.status'), [], false, current) : t('diagnostics.stale.error')
    if (failure) { setNotice(failure); return false }
    return true
  }
  /** All exits use one gate. Clean switches stay synchronous for pad focus. */
  function leaveKeys(go: () => void): void {
    if (asking.current || leaving.current || actionRef.current || keyEditor.current?.busy?.()) return
    if (!keyEditor.current && !keyStart.current && !checkingKeys.current.size) { go(); return }
    leaving.current = true
    void finishKeys().then(leave => {
      leaving.current = false
      if (leave && mounted.current) go()
    }, value => { leaving.current = false; if (mounted.current) setError(asError(value)) })
  }
  function chooseKeyProfile(id: string | null, done?: () => void) {
    const choose = () => {
      if (id && !draftRef.current?.apps?.[id]) return
      setProfile(id); done?.()
    }
    if (id === profile && !done) return
    leaveKeys(choose)
  }
  async function resetKeys(scope: string | null): Promise<void> {
    if (asking.current || leaving.current || actionRef.current || checkingKeys.current.size) return
    const current = draftRef.current, host = envelopeRef.current
    if (!current || !host || scope && !current.apps?.[scope]) return
    if (!await confirmDiscard(t('keys.reset.question', { name: scope ? appName(scope) : t('profile.global.name') }))) return
    if (!mounted.current || current !== draftRef.current || host !== envelopeRef.current) return
    const next = resetKeyBindings(current, host.defaults, scope, host.catalog.selfProfile)
    if (next !== current) updateDraft(() => next, true)
    setFocus(null); setNotice(t('keys.reset.status'))
  }
  /**
   * 规范 1.2：设置页的开关、下拉、数字改了马上生效，不带上键位页还没应用的草稿。
   * 只改已生效的配置里这一项；草稿里也写上这一项，草稿原来有没有改动照旧。
   * 连着改（按住 → 加）时排队，每个参数只发最新的值。被拒绝时回到已生效的值，并在这一项下面说原因。
   */
  async function applyParameter(path: string, value: unknown): Promise<boolean> {
    const layered = !!profile && inLayer(path), target = layered ? `apps.${profile}.${path}` : path
    const put = (config: Config) => layered ? writeLayer(config, profile!, path, value) : setAt(config, path, value)
    return applyNow(target, put, (previous, applied) => setAt(previous, target, read(applied, target)))
  }
  /** Issue 32: a profile turned off or on, at once like the reminders' switch; one not applied yet changes with the draft. */
  async function setProfileEnabled(app: string, on: boolean): Promise<void> {
    if (!envelopeRef.current?.config.apps?.[app]) { change(previous => setProfileOn(previous, app, on)); return }
    await applyNow(`apps.${app}.enabled`, config => setProfileOn(config, app, on), (previous, applied) => setProfileOn(previous, app, !profileOff(applied, app)))
    void listApplications(true)   // which profile is in use may be another one now
  }
  /** One item changed in what is in effect (`put`), and in the draft beside its other changes; `back` undoes it there. */
  async function applyNow(target: string, put: (config: Config) => Config, back: (draft: Config, applied: Config) => Config): Promise<boolean> {
    setDraft(previous => previous && put(previous))
    pendingParameters.current.set(target, { put, back })
    if (flushingParameters.current) return true
    flushingParameters.current = true
    let ok = true
    try {
      while (pendingParameters.current.size && envelopeRef.current && client.isActive) {
        const batch = [...pendingParameters.current]; pendingParameters.current.clear()
        const applied = envelopeRef.current, config = batch.reduce((next, [, item]) => item.put(next), applied.config)
        try {
          const result = await configRequest('applyConfig', { expectedRevision: applied.revision, config })
          if (!mounted.current) return false
          envelopeRef.current = result; setEnvelope(result); acceptRevision(result.revision); setError(null)
          setFields(previous => previous.filter(item => !batch.some(([changed]) => item.path === `$.${changed}`)))
          if (!dirtyRef.current && !pendingParameters.current.size) setDraft(clone(result.config))
        } catch (value) {
          if (!mounted.current) return false
          ok = false; const error = asError(value)
          setError(error); setFields(previous => [...previous, ...error.fields])
          // 回到已生效的值（草稿里别的改动不动）。
          setDraft(previous => previous && batch.reduce((next, [, item]) => item.back(next, applied.config), previous))
        }
      }
    } finally { flushingParameters.current = false }
    return ok
  }
  async function refresh(): Promise<void> {
    if (actionRef.current) return
    actionRef.current = true; setAction('refreshConnection'); setError(null)
    try {
      const result = await client.request<RefreshResult>('refreshConnection')
      if (!mounted.current) return
      setRefreshResult(result); acceptRevision(result.configuration.revision)
      if (!dirtyRef.current) await loadConfig()
    } catch (value) { if (mounted.current) setError(asError(value)) }
    finally { actionRef.current = false; if (mounted.current) setAction(null) }
  }
  /** True when System Settings opened (TASTE-902: the guide says so when it did not). */
  async function openPermission(pane: string): Promise<boolean> {
    try { const result = await client.request<{ guidance: string; opened?: boolean }>('openPermissionPane', { pane }); setNotice(result.guidance); return result.opened !== false }
    catch (value) { setError(asError(value)); return false }
  }
  /** TASTE-902: the App keeps that the guide was seen; an older App without it leaves the page's own mark. */
  async function seeFirstRun(): Promise<void> {
    try { await client.request('setFirstRunSeen', {}) } catch { /* the page's own mark stands */ }
  }
  /** ONBOARD: the first-run guide, in its own window. */
  async function openGuide(practice?: string): Promise<boolean> {
    try { await client.request('openGuide', practice ? { practice } : {}); return true }
    catch (value) { setError(asError(value)); return false }
  }
  /** TASTE-902: Input Monitoring given after launch reaches only a new process. */
  async function relaunch(): Promise<void> {
    try { await client.request('relaunchApp', {}) } catch (value) { setError(asError(value)) }
  }
  /** Fire-and-forget controller feedback; a missing or busy controller is never an error for the page. */
  const haptic = useCallback((name: 'speech-release'): void => {
    if (client.isActive) void client.request('playHaptic', { name }).catch(() => undefined)
  }, [client])
  /** How the 3D controller is drawn. Saved natively so it survives relaunches; a failed save only loses persistence. */
  const setAppearance = useCallback((change: Partial<Appearance>): void => {
    const next = { ...appearanceRef.current, ...change }
    if (!isAppearance(next)) return
    appearanceRef.current = next; setAppearanceState(next)
    if (client.isActive) void client.request('setAppearance', next).then(() => resync(['appearance.shell', 'appearance.follow']), () => undefined)
  }, [client])
  /** TASTE-105: wears a preset or one of the player's own themes; the page switches when the status says so.
   *  `cued`: the page played the press's cue itself, so the switch it brings back does not play another. */
  async function wearTheme(id: string, cued = false): Promise<boolean> {
    if (cued) themeCued.current = Date.now() + 3000
    try { await client.request('useTheme', { id }); setError(null); void resync(['theme.current']); return true }
    catch (value) { themeCued.current = 0; setError(asError(value)); return false }
  }
  /** TASTE-105: stores one of the player's own themes (`null` removes it). Native holds 警 at its floor.
   *  `cued` as in {@link wearTheme}. */
  async function saveTheme(id: string, theme: OwnTheme | null, cued = false): Promise<boolean> {
    if (cued) themeCued.current = Date.now() + 3000
    try { await client.request('saveTheme', { id, theme }); setError(null); void resync(['theme.mine', 'theme.current']); return true }
    catch (value) { themeCued.current = 0; setError(asError(value)); return false }
  }
  /** ST-05: the configuration read again because something else wrote it (`dsctl theme set`, 撤销) while 工坊 › 主题 is
   *  open; a draft with unapplied edits keeps them, as after the page's own theme writes. */
  const resyncTheme = () => resync(['theme.mine', 'theme.current'])
  /** FILTER: writes the chain being drawn (config.json `filter.current`). The cue plays once, when native's status
   *  brings the chain back (`followStoredChain`), so a switch from here, `dsctl` or 撤销 sounds the same. */
  async function setFilter(chain: Chain): Promise<boolean> {
    try { await client.request('setFilter', { chain: chain.map(storedStep) }); setError(null); void resync(['filter.current']); return true }
    catch (value) { setError(asError(value)); return false }
  }
  /** HANDOFF-RECONNECT: starts the link again with what is stored; `false` when it could not. */
  async function reconnectHandoff(): Promise<boolean> {
    try {
      const handoff = await client.request<Handoff>('reconnectHandoff')
      setSnapshot(previous => previous ? { ...previous, handoff } : previous); setError(null); return true
    } catch (value) { setError(asError(value)); return false }
  }
  /** The stored passphrase, asked for when its copy button is pressed and not kept; null when there is none. */
  async function handoffPassphrase(): Promise<string | null> {
    try { return (await client.request<{ passphrase: string }>('handoffPassphrase')).passphrase || null }
    catch { return null }
  }
  /** `null` keeps the stored value; a `''` passphrase turns the link off. */
  async function setHandoff(passphrase: string | null, edge: HandoffEdge, host: string | null = null): Promise<boolean> {
    try {
      const handoff = await client.request<Handoff>('setHandoff', { passphrase, edge, host })
      setSnapshot(previous => previous ? { ...previous, handoff } : previous); setError(null); return true
    } catch (value) { setError(asError(value)); return false }
  }
  /** HOP-WHEEL: every computer of the round, this one included: what they are called, their symbols and places; one left out
   *  is forgotten, and a new address is dialled. */
  async function setComputers(computers: Pick<HopComputer, 'key' | 'symbol' | 'named' | 'name' | 'slot'>[]): Promise<boolean> {
    try {
      const handoff = await client.request<Handoff>('setComputers', { computers: computers.map(({ key, symbol, named, name, slot }) => ({ key, name: named ? name : null, symbol, slot })) })
      setSnapshot(previous => previous ? { ...previous, handoff } : previous); setError(null); return true
    } catch (value) { setError(asError(value)); return false }
  }
  /** TSK-REMIND R7: plays one reminder (cue and voice) on the controller; the page's 试听. */
  async function previewReminder(kind: ReminderKind): Promise<void> {
    try {
      const reminders = await client.request<Reminders>('previewReminder', { kind })
      setSnapshot(previous => previous ? { ...previous, reminders } : previous); setError(null)
    } catch (value) { setError(asError(value)) }
  }
  /**
   * CFG-CORE: `setHaptics`, `setAppearance`, `setMicLock` and `setMemoFeedback` now write the configuration natively, so
   * its revision moves on. Read the envelope again so the next change is not refused as stale. A draft with unapplied
   * edits keeps them field by field (PROFILE-VIEW §20: a strength change no longer takes the draft's feels with the
   * rest of `haptics`), and takes what was saved meanwhile, `own` (what this command wrote) included. When something
   * else changed a value the draft changed too, the page stays on its old revision, as for any outside change.
   */
  async function resync(own: readonly string[]): Promise<void> {
    if (!client.isActive) return
    try {
      const result = await configRequest('getConfig')
      if (!mounted.current) return
      const base = envelopeRef.current?.config, saved = result.config
      const moved = (config: Config) => !dirtyRef.current ? clone(saved) : base ? rebase(base, config, saved, own) : null
      const ownOnly = (config: Config) => own.reduce((next, path) => setAt(next, path, read(saved, path)), config)
      if (draftRef.current && !moved(draftRef.current)) { setDraft(previous => previous && ownOnly(previous)); return }
      envelopeRef.current = result; setEnvelope(result); acceptRevision(result.revision)
      setDraft(previous => previous && (moved(previous) ?? ownOnly(previous)))
    } catch { /* the page reads it again on the next status */ }
  }
  async function setHaptics(feel: string, strength: number): Promise<void> {
    try {
      const haptics = await client.request<Haptics>('setHaptics', { feel, strength })
      setSnapshot(previous => previous ? { ...previous, haptics } : previous); setError(null); void resync(['haptics.feel', 'haptics.strength'])
    } catch (value) { setError(asError(value)) }
  }
  /** LOGIN-START: the menu's own switch. Off in the system's list, native opens that list and it stays as it was. */
  async function setStartAtLogin(enabled: boolean): Promise<void> {
    try {
      const { startAtLogin } = await client.request<Pick<Snapshot, 'startAtLogin'>>('setStartAtLogin', { enabled })
      setSnapshot(previous => previous ? { ...previous, startAtLogin } : previous); setError(null)
    } catch (value) { setError(asError(value)) }
  }
  /** Whether DS Control asks GitHub for a newer version. */
  async function setUpdateCheck(enabled: boolean): Promise<void> {
    try {
      const { updateCheck } = await client.request<Pick<Snapshot, 'updateCheck'>>('setUpdateCheck', { enabled })
      setSnapshot(previous => previous ? { ...previous, updateCheck } : previous); setError(null)
    } catch (value) { setError(asError(value)) }
  }
  /** The system audio service stopped answering: DS Control's root helper restarts it. */
  async function restartAudio(): Promise<void> {
    try {
      const microphone = await client.request<Microphone>('restartAudio', {})
      setSnapshot(previous => previous ? { ...previous, microphone } : previous); setError(null)
    } catch (value) { setError(asError(value)) }
  }
  /** CFG-INPUT 4.1: desktop control is off — turn it back on whatever the gestures are. */
  async function enableDesktop(): Promise<void> {
    try {
      await client.request<Record<string, never>>('enableDesktop', {})
      setSnapshot(previous => previous ? { ...previous, desktopEnabled: true } : previous); setError(null); void resync([])
    } catch (value) { setError(asError(value)) }
  }
  async function setMicLock(enabled: boolean, fallback: string | null): Promise<void> {
    try {
      const microphone = await client.request<Microphone>('setMicLock', { enabled, fallback })
      setSnapshot(previous => previous ? { ...previous, microphone } : previous); setError(null); void resync(['dictation.micLock'])
    } catch (value) { setError(asError(value)) }
  }
  /** Answers the saved note's file name and id, or null when saving failed. */
  async function finishMemo(id: string, title: string, text: string, tags: string[], repository?: string): Promise<{ name: string; note: string | null } | null> {
    try {
      const result = await client.request<{ file: string; note?: string | null }>('finishMemo', { id, title, text, tags, ...repository ? { repository } : {} })
      setSnapshot(previous => previous?.memo ? { ...previous, memo: { ...previous.memo, pending: previous.memo.pending.filter(item => item.id !== id) } } : previous)
      setNotice(t('memo.saved.note.status')); setError(null)
      const name = result.file.split('/').pop()
      return name ? { name, note: result.note ?? null } : null
    } catch (value) { setError(asError(value)); return null }
  }
  async function retryMemo(id: string): Promise<void> {
    try {
      await client.request('retryMemo', { id })
      setError(null)
      setSnapshot(previous => previous?.memo ? { ...previous, memo: { ...previous.memo, pending: previous.memo.pending.map(item => item.id === id ? { ...item, state: 'processing' as const, error: null } : item) } } : previous)
    } catch (value) { setError(asError(value)) }
  }
  async function setMemoFolder(): Promise<void> {
    try { const memo = await client.request<Memo>('setMemoFolder'); setError(null); setSnapshot(previous => previous ? { ...previous, memo } : previous) }
    catch (value) { setError(asError(value)) }
  }
  /** Design VOICE §9: the notes tab. Each answers null when native turned it down; the error shows as usual. */
  async function memoRequest<T>(type: string, payload: Record<string, unknown> = {}): Promise<T | null> {
    try { const result = await client.request<T>(type, payload); setError(null); return result } catch (value) { setError(asError(value)); return null }
  }
  const listMemos = () => memoRequest<{ memos: MemoSummary[]; tags: string[] }>('listMemos')
  const readMemo = (name: string) => memoRequest<MemoNote>('readMemo', { name })
  /** REC-LEVEL: the recording's shape for the note's player. null: not read (yet); the player works without it, so nobody is told. */
  const memoShape = async (name: string): Promise<number[] | null> => {
    try { return (await client.request<{ peaks: number[] }>('memoShape', { name })).peaks } catch { return null }
  }
  const saveMemo = (name: string, title: string, tags: string[], text: string, modified: number) =>
    memoRequest<{ name: string; modified: number }>('saveMemo', { name, title, tags, text, modified })
  const retranscribeMemo = (name: string) => memoRequest('retranscribeMemo', { name })
  const trashMemo = (name: string) => memoRequest('trashMemo', { name })
  const revealMemo = (name: string) => memoRequest('revealMemo', { name })
  const revealMemoFolder = () => memoRequest('revealMemoFolder')
  /** MP-02 (design.md §3.16 #9): the whole file to copy; `draft` (the unsaved edits) gives the file as saving would write it. */
  const memoMarkdown = async (name: string, draft?: { title: string; tags: string[]; text: string }) =>
    (await memoRequest<{ markdown: string }>('memoMarkdown', { name, ...draft }))?.markdown ?? null
  /** Design MEMO-MD R2: the app stores the clipboard's images, or the ones picked in its open panel; answers their paths. */
  const addMemoFiles = async (source: 'drop' | 'file') => (await memoRequest<{ markdown: string[] }>('addMemoFiles', { source }))?.markdown ?? null
  /** Design VOICE R8: adds the repository a pasted link points to; answers its id, or null (the error says how to sign in). */
  async function addMemoRepository(link: string): Promise<string | null> {
    const result = await memoRequest<{ id: string; memo: Memo }>('addMemoRepository', { link })
    if (result) setSnapshot(previous => previous ? { ...previous, memo: result.memo } : previous)
    return result?.id ?? null
  }
  async function deleteMemoRepository(id: string): Promise<void> {
    const memo = await memoRequest<Memo>('deleteMemoRepository', { id })
    if (memo) setSnapshot(previous => previous ? { ...previous, memo } : previous)
  }
  async function setMemoFeedback(enabled: boolean): Promise<void> {
    const memo = await memoRequest<Memo>('setMemoFeedback', { enabled })
    if (memo) { setSnapshot(previous => previous ? { ...previous, memo } : previous); void resync(['dictation.memoFeedback']) }
  }
  /** AC-COVER B10: on asks the controller to confirm (`started` false: `last` says why); off is at once. */
  async function setMemoTidy(enabled: boolean, agent?: string): Promise<boolean> {
    const result = await memoRequest<{ started?: boolean; state: MemoTidy | null }>('setMemoTidy', { enabled, ...agent ? { agent } : {} })
    if (result) setSnapshot(previous => previous?.memo ? { ...previous, memo: { ...previous.memo, tidy: result.state } } : previous)
    return result?.started ?? !!result
  }
  async function setMemoTidyOptions(options: { model?: string | null; effort?: string | null; forAgent?: string }): Promise<boolean> {
    const payload: Record<string, unknown> = {}
    if ('model' in options) payload.model = options.model ?? null
    if ('effort' in options) payload.effort = options.effort ?? null
    if (options.forAgent) payload.forAgent = options.forAgent
    const result = await memoRequest<{ state: MemoTidy | null }>('setMemoTidyOptions', payload)
    if (result) setSnapshot(previous => previous?.memo ? { ...previous, memo: { ...previous.memo, tidy: result.state } } : previous)
    return !!result
  }
  async function setMemoTidyInstructions(text: string): Promise<void> {
    const result = await memoRequest<{ state: MemoTidy | null }>('setMemoTidyInstructions', { text })
    if (result) setSnapshot(previous => previous?.memo ? { ...previous, memo: { ...previous.memo, tidy: result.state } } : previous)
  }
  const retryMemoTidy = async () => (await memoRequest<{ retrying: string[] }>('retryMemoTidy'))?.retrying ?? []
  const resolveMemoTidy = async (id: string, raise: boolean) => !!(await memoRequest<{ resolved: boolean }>('resolveMemoTidy', { id, raise }))?.resolved
  const memoOriginal = async (name: string) => (await memoRequest<{ original: MemoOriginal | null }>('memoOriginal', { name }))?.original ?? null
  const restoreMemoOriginal = (name: string, modified: number) => memoRequest<{ name: string; modified: number }>('restoreMemoOriginal', { name, modified })
  const issueAccess = (target: string) => memoRequest<IssueAccess>('issueAccess', { target })
  const raiseIssue = (name: string, repository: string) => memoRequest('raiseIssue', { name, repository })
  const openIssue = (url: string) => memoRequest('openIssue', { url })
  const playMemo = (name: string, action: 'play' | 'pause' | 'seek' | 'stop' | 'rate', value?: { position?: number; rate?: number }) =>
    memoRequest('playMemo', { name, action, ...value })
  async function openLogs(): Promise<void> {
    try { const result = await client.request<{ opened: boolean }>('openLogs'); setNotice(result.opened ? t('model.logs.opened.status') : t('model.logs.failed.error')) }
    catch (value) { setError(asError(value)) }
  }
  async function copyDiagnostics(): Promise<void> {
    try { const result = await client.request<{ copied: boolean }>('copyDiagnostics'); setNotice(result.copied ? t('model.diagnostics.copied.status') : t('model.diagnostics.failed.error')) }
    catch (value) { setError(asError(value)) }
  }
  const ambiguous = snapshot?.connection.state === 'ambiguous'
  useEffect(() => {
    // Native heals this by itself; the page only asks again so the status it shows is never left stale.
    if (!ambiguous || !active) return
    const timer = setTimeout(() => { void refresh() }, 4000)
    return () => clearTimeout(timer)
  }, [ambiguous, active]) // eslint-disable-line react-hooks/exhaustive-deps
  const stale = !!(envelope && latestRevision && !sameRevision(envelope.revision, latestRevision))
  staleRef.current = stale
  const busy = action !== null || !!(snapshot && snapshot.config.phase !== 'idle')
  const shown = draft && effective(draft, profile)
  /** The base slots as `app` sees them: DS Control's own add the sticks and allow its interface keys. */
  const baseSlots = (app: string | null = profile) => (app === selfApp ? envelope?.catalog.selfProfile?.baseSlots : undefined) ?? envelope?.catalog.baseSlots ?? []
  /** In a profile, a field message for the app's own copy of `path` wins over Global's. */
  /** AC-COVER B2: native's facts about each app's keys in `config` (see `useKeyFacts`). */
  const describeKeys = (config: Config) => client.request<KeyFactsReply>('describeKeys', { config: outgoing(config) })
  const field = (path: string, app = profile) => fields.find(item => app && item.path === `$.apps.${app}.${path}`)?.message ?? fields.find(item => item.path === '$.' + path)?.message
  // TASTE-207: how many changes wait to be applied (the footer's 「应用 N 处修改」).
  const changes = useMemo(() => dirty && envelope && draft ? Math.max(1, countChanges(envelope.config, draft)) : 0, [dirty, envelope, draft])
  return { envelope, draft: shown, fullDraft: draft, changes, snapshot, question, applications, listApplications, appIcons, loadAppIcons,
    profile, setProfile, chooseKeyProfile, registerKeyEditor, leaveKeys, resetKeys, controllerSetup, setControllerSetup, applyControllerPlan, frontProfile, baseSlots, appName, createProfile, copyProfileTo, moveProfileTo, deleteProfile, setProfileEnabled, exportProfile, exportConfig, importProfile,
    overridden: (path: string) => !!draft && overridden(draft, profile, path), inLayer: (path: string) => !!profile && inLayer(path),
    revert: (path: string) => { if (profile) change(previous => removeLayer(previous, profile, path)) },
    copyBindings: (from: string | null) => { if (profile) change(previous => copyBindings(previous, from, profile)) }, dirty, busy, stale, error, notice, fields, refreshResult,
    active, inputReceivedAt, attitudeRef, haptic, appearance, setAppearance, wearTheme, saveTheme, resyncTheme, setFilter, setHandoff, setComputers, reconnectHandoff, handoffPassphrase, setHaptics, previewReminder, setMicLock, setStartAtLogin, setUpdateCheck, restartAudio, enableDesktop, finishMemo, retryMemo, setMemoFolder, listMemos, readMemo, memoShape, saveMemo, retranscribeMemo, trashMemo, revealMemo, revealMemoFolder, memoMarkdown, addMemoFiles, playMemo, addMemoRepository, deleteMemoRepository, setMemoFeedback, setMemoTidy, setMemoTidyOptions, setMemoTidyInstructions, retryMemoTidy, resolveMemoTidy, memoOriginal, restoreMemoOriginal, issueAccess, raiseIssue, openIssue, confirmDiscard, activeValuesRef, subscribeActiveValues, edit, editBinding, editDraft, deleteCombo, restoreCombo, forgetCombo, placeCombo, startRecording, cancelRecording, saveMacro, testMacro, readKeyLog, setKeyLog, deleteMacro, restoreMacro, forgetMacro, saveWheelCell, deleteWheelCell, applyParameter, focus, reread, apply: async () => { await mutate('applyConfig') }, reset: async (blocks: ResetBlock[]) => { await mutate('resetBlocks', draft, undefined, blocks) }, resetAsking, refresh, openPermission, seeFirstRun, openGuide, relaunch, openLogs, copyDiagnostics,
    field, describeKeys }
}
export interface Appearance { shell: string; follow: boolean }
export const defaultAppearance: Appearance = { shell: '#ffffff', follow: true }
const isAppearance = (value: unknown): value is Appearance => {
  const candidate = value as Appearance | null
  return !!candidate && typeof candidate === 'object' && typeof candidate.follow === 'boolean' && typeof candidate.shell === 'string' && /^#[0-9a-f]{6}$/.test(candidate.shell)
}
export type DSControlModel = ReturnType<typeof useDSControl>

/** `parameters.cursorSpeed` 这样的路径上的值。 */
function read(config: Config, path: string): unknown {
  let node: unknown = config
  for (const part of path.split('.')) node = (node as Record<string, unknown> | undefined)?.[part]
  return node
}
/** 复制一份，把 `path` 上的值换成 `value`。 */
function setAt(config: Config, path: string, value: unknown): Config {
  const next = clone(config), parts = path.split('.')
  let target = next as unknown as Record<string, unknown>
  for (const part of parts.slice(0, -1)) target = (target[part] ??= {}) as Record<string, unknown>
  if (value === undefined) delete target[parts[parts.length - 1]]
  else target[parts[parts.length - 1]] = value
  return next
}
