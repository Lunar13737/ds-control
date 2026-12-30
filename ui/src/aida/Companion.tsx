// AIDA's body: the controller in the user's own shell colour, floating over the chat's corner. While the chat is open it
// always moves, by what AIDA is doing (moods.ts), and turns a somersault when it opens; its light bar wears the light of
// the controller in the user's hands. When the chat closes it somersaults and dives off the screen; a closed chat draws nothing.
import { useEffect, useRef, type RefObject } from 'react'
import { DualSenseScene } from '../components/DualSenseScene'
import type { ControllerInputId } from '../contracts'
import { onBeat } from '../core/beat'
import type { GapLight } from '../core/lightGap'
import { gesture, hold, leave, leaveFor, lit, speak, teach, type Mood, type Pose } from './moods'

const none = () => undefined
const turn = Math.PI * 2, flipFor = 0.75, ease = 0.13
const axes = ['pitch', 'roll', 'yaw', 'y'] as const
const near = (elapsed: number, constant: number) => 1 - Math.exp(-Math.min(0.1, Math.max(0, elapsed)) / constant)

/** The first-run guide's (guide/Guide.tsx): the keys it presses on its own body to show them, and until when it talks
 *  (`performance.now()`). With keys to show it faces the user and holds still. `held`: the keys the user
 *  holds on their own controller; they show in place of its own. */
export type Lesson = { showing: boolean; keys: readonly ControllerInputId[]; held: readonly ControllerInputId[]; talk: number; rightTrigger?: number }

export function Companion({ open, mood, shell, light, lesson }: { open: boolean; mood: Mood; shell: string; light: RefObject<string>; lesson?: RefObject<Lesson> }) {
  const pad = useRef<HTMLDivElement>(null), values = useRef<Partial<Record<ControllerInputId, number>>>({}), attitude = useRef<Pose>(hold('', 0)), lights = useRef<GapLight | null>(null)
  const listeners = useRef(new Set<() => void>())
  const subscribe = useRef((listener: () => void) => { listeners.current.add(listener); return () => { listeners.current.delete(listener) } })
  const body = useRef({ pose: hold('', 0), last: 0, turns: 0, flipped: -Infinity, left: -Infinity, mood: mood as Mood | 'heard', shown: mood, since: -Infinity, voice: 0 })
  const was = useRef(false)
  useEffect(() => {
    const now = performance.now() / 1000
    if (open) { body.current.flipped = now; body.current.turns += 1 } else if (was.current) body.current.left = now
    was.current = open
  }, [open])
  useEffect(() => {
    const now = performance.now() / 1000, it = body.current
    // An end that came while the chat was away is not acted out when it opens, nor one the user has just spoken over.
    if (it.shown !== mood) { it.mood = it.shown === 'listening' ? 'heard' : mood; it.shown = mood; it.since = open ? now : -Infinity }
    let frame = 0
    const still = matchMedia('(prefers-reduced-motion: reduce)').matches
    const draw = (at: number) => {
      if (!onBeat(at)) { frame = requestAnimationFrame(draw); return }
      const now = at / 1000, elapsed = now - it.last, away = open || still ? null : now - it.left
      it.last = now
      const colour = light.current
      lights.current = colour ? lit(colour) : null
      if (away !== null) {
        const way = leave(Math.min(away, leaveFor), it.pose)
        for (const axis of axes) attitude.current[axis] = way[axis]
        attitude.current.pitch += turn * it.turns
      } else {
        const task = lesson?.current
        const keys = task?.held.length ? task.held : task?.keys ?? []
        values.current = Object.fromEntries(keys.map(key => [key, key === 'rightTrigger' && !task?.held.length ? task?.rightTrigger ?? 1 : 1]))
        const target = task?.showing && !mood ? teach(still ? 0 : now) : hold(mood, still ? 0 : now), first = gesture(it.mood, still ? Infinity : now - it.since)
        const k = still ? 1 : Math.min(1, (now - it.flipped) / flipFor)
        for (const axis of axes) { it.pose[axis] += (target[axis] - it.pose[axis]) * (still ? 1 : near(elapsed, ease)); attitude.current[axis] = it.pose[axis] + first[axis] }
        // The bar follows the voice, so its brightness is the voice: a small nod on every word.
        const loud = mood === 'listening' && colour ? Math.max(...[1, 3, 5].map(from => parseInt(colour.slice(from, from + 2), 16))) / 255 : 0
        it.voice += (loud - it.voice) * near(elapsed, 0.06)
        if (!still) { attitude.current.pitch += 0.2 * it.voice; attitude.current.y += 4 * it.voice }
        if (task && !still && at < task.talk) { const word = speak(now); attitude.current.pitch += word.pitch; attitude.current.y += word.y }
        attitude.current.pitch += turn * (it.turns - (1 - k) ** 3)
      }
      if (pad.current) pad.current.style.transform = `translateY(${attitude.current.y.toFixed(2)}px)`
      for (const listener of listeners.current) listener()
      // A lesson is shown with reduced motion too: its keys go down and up.
      if ((!still || lesson) && (open || (away !== null && away < leaveFor))) frame = requestAnimationFrame(draw)
    }
    frame = requestAnimationFrame(draw)
    return () => cancelAnimationFrame(frame)
  }, [open, mood, light, lesson])
  return <div className="aida-pad" ref={pad} aria-hidden="true" inert>
    <DualSenseScene still selectedInput={null} activeValuesRef={values} subscribeActiveValues={subscribe.current} attitudeRef={attitude}
      lightRef={lights} shellColor={shell || undefined} availableInputs={[]} onSelect={none} onDeselect={none} />
  </div>
}
