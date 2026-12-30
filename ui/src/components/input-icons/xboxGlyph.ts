// Controller legends in a 24-unit square. The React page and the lightweight
// picking overlays draw the same paths, in the surrounding text colour.
const round = 'M12 2a10 10 0 1 0 0 20a10 10 0 1 0 0-20Z'
const bumper = 'M2 8Q2 5 6 5H18Q22 5 22 8V19H2Z'
const trigger = 'M3 21V9Q3 3 9 3H15Q21 3 21 9V21Z'
const left = 'M6.5 8.5v7h4'
const right = 'M6 15.5v-7h2.5a2 2 0 0 1 0 4H6m2.5 0 2.5 3'
const b = 'M14 8.5h2a1.75 1.75 0 0 1 0 3.5h-2m2 0a1.75 1.75 0 0 1 0 3.5h-2v-7'
const t = 'M13.5 8.5h5M16 8.5v7'
const s = 'M17.8 9Q14 7.4 14 10q0 1.4 2 2t2 2q0 2.5-4 1'
const dpad = 'M8 2h8l6 6v8l-6 6H8l-6-6V8Z'
const up = 'M9 5l3-3 3 3', down = 'M9 19l3 3 3-3'
const tilt = up + down + 'M4 9l-3 3 3 3M20 9l3 3-3 3'
export type StickMotion = 'leftStick' | 'rightStick' | 'rightStickUp' | 'rightStickDown'
export function xboxStickPath(motion: StickMotion): string {
  const arrows = motion === 'rightStickUp' ? up : motion === 'rightStickDown' ? down : tilt
  return arrows + (motion === 'leftStick' ? left : right) + s
}
const paths: Record<string, string> = {
  cross: round + 'M8 17l4-10 4 10M9.5 14h5',
  circle: round + 'M9 7h3.5a2.5 2.5 0 0 1 0 5H9m3.5 0a2.5 2.5 0 0 1 0 5H9V7',
  square: round + 'M8.5 7.5l7 9m0-9-7 9',
  triangle: round + 'M8 7.5l4 5 4-5M12 12.5V17',
  l1: bumper + left + b, r1: bumper + right + b,
  l2: trigger + left + t, r2: trigger + right + t,
  l3: round + left + s, r3: round + right + s,
  options: round + 'M7 8h10M7 12h10M7 16h10',
  create: round + 'M8 14H6V7h9v2M10 11h8v6h-8Z',
  touchpad: 'M8 12h8a5 5 0 0 1 0 10H8a5 5 0 0 1 0-10ZM12 16V3M8 7l4-4 4 4',
  ps: round + 'M6 4Q12 5 19 18M18 4Q12 5 5 18',
  up: dpad + 'M7 12l5-5 5 5M12 7v10', down: dpad + 'M7 12l5 5 5-5M12 17V7',
  left: dpad + 'M12 7l-5 5 5 5M7 12h10', right: dpad + 'M12 7l5 5-5 5M17 12H7',
}
export const xboxPadId = (id: string) => id === 'home' ? 'ps' : id === 'share' ? 'touchpad' : id === 'rs' ? 'r3' : id
export function xboxPath(id: string): string | undefined {
  const key = xboxPadId(id)
  return Object.hasOwn(paths, key) ? paths[key] : undefined
}
