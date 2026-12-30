import {
  memo,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type RefObject
} from 'react'
import { RotateCcw } from 'lucide-react'
import {
  ACESFilmicToneMapping,
  AdditiveBlending,
  Box3,
  BufferGeometry,
  Color,
  EdgesGeometry,
  Group,
  Matrix4,
  Mesh,
  MeshStandardMaterial,
  NoToneMapping,
  NormalBlending,
  OrthographicCamera,
  Raycaster,
  Vector2,
  Vector3,
  type Material,
  type Texture
} from 'three'
import { LineSegments2 } from 'three/examples/jsm/lines/LineSegments2.js'
import { LineSegmentsGeometry } from 'three/examples/jsm/lines/LineSegmentsGeometry.js'
import {
  controllerInputIds,
  inputDisplayNames,
  type ControllerInputId
} from '../contracts'
import { physicalInput } from '../core/controllerSurfaces'
import { useXbox } from '../core/controllerFamily'
import { XboxController } from '../blocks/XboxController'
import {
  splitDualSenseIntoParts,
  type DualSensePartMesh
} from '../core/dualsenseParts'
import {
  controllerPartEmphasis,
  controllerPartHaloScale,
  controllerPartHighlight,
  controllerPartIsPressed,
  controllerPartTone,
  type ControllerPartTone
} from '../core/controllerVisualState'
import {
  controllerSceneViewChanged,
  defaultControllerSceneView,
  orbitControllerScene,
  settleControllerSceneView,
  zoomControllerScene,
  type ControllerSceneView
} from '../core/sceneView'
import { approachValue } from '../core/animationSettle'
import { disposeSceneResources } from '../core/sceneTeardown'
import { currentFilterSource } from '../filter/current'
import { createRealEnvironment, createRealLights, realExposure, REAL_SURFACE } from '../filter/passes/real'
import { isHex, WHITE } from '../theme/color'
import { paramOf } from '../filter/model'
import { createStage, type Stage, type StageLook } from '../core/stage'
import { createStageMaterials, DEPTH_LAYER, type Role } from '../core/stageMaterials'
import { gapGeometry, gapMaterial, type GapLight } from '../core/lightGap'
import { applyRoles } from '../core/dualsenseRoles'
import { loadDualSense } from '../core/dualsenseModel'
import type { SceneAnchors } from '../core/controllerPlacement'
import { partAnchorPoint } from '../core/partAnchor'
import { DualSenseFirstFrame } from './DualSenseFirstFrame'
import {
  STICK_MAX_TILT_RADIANS,
  STICK_MAX_TRANSLATION,
  stickVectorFromActiveValues,
  type StickVector
} from '../core/stickMotion'
import { Button } from '../blocks'
import { nativeBridge } from '../bridge'
import { t } from '../i18n'

/** A part's drawn box in the scene's own pixels: left, top, width, height. */
export type PartBox = readonly [number, number, number, number]
export type PartBoxes = ReadonlyMap<ControllerInputId, PartBox>

export interface ControllerSceneProps {
  selectedInput: ControllerInputId | null
  activeValuesRef: RefObject<Partial<Record<ControllerInputId, number>>>
  /**
   * Notifies when `activeValuesRef` changes. The scene parks its animation
   * frame when nothing is moving, so controller input has to be pushed in
   * rather than discovered by polling the ref every vsync.
   */
  subscribeActiveValues: (listener: () => void) => () => void
  availableInputs: readonly ControllerInputId[]
  /** Physical inputs with an enabled mapping in the layer being edited. */
  mappedInputs?: ReadonlySet<ControllerInputId>
  /** Physical inputs whose gesture is claimed by more than one mapping. */
  conflictInputs?: ReadonlySet<ControllerInputId>
  /** Physical inputs to point at: a pulsing halo that says "this is the control to use". */
  guideInputs?: ReadonlySet<ControllerInputId>
  /** How the real controller is held; when present the model leans and turns with it. */
  attitudeRef?: RefObject<{ pitch: number; roll: number; yaw: number } | null>
  /** Shell colour as `#rrggbb` (an own colour: the theme does not change it). White is the white shell. */
  shellColor?: string
  /** Light-bar colour as `#rrggbb`; without one the light bar shows the theme's 光 (design.md §3.9). */
  lightBarColor?: string
  /** A light that changes from frame to frame (AIDA), read as a frame is drawn: the bar's colour, over `lightBarColor`, drawn
   *  wider in the gap beside the touchpad (`core/lightGap.ts`). */
  lightRef?: RefObject<GapLight | null>
  onSelect: (input: ControllerInputId) => void
  onDeselect: () => void
  onHover?: (input: ControllerInputId | null) => void
  /**
   * PROFILE-VIEW: a picture for a manual. Always seen from the front (no turning or zooming, the wheel scrolls the
   * page) and not a stop of its own for the controller: the page's list of keys is, and the picture follows it.
   * Read when the scene is created.
   */
  still?: boolean
  /** FIX-1208 §4: the page puts 重置视角 outside the picture; the scene fills this in and shows no button of its own. */
  resetRef?: { current: () => void }
  /** Each part's drawn box (physical inputs), whenever one moves: the model loading, a resize. */
  onLayout?: (boxes: PartBoxes) => void
  /**
   * TASTE-304: filled with a projector while the scene lives (null before and after): the key labels' pointer lines
   * call it once a frame to end at the part as it is drawn now (blocks/keyLabels.tsx `PointerAnchor`).
   */
  anchorRef?: { current: SceneAnchors | null }
  /**
   * REFIT: the input a label outside the scene points at (the key label with the focus). Its part lights exactly as a
   * part with the focus does: the mesh itself takes 光 and its rim, so the mark is the part's own shape, not a ring
   * drawn over the picture.
   */
  pointedInput?: ControllerInputId | null
}

const EMPTY_INPUT_SET: ReadonlySet<ControllerInputId> = new Set()

// TASTE-303: the model wears the stage's materials (design.md §3.10). Every colour comes from the theme through the
// material factory, or is an own colour (shell, light bar); none is written here. A part is drawn in one of three
// roles: neutral (its baked shell / dark-part / light-bar body), 光 (selected, focused, pressed, guided, or lit in a
// manual) or 警 (a conflict). The halo keeps carrying the finer states (hover, mapped) and the guide's breathing.
/** A part takes 光 above this highlight: selection (0.38), focus, a press, a guide; not a mere hover (0.3). */
const LIT = 0.34
const PRESS_DEPTH = 0.008
// PROFILE-VIEW: in a manual the lit keys are what the picture is for. The editing rim (0.3) vanishes on the white
// shell, so a lit key gets a full rim and a light tint (a press is still deeper blue, and sinks).
const STILL_MAPPED_EMPHASIS = 0.85
const STILL_MAPPED_HIGHLIGHT = 0.3
// World-space box the camera must always keep visible: the controller model is
// roughly 0.40 x 0.25, and this leaves a small margin around it. FIT_HEIGHT is
// what a wide stage uses; FIT_WIDTH only takes over once the stage is narrow
// enough that fitting by height alone would crop the grips.
const FIT_WIDTH = 0.43
const FIT_HEIGHT = 0.292
const PART_RESPONSE = 0.46
const HIGHLIGHT_RESPONSE = 0.18
const VIEW_RESPONSE = 0.16
// Motion samples arrive at 30 Hz; the drawn pose glides between them with this time constant.
const ATTITUDE_GLIDE_SECONDS = 0.07
const ATTITUDE_REST = 0.0004

const inputsByPhysicalInput = new Map<ControllerInputId, ControllerInputId[]>()
for (const candidate of controllerInputIds) {
  const input = physicalInput(candidate)
  const inputs = inputsByPhysicalInput.get(input) ?? []
  inputs.push(candidate)
  inputsByPhysicalInput.set(input, inputs)
}

const activeValueForPhysicalInput = (
  input: ControllerInputId,
  values: Partial<Record<ControllerInputId, number>>
): number => {
  let activeValue = 0
  for (const candidate of inputsByPhysicalInput.get(input) ?? [input]) {
    activeValue = Math.max(activeValue, values[candidate] ?? 0)
  }
  return activeValue
}

const resolveStickDrag = (
  input: ControllerInputId,
  deltaX: number,
  deltaY: number
): ControllerInputId => {
  if (Math.hypot(deltaX, deltaY) < 9) return input
  const left = input === 'leftStickClick'
  if (Math.abs(deltaX) > Math.abs(deltaY)) {
    if (left) return deltaX < 0 ? 'leftStickLeft' : 'leftStickRight'
    return deltaX < 0 ? 'rightStickLeft' : 'rightStickRight'
  }
  if (left) return deltaY < 0 ? 'leftStickUp' : 'leftStickDown'
  return deltaY < 0 ? 'rightStickUp' : 'rightStickDown'
}

/**
 * Advance one part toward its target state. Returns whether anything actually
 * changed this frame — the render loop uses that to decide if another frame is
 * needed, so a scene at rest submits no work at all.
 */
const animatePart = (
  part: DualSensePartMesh,
  targetHighlight: number,
  targetEmphasis: number,
  tone: ControllerPartTone,
  pressed: boolean,
  focused: boolean,
  reducedMotion: boolean,
  haloColors: Record<ControllerPartTone, Color>,
  stickVector?: StickVector
): boolean => {
  const response = reducedMotion ? 1 : PART_RESPONSE
  const previousHighlight = part.highlight
  const previousEmphasis = part.emphasis
  const previousX = part.mesh.position.x
  const previousY = part.mesh.position.y
  const previousZ = part.mesh.position.z
  const previousRotationX = part.mesh.rotation.x
  const previousRotationY = part.mesh.rotation.y

  part.highlight = approachValue(
    part.highlight,
    targetHighlight,
    reducedMotion ? 1 : HIGHLIGHT_RESPONSE
  )
  part.emphasis = approachValue(
    part.emphasis,
    targetEmphasis,
    reducedMotion ? 1 : HIGHLIGHT_RESPONSE
  )
  const targetX = part.restPosition.x + (stickVector?.x ?? 0) * STICK_MAX_TRANSLATION
  const targetY = part.restPosition.y + (stickVector?.y ?? 0) * STICK_MAX_TRANSLATION
  const targetDepth = part.restPosition.z - (pressed ? PRESS_DEPTH : 0)
  part.mesh.position.x = approachValue(previousX, targetX, response)
  part.mesh.position.y = approachValue(previousY, targetY, response)
  part.mesh.position.z = approachValue(previousZ, targetDepth, response)
  const targetRotationX =
    part.restRotation.x - (stickVector?.y ?? 0) * STICK_MAX_TILT_RADIANS
  const targetRotationY =
    part.restRotation.y + (stickVector?.x ?? 0) * STICK_MAX_TILT_RADIANS
  part.mesh.rotation.x = approachValue(previousRotationX, targetRotationX, response)
  part.mesh.rotation.y = approachValue(previousRotationY, targetRotationY, response)

  const changed =
    part.highlight !== previousHighlight ||
    part.emphasis !== previousEmphasis ||
    part.mesh.position.x !== previousX ||
    part.mesh.position.y !== previousY ||
    part.mesh.position.z !== previousZ ||
    part.mesh.rotation.x !== previousRotationX ||
    part.mesh.rotation.y !== previousRotationY ||
    part.pressed !== pressed ||
    part.focused !== focused ||
    part.tone !== tone
  if (!changed) return false
  part.pressed = pressed
  part.focused = focused
  part.tone = tone

  const emphasis = part.emphasis
  part.halo.material.color.copy(haloColors[tone])
  part.halo.material.opacity = emphasis
  // Interpolate toward the tone's rim width so a part does not jump thickness
  // as it fades in from nothing.
  const restScale = controllerPartHaloScale('none')
  part.halo.scale.setScalar(restScale + (controllerPartHaloScale(tone) - restScale) * emphasis)
  part.halo.visible = emphasis > 0.012
  return true
}

/** The glowing edges of a shape. The parts' shapes are the same in every scene (`dualsenseParts`), so each is worked out once
 *  in a window; a scene that ends frees only its GPU copy. */
const edgeCache = new WeakMap<BufferGeometry, LineSegmentsGeometry>()
const edgeLines = (shape: BufferGeometry): LineSegmentsGeometry => {
  let lines = edgeCache.get(shape)
  if (!lines) {
    const edges = new EdgesGeometry(shape, 28)
    edgeCache.set(shape, lines = new LineSegmentsGeometry().fromEdgesGeometry(edges))
    edges.dispose()
  }
  return lines
}

// Shared focus geometry. Both renderers report part bounds in their host's CSS pixels.
function placeButtons(buttons: ReadonlyMap<ControllerInputId, HTMLButtonElement>, boxes: PartBoxes) {
  for (const [input, button] of buttons) {
    const physical = boxes.get(physicalInput(input))
    if (!physical) continue
    let [left, top, width, height] = physical
    // 摇杆的四个方向放在摇杆外面一圈，← → ↑ ↓ 从摇杆走得到。
    const edge = 12
    if (/Stick(Up|Down|Left|Right)$/.test(input)) {
      if (input.endsWith('Up')) { top -= edge; height = edge; left += width / 4; width /= 2 }
      else if (input.endsWith('Down')) { top += height; height = edge; left += width / 4; width /= 2 }
      else if (input.endsWith('Left')) { left -= edge; width = edge; top += height / 4; height /= 2 }
      else { left += width; width = edge; top += height / 4; height /= 2 }
    }
    button.style.left = `${left}px`
    button.style.top = `${top}px`
    button.style.width = `${width}px`
    button.style.height = `${height}px`
  }
}

type ControlState = {
  focusedInput: ControllerInputId | null
  availableInputSet: ReadonlySet<ControllerInputId>
  semanticButtonRefs: RefObject<Map<ControllerInputId, HTMLButtonElement>>
}

function useDualSenseRenderer({
  selectedInput,
  activeValuesRef,
  subscribeActiveValues,
  mappedInputs = EMPTY_INPUT_SET,
  conflictInputs = EMPTY_INPUT_SET,
  guideInputs = EMPTY_INPUT_SET,
  attitudeRef,
  shellColor,
  lightBarColor,
  lightRef,
  onSelect,
  onDeselect,
  onHover,
  still = false,
  onLayout,
  anchorRef,
  pointedInput = null
}: ControllerSceneProps, { focusedInput, availableInputSet, semanticButtonRefs }: ControlState) {
  const hostRef = useRef<HTMLDivElement>(null)
  const requestRenderRef = useRef<() => void>(() => undefined)
  const resetViewRef = useRef<() => void>(() => undefined)
  const [viewChanged, setViewChanged] = useState(false)
  const [viewAnnouncement, setViewAnnouncement] = useState('')
  const latestRef = useRef({
    selectedInput,
    focusedInput,
    pointedInput,
    availableInputSet,
    mappedInputs,
    conflictInputs,
    guideInputs,
    attitudeRef,
    shellColor,
    lightBarColor,
    lightRef,
    onSelect,
    onDeselect,
    onHover,
    onLayout
  })
  const stillRef = useRef(still)
  const [loadState, setLoadState] = useState<'loading' | 'ready' | 'error'>('loading')
  // TASTE-304: the flat first frame stays until a frame with the model in it is on screen (not merely loaded).
  const [modelDrawn, setModelDrawn] = useState(false)

  useLayoutEffect(() => {
    latestRef.current = {
      selectedInput,
      focusedInput,
      pointedInput,
      availableInputSet,
      mappedInputs,
      conflictInputs,
      guideInputs,
      attitudeRef,
      shellColor,
      lightBarColor,
      lightRef,
      onSelect,
      onDeselect,
      onHover,
      onLayout
    }
    // The loop parks itself when idle, so a re-render has to wake it.
    requestRenderRef.current()
  }, [
    availableInputSet,
    attitudeRef,
    conflictInputs,
    guideInputs,
    focusedInput,
    pointedInput,
    mappedInputs,
    onDeselect,
    onHover,
    onLayout,
    onSelect,
    selectedInput,
    shellColor,
    lightBarColor,
    lightRef
  ])

  useEffect(() => {
    let initialized = false
    let dispose: (() => void) | undefined
    // A picture in a section that is not open waits until it is: a scene costs a context, its shaders and the whole model.
    // Being shown changes the host's size.
    const seen = (): boolean => hostRef.current?.checkVisibility?.() ?? true
    const shown = new ResizeObserver(() => activate(nativeBridge.isActive))
    const activate = (active: boolean): void => {
      if (!active || initialized || !seen()) return
      shown.disconnect()
      initialized = true
      dispose = initialize()
    }
    const unsubscribe = nativeBridge.subscribeActivity(activate)
    if (hostRef.current) shown.observe(hostRef.current)
    activate(nativeBridge.isActive)
    return () => { unsubscribe(); shown.disconnect(); dispose?.() }

    function initialize(): (() => void) | undefined {
    const host = hostRef.current
    if (!host) return

    const still = stillRef.current, restCursor = still ? 'default' : 'grab'
    const camera = new OrthographicCamera(-0.18, 0.18, 0.13, -0.13, 0.001, 10)
    const restTarget = new Vector3(0, 0.008, 0)
    camera.position.set(0, 0.034, 0.76)
    camera.lookAt(restTarget)
    camera.updateMatrixWorld()

    const materials = createStageMaterials()
    // Halo colours by tone, set from the theme on every restyle (parsed once, never per frame).
    const haloColors: Record<ControllerPartTone, Color> = {
      selected: new Color(), pointer: new Color(), conflict: new Color(), mapped: new Color(), guide: new Color(), none: new Color()
    }
    /** One drawn mesh of the model: the rest of the body, or a part. Its outline and glowing edges hang under it. */
    interface Piece {
      mesh: Mesh
      part?: DualSensePartMesh
      role: Role
      hull: Mesh
      edges: LineSegments2[] | null
    }
    const pieces: Piece[] = []
    const pieceOf = new Map<DualSensePartMesh, Piece>()
    const halos: Mesh[] = []
    let look: StageLook | null = null

    const raycaster = new Raycaster()
    const pointer = new Vector2()
    const raycastMeshes: Mesh[] = []
    const parts = new Map<ControllerInputId, DualSensePartMesh[]>()
    const viewRoot = new Group()
    viewRoot.name = 'dualsense-view-root'
    viewRoot.rotation.order = 'YXZ'
    let appliedShell: string | null | undefined
    let appliedBar: string | null | undefined
    const shown = { pitch: 0, roll: 0, yaw: 0 }
    let shownAt = 0
    let hoveredInput: ControllerInputId | null = null
    let pointerDownInput: ControllerInputId | null = null
    let pointerDownPosition: { x: number; y: number } | null = null
    let pointerDownView: ControllerSceneView = { ...defaultControllerSceneView }
    let targetView: ControllerSceneView = { ...defaultControllerSceneView }
    let renderedView: ControllerSceneView = { ...defaultControllerSceneView }
    let isRotating = false
    let disposed = false
    let modelAdded = false, modelShown = false
    let renderedWidth = 0
    let renderedHeight = 0

    /** The glowing edges of a piece, made the first time 辉光 is drawn (never again; a theme change only re-colours them). */
    const edgesOf = (piece: Piece): LineSegments2[] => {
      if (piece.edges) return piece.edges
      const lines = edgeLines(piece.mesh.geometry)
      piece.edges = [0, 1, 2].map((layer) => {
        const line = new LineSegments2(lines, materials.role.shell.edge[layer])
        line.renderOrder = 20 - layer
        piece.mesh.add(line)
        return line
      })
      return piece.edges
    }
    // FILTER · 真实: the drawing from before TASTE-303 — the model's own textured materials (kept from the load, copied
    // per scene so the shell colour can tint them), four lights and filmic tone mapping. Parts in 光 or 警 keep the
    // theme's materials: the marks are the theme's in every drawing.
    const originals = new Map<Mesh, Material>()
    const realOf = new Map<Mesh, { material: Material; base: Color | null }>()
    const shellTint = new Color()
    const realMaterial = (piece: Piece): Material | null => {
      let real = realOf.get(piece.mesh)
      if (!real) {
        const original = originals.get(piece.mesh)
        if (!original) return null
        const material = original.clone()
        // The body's textures are white where the shell is: a multiply recolours the shell alone (as before TASTE-303).
        const base = material instanceof MeshStandardMaterial && !piece.part ? material.color.clone() : null
        // The light bar (the baked `dsRole` 2) is a light: it shines in the player's colour or 光, as in the theme's drawing.
        if (material instanceof MeshStandardMaterial) {
          // FIX-1207 item 8: smoother plastic and a room to reflect, so the key light leaves a highlight.
          material.roughness = REAL_SURFACE.roughness
          material.envMapIntensity = REAL_SURFACE.reflection
          material.envMap = realRoom
          material.onBeforeCompile = (shader) => {
            shader.uniforms.realBar = realBar
            shader.vertexShader = shader.vertexShader
              .replace('#include <common>', '#include <common>\nattribute float dsRole;\nvarying float vRealRole;')
              .replace('#include <begin_vertex>', '#include <begin_vertex>\nvRealRole = dsRole;')
            shader.fragmentShader = shader.fragmentShader
              .replace('#include <common>', '#include <common>\nuniform vec3 realBar;\nvarying float vRealRole;')
              .replace('#include <emissivemap_fragment>', '#include <emissivemap_fragment>\nif (vRealRole > 1.5) { diffuseColor.rgb = vec3(0.0); totalEmissiveRadiance = realBar; }')
          }
          material.customProgramCacheKey = () => 'filter-real-bar'
        }
        real = { material, base }
        realOf.set(piece.mesh, real)
      }
      if (real.base && real.material instanceof MeshStandardMaterial) real.material.color.copy(real.base).multiply(shellTint.set(typeof appliedShell === 'string' && isHex(appliedShell) ? appliedShell : WHITE))
      return real.material
    }
    /** The light bar's colour in 真实 (linear, as three's lights are); set whenever a piece is painted. */
    const realBar = { value: new Color() }
    const realLights = createRealLights()
    /** What 真实's plastic reflects: made the first time 真实 is drawn (it needs the renderer). */
    let realRoom: Texture | null = null
    /** Hangs the materials of a piece's role on it. The guards (光≈线, 光≈警, 警≈字) live in the material factory. */
    const paintPiece = (piece: Piece): void => {
      if (!look) return
      if (look.drawing === 'real' && piece.role === 'shell') {
        const bar = materials.lightBar()
        if (bar) realBar.value.set(bar)
        const real = realMaterial(piece)
        if (real) {
          piece.mesh.material = real
          piece.hull.visible = false
          piece.edges?.forEach((line) => { line.visible = false })
          return
        }
      }
      const texture = materials.texture, c = materials.colors, d = look.derived, neutral = piece.role === 'shell'
      piece.mesh.material = neutral ? materials.bodyMaterial() : materials.materialFor(piece.role)
      const hull = materials.hullFor(piece.role, 'shell')
      piece.hull.visible = hull !== null
      if (hull) piece.hull.material = hull
      if (texture === 'glow') edgesOf(piece).forEach((line, layer) => { line.material = materials.edgeFor(piece.role)[layer]; line.visible = true })
      else piece.edges?.forEach((line) => { line.visible = false })
      const symbol = piece.part?.symbolMaterial
      if (!symbol) return
      const solid = texture === 'flat' || (piece.role === 'light' && c.fillLight) || (piece.role === 'alert' && (c.stripeAlert || c.alertLine !== null))
      symbol.color.set(solid
        ? piece.role === 'light' ? d.onAcid : piece.role === 'alert' ? d.onAlert : c.mark
        : piece.role === 'light' ? c.acid : piece.role === 'alert' ? c.alert : c.line)
    }
    const paintAll = (): void => { for (const piece of pieces) paintPiece(piece) }
    const restyle = (next: StageLook): void => {
      look = next
      materials.restyle(next)
      realLights.visible = next.drawing === 'real'
      const c = materials.colors
      for (const tone of ['selected', 'pointer', 'guide'] as const) haloColors[tone].set(c.acid)
      haloColors.conflict.set(c.alert)
      haloColors.mapped.set(c.line)
      haloColors.none.set(c.line)
      // An added rim vanishes on a light page; there it is laid on like paint.
      const blending = next.derived.dark ? AdditiveBlending : NormalBlending
      for (const halo of halos) (halo.material as Material).blending = blending
      for (const records of parts.values()) for (const part of records) part.halo.material.color.copy(haloColors[part.tone as ControllerPartTone])
      paintAll()
    }

    // REFIT 「不截断」: the canvas is the whole page area; the camera fits the host (the box on the slab) and `canvasView`
    // says where that box is inside the canvas. Projected points are canvas pixels less this offset = host pixels.
    let canvasView = { width: 0, height: 0, left: 0, top: 0 }
    const resize = (width: number, height: number, view = { width, height, left: 0, top: 0 }): void => {
      canvasView = view
      renderedWidth = width
      renderedHeight = height
      const aspect = width / height
      // Fit by whichever axis is tighter. Deriving the frustum from the height
      // alone crops the controller left and right as soon as the stage is
      // narrow, which is exactly what happens at the smallest window width.
      const frustumHeight = Math.max(FIT_HEIGHT, FIT_WIDTH / aspect)
      camera.left = (-frustumHeight * aspect) / 2
      camera.right = (frustumHeight * aspect) / 2
      camera.top = frustumHeight / 2
      camera.bottom = -frustumHeight / 2
      camera.updateProjectionMatrix()
      const ratio = Math.min(window.devicePixelRatio || 1, 2)
      materials.setResolution(view.width * ratio, view.height * ratio)
    }

    // The stage owns the renderer, the theme, on-demand frames and the native-hidden / document-hidden pause.
    const stage: Stage | null = createStage({
      kind: 'controller',
      host,
      camera,
      activity: { isActive: () => nativeBridge.isActive, subscribe: (listener) => nativeBridge.subscribeActivity(listener) },
      // FILTER: the controller wears the chain in config.json; the lab scenes do not take one.
      filters: currentFilterSource,
      frame: (_now, current) => animate(current),
      resize,
      bleedTo: element => element.closest<HTMLElement>('.ds-stage'),
      restyle,
      materials: () => [...materials.all(), ...[...realOf.values()].map(real => real.material)],
      steady: still,
      draw: (renderer, scene, view, current) => {
        // 真实 draws with the old filmic tone mapping; the stage's own drawing has none (only lit materials are affected).
        const real = current.drawing === 'real'
        if (real) {
          if (!realRoom) {
            realRoom = createRealEnvironment(renderer)
            for (const { material } of realOf.values()) if (material instanceof MeshStandardMaterial) { material.envMap = realRoom; material.needsUpdate = true }
          }
          renderer.toneMapping = ACESFilmicToneMapping
          const step = current.chain.find(s => s.id === 'real')
          renderer.toneMappingExposure = realExposure(step ? paramOf(step, 'light') : 0.6)
        }
        materials.draw(renderer, scene, view, current)
        if (real) renderer.toneMapping = NoToneMapping
        placeSemanticButtons()
        if (modelAdded && !modelShown) { modelShown = true; setModelDrawn(true) }
      }
    })
    if (!stage) {
      materials.dispose()
      setLoadState('error')
      return
    }
    const { renderer, scene } = stage
    scene.add(viewRoot)
    // The lights stay put while the model turns, as they did before TASTE-303.
    scene.add(realLights)
    renderer.domElement.style.cursor = restCursor
    const requestRender = (): void => stage.requestRender()
    requestRenderRef.current = requestRender
    // The compositor keeps the last presented frame, but a display change needs a repaint.
    window.addEventListener('resize', requestRender)
    resetViewRef.current = () => {
      targetView = { ...defaultControllerSceneView }
      if (stage.look.reduced) renderedView = { ...defaultControllerSceneView }
      setViewChanged(false)
      setViewAnnouncement(t('scene.reset.status'))
      requestRender()
    }

    // TASTE-304: parsed once per window (core/dualsenseModel.ts); a page turn back gets its copy before its first frame.
    loadDualSense(
      (source) => {
        if (disposed) { disposeSceneResources(source); return }
        const model = new Group()
        model.name = 'dualsense-model'
        model.add(source)
        model.rotation.set(0, Math.PI, 0)
        model.position.y = 0.008
        model.updateMatrixWorld(true)
        // Which plastic each vertex is, baked once from the textures (core/dualsenseRoles.ts); then the textures go.
        const sources: BufferGeometry[] = []
        model.traverse((object) => { if (object instanceof Mesh) sources.push(object.geometry) })
        applyRoles(sources)
        const split = splitDualSenseIntoParts(model)
        raycastMeshes.push(...split.raycastMeshes)
        for (const [input, records] of split.parts) parts.set(input, records)
        const partOf = new Map<Mesh, DualSensePartMesh>()
        for (const records of parts.values()) for (const part of records) { partOf.set(part.mesh, part); halos.push(part.halo) }
        const haloSet = new Set<Mesh>(halos)
        const drawn: Mesh[] = []
        model.traverse((object) => { if (object instanceof Mesh && !haloSet.has(object)) drawn.push(object) })
        const retired = new Group()
        for (const mesh of drawn) {
          // Kept for 真实; freeing the GPU copies below does not lose them (three uploads them again when drawn).
          originals.set(mesh, Array.isArray(mesh.material) ? mesh.material[0] : mesh.material)
          for (const material of Array.isArray(mesh.material) ? mesh.material : [mesh.material]) retired.add(new Mesh(undefined, material))
          const hull = new Mesh(mesh.geometry, materials.shadow)
          hull.visible = false
          mesh.add(hull)
          mesh.layers.enable(DEPTH_LAYER)
          const part = partOf.get(mesh)
          const piece: Piece = { mesh, part, role: 'shell', hull, edges: null }
          pieces.push(piece)
          if (part) pieceOf.set(part, piece)
        }
        // The model's own textured materials are no longer drawn: free them (and their textures) now.
        disposeSceneResources(retired)
        if (look) restyle(look)
        viewRoot.add(model)
        modelAdded = true
        requestRender()
        setLoadState('ready')
      },
      () => {
        if (!disposed) setLoadState('error')
      }
    )

    const raycastInput = (event: PointerEvent): ControllerInputId | null => {
      const bounds = renderer.domElement.getBoundingClientRect()
      pointer.set(
        ((event.clientX - bounds.left) / bounds.width) * 2 - 1,
        -((event.clientY - bounds.top) / bounds.height) * 2 + 1
      )
      raycaster.setFromCamera(pointer, camera)
      const hit = raycaster.intersectObjects(raycastMeshes, false)[0]
      return (hit?.object.userData.controllerInput as ControllerInputId | undefined) ?? null
    }

    const setHover = (input: ControllerInputId | null): void => {
      const exposed = input && latestRef.current.availableInputSet.has(input) ? input : null
      renderer.domElement.style.cursor = exposed ? 'pointer' : restCursor
      if (exposed === hoveredInput) return
      hoveredInput = exposed
      requestRender()
      latestRef.current.onHover?.(exposed)
    }

    const handlePointerMove = (event: PointerEvent): void => {
      if (pointerDownPosition) {
        const deltaX = event.clientX - pointerDownPosition.x
        const deltaY = event.clientY - pointerDownPosition.y
        const stickDrag =
          pointerDownInput === 'leftStickClick' || pointerDownInput === 'rightStickClick'
        if (stickDrag && pointerDownInput) {
          setHover(resolveStickDrag(pointerDownInput, deltaX, deltaY))
          return
        }
        if (!still && (isRotating || Math.hypot(deltaX, deltaY) >= 6)) {
          isRotating = true
          targetView = orbitControllerScene(pointerDownView, deltaX, deltaY)
          requestRender()
          setHover(null)
          renderer.domElement.style.cursor = 'grabbing'
          return
        }
      }
      setHover(raycastInput(event))
    }
    const handlePointerDown = (event: PointerEvent): void => {
      if (event.button !== 0) return
      pointerDownInput = raycastInput(event)
      pointerDownPosition = { x: event.clientX, y: event.clientY }
      pointerDownView = { ...targetView }
      isRotating = false
      renderer.domElement.setPointerCapture(event.pointerId)
    }
    const handlePointerUp = (event: PointerEvent): void => {
      if (!pointerDownPosition) return
      const rotated = isRotating
      const pressedInput = pointerDownInput
      const downPosition = pointerDownPosition
      pointerDownInput = null
      pointerDownPosition = null
      isRotating = false
      if (renderer.domElement.hasPointerCapture(event.pointerId)) {
        renderer.domElement.releasePointerCapture(event.pointerId)
      }
      if (rotated) {
        setViewChanged(controllerSceneViewChanged(targetView))
        setViewAnnouncement(t('scene.rotated.status'))
        setHover(raycastInput(event))
        return
      }
      if (!pressedInput) {
        latestRef.current.onDeselect()
        setHover(raycastInput(event))
        return
      }
      let resolved = pressedInput
      if (resolved === 'leftStickClick' || resolved === 'rightStickClick') {
        resolved = resolveStickDrag(
          resolved,
          event.clientX - downPosition.x,
          event.clientY - downPosition.y
        )
      } else if (raycastInput(event) !== pressedInput) {
        setHover(raycastInput(event))
        return
      }
      if (latestRef.current.availableInputSet.has(resolved)) {
        latestRef.current.onSelect(resolved)
      }
      setHover(raycastInput(event))
    }
    const handlePointerCancel = (event: PointerEvent): void => {
      pointerDownInput = null
      pointerDownPosition = null
      if (isRotating) setViewChanged(controllerSceneViewChanged(targetView))
      isRotating = false
      if (renderer.domElement.hasPointerCapture(event.pointerId)) {
        renderer.domElement.releasePointerCapture(event.pointerId)
      }
      setHover(null)
    }
    const handlePointerLeave = (): void => {
      if (!pointerDownPosition) setHover(null)
    }
    const handleWheel = (event: WheelEvent): void => {
      event.preventDefault()
      targetView = zoomControllerScene(targetView, event.deltaY)
      requestRender()
      setViewChanged(controllerSceneViewChanged(targetView))
      setViewAnnouncement(t('scene.zoomed.status'))
    }
    renderer.domElement.addEventListener('pointermove', handlePointerMove)
    renderer.domElement.addEventListener('pointerdown', handlePointerDown)
    renderer.domElement.addEventListener('pointerup', handlePointerUp)
    renderer.domElement.addEventListener('pointercancel', handlePointerCancel)
    renderer.domElement.addEventListener('pointerleave', handlePointerLeave)
    if (!still) renderer.domElement.addEventListener('wheel', handleWheel, { passive: false })

    /** AIDA's light: the lamp in the gap beside the touchpad. */
    let gap: Mesh<BufferGeometry, ReturnType<typeof gapMaterial>> | null = null
    const shine = (light: GapLight | null): void => {
      if (gap) gap.visible = light !== null
      const pad = parts.get('touchpad')?.at(-1)?.mesh
      if (!light || !pad) return
      if (!gap) {
        gap = new Mesh(gapGeometry(pad.geometry), gapMaterial())
        gap.renderOrder = 30 // over the glowing edges (18…20)
        pad.add(gap)
      }
      const { bar, hue, strength } = gap.material.uniforms
      bar.value.set(light.bar); hue.value.set(light.hue); strength.value = light.strength
    }

    /** One frame of the controller: returns whether something is still moving (the stage then asks for another). */
    const animate = (current: StageLook): boolean => {
      const reducedMotion = current.reduced
      const latest = latestRef.current
      const activeValues = activeValuesRef.current
      // Own colours: the player's shell and light bar.
      const shell = latest.shellColor ?? null, lit = latest.lightRef?.current, bar = lit?.bar ?? latest.lightBarColor ?? null
      if (shell !== appliedShell) { appliedShell = shell; materials.setShell(shell); paintAll() }
      if (bar !== appliedBar) { appliedBar = bar; materials.setLightBar(bar); const shown = materials.lightBar(); if (shown) realBar.value.set(shown) }
      shine(lit ?? null)
      const selectedPhysical = latest.selectedInput ? physicalInput(latest.selectedInput) : null
      const focusedPhysical = latest.focusedInput ? physicalInput(latest.focusedInput) : null
      const pointedPhysical = latest.pointedInput ? physicalInput(latest.pointedInput) : null
      const leftStickVector = stickVectorFromActiveValues('left', activeValues)
      const rightStickVector = stickVectorFromActiveValues('right', activeValues)
      let changed = false
      let guiding = false
      for (const [input, records] of parts) {
        const activeValue = activeValueForPhysicalInput(input, activeValues)
        const active = controllerPartIsPressed(activeValue)
        const selected = selectedPhysical === input
        const focused = focusedPhysical === input || pointedPhysical === input
        const hovered = hoveredInput === input
        const state = {
          activeValue,
          selected,
          focused,
          hovered,
          mapped: latest.mappedInputs.has(input),
          conflicting: latest.conflictInputs.has(input)
        }
        // A guided control outranks every editing cue and breathes so the eye finds it at once.
        const guided = latest.guideInputs.has(input)
        const tone = guided ? 'guide' : controllerPartTone(state)
        const lit = still && state.mapped && !guided
        const targetHighlight = guided ? Math.max(0.5, controllerPartHighlight(state)) : lit ? Math.max(STILL_MAPPED_HIGHLIGHT, controllerPartHighlight(state)) : controllerPartHighlight(state)
        const targetEmphasis = guided ? (reducedMotion ? 1 : 0.6 + 0.4 * Math.sin(performance.now() / 240))
          : lit && tone === 'mapped' ? Math.max(STILL_MAPPED_EMPHASIS, controllerPartEmphasis(state)) : controllerPartEmphasis(state)
        guiding = guiding || (guided && !reducedMotion)
        const role: Role = targetHighlight > LIT || lit ? 'light' : state.conflicting ? 'alert' : 'shell'
        const stickVector =
          input === 'leftStickClick'
            ? leftStickVector
            : input === 'rightStickClick'
              ? rightStickVector
              : undefined
        for (const record of records) {
          changed =
            animatePart(
              record,
              targetHighlight,
              targetEmphasis,
              tone,
              active,
              focused,
              reducedMotion,
              haloColors,
              stickVector
            ) || changed
          const piece = pieceOf.get(record)
          if (piece && piece.role !== role) {
            piece.role = role
            paintPiece(piece)
            changed = true
          }
        }
      }
      const settled = settleControllerSceneView(
        renderedView,
        targetView,
        reducedMotion ? 1 : VIEW_RESPONSE
      )
      renderedView = settled.view
      changed = changed || settled.changed
      // Keep animating only while something is still converging. A frame that
      // was requested but produced no movement still renders once, so an
      // external change can never be dropped.
      // Glide the drawn pose towards the latest filtered one every frame, so 30 Hz samples read as
      // continuous motion on a 60/120 Hz display. Turning following off eases back to the front view.
      const attitude = latest.attitudeRef?.current
      const now = performance.now()
      const elapsed = shownAt === 0 ? Infinity : Math.min(0.1, (now - shownAt) / 1000)
      shownAt = now
      const glide = reducedMotion ? 1 : 1 - Math.exp(-elapsed / ATTITUDE_GLIDE_SECONDS)
      let gliding = false
      for (const axis of ['pitch', 'roll', 'yaw'] as const) {
        const target = attitude ? attitude[axis] : 0
        const gap = target - shown[axis]
        if (Math.abs(gap) < ATTITUDE_REST) continue
        shown[axis] += gap * glide
        gliding = gliding || Math.abs(target - shown[axis]) >= ATTITUDE_REST
      }
      const settling = changed || guiding || gliding
      // The model is seen from the front, so raising the real controller's top edge tips it towards the viewer.
      viewRoot.rotation.x = renderedView.pitch + shown.pitch
      viewRoot.rotation.y = renderedView.yaw + shown.yaw
      viewRoot.rotation.z = -shown.roll
      viewRoot.scale.setScalar(renderedView.zoom)
      return settling
    }

    // TASTE-304: a part's centre and ring as drawn now. Face parts turned away from the viewer are not seen (null);
    // the shoulder buttons and triggers sit on the top edge and stay seen from the front and above.
    const facing = new Vector3(), centre = new Vector3(), extent = new Vector3(), anchorBox = new Box3(), anchorMesh = new Box3()
    // REFIT: where a line ends is one fixed point on the part, the centre of the surface it shows at rest (core/partAnchor.ts),
    // found the first time it is asked for and kept in the part's own space. `null`: the part shows nothing; its box is used.
    const anchorPoints = new Map<ControllerInputId, { mesh: Mesh; point: Vector3 } | null>()
    const anchorPointOf = (physical: ControllerInputId, records: readonly { mesh: Mesh }[]) => {
      if (anchorPoints.has(physical)) return anchorPoints.get(physical)!
      viewRoot.updateWorldMatrix(true, true)
      // The model's space as it rests: the view root unturned, so the viewer is where the camera is.
      const toModel = new Matrix4().copy(viewRoot.matrixWorld).invert(), rest = new Vector3().copy(camera.position).sub(restTarget).normalize()
      const found = partAnchorPoint(records.map(record => ({
        positions: record.mesh.geometry.getAttribute('position').array, matrix: new Matrix4().multiplyMatrices(toModel, record.mesh.matrixWorld),
      })), rest)
      const kept = found && { mesh: records[found.source].mesh, point: found.point }
      anchorPoints.set(physical, kept)
      return kept
    }
    const anchorOf: SceneAnchors = (input) => {
      const physical = physicalInput(input), records = parts.get(physical)
      if (!records?.length || !renderedWidth || !renderedHeight) return null
      if (!/Shoulder|Trigger/.test(physical)) {
        facing.set(0, 0, 1).transformDirection(viewRoot.matrixWorld)
        if (facing.z < 0.15) return null
      }
      anchorBox.makeEmpty()
      for (const record of records) anchorBox.union(anchorMesh.setFromObject(record.mesh))
      if (anchorBox.isEmpty()) return null
      const fixed = anchorPointOf(physical, records)
      if (fixed) centre.copy(fixed.point).applyMatrix4(fixed.mesh.matrixWorld).project(camera)
      else anchorBox.getCenter(centre).project(camera)
      const cx = ((centre.x + 1) / 2) * canvasView.width, cy = ((1 - centre.y) / 2) * canvasView.height
      if (cx < 0 || cy < 0 || cx > canvasView.width || cy > canvasView.height) return null
      anchorBox.getSize(extent)
      const perUnit = renderedHeight / (camera.top - camera.bottom), r = (Math.max(extent.x, extent.y) / 2) * perUnit
      // REFIT: a bleeding canvas covers the page area, so the pixel the camera draws the part at is already the page's
      // (the slab's frame): the same matrix draws the part and places the line's end. No box is added on the way.
      return stage?.bleeds ? { x: cx, y: cy, r, page: true } : { x: cx - canvasView.left, y: cy - canvasView.top, r }
    }
    if (anchorRef) anchorRef.current = anchorOf

    // 规范 3.3：手柄操作时在部位之间按位置走，所以每个部位的（看不见的）按钮要放在它画出来的地方。
    const corner = new Vector3()
    const meshBox = new Box3()
    const partBox = new Box3()
    let reported = ''
    const placeSemanticButtons = (): void => {
      if (!latestRef.current.onLayout && !semanticButtonRefs.current.size) return
      const boxes = new Map<ControllerInputId, PartBox>()
      for (const [input, records] of parts) {
        partBox.makeEmpty()
        for (const record of records) partBox.union(meshBox.setFromObject(record.mesh))
        if (partBox.isEmpty()) continue
        let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity
        for (let index = 0; index < 8; index++) {
          corner.set(index & 1 ? partBox.max.x : partBox.min.x, index & 2 ? partBox.max.y : partBox.min.y, index & 4 ? partBox.max.z : partBox.min.z).project(camera)
          const x = ((corner.x + 1) / 2) * canvasView.width - canvasView.left, y = ((1 - corner.y) / 2) * canvasView.height - canvasView.top
          left = Math.min(left, x); right = Math.max(right, x); top = Math.min(top, y); bottom = Math.max(bottom, y)
        }
        boxes.set(input, [left, top, Math.max(right - left, 8), Math.max(bottom - top, 8)])
      }
      // Whole pixels: a part settling by a fraction is not a move worth a re-render of the page.
      const report = latestRef.current.onLayout
      if (report && boxes.size) {
        const shape = [...boxes].map(([input, box]) => `${input}:${box.map(Math.round).join(',')}`).join(' ')
        if (shape !== reported) { reported = shape; report(boxes) }
      }
      placeButtons(semanticButtonRefs.current, boxes)
    }

    const unsubscribeActiveValues = subscribeActiveValues(requestRender)

    return () => {
      disposed = true
      if (anchorRef?.current === anchorOf) anchorRef.current = null
      resetViewRef.current = () => undefined
      requestRenderRef.current = () => undefined
      unsubscribeActiveValues()
      window.removeEventListener('resize', requestRender)
      renderer.domElement.removeEventListener('pointermove', handlePointerMove)
      renderer.domElement.removeEventListener('pointerdown', handlePointerDown)
      renderer.domElement.removeEventListener('pointerup', handlePointerUp)
      renderer.domElement.removeEventListener('pointercancel', handlePointerCancel)
      renderer.domElement.removeEventListener('pointerleave', handlePointerLeave)
      renderer.domElement.removeEventListener('wheel', handleWheel)
      realRoom?.dispose()
      // Scene resources and the canvas; the renderer waits for the next stage (core/keptRenderer.ts), or goes too.
      stage.dispose()
      // 真实's copies not hanging on a mesh right now are not reached by the scene's teardown.
      for (const { material } of realOf.values()) material.dispose()
      gap?.geometry.dispose(); gap?.material.dispose()
      materials.dispose()
    }
    }
  }, [activeValuesRef, subscribeActiveValues])

  return { hostRef, loadState, resetViewRef, viewAnnouncement, viewChanged, modelDrawn }
}

function DualSenseRenderer({ controls, ...props }: ControllerSceneProps & { controls: ControlState }) {
  const { still, shellColor, lightBarColor, resetRef } = props
  const { modelDrawn, hostRef, loadState, resetViewRef, viewAnnouncement, viewChanged } = useDualSenseRenderer(props, controls)
  if (resetRef) resetRef.current = () => resetViewRef.current()
  return <>
    <div ref={hostRef} className="controller-scene-canvas" />
    {!modelDrawn && loadState !== 'error' && <DualSenseFirstFrame shellColor={shellColor} lightBarColor={lightBarColor} />}
    {loadState === 'loading' && (
      // A picture beside a manual is not news while it loads. The flat first frame is what is seen meanwhile.
      <span className="sr-only" role={still ? undefined : 'status'}>{t('scene.loading.status')}</span>
    )}
    {loadState === 'error' && (
      <div className="scene-error" role="alert">
        {t('scene.unavailable.status')}
      </div>
    )}
    {loadState === 'ready' && !still && (
      // The hint teaches the camera gesture once; after the view has moved it
      // is replaced by the only control that is then useful.
      <div className="scene-tools">
        {viewChanged && !resetRef ? (
          <Button kind="quiet" aria-label={t('scene.reset.label')} icon={<RotateCcw size={13} aria-hidden="true" />} onClick={() => resetViewRef.current()}>
            {t('scene.reset.action')}
          </Button>
        ) : (
          <span className="scene-hint">{t('scene.gestures.hint')}</span>
        )}
      </div>
    )}
    {!still && <span className="sr-only" role="status" aria-live="polite">
      {viewAnnouncement}
    </span>}
  </>
}

// A hot plug swaps only the drawing. Focus, the pad layer and open binding editors stay in place.
function ControllerScene(props: ControllerSceneProps): React.JSX.Element {
  const xbox = useXbox()
  const { onSelect, selectedInput, availableInputs, still } = props
  const semanticButtonRefs = useRef(new Map<ControllerInputId, HTMLButtonElement>())
  const semanticInstructionsId = useId()
  const [focusedInput, setFocusedInput] = useState<ControllerInputId | null>(null)
  const availableInputSet = useMemo(() => new Set(xbox ? availableInputs.filter(id => id !== 'share') : availableInputs), [availableInputs, xbox])
  /**
   * One canonical order drives the resting tab stop, arrow movement, Home, and
   * End. Controller capability payloads are sets in practice and are not
   * required to arrive in contract order, so using `availableInputs[0]` only for
   * the resting position made the first Arrow/Home press jump backwards.
   */
  const orderedAvailableInputs = useMemo(
    () => controllerInputIds.filter((input) => availableInputSet.has(input)),
    [availableInputSet]
  )
  const rovingInput =
    focusedInput && availableInputSet.has(focusedInput)
      ? focusedInput
      : selectedInput && availableInputSet.has(selectedInput)
        ? selectedInput
        : orderedAvailableInputs[0]
  // 维护人 12-08：立体的主角四周不画框（slice.tsx 的 "figure"）。手柄焦点停在整个手柄上时，焦点改在模型自己身上：
  // 手上那个部位按「焦点」亮（和走进去以后一样），离开就收回。
  const figure = useRef<HTMLDivElement>(null)
  const roving = useRef(rovingInput)
  roving.current = rovingInput
  useEffect(() => {
    const group = figure.current
    if (!group) return
    const follow = () => {
      if (group.hasAttribute('data-pad-focus')) setFocusedInput(current => current ?? roving.current ?? null)
      else if (!group.contains(document.activeElement)) setFocusedInput(null)
    }
    const watch = new MutationObserver(follow)
    watch.observe(group, { attributes: true, attributeFilter: ['data-pad-focus'] })
    return () => watch.disconnect()
  }, [still, setFocusedInput])

  return (
    <div className="controller-scene-shell" data-testid="controller-scene">
      {xbox
        ? <XboxController {...props} focusedInput={focusedInput} resolveStickDrag={resolveStickDrag}
            onLayout={boxes => { placeButtons(semanticButtonRefs.current, boxes); props.onLayout?.(boxes) }} />
        : <DualSenseRenderer {...props} controls={{ focusedInput, availableInputSet, semanticButtonRefs }} />}
      {!still && <div
        ref={figure}
        className="controller-semantic-controls"
        role="group"
        aria-label={t(xbox ? 'xbox.model.label' : 'scene.label')}
        data-pad-group=""
        data-pad-figure=""
        aria-describedby={semanticInstructionsId}
        onBlur={(event) => {
          if (!event.currentTarget.contains(event.relatedTarget as Node | null)) {
            setFocusedInput(null)
          }
        }}
      >
        <span id={semanticInstructionsId} className="sr-only">
          {t('scene.keys.hint')}
        </span>
        {controllerInputIds.map((input) => xbox && input === 'share' ? null : (
          <button
            type="button"
            key={input}
            ref={(element) => {
              if (element) semanticButtonRefs.current.set(input, element)
              else semanticButtonRefs.current.delete(input)
            }}
            tabIndex={
              input === rovingInput ? 0 : -1
            }
            aria-pressed={selectedInput === input}
            disabled={!availableInputSet.has(input)}
            data-pad-current={selectedInput === input ? '' : undefined}
            data-pad-skip={availableInputSet.has(input) ? undefined : ''}
            onFocus={() => setFocusedInput(input)}
            onKeyDown={(event) => {
              if (orderedAvailableInputs.length === 0) return
              const currentIndex = orderedAvailableInputs.indexOf(input)
              let nextIndex: number | null = null
              if (event.key === 'ArrowRight' || event.key === 'ArrowDown') {
                nextIndex = (currentIndex + 1) % orderedAvailableInputs.length
              } else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') {
                nextIndex =
                  (currentIndex - 1 + orderedAvailableInputs.length) %
                  orderedAvailableInputs.length
              } else if (event.key === 'Home') {
                nextIndex = 0
              } else if (event.key === 'End') {
                nextIndex = orderedAvailableInputs.length - 1
              }
              if (nextIndex === null || !orderedAvailableInputs[nextIndex]) return
              event.preventDefault()
              semanticButtonRefs.current.get(orderedAvailableInputs[nextIndex])?.focus()
            }}
            onClick={() => onSelect(input)}
          >
            {inputDisplayNames[input]}
          </button>
        ))}
      </div>}
    </div>
  )
}

// Keep the existing import stable for every page and its tests.
export const DualSenseScene = memo(ControllerScene)
