// 手柄交互的外层：键盘模拟和 Swift 的导航事件都交给焦点引擎；画焦点（2.4）和底栏（TASTE-207：右边是此刻能按的键，
// 左端是草稿「应用 N 处修改」或「已生效 · 撤销」）。
import { createContext, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { nativeBridge, type BridgeClient } from '../bridge'
import { focusableSelector, isField, isNumberField, isTextField, type Glyph } from './controls'
import { PadEngine, boxOf, canStop, type PadView, type PadSource } from './engine'
import { markFocus, showIconTip } from '../blocks/slice'
import { keyboardPad, padSender, type PadCue, type PadListen, type PadSender, type PadTriggerFeel } from './protocol'
import type { PadClaim } from '../contracts'
import { UndoProvider, UndoStore, useUndoOffer } from './undo'
import { Footer, type FooterDraft } from '../blocks/Footer'
import { t } from '../i18n'
import { hostChord, primaryHeld } from '../core/hostKeys'
import { InputModeContext } from './inputMode'
import { useXbox } from '../core/controllerFamily'
import { capsOf } from '../components/input-icons/KeyGlyph'
import { padSymbol } from '../components/input-icons/xboxCap'

const PadContext = createContext<PadEngine | null>(null)
/** 积木自己的反馈（数字超出范围、输入不对）也要有音圈提示：`const cue = usePadCue(); cue('deny')`。没有外层时什么也不做。 */
const CueContext = createContext<(cue: PadCue, pan?: number) => void>(() => undefined)
export const usePadCue = () => useContext(CueContext)
/** The window plays its own event for what this press just did (AIDA's `aida-sent`): the engine adds none. */
export const usePadHeard = () => { const engine = useContext(PadContext); return () => engine?.heard() }
/** TASTE-207: the page that keeps a draft puts it on the footer: `useFooterDraft({ count, onApply, primary })`. */
/** Who takes each claimed button now: the newest page that asked. */
type ButtonClaims = { take: (button: PadClaim, press: () => void) => () => void }
const ButtonContext = createContext<ButtonClaims>({ take: () => () => undefined })
/**
 * A button this page takes for itself while it is mounted (the keys page's □ switches its layer): Swift sends its press
 * as `padButton` instead of its ordinary mapping (Shift-Return), only in the interface mode and only pressed on its own.
 * `press` null: not now (the button keeps its ordinary mapping).
 */
export function usePadButton(button: PadClaim, press: (() => void) | null) {
  const { take } = useContext(ButtonContext)
  const latest = useRef(press); latest.current = press
  const on = press !== null
  useEffect(() => on ? take(button, () => latest.current?.()) : undefined, [take, button, on])
}

const DraftContext = createContext<(draft: FooterDraft | null) => void>(() => undefined)
export function useFooterDraft(draft: FooterDraft | null) {
  const put = useContext(DraftContext)
  const { count = 0, busy, primary, onApply, text } = draft ?? {}
  const apply = useRef(onApply); apply.current = onApply
  useEffect(() => { put(count > 0 ? { count, busy, primary, text, onApply: () => apply.current?.() } : null) }, [put, count, busy, primary, text])
  useEffect(() => () => put(null), [put])
}
/** REFIT §1: what an operation just said (「已存随手记…」, 「已移到回收站」) shows on the footer's left end and goes after a
 *  while; nothing under the header pushes the page down for it. */
const SaidContext = createContext<(text: string | null) => void>(() => undefined)
export function useFooterSaid(text: string | null) {
  const put = useContext(SaidContext)
  useEffect(() => { put(text); if (!text) return; const timer = window.setTimeout(() => put(null), 8000); return () => window.clearTimeout(timer) }, [put, text])
  useEffect(() => () => put(null), [put])
}
/** 现在用的是手柄还是键盘、✕ ○ 换没换：页面上画键帽（页签条两头的 L1 R1）时跟着换。 */
// Plain-text hints use the same physical roles as the tab bar and footer.
export const useGlyph = (glyph: Glyph) => {
  useXbox()
  const { source, swapConfirm } = useContext(InputModeContext)
  return glyphText(glyph, source, swapConfirm)
}

const keyGlyphs: Record<Glyph, string> = { confirm: t('pad.glyph.enter.label'), back: 'Esc', primary: 'T', save: hostChord('S'), options: 'O', lr: '← →', ud: '↑ ↓', down: '↓', tabs: 'Q E', triggers: '[ ]', r2: 'C', tabPrev: 'Q', tabNext: 'E', sectionPrev: '[', sectionNext: ']' }
export function glyphText(glyph: Glyph, source: PadSource, swapConfirm: boolean): string {
  if (source !== 'pad') return keyGlyphs[glyph]
  return capsOf(glyph, { source, swapConfirm }).map(cap => 'pad' in cap ? padSymbol(cap.pad) : cap.board).join(' ')
}

/**
 * 包住整个界面。`client` 是和 Swift 的桥（预览里是演示桥）。
 * `surface`：主窗口是 'window'，随手记面板的网页是 'memoPanel'（8.1）。
 */
export function PadProvider({ client = nativeBridge, sender: own, listen: ownListen, shown, bare, children }: { client?: BridgeClient; sender?: PadSender; listen?: PadListen
  /** M2: a surface the controller opens (the memo panel's form): when the interface mode starts, the focus and the
   *  footer's keys show at once instead of after a first press. */
  shown?: boolean
  /** No footer: AIDA's window has no hint text in it. */
  bare?: boolean
  children: ReactNode }) {
  // 随手记面板的网页不走主窗口的桥，自己给 sender（请求发给面板的 memoEditor 处理器）和 listen（8.1）。
  const sender = useMemo(() => own ?? padSender(client), [own, client])
  const listen = useMemo<PadListen>(() => ownListen ?? (listener => client.onPad(listener)), [ownListen, client])
  const undo = useMemo(() => new UndoStore(), [])
  const [view, setView] = useState<PadView>({ target: null, kind: 'button', hints: [], visible: false, reason: null })
  const [source, setSource] = useState<PadSource>('keyboard')
  const [swapConfirm, setSwap] = useState(false)
  const [draft, setDraft] = useState<FooterDraft | null>(null)
  const [said, setSaid] = useState<string | null>(null)
  const draftRef = useRef(draft); draftRef.current = draft
  // TASTE-203: the control under a moving mouse wears the same focus as the controller's.
  const [hover, setHover] = useState<HTMLElement | null>(null)
  const padActive = useRef(false)
  const showAtOnce = useRef(shown); showAtOnce.current = shown
  /** M2: the R2 feel Swift has now (`padTrigger`). */
  const feel = useRef<PadTriggerFeel>('none')
  const engineRef = useRef<PadEngine | null>(null)
  if (!engineRef.current) engineRef.current = new PadEngine({
    cue: (cue, pan) => sender.cue(cue, pan),
    focusKind: kind => sender.focus(kind),
    undo: () => undo.run(),
    // △ with no primary on the page applies the draft, when △ is what applies it here (TASTE-207).
    draft: () => { const d = draftRef.current; if (!d?.primary || d.busy) return false; d.onApply(); return true },
    changed: () => setView(engineRef.current!.view()),
  })
  const engine = engineRef.current
  // usePadButton: the newest claim of a button wins; Swift hears the set whenever it changes, and again after a pause.
  const claims = useRef(new Map<PadClaim, (() => void)[]>())
  const sendClaims = useMemo(() => () => sender.claim?.([...claims.current].filter(([, presses]) => presses.length).map(([button]) => button)), [sender])
  const buttons = useMemo<ButtonClaims>(() => ({
    take: (button, press) => {
      const list = claims.current.get(button) ?? []
      claims.current.set(button, [...list, press]); sendClaims()
      return () => { claims.current.set(button, (claims.current.get(button) ?? []).filter(other => other !== press)); sendClaims() }
    },
  }), [sendClaims])

  useEffect(() => {
    const press = (event: KeyboardEvent) => {
      // ⌘↩ in a multi-line box being edited is its confirm: the engine has to hear it, or it goes on thinking the box is
      // being edited and the focus stays locked on it.
      const confirmsArea = event.key === 'Enter' && primaryHeld(event) && !event.altKey && engine.editing?.field.tagName === 'TEXTAREA'
      if (engine.forwarding || event.defaultPrevented || ((event.metaKey || event.ctrlKey || event.altKey) && !confirmsArea)) return
      // 发给 window 本身的按键（不是从页面元素来的）不拦。
      if (!(event.target instanceof HTMLElement)) return
      const target: HTMLElement | null = event.target
      // AIDA: the keyboard (and the user's own keys on the controller) types in the page as in any chat; only a box being
      // edited in the engine's way is confirmed or given up here.
      // With nothing focused the key comes from the body: such a page is the whole document.
      const own = '[data-pad-keyboard="own"]'
      if ((target.closest(own) || target === document.body && document.querySelector(own)) && !engine.editing?.field.contains(target)) return
      // 教程、校准的练习区要收到原样的按键。
      // 练习区要收到原样的按键（校准用 → 量重复速度）。进去后 Esc 是离开练习区；没进时，落在练习区本身的回车（进去）和 Esc 归手柄层。
      // 手柄进了文字框（平常的映射）：长按 Options 发来的 Esc 是结束输入。
      // UNIFY：编辑中。回车 = 确认（多行框里是换行，⌘↩ 确认）；Esc：手柄进来的是长按 Options = 确认，键盘的是放弃。
      if (engine.editing && engine.editing.field.contains(target)) {
        const multiline = engine.editing.field.tagName === 'TEXTAREA'
        if (event.key === 'Enter' && !event.isComposing && (!multiline || primaryHeld(event))) { engine.endEdit('commit'); event.preventDefault(); event.stopPropagation() }
        else if (event.key === 'Escape') { engine.endEdit(engine.editing.pad ? 'commit' : 'cancel'); event.preventDefault(); event.stopPropagation() }
        return
      }
      if (engine.native && engine.native === engine.typing && engine.native.contains(target)) {
        if (event.key === 'Escape') { engine.leaveNative(); event.preventDefault(); event.stopPropagation() }
        return
      }
      const practice = target.closest<HTMLElement>('[data-pad-keyboard="native"]')
      if (practice && engine.native && event.key === 'Escape' && !practice.hasAttribute('data-pad-keep-escape')) { engine.leaveNative(); event.preventDefault(); event.stopPropagation(); return }
      if (practice && (engine.native || target !== practice || (event.key !== 'Enter' && event.key !== 'Escape'))) return
      // FIX-1207：鼠标点开的拿起式编辑器（取色器）不是手柄拿起的：键都给它自己（方向键调、回车留下、Esc 还原）。
      if (target.dataset.padHold !== undefined && target.getAttribute('aria-expanded') === 'true' && engine.carrying !== target) return
      const name = event.key.length === 1 ? event.key.toLowerCase() : event.key
      // 积木的输入框：框住时打任何字（或删字）就是开始编辑（键盘）。
      // 数字框里字母不是字：T（△ 撤销）、Q E 这些键照常是手柄层的。
      const numeric = target.dataset.field === 'integer' || target.dataset.field === 'decimal'
      if (isField(target) && engine.typing !== target && ((event.key.length === 1 && (!numeric || /[0-9.\-]/.test(event.key))) || event.key === 'Backspace' || event.key === 'Delete')) { engine.editing = { field: target, pad: false }; engine.typing = target; return }
      const key = keyboardPad[name]
      if (!key) return
      // Radix 菜单自己处理键盘。
      if (target?.closest('[role="menu"]')) return
      // 文字框：输入中只拦 Esc；框住时打任何字就算开始输入（7.3「字母键照常打字」）。
      // 还没换成积木的旧输入框；积木的输入框上面已经处理过了。
      if (target && !isField(target) && (isTextField(target) || isNumberField(target))) {
        if (engine.typing === target) { if (name !== 'Escape') return }
        else if (event.key.length === 1 && (isTextField(target) || !/[a-z]/.test(name))) { engine.typing = target; return }
      }
      setSource('keyboard')
      if (engine.handle(key, { repeat: event.repeat, source: 'keyboard' })) { event.preventDefault(); event.stopPropagation() }
    }
    // WebKit sends a mousemove with the mouse standing still whenever the page scrolls or its layout moves under the
    // cursor (a stick scroll, a page that redraws as the controller edits it). Only a mouse that really moved hides
    // the focus ring and turns the hint bar to 「鼠标和键盘」.
    let last: { x: number; y: number } | null = null
    const pointer = (event: Event) => {
      const { screenX: x, screenY: y } = event as MouseEvent
      const still = last !== null && last.x === x && last.y === y
      last = { x, y }
      if (!still) {
        engine.pointer(event.target)
        const stop = event.target instanceof Element ? event.target.closest<HTMLElement>(focusableSelector) : null
        const walked = !!stop && canStop(stop)
        setHover(walked ? stop : null)
        nameUnderMouse(walked || !(event.target instanceof Element) ? null : event.target.closest<HTMLElement>('[data-pad-skip][data-tip]:not(:disabled), [data-pad-skip] [data-tip]:not(:disabled)'))
      }
    }
    // F-24: an icon button the controller skips (「?」 by a name, the mouse's own tools) still shows its name under the mouse.
    let named: HTMLElement | null = null, unname: (() => void) | undefined
    const nameUnderMouse = (element: HTMLElement | null) => {
      if (element === named) return
      unname?.(); named = element; unname = element ? showIconTip(element) : undefined
    }
    const left = (event: MouseEvent) => { if (!event.relatedTarget) { setHover(null); nameUnderMouse(null) } }
    // D-02, D-05: WebKit does not focus a button that is clicked (Chrome does), and the next direction or ○ would start from
    // the page's tabs. After a mouse click that left the focus nowhere (or on a box around the control), the control gets it.
    const clicked = (event: MouseEvent) => {
      if (!event.detail || !(event.target instanceof Element)) return
      const control = event.target.closest<HTMLElement>(focusableSelector), active = document.activeElement
      if (!control?.isConnected || control.matches(':disabled') || active === control) return
      if (!active || active === document.body || active.contains(control)) control.focus({ preventScroll: true })
    }
    const down = (event: Event) => { engine.pressed(event.target); engine.pointer(event.target) }
    const focused = (event: FocusEvent) => { if (event.target instanceof HTMLElement) engine.focused(event.target) }
    const closed = () => queueMicrotask(() => { engine.dialogClosed(); lost() })
    // UI-0.6.1: the control under the controller went away, was hidden or switched off: once the page has had its own say,
    // the focus goes on from where it stood (`regain`). A mouse with no focus shown is left alone.
    // A page just opened may still be loading what it puts the focus on (a voice opened from 提醒): it gets a moment first,
    // and any press in between goes on at once.
    let looking = false, waiting: ReturnType<typeof setTimeout> | undefined
    const lost = () => {
      const now = engine.current()
      if (looking || !engine.visible || now && now !== engine.parked && !now.matches(':disabled') && !now.closest('[hidden]')) return
      looking = true
      const look = () => { looking = false; if (engine.visible) engine.regain() }
      if (engine.elsewhere()) waiting = setTimeout(look, 400)
      else requestAnimationFrame(look)
    }
    const stop = listen(message => {
      if (message.type === 'padMode') {
        padActive.current = message.payload.active
        setSwap(message.payload.swapConfirm)
        // 手柄进了输入框：Swift 换成平常映射（界面模式关掉），焦点框和提示条留着。
        if (!message.payload.active) { if (!engine.editing?.pad) engine.hide() } else { engine.modeReset(); if (showAtOnce.current) { setSource('pad'); engine.show() } }
        feel.current = 'none'   // Swift lets go of the drawer whenever the mode comes or goes: ask again if it is wanted
        setView(engine.view())
        return
      }
      // 编辑中 Swift 不在界面模式（平常映射），但确认 / 返回两个键照样发来。
      if (!padActive.current && !(engine.editing?.pad && message.type === 'pad')) return   // 7.3 失效保护
      setSource('pad')
      if (message.type === 'padButton') { claims.current.get(message.payload.button)?.at(-1)?.(); return }
      if (message.type === 'pad') engine.handle(message.payload.key, { repeat: message.payload.repeat, source: 'pad' })
      else engine.scroll(message.payload.dx, message.payload.dy)
    })
    window.addEventListener('keydown', press, true)
    window.addEventListener('mousemove', pointer, { passive: true })
    document.addEventListener('mouseout', left)
    window.addEventListener('pointerdown', down, true)
    window.addEventListener('click', clicked)
    window.addEventListener('focusin', focused)
    window.addEventListener('close', closed, true)
    // 子组件的 effect 比这里先跑：页面一打开就放好的焦点（面板打开落在标题，8.1）这里补记一下。
    // 练习区被换掉、收起，或焦点已经不在里面（4.1：离开练习区由界面自己判断）。
    // TASTE-211: a dialog the page took away itself (closed with the mouse, or after a pick) sends no close event; if
    // the focus went down with it, it goes back to the control that opened it, as with ○.
    const dialogs = 'dialog, [role="dialog"][aria-modal="true"]'
    const wasDialog = (node: Node) => node instanceof Element && (node.matches(dialogs) || !!node.querySelector(dialogs))
    const watch = new MutationObserver(records => {
      const area = engine.native
      if (area && (!area.isConnected || area.closest('[hidden]') || !area.contains(document.activeElement))) engine.leaveNative()
      if (records.some(record => [...record.removedNodes].some(wasDialog))) {
        const active = document.activeElement
        if (!active || active === document.body) closed()
      }
      lost()
    })
    watch.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['hidden', 'disabled'] })
    const already = document.activeElement
    if (already instanceof HTMLElement && already !== document.body) engine.focused(already)
    return () => {
      stop(); watch.disconnect(); clearTimeout(waiting)
      window.removeEventListener('keydown', press, true)
      window.removeEventListener('mousemove', pointer)
      document.removeEventListener('mouseout', left)
      window.removeEventListener('pointerdown', down, true)
      window.removeEventListener('click', clicked); nameUnderMouse(null)
      window.removeEventListener('focusin', focused)
      window.removeEventListener('close', closed, true)
    }
  }, [engine, listen])

  // 4.1：主窗口要页面先说 padReady，Swift 才进界面模式；窗口暂停后回来再说一次。面板网页自己说（8.1）。
  useEffect(() => {
    if (!sender.ready) return
    const ready = sender.ready.bind(sender)
    ready(true)
    const off = client.subscribeActivity(active => { if (active) { ready(true); sendClaims() } })
    return () => { off(); ready(false) }
  }, [sender, client, sendClaims])

  useEffect(() => { document.body.classList.toggle('pad-visible', view.visible) }, [view.visible])
  // M2: R2 pulls like a drawer while the focus is on a head it opens (data-pad-r2), and only then.
  useEffect(() => {
    const want: PadTriggerFeel = view.visible && !!view.target?.isConnected && view.target.hasAttribute('data-pad-r2') && view.target.getAttribute('aria-expanded') !== 'true' ? 'drawer' : 'none'
    if (feel.current === want) return
    feel.current = want
    sender.trigger?.(want)
  }, [view, sender])
  useEffect(() => () => { if (feel.current === 'drawer') sender.trigger?.('none') }, [sender])

  const input = useMemo(() => ({ source, swapConfirm }), [source, swapConfirm])
  // ST-15 (input-spec §4): a block's own cue for what the player just did replaces the engine's generic one (engine.heard).
  const cue = useMemo(() => (name: PadCue, pan = 0) => { engine.heard(); sender.cue(name, pan) }, [sender, engine])
  return <CueContext.Provider value={cue}><ButtonContext.Provider value={buttons}><DraftContext.Provider value={setDraft}><SaidContext.Provider value={setSaid}><PadContext.Provider value={engine}><InputModeContext.Provider value={input}><UndoProvider value={undo}>
    {children}
    <FocusMark target={view.visible ? view.target : hover?.isConnected ? hover : null} held={view.visible && !!view.held} />
    {/* 打开的 <dialog> 在浏览器最顶层，提示条要放进它里面才不被盖住。 */}
    {!bare && <OnTop><PadFooter view={view} undo={undo} draft={draft} said={said} /></OnTop>}
  </UndoProvider></InputModeContext.Provider></PadContext.Provider></SaidContext.Provider></DraftContext.Provider></ButtonContext.Provider></CueContext.Provider>
}

const topLayer = (): Element => [...document.querySelectorAll('dialog[open]')].at(-1) ?? document.body

/** Keeps its children in the top layer: inside the last open <dialog>, else the body. Follows dialogs opening and
 *  closing (TASTE-207: a footer left in a dialog that closed went away with it, draft button and all). */
function OnTop({ children }: { children: ReactNode }) {
  const [layer, setLayer] = useState<Element>(topLayer)
  useEffect(() => {
    const update = () => setLayer(topLayer())
    const watch = new MutationObserver(update)
    watch.observe(document.body, { subtree: true, childList: true, attributes: true, attributeFilter: ['open'] })
    update()
    return () => watch.disconnect()
  }, [])
  return createPortal(children, layer.isConnected ? layer : document.body)
}

/** TASTE-203: the one focus look. The focused control itself carries `data-pad-focus` and blocks.css draws a slice of 光
 *  behind it (pad focus and mouse hover alike), so there is no frame drawn over the page any more. A hidden control
 *  simply shows nothing until the focus lands on a visible one. */
function FocusMark({ target, held }: { target: HTMLElement | null; held: boolean }) {
  useLayoutEffect(() => target ? markFocus(target, held) : undefined, [target, held])
  return target && held ? <HeldArrows target={target} /> : null
}

/** 第二版：数字框、滑块「拿起来」时两边出 ‹ ›，一看就知道 ← → 现在是在改值。跟着控件走；控件藏起来时不画。 */
function HeldArrows({ target }: { target: HTMLElement }) {
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => {
    let frame = 0
    const follow = () => {
      const r = boxOf(target), element = box.current
      if (element) {
        element.style.opacity = r.width < 2 || r.height < 2 ? '0' : '1'
        element.style.top = `${r.top}px`; element.style.left = `${r.left}px`; element.style.width = `${r.width}px`; element.style.height = `${r.height}px`
      }
      frame = requestAnimationFrame(follow)
    }
    follow()
    return () => cancelAnimationFrame(frame)
  }, [target])
  const host = target.closest('dialog[open]') ?? document.body
  return createPortal(<div ref={box} aria-hidden="true" data-pad-held-arrows className="b-held">
    <span>‹</span><span>›</span>
  </div>, host)
}

/** TASTE-207: the footer. Its keys are the engine's view of the focused control, never written per page. */
function PadFooter({ view, undo, draft, said }: { view: PadView; undo: UndoStore; draft: FooterDraft | null; said: string | null }) {
  const offer = useUndoOffer(undo)
  const note = view.visible && view.reason ? { text: view.reason, tone: 'warn' as const } : view.practice ? { text: view.practice } : null
  return <Footer hints={view.visible ? view.hints : []} note={note} idle={view.visible ? null : t('pad.start.hint')}
    draft={draft} said={said} undo={offer ? { label: offer.label, onUndo: () => undo.run() } : null} />
}
