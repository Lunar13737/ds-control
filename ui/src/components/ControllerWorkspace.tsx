// The keys page's controller: the 3D scene standing on the slab (TASTE-304), the figure of the keys overview (TASTE-501).
import { useLayoutEffect, useMemo, useRef, type ReactNode } from 'react'
import { RotateCcw } from 'lucide-react'
import { controllerInputIds, slotInput, type ControllerInputId } from '../contracts'
import { useXbox } from '../core/controllerFamily'
import { physicalInput } from '../core/controllerSurfaces'
import type { DSControlModel } from '../hooks/useDSControl'
import { DualSenseScene } from './DualSenseScene'
import { t } from '../i18n'
import { IconButton, boardColumns, useSlabGeometry, type PointerAnchor } from '../blocks'
import { boardBox, controllerBox, pageAnchor, type PageBox, type SceneAnchors } from '../core/controllerPlacement'
import { windowLayout } from '../shell/windowLayout'
import { offsetWithin } from '../core/stage'
import './controller-on-slab.css'

/**
 * TASTE-304: stands `preview` on the slab at `box` (page coordinates: the slab's frame, `.ds-stage`), and keeps
 * `section` tall enough that what follows it starts below. Measured after every render: what sits above the page
 * (notices) moves the page, not the slab. Outside an app page (no `.ds-stage`, tests) it leaves both alone.
 */
function useStandOnSlab(box: PageBox | null) {
  const section = useRef<HTMLElement>(null), preview = useRef<HTMLDivElement>(null), caption = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const host = preview.current, stage = host?.closest<HTMLElement>('.ds-stage'), around = section.current, under = caption.current
    if (!host || !around) return
    const clear = () => {
      host.style.position = host.style.left = host.style.top = host.style.width = host.style.height = ''; around.style.minHeight = ''; delete around.dataset.onSlab
      if (under) under.style.position = under.style.left = under.style.top = under.style.width = ''
    }
    const parent = host.offsetParent
    if (!box || !stage || !(parent instanceof HTMLElement)) { clear(); return }
    // Offsets, not screen rectangles: a page sliding in (a transform on `.pad-page`) moves the rectangles for 300ms, and a
    // place measured then stayed 32px off (REFIT: the pointer lines missed their keys).
    const from = offsetWithin(parent, stage) ?? { left: 0, top: 0 }, own = offsetWithin(around, stage) ?? { left: 0, top: 0 }
    around.dataset.onSlab = ''
    host.style.position = 'absolute'
    host.style.left = `${box.left - from.left}px`; host.style.top = `${box.top - from.top}px`
    host.style.width = `${box.width}px`; host.style.height = `${box.height}px`
    // ST-06: the caption (the key's current result) stands right under the controller, as wide as it: between the label
    // columns. The section keeps room for it too, so what follows (the switches) starts below it.
    if (under) { under.style.position = 'absolute'; under.style.left = `${box.left - from.left}px`; under.style.top = `${box.top + box.height - from.top}px`; under.style.width = `${box.width}px` }
    around.style.minHeight = `${Math.max(0, box.top + box.height + (under?.offsetHeight ?? 0) - own.top)}px`
  })
  return { section, preview, caption }
}

/** Where a part of the controller is on the page, for a key label's line; nothing while the controller is not on the slab. */
export type PartAnchor = (input: ControllerInputId) => PointerAnchor | undefined
export interface ControllerStand { box: PageBox | null; /** Where it stands with no lift. */ rest: PageBox | null; anchors: { current: SceneAnchors | null }; anchor: PartAnchor
  /** Turns the camera back to the front; the scene fills it in (FIX-1208 §4: the button is under the controller, not on it). */
  reset: { current: () => void } }

/** TASTE-304: where the controller stands on the slab (centred at its pivot, inside both edges at any lean), and its parts;
 *  `lift` px higher while something opens under it (R3-09). ST-06 `board`: the page puts a board under it (the slab covers
 *  the page, `boardSlab`), so it stands between the two label columns instead of between the slab's edges. */
export function useControllerStand(lift = 0, board = false): ControllerStand {
  const slab = useSlabGeometry()
  const columns = board && slab && !slab.left.shown && !slab.right.shown ? boardColumns(slab.frame) : null
  const rest = !slab ? null : columns ? boardBox(slab.frame, slab.at, columns, windowLayout(slab.frame.width, slab.frame.height, flat).keys.padW)
    : slab.left.shown && slab.right.shown ? controllerBox(slab) : null
  // R3-09: moved up by `lift` (the appearance sheet is open under it), never above the page area.
  const box = rest && lift > 0 ? { ...rest, top: rest.top - Math.min(lift, rest.top) } : rest
  const anchors = useRef<SceneAnchors | null>(null)
  const reset = useRef<() => void>(() => undefined)
  return { box, rest, anchors, reset, anchor: input => box ? pageAnchor(box, anchors, physicalInput(input)) : undefined }
}

const nothing = () => {}
/** The board does not lean: the pad's size for the window is the upright one. */
const flat = { l: 0, r: 0 }

/** The keys page's controller on the slab: the figure of its overview (TASTE-501). */
export function ControllerWorkspace({ model, stand, onPick, pointed, open, caption }: {
  model: DSControlModel
  /** ST-06: what stands right under the controller, as wide as it (the keys page's current result). */
  caption?: ReactNode
  stand: ControllerStand
  /** The input the key label with the focus names: its part lights on the model. */
  pointed?: ControllerInputId | null
  /**
   * CROSS-LIT: the input whose drawer is open, the one key being edited. The model lights a key only while it is held,
   * pointed at, or open here: nothing at rest, so no key is chosen before the person chooses one.
   */
  open?: ControllerInputId | null
  /** A part of the model was clicked (or chosen with the controller). */
  onPick?: (input: ControllerInputId) => void
}) {
  const xbox = useXbox()
  const { section, preview, caption: under } = useStandOnSlab(stand.box)
  const mapped = useMemo(() => {
    const inputs = new Set<ControllerInputId>()
    if (model.draft) for (const group of ['base', 'macro'] as const) for (const [slot, action] of Object.entries(model.draft[group])) {
      if (action !== 'none' && slotInput[slot]) inputs.add(physicalInput(slotInput[slot]))
    }
    return inputs
  }, [model.draft])
  return <div className="controller-workspace">
    <section ref={section} className="controller-stage" aria-label={t(xbox ? 'xbox.model.label' : 'scene.preview.label')}>
      <div ref={preview} className="controller-preview">
      <DualSenseScene selectedInput={open ?? null} activeValuesRef={model.activeValuesRef} subscribeActiveValues={model.subscribeActiveValues}
        availableInputs={controllerInputIds.filter(id => id !== 'share')} mappedInputs={mapped}
        attitudeRef={!xbox && model.appearance.follow ? model.attitudeRef : undefined} shellColor={model.appearance.shell}
        onSelect={input => onPick?.(input)} onDeselect={nothing} anchorRef={stand.anchors} resetRef={stand.reset} pointedInput={pointed} />
      </div>
      {caption && <div ref={under} className="controller-caption">{caption}</div>}
    </section>
  </div>
}

/** FIX-1208 §4: 重置视角 in the row under the controller, an icon whose name shows on focus, so it never lies on the model. */
export const ResetViewButton = ({ stand }: { stand: ControllerStand }) =>
  useXbox() ? null : <IconButton label={t('scene.reset.action')} icon={<RotateCcw size={15} aria-hidden="true" />} onClick={() => stand.reset.current()} />
