// The first-run guide: AIDA's body, played by lines written beforehand, teaches the
// controller, speaking and the small tools, then hands over to the user's own Agent. The window sends what is true of the
// computer (`GuideFlow.push`); the steps, their order and what ends each are `steps.ts`; every line is `guide.*` in the
// dictionaries. 
//
// It is played with the controller, as a game's menu is: while the window has the keyboard the directions and the left
// stick choose, ✕ presses, ○ goes back a step (`GuideFlow.reach`, the way of AIDA's chat). In the steps that teach the
// pointer the controller stays the mouse, and in `parts` every key only answers what is asked. The mouse and the keyboard
// work all of it too: at the beginning there is no controller yet.
import { useCallback, useEffect, useMemo, useRef, useState, Fragment, type ReactNode } from 'react'
import { X } from 'lucide-react'
import { Button, CopyButton, IconButton, Notice, Steps, useCopy } from '../blocks'
import { Companion, type Lesson } from '../aida/Companion'
import type { Mood } from '../aida/moods'
import { KeyText, PadKey as PadIcon } from '../components/input-icons/KeyGlyph'
import { slotInput, type ControllerInputId } from '../contracts'
import { isXbox, useXbox } from '../core/controllerFamily'
import { setHostSystem } from '../core/hostKeys'
import { currentLanguage, sourceLanguage, t } from '../i18n'
import { PadProvider, usePadCue, usePadHeard } from '../pad/PadLayer'
import { listenWindow, type PadKey, type PadSender } from '../pad/protocol'
import { after, askedBy, asks, blind, chapters, demoForController, edited, exercises, guideForController, kept, look, nothing, others, over, parse, pieces, spell, steps, type GuideState, type Seen, type Step } from './steps'

type Post = (message: unknown) => Promise<unknown>
/** The guide for Agents as it stands online, for one that cannot read the copy in the app. */
const online = 'https://raw.githubusercontent.com/Lunar13737/ds-control/main/docs/agent-setup.md'
/** The lamp of a controller that looks for a computer, and one that is off (ownColors.ts `guideLamp`). */
const lamp = { lit: '#2f7bff', off: '#10204a' }
const letter = 38, quiet = 30_000
const agentName = (id: string) => t.has('cli.memo.tidy.agent', `${id}.name`) ? t.of('cli.memo.tidy.agent', `${id}.name`) : id
const has = (id: string) => t.has('guide', id), line = (id: string, values?: Record<string, string>) => t.of('guide', id, values)

export function Guide({ post }: { post: Post }) {
  const sender = useMemo<PadSender>(() => ({
    cue: (cue, pan) => { void post({ type: 'padCue', payload: { cue, pan: Math.max(-1, Math.min(1, Math.round(pan * 100) / 100)) } }).catch(() => undefined) },
    focus: () => undefined, text: () => undefined,
  }), [post])
  const listen = useMemo(() => listenWindow(), [])
  return <PadProvider sender={sender} listen={listen} shown bare><Lessons post={post} /></PadProvider>
}

function Lessons({ post }: { post: Post }) {
  const xbox = useXbox()
  const [received, setNow] = useState(nothing), [at, setAt] = useState<Step | null>(null), [known, setKnown] = useState(false)
  const now = useMemo(() => guideForController(received, xbox), [received, xbox])
  const [done, setDone] = useState(false), [stuck, setStuck] = useState(false), [sorry, setSorry] = useState(false)
  const [copied, setCopied] = useState(false), [none, setNone] = useState(false), [placed, setPlaced] = useState(false), [text, setText] = useState(''), [seconds, setSeconds] = useState(0), [asking, setAsking] = useState(0)
  const seen = useRef<Seen>({ was: nothing, had: {} }), latest = useRef(nothing)
  const finished = useRef(false), observed = useRef(false), targetPress = useRef<number | null>(null), stepNow = useRef<Step | null>(null)
  const live = useRef(false), answeredAt = useRef(0)
  const [composing, setComposing] = useState(false)
  const [attempt, setAttempt] = useState(0)
  const request = useRef<{ id: string; epoch: number } | null>(null)
  const standalone = !!now.practice && now.practice === at?.id
  const lesson = useRef<Lesson>({ showing: false, keys: [], held: [], talk: 0 }), light = useRef(''), answered = useRef(-1), box = useRef<HTMLTextAreaElement>(null)
  /** The steps gone through, for ○; the row of keys to find; what can be chosen. */
  const trail = useRef<Step[]>([]), parts = useRef<HTMLDivElement>(null), choices = useRef<HTMLDivElement>(null)
  const copy = useCopy(), cue = usePadCue(), heard = usePadHeard()
  // The pad hook returns a fresh callback each render. A host status refresh
  // must not restart the dictation timer while the text has stayed the same.
  const markHeard = useRef(heard); markHeard.current = heard
  const say = useCallback((type: string, words?: string) => post({ type, ...(words === undefined ? {} : { text: words }) }).then(() => true, () => false), [post])

  const begin = useCallback((step: Step, knows: boolean) => {
    if (!latest.current.open || (request.current && request.current.id !== step.id)) return
    seen.current = { was: latest.current, had: {} }
    stepNow.current = step; finished.current = false; observed.current = false; targetPress.current = null
    answeredAt.current = 0; live.current = false; setComposing(false)
    setAttempt(previous => previous + 1)
    setAt(step); setKnown(knows); setDone(false); setStuck(false); setSorry(false); setCopied(false); setNone(false); setPlaced(false); setAsking(0); answered.current = -1
    setText(has(`${step.id}.sample.text`) ? line(`${step.id}.sample.text`) : '')
    void say('step', kept(step, knows)); void say('cue', 'tutorial-tick')
  }, [say])
  const go = useCallback((step: Step, knows: boolean) => { if (at) trail.current.push(at); begin(step, knows) }, [at, begin])
  const next = useCallback(() => {
    if (!latest.current.open || request.current) return
    if (latest.current.alone) void say('close')
    else if (at) go(after(at, latest.current, known), known)
  }, [at, known, go, say])
  /** A step whose thing is so by now would only go on again. */
  const last = () => trail.current.map(step => step.here?.(latest.current) !== false && !over(step, latest.current, known)).lastIndexOf(true)
  useEffect(() => {
    latest.current = now
    if (xbox && at && at.here?.(now) === false && at.id !== 'chrome' && !now.alone && !done) next()
  }, [now, xbox, at, next, done])
  const back = () => { const from = last(); if (from >= 0) begin(trail.current.splice(from)[0], known) }
  const succeed = useCallback(() => {
    if (finished.current || !latest.current.open) return
    finished.current = true
    setDone(true); setStuck(false); markHeard.current(); void say('cue', 'tutorial-success')
    if (stepNow.current?.leaves) void say('focus')
  }, [say])

  // `parts`: the key asked for, by what is really held on the controller (`held`), or, without that, by what the controller layer makes of it.
  /** How many things this step asks for, one after another. */
  const count = at?.id === 'parts' ? asks.length : at?.drills?.length ?? 0, drill = done ? undefined : at?.drills?.[asking]
  // A single GameController drain can deliver several presses and releases
  // before React renders. Advance the physical cursor in the same callback.
  const answer = (index: number) => {
    const step = stepNow.current, total = step?.id === 'parts' ? asks.length : step?.drills?.length ?? 0
    if (!latest.current.open || finished.current || index !== answered.current + 1 || index >= total) return
    answered.current = index
    answeredAt.current = performance.now()
    if (index === total - 1) succeed(); else { setAsking(index + 1); heard(); void say('cue', 'tutorial-tick') }
  }
  const practising = at?.id === 'parts' && !done
  const press = useRef((_: ControllerInputId[]) => {}); press.current = keys => {
    const step = stepNow.current
    if (!latest.current.open || !latest.current.pad || finished.current) return
    if (step?.id === 'zoom' && lesson.current.held.includes('leftShoulder')) {
      if (keys.includes('rightStickUp')) zoom('in')
      else if (keys.includes('rightStickDown')) zoom('out')
    }
    // A click on the caption or blank space blurs the row. Only actual
    // navigation elsewhere, such as the footer buttons, takes it out of play.
    const focus = document.activeElement
    if (step?.id !== 'parts' || (focus && focus !== document.body && focus !== parts.current)) return
    const index = answered.current + 1
    if (keys.some(key => asks[index]?.keys.includes(key))) answer(index)
    else if (!keys.every(key => key === 'dpadDown' || key === 'leftStickDown')) cue('deny')   // ↓ goes on to what is below
  }
  // `zoom`: the sample grows and shrinks, by the keys the controller presses, or by the stick itself when they do not get here.
  const [large, setLarge] = useState(false)
  const drillAnswer = (id: string) => {
    const index = answered.current + 1
    if (stepNow.current?.drills?.[index]?.id === id) answer(index)
  }
  const zoom = (way: string) => { setLarge(way === 'in'); drillAnswer(way) }
  const zooming = useRef(zoom); zooming.current = zoom
  useEffect(() => {
    if (at?.id !== 'zoom') return
    setLarge(false)
    const key = (event: KeyboardEvent) => {
      const way = !(event.metaKey || event.ctrlKey) ? '' : event.key === '=' || event.key === '+' ? 'in' : event.key === '-' ? 'out' : ''
      if (way) { event.preventDefault(); zooming.current(way) }
    }
    window.addEventListener('keydown', key); return () => window.removeEventListener('keydown', key)
  }, [at, attempt])
  // `edit`: what was really done to the words in the box.
  const does = useRef((_: string) => {}); does.current = what => { if (stepNow.current?.id === 'edit') drillAnswer(what) }
  useEffect(() => {
    const element = at?.id === 'edit' ? box.current : null
    if (!element) return
    const all = () => element.selectionEnd > element.selectionStart && element.selectionStart === 0 && element.selectionEnd === element.value.length
    const happen = (event: Event) => {
      const what = edited(event), selection = what === 'select' || what === 'selectionchange'
      if (selection ? !all() : what === 'copy' || what === 'cut' ? element.selectionEnd === element.selectionStart : !what) return
      // Once the box has it: a page drawn anew in the middle of the event puts the words back.
      setTimeout(() => { if (element === box.current) does.current(selection ? 'all' : what) })
    }
    const kinds = ['input', 'select', 'copy', 'cut', 'paste'] as const
    for (const kind of kinds) element.addEventListener(kind, happen)
    document.addEventListener('selectionchange', happen)
    return () => { for (const kind of kinds) element.removeEventListener(kind, happen); document.removeEventListener('selectionchange', happen) }
  }, [at, attempt])
  // Deleted down to nothing there is nothing left to choose or to copy: the words come back, unless they were just cut.
  useEffect(() => {
    if (at?.id !== 'edit' || text || !['all', 'copy', 'cut'].includes(drill?.id ?? '')) return
    const timer = setTimeout(() => setText(line('edit.sample.text')), 100)
    return () => clearTimeout(timer)
  }, [at, drill, text])
  const find = useRef((_key: PadKey, _repeat: boolean): boolean => false); find.current = (key, repeat) => {
    const index = answered.current + 1, ask = asks[index]
    if (!ask || finished.current) return true
    // Xbox sends physical edges. A logical confirm can be B, and a direction
    // alone cannot distinguish the left stick from the D-pad.
    if (live.current || isXbox()) {
      const directions = ask.id === 'dpad' || ask.id === 'left'
      return key !== 'down' || repeat || directions || performance.now() - answeredAt.current < 400
    }
    if (askedBy(ask, key)) { if (!repeat) answer(index); return true }
    if (key === 'down') return false
    cue('deny'); return true
  }
  useEffect(() => {
    const element = practising ? parts.current : null
    if (!element) return
    const key = (event: Event) => { const { key, repeat } = (event as CustomEvent<{ key: PadKey; repeat: boolean }>).detail; if (find.current(key, repeat)) event.preventDefault() }
    element.addEventListener('padkey', key)
    return () => element.removeEventListener('padkey', key)
  }, [practising, attempt])

  // What the window says. The first time it also says how far the user got.
  const started = useRef(false), alone = useRef(false)
  const resetInput = useCallback(() => {
    lesson.current.held = []; live.current = false; targetPress.current = null
  }, [])
  useEffect(() => {
    window.addEventListener('ds-xbox', resetInput)
    return () => window.removeEventListener('ds-xbox', resetInput)
  }, [resetInput])
  useEffect(() => {
    const page = window as unknown as { __dsGuide?: { update(state: GuideState): void; held(names: string[]): void } }
    page.__dsGuide = { update: received => {
      if ((received.pad || received.xbox) && typeof received.xbox === 'boolean' && isXbox() !== received.xbox) {
        window.dispatchEvent(new CustomEvent('ds-xbox', { detail: received.xbox }))
      }
      const state = guideForController(received, isXbox())
      if (!state.open || !state.pad) resetInput()
      setHostSystem(state.system)
      latest.current = state; setNow(received)
      // A short recording, picker or guide toggle can come and go before
      // React next paints. Retain both edges of the host's report.
      seen.current = look(seen.current, state)
      if (!state.open) return
      // Some practice windows can open and close in a single batch. Keep
      // the positive observation, but never latch a permission or setup state.
      const current = stepNow.current
      if (current && exercises.includes(current.id) && current.done?.(state, seen.current)) observed.current = true
      // The host owns the saved first-run step. Repeated status pushes, or
      // hiding and showing the guide with LB+RB, are not a new request.
      if (state.practice) {
        const id = state.practice, epoch = state.practiceEpoch ?? 0
        if (!exercises.includes(id) || (request.current?.id === id && request.current.epoch === epoch)) return
        request.current = { id, epoch }; trail.current = []
        begin(parse(id).step, false)
        return
      }
      if (request.current) { request.current = null; started.current = false }
      // Finished, and opened again from the settings: from the beginning. One step out of turn, or back from it: from there.
      if (started.current && state.step && state.alone === alone.current) return
      started.current = true; alone.current = state.alone; trail.current = []
      const from = parse(state.step), known = from.known
      // A saved parts lesson can arrive before the first controller snapshot.
      const unavailable = from.step.id !== 'parts' && from.step.here?.(state) === false
      begin(!state.alone && (over(from.step, state, known) || unavailable) ? after(from.step, state, known) : from.step, known)
    }, held: names => {
      if (!latest.current.open || !latest.current.pad) return
      const now = names.map(name => slotInput[name] ?? name as ControllerInputId), fresh = now.filter(key => !lesson.current.held.includes(key))
      if (now.length) live.current = true
      lesson.current.held = now
      if (fresh.length) press.current(fresh)
    } }
    void say('ready')
    void post({ type: 'padReady', payload: { ready: true } }).catch(() => undefined)
    return () => { delete page.__dsGuide }
  }, [say, begin, post, resetInput])
  useEffect(() => {
    if (!at || done || at !== stepNow.current || !now.open) return
    seen.current = look(seen.current, now)
    if (!observed.current && !at.done?.(now, seen.current)) return
    if (at.id === 'ask') void say('done'); else succeed()
  }, [now, at, done, say, succeed])

  // A step that is done stays long enough to be read, then goes on.
  /** The browser with the old extension; it is gone for a moment while it is loaded again. */
  const renew = at?.id === 'chrome' ? now.outdated || seen.current.was.outdated : ''
  const ended = done && at ? line(`${renew ? 'chrome.renew' : at.id}.ok.title`) : ''
  useEffect(() => {
    if (!ended || standalone || !now.open) return
    const timer = setTimeout(next, 1900 + ended.length * letter)
    return () => clearTimeout(timer)
  }, [ended, next, standalone, now.open])
  // Nothing for half a minute: what usually goes wrong here comes up by itself.
  /** Connected already: only shown. */
  const linked = !!at?.taught && now.pad
  const waits = !linked && !!at && (!!at.done || at.id === 'parts' || !!at.drills || at.id === 'move' || at.id === 'right' || at.id === 'speak' || at.id === 'send') && has(`${at.id}.stuck.text`) && at.id !== 'driver'
  useEffect(() => {
    if (!waits || done || stuck || !now.open) return
    const timer = setTimeout(() => setStuck(true), quiet)
    return () => clearTimeout(timer)
  }, [at, waits, done, stuck, now.open, asking, attempt])
  // It did not go in: felt as what goes wrong in any step is.
  useEffect(() => { if (at?.id === 'update' && now.update.phase === 'failed') void say('cue', 'tutorial-fail') }, [at, now.update.phase, say])
  const fail = () => { setStuck(true); setSorry(true); void say('cue', 'tutorial-fail') }
  useEffect(() => { if (sorry) { const timer = setTimeout(() => setSorry(false), 1600); return () => clearTimeout(timer) } }, [sorry])

  // The demonstration, over and over: the keys go down on AIDA's own body, and a long press is counted.
  useEffect(() => {
    const beats = drill?.demo ?? demoForController(at, xbox), timers = new Set<ReturnType<typeof setTimeout>>()
    let flash: ReturnType<typeof setInterval> | undefined
    lesson.current.showing = (!!beats || practising) && !done; lesson.current.keys = []
    lesson.current.rightTrigger = undefined
    light.current = at?.dark && !done ? lamp.off : ''
    setSeconds(0)
    const later = (ms: number, run: () => void) => { const timer = setTimeout(() => { timers.delete(timer); run() }, ms); timers.add(timer) }
    const play = (i: number) => {
      const beat = beats![i]
      lesson.current.keys = beat.keys
      lesson.current.rightTrigger = beat.rightTrigger
      clearInterval(flash)
      if (beat.lamp === 'blink') { let on = false; flash = setInterval(() => { on = !on; light.current = on ? lamp.lit : lamp.off }, 150) }
      else light.current = beat.lamp === 'dark' || at!.dark ? lamp.off : ''
      if (beat.ms >= 4000) for (let second = 1; second <= beat.ms / 1000; second++) later(second * 1000, () => setSeconds(second))
      else if (!beat.keys.length) setSeconds(0)
      later(beat.ms, () => play((i + 1) % beats!.length))
    }
    if (beats && !done && now.open) later(1100, () => play(0))
    // The key asked for goes down and up on its body until it is found; of several, each in turn.
    if (practising && now.open) {
      const { keys } = asks[asking]
      const show = (i: number) => { lesson.current.keys = i % 2 ? [] : [keys[i / 2 % keys.length]]; later(i % 2 ? 250 : 550, () => show(i + 1)) }
      show(0)
    }
    return () => { for (const timer of timers) clearTimeout(timer); clearInterval(flash) }
  }, [at, done, now.open, practising, asking, drill, xbox, attempt])

  // Esc puts the guide away; it goes on from here the next time.
  useEffect(() => {
    const key = (event: KeyboardEvent) => { if (latest.current.open && event.key === 'Escape' && !event.isComposing && event.keyCode !== 229) { event.preventDefault(); event.stopImmediatePropagation(); void say('close') } }
    // Before the controller layer, to which Esc is ○.
    window.addEventListener('keydown', key, true); return () => window.removeEventListener('keydown', key, true)
  }, [say])
  // The words go where the keyboard is: it is in the box whenever there is one.
  const writes = at?.id === 'speak' || at?.id === 'send' || at?.id === 'edit'
  // Else the first choice is under the controller, or the keys to find are.
  useEffect(() => {
    if (!now.open) return
    const first = (done ? null : box.current ?? parts.current) ?? choices.current?.querySelector('button')
    first?.focus({ preventScroll: true })
    // The caret behind the words that are there already.
    if (first instanceof HTMLTextAreaElement) first.setSelectionRange(first.value.length, first.value.length)
  }, [at, done, none, now.open, now.driver, now.agents.length, now.update.phase, attempt])
  useEffect(() => {
    const element = writes ? box.current : null
    if (!element) return
    // ✕ writes nothing and sends nothing: how to send is what is being learned.
    const key = (event: Event) => { if ((event as CustomEvent<{ key: PadKey }>).detail.key === 'confirm') { event.preventDefault(); cue('deny') } }
    element.addEventListener('padkey', key)
    return () => element.removeEventListener('padkey', key)
  }, [writes, at, cue, attempt])
  // Dictation writes in pieces: a sentence is over when nothing more has come for a moment.
  useEffect(() => {
    if (at?.id !== 'speak' || done || composing || !now.open || !text.trim()) return
    const timer = setTimeout(succeed, 1200)
    return () => clearTimeout(timer)
  }, [at, attempt, done, composing, now.open, text, succeed])

  const relaunch = Object.values(now.permissions).includes('needsRestart')
  const news = at?.id === 'update' ? now.update.phase === 'none' ? 'offer' : now.update.phase : ''
  const told = news === 'offer' && now.update.news.length > 0
  const stage = news ? `update.${news}` : renew ? 'chrome.renew' : at?.id === 'driver' ? `driver.${now.driver}` : at?.id === 'parts' ? `parts.${asks[asking].id}` : at?.drills ? `${at.id}.${at.drills[asking].id}` : linked ? `${at!.id}.linked` : at?.id === 'mic' && !now.microphone ? 'mic.none' : at?.id ?? ''
  const title = !at ? '' : done ? ended
    : at.id === 'perm' && relaunch ? line('perm.relaunch.title')
    : at.id === 'agent' && none && !now.agents.length ? line('agent.none.title')
    : at.id === 'agent' && now.agents.length === 1 ? line('agent.found.title', { agent: agentName(now.agents[0]) })
    : at.id === 'agent' && now.agents.length ? line('agent.many.title')
    : at.id === 'chrome' && placed ? t('extension.steps.title')
    : at.id === 'github' && none ? line('github.self.title')
    : at.id === 'ask' && !now.agents.length ? line('ask.later.title')
    : has(`${stage}.title`) ? line(`${stage}.title`, { browser: renew || now.browser, version: now.update.version }) : ''
  useEffect(() => { lesson.current.talk = performance.now() + 60 + pieces(title).length * letter }, [title])

  if (!at) return <div className="guide ds-stage" />
  const id = at.id, asked = id === 'agent' && !now.agents.length && !none
  const showChapters = (xbox || standalone) && !now.alone
  const list = () => { void say('chapters') }
  const retry = () => begin(at, standalone ? false : known)
  const prompt = has(`${id}.need.text`) ? line('prompt.text', { computer: line('prompt.computer.name'), document: now.document, link: online, need: line(`${id}.need.text`) }) : ''
  const words = id === 'github' ? t('github.prompt.text') : prompt
  // Copying may take the focus away with it: it goes back to the choice that was pressed.
  const hand = () => { const from = document.activeElement; void copy(words).then(worked => { if (worked) setCopied(true); if (from instanceof HTMLElement) from.focus({ preventScroll: true }) }) }
  const agent = (label: string, kind: 'primary' | 'secondary' = 'secondary') => <Button choice kind={kind} onClick={hand}>{copied ? t('guide.copied.status') : label}</Button>
  const pick = (label: string, press: () => void = next, kind: 'primary' | 'secondary' = 'primary') => <Button choice kind={kind} onClick={press}>{label}</Button>
  const open = (place: string) => () => void say('open', place)
  const following = steps[steps.indexOf(at) + 1]
  const acts: Record<string, ReactNode> = {
    // The one it speaks already is under the controller; another one starts the page over behind this step.
    language: [sourceLanguage, 'en'].sort((a, b) => Number(b === currentLanguage()) - Number(a === currentLanguage())).map((name, i) => <Fragment key={name}>
      {pick(t(name === 'en' ? 'app.config.appearance.language.en.name' : 'app.config.appearance.language.zh.name'), () => void post({ type: 'language', text: name }).then(next, fail), i ? 'secondary' : 'primary')}</Fragment>),
    hi: <>{pick(t('guide.hi.next.action'))}{pick(t('guide.hi.know.action'), () => go(after(at, now, true), true), 'secondary')}</>,
    on: pick(t(linked ? 'guide.on.linked.action' : 'guide.on.next.action')),
    pair: linked ? pick(t('guide.pair.linked.action')) : <>{pick(t('guide.pair.open.action'), open('bluetooth'))}{blind(now) && pick(t('guide.pair.next.action'), next, 'secondary')}</>,
    off: pick(t('guide.off.next.action')),
    perm: <>{relaunch ? pick(t('guide.perm.relaunch.action'), () => void say('relaunch'))
      : pick(t('guide.perm.open.action'), open(Object.keys(now.permissions).find(name => now.permissions[name] !== 'authorized') ?? 'microphone'))}{agent(t('guide.perm.agent.action'))}</>,
    seen: <>{pick(t('guide.seen.pair.action'), () => go(steps.find(step => step.id === 'pair')!, known))}{pick(t('guide.seen.later.action'), next, 'secondary')}</>,
    what: pick(t('guide.what.next.action')),
    doubao: <>{pick(t('guide.doubao.open.action'), open('doubao'))}{agent(t('guide.doubao.agent.action'))}</>,
    key: <>{pick(t('guide.key.next.action'))}{agent(t('guide.key.agent.action'))}</>,
    driver: now.driver === 'missing' ? <>{pick(t('guide.driver.install.action'), () => void say('driver', 'install'))}{agent(t('guide.driver.agent.action'))}</>
      // The place kept is the next step: after the restart it goes on from there.
      : now.driver === 'restart' ? <>{pick(t('guide.driver.restart.action'), () => { void say('step', kept(following, known)).then(() => say('driver', 'restart')) })}{pick(t('guide.driver.later.action'), () => go(following, known), 'secondary')}</>
      : now.driver === 'failed' ? agent(t('guide.driver.agent.action')) : null,
    chrome: renew ? <>{pick(t('extension.reload.action'), () => void say('extension', 'update').then(worked => { if (!worked) fail() }))}{stuck && agent(t('guide.copy.action'))}</> : <>{pick(t(placed ? 'extension.again.action' : 'extension.install.action'), () => void say('extension', 'install').then(worked => { if (worked) setPlaced(true); else fail() }))}{stuck && agent(t('guide.copy.action'))}</>,
    mic: <>{pick(t(now.microphone ? 'guide.mic.next.action' : 'guide.mic.later.action'))}{agent(t('guide.mic.agent.action'))}</>,
    more: pick(t('guide.more.next.action')),
    update: news === 'offer' ? <>{pick(t('guide.update.install.action'), () => void say('update', 'install').then(worked => { if (!worked) void say('close') }))}
      {pick(t('guide.update.later.action'), () => void say('update', 'later'), 'secondary')}</>
      : news === 'loading' ? pick(t('guide.update.cancel.action'), () => void say('update', 'later'), 'secondary')
      : news === 'failed' ? <>{pick(t('guide.update.page.action'), () => void say('open', 'release').then(() => say('update', 'later')))}{pick(t('guide.update.later.action'), () => void say('update', 'later'), 'secondary')}</> : null,
    agent: now.agents.length ? now.agents.map((name, i) => <Fragment key={name}>{pick(line('agent.use.action', { agent: agentName(name) }), () => void say('agent', name).then(worked => worked ? succeed() : fail()), i ? 'secondary' : 'primary')}</Fragment>)
      : <>{agent(t('guide.agent.copy.action'), 'primary')}{!none && pick(t('guide.agent.none.action'), () => setNone(true), 'secondary')}</>,
    github: <>{agent(none ? t('guide.copy.action') : t('guide.github.copy.action'), 'primary')}{!none && pick(t('guide.github.self.action'), () => setNone(true), 'secondary')}{pick(none || copied ? t('guide.skip.action') : t('guide.github.later.action'), next, 'secondary')}</>,
    ask: pick(t('guide.ask.end.action'), () => void say('done')),
  }
  const waiting = news === 'loading' ? t('guide.update.loading.wait.status', { percent: now.update.percent }) : count ? t('guide.parts.count.status', { at: asking + 1, count }) : id === 'reach' && now.picking ? t('guide.reach.busy.status') : id === 'pair' && blind(now) && !linked ? t('guide.pair.blind.status') : id === 'memo' && now.recording ? t('guide.memo.busy.status') : id === 'agent' && now.agents.length || id === 'github' && !copied && !none ? '' : has(`${stage}.wait.status`) ? line(`${stage}.wait.status`) : ''
  const wrong = id === 'driver' ? (now.driver !== 'missing' || !now.driverResult ? '' : line(now.driverResult === 'declined' ? 'driver.declined.text' : 'driver.stuck.text'))
    : stuck && has(`${renew ? stage : id}.stuck.text`) ? line(`${renew ? stage : id}.stuck.text`) : ''
  const note = renew ? t('extension.reload.status') : id === 'agent' && now.agents.length ? t('guide.agent.found.text') : (id === 'agent' || id === 'github') && none ? '' : has(`${stage}.text`) && !placed ? line(`${stage}.text`) : ''
  const mood: Mood = done ? 'done' : sorry ? 'failed' : ''
  const names = (keys: string) => spell(keys, key => t.of('key', `${key}.name`))
  const move = (id === 'move' || id === 'right') && !done && now.open, keys = has(`${stage}.keys.text`) ? `${stage}.keys.text` : `${id}.keys.text`
  const blocked = xbox && move && now.pointerBlock && t.has('guide.pointer', `${now.pointerBlock}.status`)
    ? t.of('guide.pointer', `${now.pointerBlock}.status`) : ''
  // WKWebView can suppress the menu or the final click when the stick moves a
  // little during a press. Both ends must still land on the real pointer target.
  const button = id === 'move' ? 0 : 2
  const down = (event: { button: number; ctrlKey: boolean }) => {
    targetPress.current = move && event.button === button && !event.ctrlKey ? button : null
  }
  const cancel = () => { targetPress.current = null }
  const up = (event: { button: number }) => {
    if (move && targetPress.current === button && event.button === button) succeed()
    cancel()
  }

  return <div className="guide ds-stage">
    <main className="guide-shell" data-pad-page="guide">
      <header className="guide-head">
        <div className="guide-chapter">{news ? t('guide.update.name') : <>{line(`chapter.${at.chapter}.name`)}<span aria-hidden="true">{chapters.map((name, i) => <i key={name} data-on={i <= chapters.indexOf(at.chapter) || undefined} />)}</span></>}</div>
        {!move && <span className="guide-how"><KeyText text={t('guide.choose.keys.text')} /></span>}
        <IconButton label={t('guide.pause.action')} icon={<X size={16} aria-hidden="true" />} onClick={() => void say('close')} />
      </header>
      <div className="guide-page" key={attempt} data-pad-scroll="">
        <p className="guide-say" key={title} data-long={title.length > 75 || told || undefined} aria-live="polite">{pieces(title).map((piece, i) => <span key={i} style={{ animationDelay: `${60 + i * letter}ms` }}>{piece}</span>)}</p>
        {!done && note && <p className="guide-note">{note}</p>}
        {xbox && move && <p className="guide-note">{t('guide.pointer.ready.text')}</p>}
        {!done && has(keys) && <p className="guide-keys"><KeyText text={line(keys)} />{seconds > 0 && <b>{t('guide.seconds.label', { count: seconds })}</b>}</p>}
        {told && <section className="guide-news">
          {now.update.news.map(({ version, words }) => <Fragment key={version}><h2>{t('guide.update.news.title', { version })}</h2>
            <ul>{(words[currentLanguage()] ?? words.en ?? []).map(([name, text], i) => <li key={i}>{name && <b>{name}</b>}{text}</li>)}</ul></Fragment>)}</section>}
        {id === 'perm' && <ul className="guide-list">{Object.entries(now.permissions).map(([name, state]) => <li key={name} data-on={state === 'authorized' || undefined}>
          <span>{line(`perm.${name}.label`)}</span><span>{state === 'authorized' ? t('guide.on.status') : line(`perm.${name}.text`)}</span></li>)}</ul>}
        {id === 'parts' && !done && <div ref={parts} className="guide-parts" role="group" tabIndex={0} data-pad-widget="" data-pad-hints="" aria-label={t('guide.parts.keys.label')}>
          {asks.map((ask, i) => <i key={ask.id} data-on={i < asking || undefined} data-now={i === asking || undefined}>
            <PadIcon id={ask.glyph} motion={ask.id === 'left' ? 'leftStick' : ask.id === 'right' ? 'rightStick' : undefined} />
          </i>)}</div>}
        {id === 'key' && <ul className="guide-list"><li><span>{t('guide.key.hold.label')}</span><b>{names(now.holdKey)}</b></li><li><span>{t('guide.key.toggle.label')}</span><b>{names(now.toggleKey)}</b></li></ul>}
        {id === 'mic' && now.microphone && <ul className="guide-list"><li><span>{t('guide.mic.own.label')}</span><b>{now.microphone}</b></li><li data-on={now.listening || undefined}><span>{t('guide.mic.system.label')}</span><span>{t(now.listening ? 'guide.mic.system.on.status' : 'guide.mic.system.off.status')}</span></li></ul>}
        {id === 'chrome' && placed && !done && <>{wrong && <Notice>{wrong}</Notice>}<Steps items={[t('extension.step.developer.status'), t('extension.step.drag.status')]} />
          <ul className="guide-list guide-copies">{now.system === 'win' && <li><span>{t('guide.chrome.page.label')}</span><CopyButton text="chrome://extensions" show /></li>}
            {wrong && <li><span>{t('guide.chrome.folder.label')}</span><CopyButton text={now.folder} show /></li>}</ul></>}
        {renew && !done && now.system === 'win' && <ul className="guide-list guide-copies"><li><span>{t('guide.chrome.page.label')}</span><CopyButton text="chrome://extensions" show /></li></ul>}
        {at.drills && !done && <ol className="guide-parts guide-drills">{at.drills.map((one, i) => <li key={one.id} data-on={i < asking || undefined} data-now={i === asking || undefined} aria-current={i === asking ? 'step' : undefined}>{line(`${id}.${one.id}.label`)}</li>)}</ol>}
        {id === 'zoom' && <p className="guide-sample" data-large={large || undefined} aria-hidden="true">{t('guide.zoom.sample.text')}</p>}
        {id === 'more' && <ul className="guide-list guide-others">{others.map(name => <li key={name}><span>{line(`more.${name}.label`)}</span><b className="guide-keys"><KeyText text={line(`more.${name}.keys.text`)} /></b></li>)}</ul>}
        {id === 'agent' && none && !done && !now.agents.length && <ul className="guide-list">{['codex', 'claude', 'deepseek'].map(name => <li key={name}><span>{line(`agent.none.${name}.label`)}</span><Button onClick={open(name)}>{agentName(name)}</Button></li>)}</ul>}
        {id === 'github' && none && !done && <ul className="guide-list">
          <li><span>{t('guide.github.self.account.label')}</span><Button onClick={open('githubAccount')}>github.com</Button></li>
          <li><span>{t('guide.github.self.tool.label')}</span><Button onClick={open('githubTool')}>cli.github.com</Button></li>
          <li><span>{t('guide.github.self.login.label')}</span><b>gh auth login</b></li></ul>}
        {id === 'ask' && <ul className="guide-list">{['first', 'second', 'third'].map(name => <li key={name}><span>{line(`ask.example.${name}.text`)}</span></li>)}</ul>}
        {writes && <div className="guide-box" data-pad-frame="" data-pad-keyboard="own"><textarea ref={box} rows={2} data-pad-widget="" aria-label={t('guide.speak.input.label')} value={text} readOnly={done} onChange={event => setText(event.currentTarget.value)}
          onCompositionStart={() => setComposing(true)}
          onCompositionEnd={event => { setComposing(false); setText(event.currentTarget.value) }}
          onKeyDown={event => {
            if (event.key !== 'Enter' || composing || event.nativeEvent.isComposing || event.keyCode === 229) return
            event.preventDefault()
            if (id === 'send' && !done && text.trim()) succeed()
          }} /></div>}
        {!done && wrong && !placed && <Notice><b>{t('guide.retry.label')}</b>{wrong}</Notice>}
        {!done && (asked || copied) && words && <pre className="guide-prompt">{words}</pre>}
      </div>
      <div className="guide-acts" ref={choices}>
        {done && !standalone && id !== 'ask' && pick(t('guide.next.action'))}
        {(xbox || standalone) && exercises.includes(id) && (done || stuck) &&
          pick(t('guide.retry.action'), retry, standalone ? 'primary' : 'secondary')}
        {!done && acts[id]}
        {!standalone && !done && wrong && prompt && !acts[id] && agent(t('guide.copy.action'))}
      </div>
      <footer className="guide-foot" data-chapters={showChapters || undefined}>
        <span data-on={done || undefined}>{done ? t('guide.done.status') : told ? <KeyText text={t('guide.update.scroll.keys.text')} /> : blocked || waiting}</span>
        {showChapters && <Button kind="quiet" data-pad-back={standalone ? '' : undefined} onClick={list}>
          {t(standalone && done ? 'guide.chapters.return.action' : 'guide.chapters.action')}
        </Button>}
        {last() >= 0 && <Button kind="quiet" data-pad-back="" onClick={back}>{t('guide.back.action')}</Button>}
        {news === 'offer' && <><Button kind="quiet" onClick={() => void say('open', 'release')}>{t('guide.update.notes.action')}</Button><Button kind="quiet" onClick={() => void say('update', 'skip')}>{t('guide.update.skip.action')}</Button></>}
        {!done && waits && !stuck && <Button kind="quiet" onClick={fail}>{t('guide.stuck.action')}</Button>}
        {!standalone && !done && !linked && !['language', 'hi', 'what', 'seen', 'mic', 'more', 'github', 'update', 'ask'].includes(id) && <Button kind="quiet" onClick={now.alone ? () => void say('extension', 'no') : next}>{t(now.alone ? 'guide.chrome.never.action' : 'guide.skip.action')}</Button>}
      </footer>
    </main>
    {/* In their steps the model is what the pointer has to reach: a press anywhere on it counts. */}
    <div className="guide-body" data-open={now.open || undefined} data-target={move || undefined}
      onPointerDown={down} onPointerUp={up} onPointerCancel={cancel} onPointerLeave={cancel}
      onMouseDown={down} onMouseUp={up} onMouseLeave={cancel}
      onClick={move && id === 'move' ? event => { if (!event.ctrlKey && event.button === 0) succeed() } : undefined}
      onContextMenu={move ? event => { event.preventDefault(); if (id === 'right') succeed() } : undefined}>
      <Companion open={now.open} mood={mood} shell={now.shell} light={light} lesson={lesson} />
    </div>
  </div>
}
