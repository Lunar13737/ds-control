// LAB-AIRDRAW: Lab's first experiment — draw in 3D with the controller. Hold R2 to draw; its depth sets the stroke's width and
// R2 pushes back harder the deeper it goes (a slope effect). Samples come at the full report rate (`labRead` every
// animation frame); `Tracker` turns them into a pen position, `createLabScene` draws.
import { useEffect, useRef, useState, useSyncExternalStore } from 'react'
import { Crosshair, RotateCcw, Undo2, Video } from 'lucide-react'
import type { Vector3 } from 'three'
import { Button, DeleteButton, HelpArea, Hint, Inline, OptionGroup, Row, Rows, SceneLayout, Popover, Select, Slider, SwatchField, useSlabGeometry } from '../../blocks'
import { useBridge } from '../../workshop/bridge'
import { labEffectNames, labEffects, type LabCommands, type LabEffect, type LabEvent } from '../../contracts/lab'
import { createLabScene, type LabScene, type Stroke } from '../scene'
import { Tracker } from '../tracker'
import { XboxPen } from '../xbox'
import { useXbox } from '../../core/controllerFamily'
import type { LabContext, LabExperiment } from '../registry'
import { FullButton, useStageHost } from '../full'
import { currentTheme, subscribeTheme } from '../../theme/current'
import type { Palette } from '../../theme/model'
import { t } from '../../i18n'

const START = 0.06, END = 0.03, STEP = 0.01, INK_EVERY = 0.25, VIEW_EVERY = 0.26

/** FIX-1207 ④: the pen's colours are the theme's own, 光 first (the default); one swatch per colour (光网's 光 is its 板). */
const penRoles: readonly (keyof Palette)[] = ['acid', 'slab', 'alert', 'ink', 'paper']
export function penSwatches(colors: Palette) {
  const seen = new Set<string>()
  return penRoles.filter(role => { const value = colors[role].toLowerCase(); if (seen.has(value)) return false; seen.add(value); return true })
    .map(role => ({ id: role, value: colors[role], name: t.of('theme.role', `${role}.label`) }))
}

interface Status { calibrating: boolean; progress: number; speed: number; still: boolean }

function AirDraw({ active, full, setFull, folded }: LabContext) {
  const client = useBridge()
  const xbox = useXbox()
  const { host, frame } = useStageHost()
  const scene = useRef<LabScene | null>(null)
  const tracker = useRef(new Tracker())
  const stickPen = useRef(new XboxPen())
  const [speed, setSpeed] = useState(1)
  const [feel, setEffect] = useState<LabEffect>('bow')
  const effect = xbox ? 'off' : feel
  // The pen keeps a theme role, not a colour: a theme switch repaints the pen (strokes already drawn keep theirs).
  const theme = useSyncExternalStore(subscribeTheme, currentTheme, currentTheme)
  const swatches = penSwatches(theme.colors)
  const [role, setRole] = useState<keyof Palette>('acid')
  const pen = swatches.find(swatch => swatch.value.toLowerCase() === theme.colors[role].toLowerCase()) ?? swatches[0]
  const color = pen.value
  const [width, setWidth] = useState(1)
  const [status, setStatus] = useState<Status | null>(null)
  const [noGL, setNoGL] = useState(false)
  /** Strokes in this drawing (「这张画：12 笔」). */
  const [strokes, setStrokes] = useState(0)
  const live = useRef({ color, width, effect, speed })
  live.current = { color, width, effect, speed }

  const request = <K extends keyof LabCommands>(type: K, payload: LabCommands[K]['payload']) =>
    client.request<LabCommands[K]['result']>(type, payload)
  const emit = (name: LabEvent, pan?: number) => { if (client.isActive) void request('labEvent', { name: `lab-${name}`, pan }).catch(() => undefined) }

  useEffect(() => {
    scene.current = createLabScene(host)
    setNoGL(!scene.current)
    return () => { scene.current?.dispose(); scene.current = null }
  }, [host])

  const slab = useSlabGeometry(), edge = !full && slab?.right.shown ? slab.right : null, frameHeight = slab?.frame.height
  useEffect(() => { scene.current?.floorEdge(edge) }, [host, edge?.top, edge?.bottom, frameHeight])   // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (active) void request('labCapture', { on: true, effect }).catch(() => undefined)
  }, [effect, active, xbox]) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (!active) return
    tracker.current.restart()
    stickPen.current = new XboxPen()
    setStatus(null)
    let frame = 0, busy = false, stopped = false, shown = 0
    // The sticks (the App leaves them to the page while capturing): the latest report's, applied every frame.
    let sticks = [0, 0, 0, 0], viewed = 0, then = performance.now()
    let strokeView: number | undefined, waitForRelease = xbox, lastInput = 0
    let stroke: Stroke | null = null, inked = 0, pen: Vector3 | null = null, radius = 0
    const release = () => {
      if (stroke) emit('stroke-end')
      stroke = null; waitForRelease = true; sticks = [0, 0, 0, 0]; lastInput = 0
      if (pen) scene.current?.pen(pen, radius, live.current.color, false)
      setStatus(null)
    }
    const read = async () => {
      busy = true
      try {
        const result = await request('labRead', {})
        if (stopped) return
        if (!result.capturing) { release(); tracker.current.restart(); await request('labCapture', { on: true, effect: live.current.effect }); return }
        if (xbox && result.transport === null) { if (lastInput) release(); return }
        const aspect = host.clientHeight && host.clientWidth ? host.clientWidth / host.clientHeight : 1
        let ink = false
        for (const row of result.samples) {
          const step = xbox ? stickPen.current.step(row, live.current.speed, aspect) : tracker.current.step(row)
          if (!step) continue
          sticks = row.slice(8, 12)
          lastInput = performance.now()
          if (step.calibrated) emit('calibrated')
          const view = scene.current?.viewRevision()
          if (stroke && view !== strokeView) {
            stroke = null
            waitForRelease = true
            emit('stroke-end')
          }
          if (step.r2 <= END) waitForRelease = false
          const drawing = !waitForRelease && step.r2 > (stroke ? END : START)
          radius = (0.006 + 0.045 * Math.pow(step.r2, 1.3)) * live.current.width
          if (drawing && !stroke) { stroke = scene.current?.begin(live.current.color) ?? null; strokeView = view; inked = 0; emit('stroke-start'); setStrokes(scene.current?.count() ?? 0) }
          else if (!drawing && stroke) { stroke = null; emit('stroke-end') }
          pen = scene.current?.project(step.position, tracker.current.settings.mode) ?? step.position
          if (stroke) {
            const moved = stroke.last ? stroke.last.distanceTo(pen) : Infinity
            if (moved >= STEP) { stroke.add(pen, radius); if (Number.isFinite(moved)) inked += moved }
            if (inked >= INK_EVERY) { inked = 0; ink = true }
          }
        }
        if (ink) emit('ink')
        if (pen) scene.current?.pen(pen, radius, live.current.color, !!stroke)
        const now = performance.now()
        if (now - shown > 200 && (!xbox || lastInput)) {
          shown = now; const t = tracker.current
          setStatus({ calibrating: !xbox && t.calibrating, progress: t.progress, speed: t.speed, still: t.still })
        }
      } catch { /* the window is hidden or the App is busy: try again next frame */ } finally { busy = false }
    }
    const loop = () => {
      frame = requestAnimationFrame(loop)
      const now = performance.now()
      if (xbox && lastInput && (!client.isActive || now - lastInput > 250)) release()
      const [lx, ly, rx, ry] = sticks
      const dt = Math.min(0.05, (now - then) / 1000)
      then = now
      scene.current?.moveBrushDepth(ry, dt)
      // While ink is down, a diagonal depth adjustment must not turn the view
      // and break the stroke. The left stick is exclusively the Xbox pen.
      viewed += xbox ? scene.current?.steer(stroke ? 0 : rx, 0, 0, 0, dt) ?? 0 : scene.current?.steer(lx, ly, rx, 0, dt) ?? 0
      if (viewed >= VIEW_EVERY) { viewed = 0; emit('view', !xbox && Math.abs(lx) + Math.abs(ly) >= Math.abs(rx) + Math.abs(ry) ? lx : rx) }
      if (!busy && client.isActive) void read()
    }
    loop()
    return () => { stopped = true; cancelAnimationFrame(frame); void request('labCapture', { on: false }).catch(() => undefined) }
  }, [client, active, xbox, host]) // eslint-disable-line react-hooks/exhaustive-deps

  /** Applies while it is dragged: the stroke being drawn follows it. */
  const range = (label: string, value: number, min: number, max: number, step: number, unit: string, set: (value: number) => void) =>
    <Row title={label}><Slider label={label} value={value} min={min} max={max} step={step} unit={unit} live onCommit={set} /></Row>

  const status_ = !status ? t('lab.air.waiting.status')
    : xbox ? t('xbox.lab.air.hint') : status.calibrating ? t('lab.air.still.status', { percent: Math.round(status.progress * 100) }) : undefined
  // The scene's frame, on the page and full screen; the scene's own element moves into the one showing (`useStageHost`),
  // so full screen keeps the drawing. TASTE-701: how to draw is the canvas's help (Options on it, or its ?).
  const canvas = (into?: (node: HTMLDivElement | null) => void) => <HelpArea topic={{ title: t('lab.air.name'),
    paragraphs: xbox ? [{ text: t('xbox.lab.air.hint') }, { text: t('xbox.lab.air.view.hint') }, { text: t('xbox.lab.air.pressure.hint') }]
      : [{ text: t('lab.air.hint') }, { text: t('lab.air.view.hint') }, { text: t('lab.air.again.hint') }] }}>
    <div className="lab-canvas" data-wide="" ref={into}>
      {noGL && <p className="lab-empty">{t('lab.air.webgl.error')}</p>}
    </div>
  </HelpArea>

  // REFIT (design.md §3.12 场景页): the drawing is the page, on the slab from the left edge to one side column (the pen,
  // this drawing's actions); full screen keeps the column, so the pen is changed while drawing.
  const side = <>
    <Inline>
      <Button icon={<Undo2 size={14} aria-hidden="true" />} onClick={() => { if (scene.current?.undo()) { emit('undo'); setStrokes(scene.current.count()) } }}>{t('lab.air.undo.action')}</Button>
      <DeleteButton label={t('lab.air.clear.label')} onClick={() => { scene.current?.clear(); setStrokes(0); emit('clear') }} />
      <FullButton full={full} setFull={setFull} />
    </Inline>
    <OptionGroup title={t('lab.air.pen.title')}>
      <Rows>
        {xbox ? range(t('xbox.lab.air.speed.label'), speed, 0.2, 3, 0.1, '×', setSpeed) : <Row title={t('lab.air.trigger.label')}>
          <Select label={t('lab.air.trigger.label')} value={effect} onValueChange={value => { setEffect(value as LabEffect); emit('mode') }}>
            {labEffects.map(value => <option key={value} value={value}>{labEffectNames[value]}</option>)}
          </Select>
        </Row>}
        {/* FIX-1207 ④: the home page's sheet (R3-09 外观): the theme's colours, named, no colour code. */}
        <Row title={t('wheel.look.color.label')}>
          <Popover across within={head => head.closest('.b-scene-side')?.getBoundingClientRect()} label={t('lab.air.color.label')} head={<span className="scene-current-colour"><i style={{ background: color }} />{pen.name}</span>}>
            <SwatchField named picker={false} label={t('lab.air.color.label')} colors={swatches} value={color}
              onCommit={value => { const next = swatches.find(swatch => swatch.value === value); if (next) { setRole(next.id); emit('mode') } }} />
          </Popover>
        </Row>
        {range(t('lab.air.width.label'), width, 0.3, 3, 0.1, '×', setWidth)}
      </Rows>
    </OptionGroup>
    <OptionGroup title={t('lab.air.drawing.title')}>
      <Hint>{t('lab.air.drawing.status', { strokes })}</Hint>
      <Inline>
        {!xbox && <Button icon={<RotateCcw size={14} aria-hidden="true" />} onClick={() => { tracker.current.recalibrate() }}>{t('lab.air.recalibrate.action')}</Button>}
        <Button icon={<Crosshair size={14} aria-hidden="true" />} onClick={() => { if (xbox) stickPen.current.recentre(); else tracker.current.recentre(); emit('recentre') }}>{t('lab.air.origin.action')}</Button>
        <Button icon={<Video size={14} aria-hidden="true" />} onClick={() => scene.current?.resetView()}>{t('lab.air.view.action')}</Button>
      </Inline>
    </OptionGroup>
  </>
  return <SceneLayout label={t('lab.air.name')} full={full} folded={folded} onClose={() => setFull(false)}
    scene={showing => canvas(showing ? frame : undefined)} status={status_} side={side} />
}

export const experiment: LabExperiment = {
  id: 'air-draw', label: t('lab.air.name'), order: 10, scene: true, triggers: ['r2'],   // B7: R2 draws; it turns no small page here
  render: context => <AirDraw {...context} />,
}
