// Xbox Lab controls consume the same timestamp, sticks and trigger travel as the
// desktop. They never interpret an absent IMU or touch surface as a measurement.
import { Vector3 } from 'three'
import type { LabSampleRow } from '../contracts/lab'
import { POINTER_REACH, type TrackerStep } from './tracker'

const DEAD = 0.15
const clamp = (value: number, limit: number) => Math.min(limit, Math.max(-limit, value))

/** Radial dead zone, preserving the angle and limiting diagonal speed. */
function stick(x: number, y: number) {
  const magnitude = Math.hypot(x, y)
  if (magnitude <= DEAD) return { x: 0, y: 0 }
  const gain = ((Math.min(1, magnitude) - DEAD) / (1 - DEAD)) ** 1.6 / magnitude
  return { x: x * gain, y: y * gain }
}

// The left stick moves a point in the current camera plane. At full throw it
// crosses the height of a 50° field of view in about one second. The right
// stick still controls the view and depth in the scene.
export class XboxPen {
  private position = new Vector3()
  private previous?: number

  recentre() { this.position.set(0, 0, 0) }

  step(row: LabSampleRow, speed: number, aspect: number): TrackerStep | null {
    if (!row.every(Number.isFinite)) return null
    const [time, , , , , , , rt, lx, ly] = row
    const dt = this.previous === undefined ? 0 : Math.min(0.05, Math.max(0, time - this.previous))
    this.previous = time
    const delta = stick(lx, ly)
    // Keep the ink on the canvas, including narrow side-by-side windows.
    const limit = POINTER_REACH * 0.42
    this.position.x = clamp(this.position.x + delta.x * dt * speed * POINTER_REACH, limit * aspect)
    this.position.y = clamp(this.position.y + delta.y * dt * speed * POINTER_REACH, limit)
    return { position: this.position.clone(), r2: Math.min(1, Math.max(0, rt)) }
  }
}

/** A stick held at an edge throws just once. After a disconnect wait for
 *  neutral so switching pages or reconnecting cannot produce a throw. */
export class XboxDice {
  private armed = false

  step(row: LabSampleRow, floating: boolean) {
    const left = Math.hypot(row[8], row[9])
    const toss = this.armed && (left >= 0.8 || floating)
    if (toss) this.armed = false
    if (left < 0.3 && !floating) this.armed = true
    const point = stick(row[10], row[11])
    return { toss, nudge: point.x || point.y ? point : null }
  }

  reset() { this.armed = false }
}
