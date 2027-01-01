import { useEffect, useMemo, useRef, useState, useSyncExternalStore, type PointerEvent } from 'react'
import type { ControllerSceneProps, PartBox, PartBoxes } from '../components/DualSenseScene'
import { controllerInputIds, type ControllerInputId } from '../contracts'
import { xboxMilestone } from '../bridge'
import { physicalInput } from '../core/controllerSurfaces'
import { controllerPartIsPressed } from '../core/controllerVisualState'
import { stickVectorFromActiveValues } from '../core/stickMotion'
import { XboxScene, xboxFrame, type XboxSceneInput } from './XboxScene'

// XboxScene's SVG units. The trigger rulers are wider targets than the narrow
// pieces of plastic showing behind the shoulders. Share takes the upstream
// touchpad-press slot; the older "share" id is an alias for View, not that slot.
type Part = readonly [ControllerInputId, string, number, number, number, number]
const parts: readonly Part[] = [
  ['buttonA', 'a', 597, 266, 66, 66], ['buttonB', 'b', 656, 207, 66, 66],
  ['buttonX', 'x', 538, 207, 66, 66], ['buttonY', 'y', 597, 148, 66, 66],
  ['dpadUp', 'up', 297, 280, 38, 38], ['dpadDown', 'down', 297, 348, 38, 38],
  ['dpadLeft', 'left', 263, 314, 38, 38], ['dpadRight', 'right', 331, 314, 38, 38],
  ['leftTrigger', 'lt', 228, 31, 218, 32], ['rightTrigger', 'rt', 572, 31, 218, 32],
  ['leftShoulder', 'lb', 202, 80, 184, 36], ['rightShoulder', 'rb', 598, 80, 184, 36],
  ['leftStickClick', 'l3', 201, 206, 136, 136], ['rightStickClick', 'r3', 503, 319, 136, 136],
  ['view', 'view', 342, 215, 48, 48], ['menu', 'menu', 458, 215, 48, 48],
  ['home', 'guide', 400, 150, 80, 80], ['touchpad', 'share', 400, 267, 64, 36],
]

/** The same xMidYMid meet projection as the SVG, including letterboxing. */
export function xboxBoxes(width: number, height: number): PartBoxes {
  const scale = Math.min(width / xboxFrame.width, height / xboxFrame.height)
  const x = (width - xboxFrame.width * scale) / 2, y = (height - xboxFrame.height * scale) / 2
  const boxes = new Map<ControllerInputId, PartBox>()
  if (scale > 0) for (const [id, , cx, cy, w, h] of parts) {
    boxes.set(id, [x + (cx - w / 2) * scale, y + (cy - h / 2) * scale, w * scale, h * scale])
  }
  return boxes
}

export function xboxSceneInput(values: Partial<Record<ControllerInputId, number>>): XboxSceneInput {
  const left = stickVectorFromActiveValues('left', values, 0)
  const right = stickVectorFromActiveValues('right', values, 0)
  const buttons = parts.flatMap(([id, name]) =>
    controllerPartIsPressed(values[id] ?? 0) || (id === 'view' && controllerPartIsPressed(values.share ?? 0)) ? [name] : [])
  return { buttons, lx: left.x, ly: left.y, rx: right.x, ry: right.y, lt: values.leftTrigger ?? 0, rt: values.rightTrigger ?? 0 }
}

type XboxProps = ControllerSceneProps & {
  focusedInput: ControllerInputId | null
  resolveStickDrag: (input: ControllerInputId, dx: number, dy: number) => ControllerInputId
}
type Pointer = PointerEvent<HTMLDivElement>
const noSubscription = () => () => {}
const isStick = (input: ControllerInputId) => input === 'leftStickClick' || input === 'rightStickClick'

/** Adapter for the main app. No second HID stream or controller navigation:
 * these are the same values, logical ids and focus stops as the WebGL renderer. */
export function XboxController(props: XboxProps) {
  const { activeValuesRef, subscribeActiveValues, anchorRef, availableInputs, focusedInput, pointedInput,
    onSelect, onDeselect, onHover, selectedInput, still, resolveStickDrag } = props
  // The keys page keeps its sibling panels mounted. Don't redraw or retain a
  // live listener on a hidden page. Neutral reports often repeat unchanged.
  const [shown, setShown] = useState(true)
  const read = useMemo(() => {
    let previous = activeValuesRef.current
    return () => {
      const next = activeValuesRef.current
      if (next !== previous && controllerInputIds.some(id => next[id] !== previous[id])) previous = next
      return previous
    }
  }, [activeValuesRef])
  const values = useSyncExternalStore(shown ? subscribeActiveValues : noSubscription, read)
  const host = useRef<HTMLDivElement>(null)
  const reportedInput = useRef(false)
  useEffect(() => {
    if (!window.__dsXboxDiagnostics || reportedInput.current || still || !shown) return
    if (controllerInputIds.some(id => (values[id] ?? 0) > .25) && host.current?.getClientRects().length) {
      reportedInput.current = true
      xboxMilestone('modelInput')
    }
  }, [values, shown, still])
  const report = useRef(props.onLayout)
  report.current = props.onLayout
  const [hovered, setHovered] = useState<ControllerInputId | null>(null)
  const drag = useRef<{ id: number; x: number; y: number; input: ControllerInputId | null } | null>(null)

  useEffect(() => {
    const view = host.current
    if (!view) return
    let boxes: PartBoxes = new Map()
    let lastWidth = -1, lastHeight = -1
    const measure = () => {
      const { width, height } = view.getBoundingClientRect()
      setShown(!view.closest('[hidden]'))
      if (lastWidth === width && lastHeight === height) return
      lastWidth = width; lastHeight = height
      boxes = xboxBoxes(width, height)
      if (!boxes.size) return
      if (!still && !view.closest('[hidden]')) xboxMilestone('modelSeen')
      // Profile leader lines end outside the trigger's printed legend. The
      // keyboard stops and hit targets stay on the pressure bar itself.
      if (!still) { report.current?.(boxes); return }
      const labels = new Map(boxes)
      for (const id of ['leftTrigger', 'rightTrigger'] as const) {
        const [x, y, w, h] = boxes.get(id)!
        const extra = w * .25
        labels.set(id, [x - extra, y, w + 2 * extra, h])
      }
      report.current?.(labels)
    }
    const anchor = (input: ControllerInputId) => {
      const box = boxes.get(physicalInput(input))
      if (!box) return null
      const [x, y, w, h] = box
      return { x: x + w / 2, y: y + h / 2, r: Math.min(w, h) / 2 }
    }
    if (anchorRef) anchorRef.current = anchor
    const observer = new ResizeObserver(measure)
    observer.observe(view)
    measure()
    return () => {
      observer.disconnect()
      if (anchorRef?.current === anchor) anchorRef.current = null
    }
  }, [anchorRef, still])

  const atPointer = (event: Pointer): ControllerInputId | null => {
    const { left, top, width, height } = event.currentTarget.getBoundingClientRect()
    const x = event.clientX - left, y = event.clientY - top
    for (const [id, [l, t, w, h]] of xboxBoxes(width, height)) {
      if (x >= l && x <= l + w && y >= t && y <= t + h && availableInputs.includes(id)) return id
    }
    return null
  }
  const hover = (input: ControllerInputId | null) => {
    if (hovered !== input) { setHovered(input); onHover?.(input) }
  }
  const resolve = (event: Pointer) => {
    const press = drag.current
    if (press?.input && isStick(press.input)) {
      const id = resolveStickDrag(press.input, event.clientX - press.x, event.clientY - press.y)
      return availableInputs.includes(id) ? id : null
    }
    return atPointer(event)
  }
  const down = (event: Pointer) => {
    if (still || event.button !== 0 || drag.current) return
    drag.current = { id: event.pointerId, x: event.clientX, y: event.clientY, input: atPointer(event) }
    event.currentTarget.setPointerCapture?.(event.pointerId)
  }
  const up = (event: Pointer) => {
    const start = drag.current
    if (!start || start.id !== event.pointerId) return
    const end = resolve(event)
    drag.current = null
    if (event.currentTarget.hasPointerCapture?.(event.pointerId)) event.currentTarget.releasePointerCapture(event.pointerId)
    if (!start.input) onDeselect()
    else if (end && (end === start.input || isStick(start.input))) onSelect(end)
    hover(atPointer(event))
  }
  const cancel = (event: Pointer) => {
    if (event.pointerId !== drag.current?.id) return
    drag.current = null
    hover(null)
  }

  // Keep a binding/hover rim independent of physical press depth and telemetry.
  const marks = new Map<ControllerInputId, 'mapped' | 'conflict' | 'pointed'>()
  if (still) props.mappedInputs?.forEach(id => marks.set(physicalInput(id), 'mapped'))
  props.conflictInputs?.forEach(id => marks.set(physicalInput(id), 'conflict'))
  props.guideInputs?.forEach(id => marks.set(physicalInput(id), 'pointed'))
  for (const id of [pointedInput, hovered, focusedInput, selectedInput]) if (id) marks.set(physicalInput(id), 'pointed')
  return <div ref={host} className="controller-scene-canvas" style={{ cursor: !still && hovered ? 'pointer' : undefined }}
    onPointerMove={event => hover(resolve(event))} onPointerLeave={() => { if (!drag.current) hover(null) }}
    onPointerDown={down} onPointerUp={up} onPointerCancel={cancel} onLostPointerCapture={cancel}>
    <XboxScene liveInput={xboxSceneInput(values)} layer="" shellColor={props.shellColor}>
      {parts.map(([id, , x, y, w, h]) => {
        const mark = marks.get(id)
        if (!mark) return null
        const height = id === 'leftTrigger' || id === 'rightTrigger' ? 17 : h
        const shape = { x: x - w / 2, y: y - height / 2, width: w, height, rx: height / 2 }
        return <g key={id} data-mark={id} data-kind={mark} opacity={mark === 'mapped' ? .72 : 1}>
          <rect {...shape} fill="none" stroke="var(--x-dark)" strokeWidth="9" />
          <rect {...shape} fill="none" stroke={mark === 'conflict' ? 'var(--alert)' : 'var(--acid)'}
            strokeWidth="5" strokeDasharray={mark === 'mapped' ? '9 5' : undefined} />
        </g>
      })}
    </XboxScene>
  </div>
}
