import { describe, expect, it } from 'vitest'
import type { LabSampleRow } from '../contracts/lab'
import { XboxDice, XboxPen } from './xbox'

const sample = (time: number, x: number, y: number, rt = 0): LabSampleRow =>
  [time, 0, 0, 0, 0, 0, 0, rt, x, y, 0, 0]

describe('Xbox stick pen without IMU samples', () => {
  it('respects drift, speed, time, pen pressure and recentring', () => {
    const pen = new XboxPen()
    pen.step(sample(0, 0, 0), 1, 1)
    expect(pen.step(sample(0.01, 0.06, -0.05), 1, 1)?.position.length()).toBe(0)
    const start = pen.step(sample(0.02, 1, 0, 0.3), 1, 1)!
    expect(start.r2).toBe(0.3)
    expect(start.position.x).toBeGreaterThan(0)
    const next = pen.step(sample(0.03, 0, 1), 2, 1)!
    expect(next.position.x).toBe(start.position.x)
    expect(next.position.y).toBeCloseTo(start.position.x * 2)
    expect(start.position.y).toBe(0)
    pen.recentre()
    expect(pen.step(sample(0.04, 0, 0), 1, 1)?.position.length()).toBe(0)
  })

  it('limits diagonal speed, discontinuities and travel on narrow canvases', () => {
    const pen = new XboxPen()
    pen.step(sample(0, 0, 0), 1, 1)
    const point = pen.step(sample(20, 1, -1, 2), 1, 1)!
    expect(point.r2).toBe(1)
    expect(point.position.x).toBeCloseTo(-point.position.y)
    expect(point.position.length()).toBeLessThan(0.1)
    expect(pen.step(sample(21, NaN, 0), 1, 1)).toBeNull()
    for (let i = 0; i < 12; ++i) pen.step(sample(21 + 0.05 * i, 1, 1), 3, 0.5)
    const edge = pen.step(sample(22, 0, 0), 1, 0.5)!
    expect(edge.position.x).toBeCloseTo(edge.position.y / 2)
  })
})

it('a held stick or trigger chord does not repeat a throw or throw again on reconnect', () => {
  const dice = new XboxDice()
  const push = (x: number, both = false) => dice.step(sample(0, x, 0), both).toss
  expect(push(1)).toBe(false)
  expect(push(0)).toBe(false)
  expect(push(1)).toBe(true)
  expect(push(0.7)).toBe(false)
  expect(push(1)).toBe(false)
  expect(push(0)).toBe(false)
  expect(push(0, true)).toBe(true)
  expect(push(0, true)).toBe(false)
  dice.reset()
  expect(push(0, true)).toBe(false)
  expect(push(0)).toBe(false)
  expect(push(-1)).toBe(true)
})
