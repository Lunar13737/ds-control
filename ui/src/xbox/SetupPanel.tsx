import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { ArrowRight, Check, ChevronLeft, CircleStop, Gamepad2, Mic, Vibrate } from 'lucide-react'
import { Button, Hint, Inline, Notice, Row, Rows, Segmented, Select, Switch } from '../blocks'
import { BindingLegend, XboxStage } from '../blocks/XboxStage'
import { XboxScene } from '../blocks/XboxScene'
import { DualSenseFirstFrame } from '../components/DualSenseFirstFrame'
import { xboxPost } from '../bridge'
import { xboxPad, trackXboxFocus } from '../pad/xbox'
import { currentLanguage, pickLanguage, setLanguage, t } from '../i18n'
import { Bindings } from './Bindings'
import { initial, snapshot, type XboxState } from './session'

declare global {
  interface Window {
    xboxUpdate?: (data:Partial<XboxState>) => void
    xboxPad?: (key:string,nonce:string) => void
  }
}

const items = ['bindings','settings','probes']
const step = (index:number) => xboxPost('step',String(index))
const checked = (state:XboxState) => state.tested && state.controller.state === 'connected'

function AudioSettings({state:s}: {state:XboxState}) {
  return <Rows>
    <Row wide title={t('xbox.voice.label')} hint={t(s.ime ? 'xbox.setup.ime.hint' : 'xbox.setup.local.hint')}>
      <Segmented label={t('xbox.voice.label')} options={[
        {value:'false', label:t('xbox.voice.device')}, {value:'true', label:t('xbox.voice.ime')},
      ]} value={String(s.ime)} disabled={s.voice} onChange={v => xboxPost('ime',v)}/>
    </Row>
    <Row wide title={t('xbox.memo.source')} hint={t('xbox.setup.memo.hint')}>
      <Select label={t('xbox.memo.source')} value={s.source} disabled={s.memo}
        placeholder={t('xbox.memo.none')} onValueChange={v => xboxPost('source',v)}>
        <option value="">{t('xbox.memo.none')}</option>
        {s.sources.map(m => <option key={m.id} value={m.id}>{m.name}</option>)}
      </Select>
    </Row>
    <Row title={t('xbox.sound.label')}>
      <Switch label={t('xbox.sound.label')} checked={s.sound} onChange={flag => xboxPost('sound',String(flag))}/>
    </Row>
  </Rows>
}

function Access({state:s}:{state:XboxState}) {
  return s.accessibility ? <Inline><Check size={16}/>{t('xbox.access.status')}</Inline> : <>
    <Hint>{t('xbox.setup.access.hint')}</Hint>
    <Button onClick={() => xboxPost('accessibility')}>{t('xbox.access.action')}</Button>
  </>
}

// The bottom action stays in view when the bindings list scrolls. Only
// a live, focused native ticket can create an Enable control.
function DesktopControls({state:s}: {state:XboxState}) {
  const reason = s.admission
  const permission = reason === 'accessibility' || reason === 'posting'
  const focus = reason === 'focus' || (reason === 'ready' && !s.enableNonce)
  const hint = reason === 'posting' ? t('xbox.grant.post.text')
    : permission ? t('xbox.grant.text')
    : reason === 'offline' ? t(s.controller.state === 'conflict' ? 'xbox.setup.conflict.hint' : 'xbox.setup.connect.hint')
    : reason === 'stop' ? t('xbox.grant.stop.text')
    : reason === 'unlock' ? t('xbox.grant.unlock.text')
    : reason === 'release' ? t('xbox.setup.ready.text')
    : focus ? t('xbox.grant.focus.text')
    : reason === 'paused' && s.outputBlocked ? t('xbox.grant.sony.text')
    : reason === 'ready' ? t('xbox.start.text') : t('xbox.grant.wait.text')
  return <>
    {!s.enabled && <div className="xb-admission" role="status">
      <strong>{hint}</strong>
      {permission && <Hint>{t('xbox.grant.retry.text')}</Hint>}
    </div>}
    <Inline spread>
      <Button onClick={() => step(0)}>{t('xbox.setup.again.action')}</Button>
      {s.enabled ? <><Button onClick={() => xboxPost('pause')}>{t('xbox.pause.action')}</Button>
        <Button kind="primary" data-xbox-next="" onClick={() => xboxPost('hide')}>{t('xbox.hide.action')}</Button></>
        : permission ? <Button kind="primary" data-xbox-next="" data-xbox-access="" onClick={() => xboxPost('accessibility')}>{t('xbox.access.action')}</Button>
        : reason === 'offline' ? <Button kind="primary" onClick={() => xboxPost('bluetooth')}>{t('xbox.grant.bluetooth.action')}</Button>
        : focus ? <Button onClick={() => xboxPost('focus')}>{t('xbox.grant.focus.action')}</Button>
        : reason === 'ready' && checked(s) && s.accessibility && s.enableNonce
          ? <Button key={s.enableNonce} kind="primary" size="default" data-xbox-next="" data-xbox-enable=""
              onClick={() => xboxPost('enable',s.enableNonce)}>{t('xbox.enable.action')}</Button>
          : null}
    </Inline>
  </>
}

function Safety() {
  return <div className="xb-notes">
    <p>{t('xbox.setup.lock.hint')}</p><p>{t('xbox.setup.ai.hint')}</p>
    <Hint>{t('xbox.setup.imu.hint')}</Hint><Hint>{t('xbox.setup.hardware.hint')}</Hint>
  </div>
}

function Review() {
  const [confirm, ask] = useState(false)
  return <>
    <h2>{t('xbox.memo.review.title')}</h2>
    <Inline>
      {confirm ? <>
        <Button onClick={() => ask(false)}>{t('action.cancel.action')}</Button>
        <Button kind="danger" onClick={() => xboxPost('discardMemo')}>{t('xbox.memo.discard.action')}</Button>
      </> : <>
        <Button onClick={() => xboxPost('playMemo')}>{t('xbox.memo.play.action')}</Button>
        <Button kind="primary" data-xbox-next="" onClick={() => xboxPost('saveMemo')}>{t('xbox.memo.save.action')}</Button>
        <Button onClick={() => ask(true)}>{t('xbox.memo.discard.action')}</Button>
      </>}
    </Inline>
  </>
}

function StopCheck({state:s}:{state:XboxState}) {
  const passed = checked(s)
  const connected = s.controller.state === 'connected'
  const view = s.liveInput.buttons.includes('view')
  const menu = s.liveInput.buttons.includes('menu')
  const status = !connected ? (s.controller.state === 'conflict' ? 'conflict' : 'disconnected') : ''
  const instruction = status ? t(status === 'conflict' ? 'xbox.setup.conflict.hint' : 'xbox.setup.connect.hint')
    : passed ? t('xbox.setup.return.hint') : !s.stopReady ? t('xbox.setup.neutral.text')
    : view ? t('xbox.setup.needMenu.text') : menu ? t('xbox.setup.needView.text') : t('xbox.setup.stop.hint')
  return <div className="xb-check" data-tested={passed} role="status">
    {passed ? <Check size={24}/> : <CircleStop size={24}/>}
    <div><strong>{status ? t.of('xbox.state',status) : t(passed ? 'xbox.setup.verified.status'
      : s.step === 1 ? 'xbox.setup.unverified.status' : 'xbox.setup.pending.status')}</strong>
      <p>{instruction}</p></div>
  </div>
}

// The foreground panel never runs the injection engine. Preview the same one-shot
// layer from live telemetry without posting a desktop command.
function useLayer(state:XboxState) {
  const {buttons,lt,rt,lx,ly,rx,ry} = state.liveInput
  const previous = useRef({lb:false, lt:0, consumed:false})
  const [stage, show] = useState<'idle'|'armed'|'media'>('idle')
  useEffect(() => {
    const lb = buttons.includes('lb')
    const old = previous.current
    const still = Math.hypot(lx,ly) <= .10 && Math.hypot(rx,ry) <= .12
    const clean = state.controller.state === 'connected' && still && rt < .2 && buttons.every(key => key === 'lb')
    const consumed = lb && (old.consumed || !clean)
    if (!clean || (stage === 'media' && (lb || lt >= .2))) show('idle')
    else if (stage === 'armed') {
      if (lb && !old.lb) show('idle')
      else if (!lb && lt < .2) show('media')
    } else if (old.lb && lb && !consumed && old.lt <= .5 && lt > .5) {
      show('armed')
      previous.current = {lb, lt, consumed:true}
      return
    }
    previous.current = {lb, lt, consumed}
  },[buttons,lt,rt,lx,ly,rx,ry,stage,state.controller.state])
  useEffect(() => {
    if (stage === 'idle') return
    const timer = window.setTimeout(() => show('idle'),2000)
    return () => window.clearTimeout(timer)
  },[stage])
  if (state.layer !== 'base') return state.layer
  if (stage === 'media') return stage
  return buttons.includes('lb') ? 'lb' : buttons.includes('rb') ? 'rb' : 'base'
}

function Panel({state:s}: {state:XboxState}) {
  const [tab, setTab] = useState(items[0])
  const first = s.step === 0
  const setup = s.step < 4
  const family = s.controller.family
  const sony = family !== 'xbox'
  const connected = !sony && s.controller.family === 'xbox' && s.controller.state === 'connected'
  const status = s.controller.state === 'conflict' ? 'conflict' : !connected ? 'disconnected'
    : s.enabled ? 'panel' : setup ? 'connected' : !s.accessibility ? 'access'
    : !checked(s) ? 'stop' : s.enableNonce ? 'ready' : 'paused'
  const input = s.liveInput
  const caption = sony ? t('xbox.setup.sony.hint') : status === 'conflict' ? t('xbox.setup.conflict.hint')
    : !connected ? t('xbox.setup.connect.hint') : s.enabled ? t('xbox.home.hint') : t('xbox.setup.isolated.hint')
  const values = [input.lx,input.ly,input.rx,input.ry,input.lt,input.rt].map(x => x.toFixed(2))
  const layers = useLayer(s)
  const layer = t.has('xbox.layer',layers) ? layers : 'base'
  const number = setup ? s.step+1 : 0
  const head = setup ? t.of('xbox.step', String(s.step)) : t('xbox.dashboard.title')
  const hasStop = checked(s)
  const testing = s.step === 1 || (!setup && !hasStop)
  const active = s.voice ? t('xbox.voice.active') : s.memo ? t('xbox.memo.active') : ''
  return <XboxStage header={<>
    <strong><Gamepad2 size={25}/>{t('xbox.brand.title')}</strong>
    <span className="xb-status" data-live={connected}>{t.of('xbox.state',status)}</span>
    {active && <span className="xb-active"><Mic size={16}/>{active}</span>}
    <Segmented label={t('app.config.appearance.language.label')} value={currentLanguage()} options={[
      {value:'zh-Hans',label:t('app.config.appearance.language.zh.name')},
      {value:'en',label:t('app.config.appearance.language.en.name')},
    ]} onChange={language => xboxPost('language',language)}/>
    {!s.review && <Button kind="secondary" onClick={() => xboxPost('main')}>{t('xbox.main.action')}</Button>}
    <Button kind="quiet" onClick={() => xboxPost('quit')}>{t('xbox.quit.action')}</Button>
  </>} title={<>
    <h1>{sony ? t.of('xbox.name',family) : t('xbox.alternate.title')}</h1>
    {!sony && <span>{testing ? t('xbox.test.label') : layer === 'base' && t.has('xbox.mode',s.mode) ? t.of('xbox.mode',s.mode) : t.of('xbox.layer',layer)}</span>}
  </>} figure={sony ? <DualSenseFirstFrame/> : <XboxScene liveInput={input} layer={layer} teachStop={testing}/>}
  telemetry={sony ? <span>{t('xbox.bind.sony')}</span> : <>
    <div className="xb-readings"><span>LS {values[0]} / {values[1]}</span><span>RS {values[2]} / {values[3]}</span>
      <span>LT {values[4]}</span><span>RT {values[5]}</span></div>
    <div className="xb-keys">{input.buttons.length ? input.buttons.join(' + ').toUpperCase() : t('xbox.idle.status')}</div>
  </>}
  controls={<>
    <Notice tone="error">{s.problem}</Notice>
    {setup ? <Inline spread>
      {first ? <Hint>{t('xbox.setup.title')}</Hint>
        : <Button data-xbox-back="" kind="quiet" icon={<ChevronLeft size={16}/>} onClick={() => step(s.step-1)}>{t('xbox.setup.back.action')}</Button>}
      {s.step === 1 && !hasStop
        ? <Button kind="secondary" size="lg" onClick={() => xboxPost('skip','2')}>{t('guide.skip.action')}<ArrowRight size={16}/></Button>
        : <Button data-xbox-next="" size="lg" kind="primary" disabled={first && sony} onClick={() => step(s.step+1)}>
          {s.step === 3 ? t('xbox.setup.done.action') : t('xbox.setup.next.action')}<ArrowRight size={16}/>
        </Button>}
    </Inline> : !sony && !s.review && <DesktopControls state={s}/>}
  </>} footer={<>
    <span>{caption}</span>
    {!sony && <span><kbd>View + Menu</kbd>{t('xbox.stop.label')}</span>}
  </>}>
    {setup && <div className="xb-progress"><b>{number} / 4</b>{[1,2,3,4].map(n=><i key={n} data-reached={n<=number}/>)}</div>}
    <h2>{head}</h2>
    {!sony && (first || !setup) && <Hint>{t('xbox.alternate.hint')}</Hint>}
    {sony ? <>
      <Hint>{t('xbox.setup.sony.hint')}</Hint>
      <BindingLegend items={[['✕',t('xbox.bind.click')],['○',t('xbox.bind.right')],['□',t('xbox.bind.break')],['△',t('xbox.bind.delete')]]}/>
    </> : <>
      {first && <>
        <p>{t('xbox.setup.xbox.hint')}</p>
        <BindingLegend items={[['LS',t('xbox.bind.point')],['A',t('xbox.bind.click')],['RS',t('xbox.bind.scroll')],['View',t('xbox.bind.voice')]]}/>
      </>}
      {s.step === 1 && <>
        <p>{t('xbox.setup.press.hint')}</p>
        <BindingLegend pressed={input.buttons} items={[
          [t('xbox.setup.view.name'),t('xbox.setup.view.text')],
          [t('xbox.setup.menu.name'),t('xbox.setup.menu.text')],
        ]}/>
        <StopCheck state={s}/>
        {!hasStop && <Hint>{t('xbox.setup.skip.text')}</Hint>}
      </>}
      {setup && s.step > 1 && !hasStop && <Hint>{t('xbox.setup.pending.text')}</Hint>}
      {s.step === 2 && <><Hint>{t('xbox.setup.voice.hint')}</Hint><AudioSettings state={s}/></>}
      {s.step === 3 && <><Safety/><Access state={s}/></>}
      {!setup && <>
        {s.review && <Review/>}
        {!hasStop && <StopCheck state={s}/>}
        {hasStop && !s.accessibility && <Inline><Check size={16}/>{t('xbox.grant.passed.text')}</Inline>}
        {s.enabled && <Hint>{t('xbox.panel.text')}</Hint>}
        <Segmented label={t('xbox.dashboard.title')} options={items.map(value => ({value,label:t.of('xbox.tab',value)}))} value={tab} onChange={setTab}/>
        {tab === 'bindings' && <Bindings state={{...s,layer}}/>}
        {tab === 'settings' && <><AudioSettings state={s}/><Safety/></>}
        {tab === 'probes' && <>
          <Hint>{t('xbox.probe.hint')}</Hint>
          <BindingLegend items={Array.from({length:8},(_,i)=>['H'+(i+1),t.of('xbox.probe',String(i+1))])}/>
          <Button disabled={!connected || s.outputBlocked} onClick={() => xboxPost('pulse')} icon={<Vibrate size={18}/>}>{t('xbox.pulse.action')}</Button>
        </>}
      </>}
    </>}
  </XboxStage>
}

export function SetupPanel() {
  const [data,update] = useState(initial)
  // Compare against the frame React has actually displayed. The native host
  // independently verifies and consumes the nonce when receiving "enable".
  useLayoutEffect(() => {
    window.xboxPad = (key,nonce) => {
      if (nonce !== data.enableNonce || (data.step === 1 && !data.tested)) return
      xboxPad(key)
    }
    return () => { delete window.xboxPad }
  }, [data.enableNonce,data.step,data.tested])
  useEffect(() => {
    let lastLanguage = ''
    window.xboxUpdate = state => {
      if (state.language && state.language !== lastLanguage) {
        lastLanguage = state.language
        const language = pickLanguage([lastLanguage])
        setLanguage(language)
        document.documentElement.lang = language
      }
      update(snapshot(state))
    }
    const untrack = trackXboxFocus()
    xboxPost('ready')
    return () => { untrack(); delete window.xboxUpdate }
  }, [])
  return <Panel key={data.controller.family + ':' + data.controller.session + ':' + data.step} state={data}/>
}
