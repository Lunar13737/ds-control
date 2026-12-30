// The first-run guide's steps: which there are, in what order, what each waits for and which
// keys AIDA shows on its own body. Nothing the user reads is here: every line is `guide.<step>.*` in the dictionaries, in
// one block, in this order.
import type { PadKeyId } from '../components/input-icons/KeyGlyph'
import type { ControllerInputId, PadKey } from '../contracts'

/** What is true of this computer now (`GuideFlow.push`). */
export type GuideState = {
  open: boolean; step: string; system: 'mac' | 'win'; shell: string; document: string
  /** GuideFlow may receive its first live controller after the page has loaded. */
  xbox?: boolean
  pointerBlock?: string
  /** An explicit, repeatable exercise outside the saved first-run sequence. */
  practice?: string
  practiceEpoch?: number
  /** The controller is connected; DS Control's window is in front; a note is being recorded; the floating keyboard, the real AIDA and Reach are open; the guide has the keyboard. */
  pad: boolean; app: boolean; recording: boolean; keyboard: boolean; aida: boolean; picking: boolean; front: boolean
  /** The microphone the input method is to listen to, as this computer lists it (empty: there is none), and whether the system listens to it now. */
  microphone: string; listening: boolean
  /** The browser that can take DS Control's extension (empty: none), the extension's folder, and whether it is connected. */
  browser: string; folder: string; linked: boolean
  /** The browser that still runs an older extension than the folder holds (empty: none). */
  outdated: string
  /** A newer version of DS Control (`UpdateFlow`): asked about, loading, being put in, or one that did not go in. */
  update: { phase: 'none' | 'offer' | 'loading' | 'installing' | 'failed'; version: string; percent: number; news: News[] }
  /** Only this one step, out of turn. */
  alone: boolean
  /** The language is still to be chosen: a computer new to DS Control, and nothing chosen in an installer. */
  asks: boolean
  /** `authorized`, `denied`, `needsRestart`…, by permission. */
  permissions: Record<string, string>
  holdKey: string; toggleKey: string
  /** The Windows keyboard driver (`VoiceDriver`): `notNeeded`, `missing`, `installing`, `restart`, `connecting`, `failed`, `ready`. */
  driver: string; driverResult: string
  doubao: boolean; agents: string[]
  /** GitHub's command line (`IssueAccess`): `missing`, `signedOut`, `ready`, `failed`; empty until known. */
  github: string
}
/** What one version brought (`AppNews`): by language, each a title, which may be empty, and a text. */
export interface News { version: string; words: Record<string, [title: string, text: string][]> }
export const nothing: GuideState = {
  open: false, step: '', system: 'mac', shell: '', document: '', pad: false, app: false, recording: false, keyboard: false, aida: false, picking: false, front: false, microphone: '', listening: false,
  browser: '', folder: '', linked: false, outdated: '', update: { phase: 'none', version: '', percent: 0, news: [] }, alone: false, asks: false,
  permissions: {}, holdKey: '', toggleKey: '', driver: 'notNeeded', driverResult: '', doubao: false, agents: [], github: '',
}

// A controller microphone helper and raw HID Input Monitoring belong to
// the Sony path. Keep all other permission states exactly as the host reported.
export function guideForController(state: GuideState, xbox: boolean): GuideState {
  if (!xbox) return state
  const permissions = Object.fromEntries(Object.entries(state.permissions).filter(([name]) =>
    name !== 'inputMonitoring' && name !== 'bluetoothAudio'))
  return { ...state, xbox: true, permissions, driver: 'notNeeded' }
}

export const chapters = ['pad', 'speak', 'tools', 'agent'] as const
/** Matches GuideFlow's isolated practice route. No setup actions in this mode. */
export const exercises: readonly string[] = ['parts', 'move', 'right', 'speak', 'send', 'edit', 'apps', 'zoom', 'memo', 'keyboard', 'reach', 'call']
/** A moment of a demonstration: these keys down, for so long, and what the lamp does meanwhile. */
export type Beat = { keys: readonly ControllerInputId[]; ms: number; lamp?: 'blink' | 'dark'; rightTrigger?: number }
/** What comes and goes again: a step may wait for it to have been there and be over. */
const passing = ['recording', 'picking', 'front'] as const
/** What has happened since the step began. */
export type Seen = { was: GuideState; had: Partial<Record<typeof passing[number], boolean>> }
/** One of the things a step has done one after another; its words are `guide.<step>.<drill>.*`. */
export type Drill = { id: string; demo: readonly Beat[] }

export type Step = {
  id: string; chapter: typeof chapters[number]
  /** Left out when the user says the controller is known already. */
  basics?: boolean
  /** The step is part of this computer's guide (default: it is). */
  here?: (now: GuideState) => boolean
  /** Already so when the step comes up: it is passed over. */
  already?: (now: GuideState) => boolean
  /** Taught to whoever is new even when it is `already` so: then there is nothing to do but look (`<step>.linked`). */
  taught?: boolean
  /** Done, going by what is true now and what was when the step began. Without it the user says so, or the page does. */
  done?: (now: GuideState, seen: Seen) => boolean
  demo?: readonly Beat[]
  drills?: readonly Drill[]
  /** The controller is off when the demonstration begins: its lamp is dark. */
  dark?: boolean
  /** What it teaches puts another window in front: the guide takes the keyboard back, or its choices could not be made with the controller. */
  leaves?: boolean
}
const press = (ms: number, ...keys: ControllerInputId[]): Beat => ({ keys, ms })
const rest = (ms: number): Beat => ({ keys: [], ms })

// Xbox uses a physical pairing switch. Guarded Return needs a partial
// squeeze before full travel after the warning pulse, without a trigger wall.
const xboxSend: readonly Beat[] = [
  press(700, 'leftShoulder'), press(350, 'leftShoulder', 'dpadDown'), press(300, 'leftShoulder'),
  { ...press(550, 'leftShoulder', 'rightTrigger'), rightTrigger: .5 },
  press(550, 'leftShoulder', 'rightTrigger'), rest(900),
]
// Show two alternatives with a full release between them, never as a chord.
const xboxSpeak = [press(2200, 'view'), rest(900), press(2200, 'touchpad'), rest(900)]
export function demoForController(step: Step | null | undefined, xbox: boolean): readonly Beat[] | undefined {
  if (xbox && step?.id === 'pair') return undefined
  if (xbox && step?.id === 'send') return xboxSend
  if (xbox && step?.id === 'speak') return xboxSpeak
  return step?.demo
}
const allowed = (now: GuideState) => Object.values(now.permissions).length > 0 && Object.values(now.permissions).every(state => state === 'authorized')
const driven = (now: GuideState) => now.driver === 'ready' || now.driver === 'notNeeded'

/** The extension is there, and as new as the one in the folder. */
const fresh = (now: GuideState) => now.linked && !now.outdated

/** A key pressed while L1 is held, as all of these are. */
const withL1 = (id: string, key: ControllerInputId, ms = 450): Drill => ({ id, demo: [press(600, 'leftShoulder'), press(ms, 'leftShoulder', key), press(300, 'leftShoulder'), rest(900)] })

export const steps: readonly Step[] = [
  // Before a word is said: what follows is in the language chosen here, and so is all of DS Control.
  { id: 'language', chapter: 'pad', already: now => !now.asks },
  { id: 'hi', chapter: 'pad' },
  // How to pair comes first, for everyone: the keys do it from a controller that is off too. With one connected it is only
  // shown, as pressing them would cut it off; whoever does so anyway is waited for until it is back.
  { id: 'pair', chapter: 'pad', dark: true, taught: true, here: now => !now.xbox || !now.pad, already: now => now.pad, done: (now, { was }) => now.pad && !was.pad,
    demo: [press(5000, 'view', 'home'), { ...press(1300, 'view', 'home'), lamp: 'blink' }, { ...rest(1000), lamp: 'blink' }] },
  { id: 'on', chapter: 'pad', basics: true, dark: true, taught: true, here: now => !now.xbox || !now.pad, already: now => now.pad, done: (now, { was }) => now.pad && !was.pad, demo: [press(400, 'home'), { ...rest(2200), lamp: 'blink' }, { ...rest(700), lamp: 'dark' }] },
  { id: 'perm', chapter: 'pad', already: allowed, done: allowed },
  // Without Input Monitoring a Mac does not let DS Control see the controller, so only now is it known whether it is there.
  { id: 'seen', chapter: 'pad', dark: true, already: now => now.pad, done: now => now.pad, demo: [press(400, 'home'), { ...rest(2200), lamp: 'blink' }] },
  { id: 'parts', chapter: 'pad', basics: true, here: now => now.pad || !!now.xbox },
  { id: 'move', chapter: 'pad', basics: true, demo: [press(1300, 'leftStickRight'), press(500, 'buttonA'), rest(800)] },
  { id: 'right', chapter: 'pad', basics: true, demo: [press(1300, 'leftStickRight'), press(500, 'buttonB'), rest(800)] },
  // macOS can reserve the Xbox button, and a wired pad cannot be powered off here.
  { id: 'home', chapter: 'pad', basics: true, here: now => !now.xbox, leaves: true, done: (now, { was }) => now.app && !was.app, demo: [press(1000, 'home'), rest(1300)] },
  { id: 'off', chapter: 'pad', basics: true, here: now => !now.xbox, demo: [press(10000, 'home'), { ...press(700, 'home'), lamp: 'dark' }, { ...rest(1600), lamp: 'dark' }] },
  { id: 'what', chapter: 'pad' },
  { id: 'doubao', chapter: 'speak', already: now => now.doubao, done: now => now.doubao },
  { id: 'key', chapter: 'speak' },
  { id: 'driver', chapter: 'speak', here: now => now.driver !== 'notNeeded', already: driven, done: driven },
  // After the driver: on Windows that is what brings the microphone.
  { id: 'mic', chapter: 'speak' },
  { id: 'speak', chapter: 'speak', demo: [press(2200, 'touchpad'), rest(900)] },
  { id: 'send', chapter: 'speak', demo: [press(700, 'leftShoulder'), press(600, 'leftShoulder', 'dpadDown'), press(350, 'leftShoulder'), press(900, 'leftShoulder', 'rightTrigger'), rest(900)] },
  // In an order in which each has something to work on: what is deleted comes back, what is cut is pasted.
  { id: 'edit', chapter: 'speak', drills: [
    { id: 'delete', demo: [press(450, 'buttonY'), rest(1200)] }, withL1('undo', 'dpadLeft'), withL1('redo', 'dpadRight'), withL1('all', 'view'),
    withL1('copy', 'buttonX'), withL1('cut', 'buttonB'), withL1('paste', 'buttonA'),
  ] },
  { id: 'apps', chapter: 'tools', leaves: true, done: (now, { had }) => !!had.front && !now.front, demo: [press(200, 'rightShoulder'), rest(1500)] },
  // Before Reach, which needs it in a web page.
  { id: 'chrome', chapter: 'tools', leaves: true, here: now => !!now.browser, already: fresh, done: fresh },
  { id: 'reach', chapter: 'tools', leaves: true, done: (now, { had }) => !!had.picking && !now.picking, demo: [press(160, 'leftShoulder'), rest(140), press(160, 'leftShoulder'), rest(1500)] },
  { id: 'zoom', chapter: 'tools', drills: [withL1('in', 'rightStickUp', 1000), withL1('out', 'rightStickDown', 1000)] },
  { id: 'memo', chapter: 'tools', done: (now, { had }) => !!had.recording && !now.recording, demo: [press(160, 'rightShoulder'), rest(140), press(160, 'rightShoulder'), rest(1500)] },
  { id: 'keyboard', chapter: 'tools', leaves: true, done: (now, { was }) => now.keyboard && !was.keyboard, demo: [press(1000, 'leftStickClick', 'rightStickClick'), rest(1100)] },
  { id: 'more', chapter: 'tools' },
  // Never in turn: it comes by itself when there is a newer version (`GuideFlow.offerUpdate`).
  { id: 'update', chapter: 'tools', here: () => false },
  { id: 'agent', chapter: 'agent' },
  // After the Agent, which does all of it; for whoever wants it.
  { id: 'github', chapter: 'agent', already: now => now.github === 'ready', done: now => now.github === 'ready' },
  { id: 'call', chapter: 'agent', done: (now, { was }) => now.open && !was.open, demo: [press(500, 'leftShoulder', 'rightShoulder'), rest(1300)] },
  { id: 'ask', chapter: 'agent', done: (now, { was }) => now.aida && !was.aida },
]
/** What the editing drills have done, by the event of the box it was done in; nothing for anything else. */
export function edited(event: Event): string {
  const { type, inputType = '' } = event as InputEvent
  if (type !== 'input') return type
  return inputType === 'historyUndo' ? 'undo' : inputType === 'historyRedo' ? 'redo' : inputType.startsWith('delete') && inputType !== 'deleteByCut' ? 'delete' : ''
}
/** What `more` lists: keys worth having seen, in the order of their use. */
export const others = ['newline', 'space', 'next', 'back', 'cancel', 'save', 'stop', 'wheel', 'lock'] as const
/** The keys the `parts` step asks for, one after another: what lights up on AIDA's body, and what the user may press for it. */
export type Ask = { id: string; glyph: PadKeyId; keys: readonly ControllerInputId[] }
export const asks: readonly Ask[] = [
  { id: 'cross', glyph: 'cross', keys: ['buttonA'] },
  { id: 'circle', glyph: 'circle', keys: ['buttonB'] },
  { id: 'dpad', glyph: 'up', keys: ['dpadUp', 'dpadDown', 'dpadLeft', 'dpadRight'] },
  { id: 'left', glyph: 'l3', keys: ['leftStickUp', 'leftStickDown', 'leftStickLeft', 'leftStickRight'] },
  { id: 'right', glyph: 'rs', keys: ['rightStickUp', 'rightStickDown', 'rightStickLeft', 'rightStickRight'] },
  { id: 'shoulders', glyph: 'l1', keys: ['leftShoulder', 'rightShoulder'] },
  { id: 'triggers', glyph: 'r2', keys: ['leftTrigger', 'rightTrigger'] },
]
/** What the controller layer calls a press of these keys. */
export const askedBy = (ask: Ask, key: PadKey): boolean =>
  ask.id === 'cross' ? key === 'confirm' : ask.id === 'circle' ? key === 'back' : (ask.id === 'dpad' || ask.id === 'left') && ['up', 'down', 'left', 'right'].includes(key)
/** On a Mac without Input Monitoring the controller may be connected without DS Control seeing it. */
export const blind = (now: GuideState) => (now.permissions.inputMonitoring ?? 'authorized') !== 'authorized'

/** The step kept between launches; `+`: the user knows the controller. */
export const parse = (kept: string): { step: Step; known: boolean } => ({ step: steps.find(step => step.id === kept.replace('+', '')) ?? steps[0], known: kept.endsWith('+') })
export const kept = (step: Step, known: boolean) => step.id + (known ? '+' : '')

/** Already so, with nothing to teach about it. */
export const over = (step: Step, now: GuideState, known: boolean) => !!step.already?.(now) && (known || !step.taught)
const wanted = (step: Step, now: GuideState, known: boolean) => (!known || !step.basics) && (step.here?.(now) ?? true) && !over(step, now, known)
/** The next step there is something to do in. The last one always is. */
export function after(step: Step, now: GuideState, known: boolean): Step {
  return steps.slice(steps.indexOf(step) + 1).find(next => wanted(next, now, known)) ?? steps[steps.length - 1]
}
/** `was` follows a thing that goes away again, so that what was there when the step began still counts once it comes back. */
export function look(seen: Seen, now: GuideState): Seen {
  const gone = (['pad', 'app', 'keyboard', 'aida', 'open'] as const).filter(name => seen.was[name] && !now[name])
  const come = passing.filter(name => now[name] && !seen.had[name])
  if (!gone.length && !come.length) return seen
  return { was: gone.length ? { ...seen.was, ...Object.fromEntries(gone.map(name => [name, false])) } : seen.was, had: { ...seen.had, ...Object.fromEntries(come.map(name => [name, true])) } }
}

/** The dictionary's name of a key as `dsctl` writes it (`rightoption`). */
const keyNames: Record<string, string> = {
  rightoption: 'rightOption', option: 'leftOption', rightcmd: 'rightCommand', cmd: 'leftCommand', rightctrl: 'rightControl', ctrl: 'leftControl',
  rightshift: 'rightShift', shift: 'leftShift', space: 'space', '`': 'grave',
}
/** `rightalt+space` as the user reads it, by the names `name` gives (`key.<id>.name`). */
export const spell = (keys: string, name: (id: string) => string) => keys.split('+').filter(Boolean)
  .map(key => { const id = keyNames[key.trim().replace(/alt$/, 'option')]; return id ? name(id) : key.trim().replace(/^./, first => first.toUpperCase()) }).join(' + ')

/** A line in the pieces it is spoken in: a character of Chinese, a word of anything else. */
export const pieces = (line: string): string[] => line.match(/[\x21-\x7e]+\s*|\s+|./gu) ?? []
