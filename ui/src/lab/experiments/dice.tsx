// LAB-DICE: a box of dice (or coins) inside the controller, seen from above. Shaking the controller throws them: the
// six-axis samples drive a 3D rigid-body simulation (`dice/physics.ts`), and the result is read off whichever face
// ends up on top — a physical random number, not a drawn one. Every hit sounds on the voice coils, as loud as it was
// hard, made of the solid's material (glass dice, a metal coin) and panned to where it happened. Gravity, bounce and
// friction can be changed while it runs; weightless, the solids drift about the box and still knock on what they meet.
// A finger on the touchpad (or the mouse held down on the picture) is a finger in the box: it pushes and flicks.
import { useEffect, useRef, useState } from 'react'
import { Copy, Dices, ListChecks, RotateCcw } from 'lucide-react'
import { Quaternion, Vector3 } from 'three'
import { Button, DeleteButton, Drawer, HelpArea, Hint, IconButton, Inline, Moment, OptionGroup, RareRows, Row, Rows, SceneLayout, Select, Slider, Switch, Tally, TextArea } from '../../blocks'
import { useBridge } from '../../workshop/bridge'
import type { LabCommands, LabEvent } from '../../contracts/lab'
import { boxLooks, boxes, gemLooks, gems, type Box, type Gem } from '../dice/materials'
import { BOX, DiceWorld, MAX_BODIES, REST, defaultTuning, tuningRange, type Drive, type Impact, type Tuning } from '../dice/physics'
import { copied, hasModes, modes, outcomeOf, plain, read as readThrow, solidFor, tally, type Mode, type Plan, type Throw } from '../dice/rules'
import { FINGER, kinds, solidsOf, type Kind } from '../dice/shapes'
import { createDiceView, type DiceView } from '../dice/view'
import type { LabContext, LabExperiment } from '../registry'
import { FullButton, useStageHost } from '../full'
import { useXbox } from '../../core/controllerFamily'
import { XboxDice } from '../xbox'
import { t } from '../../i18n'

/** At most one hit cue of each kind this often (seconds); the hardest hit in between is the one that sounds. */
const CUE_EVERY = 0.03
/** A hit this hard (m/s of velocity change) plays at full strength under Earth gravity. With less gravity everything
 *  moves slower, so less counts as hard and the gentlest touch is still felt: a weightless drift into a wall has a
 *  clear knock. */
const FULL_HIT = 1.6
export function hitGain(strength: number, gravity: number): number {
  const full = FULL_HIT * (0.15 + 0.85 * gravity), least = 0.12 + 0.33 * (1 - gravity)
  return Math.min(1.5, Math.max(least, Math.sqrt(strength / full)))
}
// Match the trigger travel used for a normal press, with room for small fluctuations while held.
const TRIGGER_PRESS = 0.5, TRIGGER_RELEASE = 0.35
const UP = new Vector3(0, 0, 1)
/** How far the finger reaches from the middle of the floor: the touchpad's edges are the floor's. */
const REACH = { x: BOX.half.x - BOX.bevel - FINGER.radius, y: BOX.half.y - BOX.bevel - FINGER.radius }
/** How high a solid rings for its size: small ones higher. */
const SIZE: Record<Kind, number> = { d4: 1.15, d6: 1, d8: 1.05, d10: 1, d12: 0.94, d20: 0.9, d100: 1, coin: 1 }
/** What a solid sounds like: a material of the haptics library and its pitch. A coin is always metal. */
const feelOf = (kind: Kind, gem: Gem) => kind === 'coin' ? { material: 'metal', pitch: 1.25 } : { material: gemLooks[gem].feel.material, pitch: gemLooks[gem].feel.pitch * SIZE[kind] }
/** Two solids against each other ring a little higher than one against the box. */
const CLACK = 1.2

/** Rolling: a grain this often (seconds) at speed `v` m/s — a slow roll ticks, a fast one or a coin spinning down buzzes. */
export const rollEvery = (speed: number) => Math.min(0.11, Math.max(0.03, 0.016 / speed))
const ROLL_ABOVE = 0.04, KEPT = 200

function Dice({ active, full, setFull, folded }: LabContext) {
  const client = useBridge()
  const xbox = useXbox()
  const { host, frame } = useStageHost()
  const view = useRef<DiceView | null>(null)
  const world = useRef<DiceWorld | null>(null)
  world.current ??= new DiceWorld('d6', 2)
  const [plan, setPlan] = useState<Plan>(() => plain('d6', 2))
  const { kind, count } = plan
  /** The player's options as they are being edited in the dialog; null when it is closed. */
  const [drafted, setDrafted] = useState<string | null>(null)
  const [autoCopy, setAutoCopy] = useState(false)
  const [gem, setGem] = useState<Gem>('ruby')
  const [box, setBox] = useState<Box>('glass')
  /** The last throw to come to rest: how it read, or null for one that has to be thrown again; undefined while rolling. */
  const [thrown, setThrown] = useState<Throw | null | undefined>(undefined)
  const [throws, setThrows] = useState<Throw[]>([])
  const [connected, setConnected] = useState(false)
  const [splitDepth, setSplitDepth] = useState(false)
  const [levelled, setLevelled] = useState(false)
  const [noGL, setNoGL] = useState(false)
  const [tuning, setTuning] = useState<Tuning>({ ...defaultTuning })
  const live = useRef({ plan, autoCopy, gem, box })
  live.current = { plan, autoCopy, gem, box }
  /** Turns the controller's readings so the pose it was held in when levelling counts as lying flat. */
  const level = useRef(new Quaternion())
  const lastAccel = useRef<Vector3 | null>(null)
  /** The mouse held down on the box is a finger too. */
  const mouse = useRef<{ x: number; y: number } | null>(null)

  const request = <K extends keyof LabCommands>(type: K, payload: LabCommands[K]['payload']) =>
    client.request<LabCommands[K]['result']>(type, payload)
  const emit = (name: LabEvent, more: Omit<LabCommands['labEvent']['payload'], 'name'> = {}) => { if (client.isActive) void request('labEvent', { name: `lab-${name}`, ...more }).catch(() => undefined) }

  // The table is built when it is first looked at: its glass, shadows and bloom are the most shaders of any page, and the
  // lab opens on the drawing.
  const [opened, setOpened] = useState(active)
  if (active && !opened) setOpened(true)
  useEffect(() => {
    if (!opened) return
    view.current = createDiceView(host)
    setNoGL(!view.current)
    return () => { view.current?.dispose(); view.current = null }
  }, [host, opened])

  useEffect(() => {
    world.current!.reset(kind, count)
    view.current?.show(solidsOf(kind, count), gem)
    view.current?.sync(world.current!.bodies, world.current!.box, 0, null)
    setThrown(undefined)
  }, [kind, count, opened])
  // New dice of another material lie where the old ones lay; a new box takes on its own bounce and grip.
  useEffect(() => { view.current?.show(solidsOf(kind, count), gem); view.current?.sync(world.current!.bodies, world.current!.box, 0, null) }, [gem, opened]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { view.current?.box(box) }, [box, opened])
  useEffect(() => { view.current?.splitDepth(splitDepth) }, [splitDepth, opened])
  // The statistics are of one way of throwing.
  const formula = `${plan.kind}|${plan.count}|${plan.mode}|${plan.options.join('\n')}`
  useEffect(() => { setThrows([]); setThrown(undefined); world.current!.toss() }, [formula])

  useEffect(() => {
    if (!active) return
    const sim = world.current!
    const sticks = new XboxDice()
    let frame = 0, busy = false, stopped = false, then = performance.now(), rolling = false, counted = false, silent = 0
    const drives: Drive[] = []
    let floatHeld = false
    /** The finger on the touchpad, as a point of the floor; null when it is up. */
    let touched: { x: number; y: number } | null = null
    const releaseInputs = () => {
      floatHeld = false
      touched = null
      sticks.reset()
      lastAccel.current = null
      setConnected(false)
      drives.length = 0
      drives.push(REST)
    }
    const due = { wall: 0, body: 0, roll: 0 }, pending: Partial<Record<Impact['kind'], Impact>> = {}
    // Xbox captures the sticks only. No touchpad ownership or IMU required.
    const capture = () => request('labCapture', { on: true, effect: 'off', touch: !xbox })
    void capture().catch(() => undefined)
    const read = async () => {
      busy = true
      try {
        const result = await request('labRead', {})
        if (stopped) return
        if (!result.capturing) { releaseInputs(); await capture(); return }
        if (result.transport === null) { releaseInputs(); return }
        for (const row of result.samples) {
          if (!row.every(Number.isFinite)) continue
          silent = 0
          const trigger = Math.min(row[15] ?? 0, row[7])
          floatHeld = trigger >= (floatHeld ? TRIGGER_RELEASE : TRIGGER_PRESS)
          if (xbox) {
            const { toss, nudge } = sticks.step(row, floatHeld)
            if (toss) { sim.toss(); emit('dice-throw') }
            touched = nudge ? { x: nudge.x * REACH.x, y: nudge.y * REACH.y } : null
            // The box stays level and stationary. Drive the existing rigid-body
            // simulation by its toss, gravity and finger controls directly.
            drives.push({ ...REST, floatHeld })
            continue
          }
          lastAccel.current = new Vector3(row[4], row[5], row[6])
          drives.push({ accel: lastAccel.current.clone().applyQuaternion(level.current), gyro: new Vector3(row[1], row[2], row[3]).applyQuaternion(level.current), floatHeld })
          touched = row[14] ? { x: (row[12] ?? 0) * REACH.x, y: (row[13] ?? 0) * REACH.y } : null
        }
        if (lastAccel.current) setConnected(true)
      } catch { /* the window is hidden or the App is busy: try again next frame */ } finally { busy = false }
    }
    const loop = () => {
      frame = requestAnimationFrame(loop)
      const now = performance.now(), dt = Math.min(0.05, (now - then) / 1000)
      then = now
      silent += dt
      if (xbox ? silent > 0.25 || !client.isActive : silent > 1 && lastAccel.current) { releaseInputs(); silent = 0 }
      sim.touch(touched ?? mouse.current)
      const wasFloating = sim.gravity === 0
      sim.advance(dt, drives.splice(0))
      const floating = sim.gravity === 0
      if (wasFloating !== floating) emit(floating ? 'mode' : 'recentre')
      view.current?.sync(sim.bodies, sim.box, sim.stir, floating ? null : sim.finger?.p ?? null)
      // The hardest hit of each kind since its last cue.
      for (const impact of sim.impacts) {
        if (impact.edge) view.current?.flashWall(impact.edge, Math.min(0.65, 0.12 + 0.3 * hitGain(impact.strength, sim.gravity)))
        if (impact.strength > (pending[impact.kind]?.strength ?? 0)) pending[impact.kind] = impact
      }
      sim.impacts.length = 0
      for (const side of ['wall', 'body'] as const) {
        const impact = pending[side]
        if (!impact || now / 1000 < due[side]) continue
        due[side] = now / 1000 + CUE_EVERY; pending[side] = undefined
        // Against the box it is the box that sounds; one solid against another, what they are made of.
        const made = feelOf(live.current.plan.kind, live.current.gem)
        emit(side === 'wall' ? 'dice-hit' : 'dice-clack', {
          pan: impact.pan, gain: hitGain(impact.strength, sim.gravity),
          material: side === 'wall' ? boxLooks[live.current.box].feel : made.material, pitch: made.pitch * (side === 'wall' ? 1 : CLACK),
        })
      }
      // Rolling and sliding: a stream of grains, closer together the faster it goes.
      const roll = sim.rolling
      if (roll.speed > ROLL_ABOVE && now / 1000 >= due.roll) {
        due.roll = now / 1000 + rollEvery(roll.speed)
        emit('dice-roll', { pan: roll.pan, gain: Math.min(1, Math.max(0.2, Math.sqrt(roll.speed / 0.8))), material: boxLooks[live.current.box].feel, pitch: feelOf(live.current.plan.kind, live.current.gem).pitch })
      }
      roll.speed = 0
      // A throw is one that really tumbles: a box that is only nudged wakes and settles without a new reading.
      if (!sim.settled) {
        counted = false
        if (sim.thrown && !rolling) { rolling = true; setThrown(undefined) }
      } else if (sim.thrown && !counted) {
        counted = true; rolling = false
        // The reveal: each solid sends out a ring, and the cue says if it is all highest faces or all ones.
        const now = live.current.plan, result = readThrow(now, sim.results()), outcome = outcomeOf(now, result)
        setThrown(result)
        view.current?.reveal(sim.bodies, outcome)
        emit(outcome === 'crit' ? 'dice-crit' : outcome === 'fumble' ? 'dice-fumble' : 'dice-settle')
        if (result) {
          setThrows(before => [result, ...before].slice(0, KEPT))
          if (live.current.autoCopy) void navigator.clipboard?.writeText(copied(now, result)).catch(() => undefined)
        }
      } else rolling = false
      if (!busy && client.isActive) void read()
    }
    loop()
    return () => { stopped = true; sim.releaseFloat(); sim.touch(null); cancelAnimationFrame(frame); void request('labCapture', { on: false }).catch(() => undefined) }
  }, [client, active, xbox]) // eslint-disable-line react-hooks/exhaustive-deps

  const setLevel = (on: boolean) => {
    if (on && lastAccel.current) level.current.setFromUnitVectors(lastAccel.current.clone().normalize(), UP)
    else level.current.identity()
    setLevelled(on && !!lastAccel.current)
    emit('recentre')
  }

  const retune = (next: Tuning) => { setTuning(next); world.current!.retune(next) }
  /** One of the simulation's parameters; applies while it is dragged. */
  const tune = (key: keyof Tuning, step: number, unit?: string) => <Row title={t.of('lab.dice', `${key}.label`)}>
    <Slider label={t.of('lab.dice', `${key}.label`)} value={tuning[key]} min={tuningRange[key][0]} max={tuningRange[key][1]} step={step} unit={unit} live
      format={value => value.toFixed(2)} onCommit={value => retune({ ...tuning, [key]: value })} />
  </Row>

  const text = thrown ? thrown.text : null
  const stats = tally(kind, throws)
  /** A new way of throwing; the history starts again. */
  const replan = (next: Plan) => { setPlan(next); emit('mode') }
  /** The player's own outcomes, one a line: the solid that decides between them is chosen for them. */
  const choose = (lines: string) => {
    const options = lines.split('\n').map(line => line.trim()).filter(Boolean).slice(0, 100)
    replan(options.length >= 2 ? { ...plain(solidFor(options.length), 1), options } : { ...plan, options: [] })
  }
  const copyAll = async () => {
    try { await navigator.clipboard.writeText(throws.map(one => one.text).join('\n')); emit('mode') } catch { /* no clipboard here: the box selects itself on focus */ }
  }
  const copy = async () => {
    if (!thrown) return
    try { await navigator.clipboard.writeText(copied(plan, thrown)); emit('mode') } catch { /* no clipboard here: the box selects itself on focus */ }
  }

  // TASTE-515: the box's frame — the scene's own element moves into it (`useStageHost`), so full screen keeps the dice where they lie.
  // The page stays under the full screen (its frame empty meanwhile), so 退出全屏 comes back to its 全屏.
  // TASTE-701: how to throw is the box's help (Options on it, or its ?), not lines on it.
  const arena = (into?: (node: HTMLDivElement | null) => void) => (
      <HelpArea topic={{ title: t('lab.dice.name'), paragraphs: [{ text: t(xbox ? 'xbox.lab.dice.hint' : 'lab.dice.hint') }, { text: t(xbox ? 'xbox.lab.dice.float.hint' : 'lab.dice.float.hint') }] }}><div className="lab-canvas" data-arena="dice" data-wide="" ref={into}
        onPointerDown={event => { if (event.button === 0) { event.currentTarget.setPointerCapture(event.pointerId); mouse.current = view.current?.locate(event.clientX, event.clientY) ?? null } }}
        onPointerMove={event => { if (mouse.current) mouse.current = view.current?.locate(event.clientX, event.clientY) ?? mouse.current }}
        onPointerUp={() => { mouse.current = null }} onPointerCancel={() => { mouse.current = null }}>
        {noGL && <p className="lab-empty">{t('lab.air.webgl.error')}</p>}
      </div></HelpArea>
  )
  // REFIT (design.md §3.12 场景页): the box is the page. It stands on the slab from the left edge to one side column —
  // the throw's actions, the dice, the box, the history, then the rare rows (FIX-1207 ③) — and full screen is the same page without the bars above, so
  // an option is changed while looking at what it does. The reading is read over the box.
  const side = <>
    <Inline>
      <Button kind="primary" icon={<Dices size={14} aria-hidden="true" />} onClick={() => { world.current!.toss(); emit('dice-throw') }}>{t('lab.dice.toss.action')}</Button>
      {/* FIX-1207 ③: an icon, so the three actions stand on one line in the narrow column. */}
      <IconButton label={t('lab.dice.copy.action')} icon={<Copy size={15} aria-hidden="true" />} disabled={!text} onClick={() => { void copy() }} />
      <FullButton full={full} setFull={setFull} />
    </Inline>
    <OptionGroup title={t('lab.dice.group.dice.title')}>
      <Rows>
        <Row title={t('lab.dice.kind.label')}>
          <Select label={t('lab.dice.kind.label')} value={kind} disabled={plan.options.length > 0} onValueChange={next => replan(plain(next as Kind, count, plan.mode))}>
            {kinds.map(value => <option key={value} value={value}>{t.of('lab.dice.kind', `${value}.name`)}</option>)}
          </Select>
        </Row>
        <Row title={t('lab.dice.count.label')}>
          <Slider label={t('lab.dice.count.label')} value={count} min={1} max={MAX_BODIES} step={1} live disabled={kind === 'd100' || plan.options.length > 0}
            onCommit={next => replan({ ...plan, count: next })} />
        </Row>
        {hasModes(plan) && <Row title={t('lab.dice.mode.label')}>
          <Select label={t('lab.dice.mode.label')} value={plan.mode} onValueChange={next => replan({ ...plan, mode: next as Mode })}>
            {modes.map(value => <option key={value} value={value}>{t.of('lab.dice.mode', `${value}.name`)}</option>)}
          </Select>
        </Row>}
        {kind !== 'coin' && <Row title={t('lab.dice.gem.label')}>
          <Select label={t('lab.dice.gem.label')} value={gem} onValueChange={next => { setGem(next as Gem); emit('mode') }}>
            {gems.map(value => <option key={value} value={value}>{t.of('lab.dice.gem', `${value}.name`)}</option>)}
          </Select>
        </Row>}
      </Rows>
    </OptionGroup>
    <OptionGroup title={t('lab.dice.group.box.title')}>
      <Rows>
        <Row title={t('lab.dice.box.label')}>
          <Select label={t('lab.dice.box.label')} value={box} onValueChange={next => { setBox(next as Box); retune({ ...tuning, ...boxLooks[next as Box].tuning }); emit('mode') }}>
            {boxes.map(value => <option key={value} value={value}>{t.of('lab.dice.box', `${value}.name`)}</option>)}
          </Select>
        </Row>
        {!xbox && <Row title={t('lab.dice.level.label')} hint={connected ? undefined : t('lab.air.waiting.status')}>
          <Switch label={t('lab.dice.level.label')} checked={levelled} disabled={!connected} onChange={setLevel} />
        </Row>}
        <Row title={t('lab.dice.splitDepth.label')}>
          <Switch label={t('lab.dice.splitDepth.label')} checked={splitDepth} onChange={next => { setSplitDepth(next); emit('mode') }} />
        </Row>
        {tune('gravity', 0.1, '×')}
        {tune('bounce', 0.05)}
        {tune('friction', 0.05)}
      </Rows>
      <Inline>
        <Button icon={<RotateCcw size={14} aria-hidden="true" />} onClick={() => { retune({ ...defaultTuning, ...boxLooks[box].tuning }); emit('recentre') }}>{t('lab.dice.tuning.reset.action')}</Button>
      </Inline>
    </OptionGroup>
    <OptionGroup title={t('lab.dice.history.title')}>
      {/* How often each value has come up (TASTE-214 Tally): the gem's bars are its own colour, the coin's are 板. */}
      {/* TASTE-521: no throws yet — the moment says how to make one. */}
      {!throws.length ? <Moment compact label={t('lab.dice.history.empty.title')} title={t('lab.dice.history.empty.title')} sentence={t(xbox ? 'xbox.lab.dice.hint' : 'lab.dice.history.empty.hint')} /> : <>
        <Hint>{kind === 'coin' ? t('lab.dice.history.coin.status', { count: throws.length, percent: Math.round(stats.ones * 100) })
          : t('lab.dice.history.status', { count: throws.length, mean: stats.mean.toFixed(1) })}</Hint>
        <Tally label={t('lab.dice.tally.label')} color={kind === 'coin' ? undefined : gemLooks[gem].edge}
          columns={stats.columns.map(column => ({ label: column.label, count: column.seen }))} />
        <TextArea readOnly rows={4} label={t('lab.dice.history.label')} value={throws.map(one => one.text).join('\n')} />
        <Inline>
          <Button icon={<Copy size={14} aria-hidden="true" />} onClick={() => { void copyAll() }}>{t('lab.dice.history.copy.action')}</Button>
          <DeleteButton label={t('lab.dice.history.clear.label')} onClick={() => { setThrows([]); emit('clear') }} />
        </Inline>
      </>}
    </OptionGroup>
    {/* FIX-1207 ③: the player's own outcomes and the auto copy are seldom changed: last, under 不常用. */}
    <RareRows count={2}>
      <Row title={t('lab.dice.options.label')} hint={plan.options.length ? plan.options.join(' · ') : undefined}>
        <Button icon={<ListChecks size={14} aria-hidden="true" />} onClick={() => setDrafted(plan.options.join('\n'))}>{t('lab.dice.options.edit.action')}</Button>
      </Row>
      <Row title={t('lab.dice.autocopy.label')}>
        <Switch label={t('lab.dice.autocopy.label')} checked={autoCopy} onChange={next => { setAutoCopy(next); emit('mode') }} />
      </Row>
    </RareRows>
  </>
  return <>
    <SceneLayout label={t('lab.dice.name')} full={full} folded={folded} onClose={() => setFull(false)}
      scene={showing => arena(showing ? frame : undefined)}
      reading={text} status={text ? t(xbox ? 'xbox.lab.dice.hint' : 'lab.dice.status') : thrown === null ? t(xbox ? 'xbox.lab.dice.cocked.status' : 'lab.dice.cocked.status') : t('lab.dice.rolling.status')}
      side={side} />
    {drafted !== null && <Drawer title={t('lab.dice.options.label')} onClose={() => setDrafted(null)}>
      <Hint>{t('lab.dice.options.dialog.hint')}</Hint>
      <TextArea label={t('lab.dice.options.label')} rows={8} value={drafted} onCommit={setDrafted} />
      <Inline>
        <Button kind="primary" onClick={() => { choose(drafted); setDrafted(null) }}>{t('action.done.action')}</Button>
        <Button onClick={() => setDrafted(null)}>{t('action.cancel.action')}</Button>
      </Inline>
    </Drawer>}
  </>
}

export const experiment: LabExperiment = {
  id: 'dice', label: t('lab.dice.name'), order: 15, scene: true,
  render: context => <Dice {...context} />,
}
