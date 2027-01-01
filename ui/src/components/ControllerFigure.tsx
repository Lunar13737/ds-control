import { useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { controllerInputIds, type ControllerInputId } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { useXbox } from '../core/controllerFamily'
import { physicalInput } from '../core/controllerSurfaces'
import { leaderLines, pictureSpan, placeCallouts, untangle, type Anchor, type Box, type FigureColumns, type Leader } from '../core/callouts'
import { DualSenseScene, type PartBoxes } from './DualSenseScene'
import { pointerDot } from '../blocks/keyLabels'
import './controller-figure.css'

export type FigureSide = 'left' | 'right' | 'bottom'
/** One callout: what a key does, beside the picture on its side with a line to it, or under the picture. */
export interface Callout {
  id: string
  /** The key it is about (none: not one key, a chord or a sequence: always under the picture). */
  input?: ControllerInputId
  side: FigureSide
  content: ReactNode
}
const nothing = () => {}
const noBoxes: PartBoxes = new Map()

/**
 * PROFILE-VIEW §4.2–4.5, §17, PF-01 (design.md §3.15.5): the controller seen from the front (turning as the real one
 * does when the 手柄 page's 跟随姿态 is on; the lines follow its parts), the keys of `lit` lit, and the
 * callouts on its left and right with lines to their keys. The page says how wide a column of callouts is and how
 * small the picture may get (`columns`): the columns are kept first, everything else is the picture. A callout stands
 * level with its key as far as it can; a column that is full, and every callout that is not one key, goes in the row
 * under the picture. Narrower than the columns and the smallest picture: the picture on top and every callout under
 * it. Read-only: the picture and the callouts are not stops; pointing at a callout rings its key and its line.
 */
export function ControllerFigure({ model, label, lit, callouts, columns, faded }: {
  model: DSControlModel
  label: string
  /** Physical inputs to light: the keys the callouts are about. */
  lit: ReadonlySet<ControllerInputId>
  callouts: readonly Callout[]
  columns: FigureColumns
  /** Nothing to say (an empty profile): the picture fades. */
  faded?: boolean
}) {
  const root = useRef<HTMLDivElement>(null), stage = useRef<HTMLDivElement>(null)
  const [size, setSize] = useState({ width: 0, height: 0 })
  // PROFILE-VIEW §17: with 跟随姿态 on the picture turns every frame. The callouts are laid out once from the parts
  // where they stood then (`frame`, again when the callouts or the size change); only the lines follow the parts.
  const [frame, setFrame] = useState<PartBoxes>(noBoxes)
  const boxesListener = useRef<((boxes: PartBoxes) => void) | null>(null), lastBoxes = useRef<PartBoxes | null>(null), wantFrame = useRef(true)
  const [onKey, setOnKey] = useState<ControllerInputId | null>(null)
  const [hovered, setHovered] = useState<ControllerInputId | null>(null)
  const pointed = onKey ?? hovered

  useLayoutEffect(() => {
    const element = stage.current
    if (!element) return
    const measure = () => {
      const { width, height } = element.getBoundingClientRect()
      setSize(previous => previous.width === Math.round(width) && previous.height === Math.round(height) ? previous : { width: Math.round(width), height: Math.round(height) })
    }
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(element)
    return () => observer.disconnect()
  }, [])

  const leftX = columns.side + 4, rightX = size.width - columns.side - 4
  // Each side's callouts by their key's height on the picture (before the model has loaded: in reading order).
  const xbox = useXbox()
  const layoutKey = `${xbox}|${callouts.map(callout => callout.id).join(' ')}|${size.width}x${size.height}|${columns.side}`
  useLayoutEffect(() => {
    wantFrame.current = true
    if (lastBoxes.current) setFrame(new Map(lastBoxes.current))
  }, [layoutKey])
  const boxes = frame
  const { placed, under, span } = useMemo(() => {
    const placed: { callout: Callout & { input: ControllerInputId }; side: 'left' | 'right'; y: number }[] = []
    const under: Callout[] = []
    const keyY = (input: ControllerInputId) => { const box = boxes.get(physicalInput(input)); return box ? box[1] + box[3] / 2 : undefined }
    const fits = !!pictureSpan(size.width, columns)
    const slots = (['left', 'right'] as const).map(side => {
      const list = fits ? callouts.filter((callout): callout is Callout & { input: ControllerInputId } => callout.side === side && !!callout.input) : []
      const wants = list.map((callout, index) => keyY(callout.input) ?? (index + 1) * columns.step)
      const order = list.map((_, index) => index).sort((a, b) => wants[a] - wants[b] || a - b)
      const ys = placeCallouts(order.map(index => wants[index]), columns.step / 2, size.height - columns.step / 2, columns.step)
      return { side, list, order, ys }
    })
    const span = fits ? pictureSpan(size.width, columns) : null
    const drawing: Box = span ? [span.left, 0, span.width, size.height] : [0, 0, size.width, size.height]
    for (const { side, list, order, ys } of slots) {
      const kept = untangle(order.slice(0, ys.length).map(index => list[index]), callout => callout.input, side, side === 'left' ? leftX : rightX, ys, drawing, boxes)
      kept.forEach((callout, at) => placed.push({ callout, side, y: ys[at] }))
      for (const index of order.slice(ys.length)) under.push(list[index])
    }
    return { span, placed, under: [...callouts.filter(callout => !placed.some(item => item.callout === callout) && !under.includes(callout)), ...under] }
  }, [callouts, boxes, size.width, size.height, columns])   // eslint-disable-line react-hooks/exhaustive-deps -- leftX / rightX are derived from size and columns
  const drawing: Box = span ? [span.left, 0, span.width, size.height] : [0, 0, size.width, size.height]

  const anchors: Anchor[] = placed.map(({ callout, side, y }) => ({ input: callout.input, side, y, x: side === 'left' ? leftX : rightX }))
  const pointer = (input?: ControllerInputId) => ({ onPointerEnter: () => setHovered(input ?? null), onPointerLeave: () => setHovered(null) })
  const on = (input?: ControllerInputId) => !!pointed && !!input && physicalInput(input) === physicalInput(pointed) || undefined

  return <div ref={root} className="controller-figure" data-layout={span ? 'wide' : 'list'} data-faded={faded || undefined} role="group" aria-label={label}
    style={{ ['--figure-side' as string]: `${columns.side}px`, ['--figure-step' as string]: `${columns.step}px` }}>
    <div ref={stage} className="controller-figure-stage">
      <div className="controller-figure-drawing" style={{ left: drawing[0], width: drawing[2] }}>
        <DualSenseScene still selectedInput={pointed} activeValuesRef={model.activeValuesRef} subscribeActiveValues={model.subscribeActiveValues}
          attitudeRef={!xbox && model.appearance.follow ? model.attitudeRef : undefined}
          availableInputs={controllerInputIds} mappedInputs={lit} shellColor={model.appearance.shell}
          onSelect={nothing} onDeselect={nothing} onHover={setOnKey} onLayout={next => {
            lastBoxes.current = next; boxesListener.current?.(next)
            if (wantFrame.current) { wantFrame.current = false; setFrame(new Map(next)) }
          }} />
      </div>
      {placed.map(({ callout, side, y }) => <div key={callout.id} className="controller-figure-callout" data-side={side} data-callout={callout.input}
        data-pointed={on(callout.input)} style={{ top: y }} {...pointer(callout.input)}>{callout.content}</div>)}
      {span && <Leaders anchors={anchors} drawing={drawing} pointed={pointed} first={lastBoxes.current ?? frame} listen={boxesListener} />}
    </div>
    {under.length > 0 && <div className="controller-figure-under">
      {under.map(callout => <div key={callout.id} className="controller-figure-callout" data-callout={callout.input} data-pointed={on(callout.input)} {...pointer(callout.input)}>{callout.content}</div>)}
    </div>}
  </div>
}

/** The lines, redrawn on their own each time the picture's parts move (the controller turning in the hand). */
function Leaders({ anchors, drawing, pointed, first, listen }: {
  anchors: Anchor[]; drawing: Box; pointed: ControllerInputId | null; first: PartBoxes; listen: { current: ((boxes: PartBoxes) => void) | null }
}) {
  const [boxes, setBoxes] = useState(first)
  useLayoutEffect(() => { listen.current = setBoxes; return () => { listen.current = null } }, [listen])
  const lines: Leader[] = leaderLines(anchors, drawing, boxes)
  return lines.length > 0 && <svg className="controller-figure-lines" aria-hidden="true">
    {lines.map((line, index) => {
      const on = !!pointed && physicalInput(line.input) === physicalInput(pointed), end = line.points[line.points.length - 1]
      return <g key={`${line.input}:${index}`} data-on={on || undefined}>
        <polyline points={line.points.map(point => point.join(',')).join(' ')} />
        <circle cx={end[0]} cy={end[1]} r={pointerDot} />
      </g>
    })}
  </svg>
}
