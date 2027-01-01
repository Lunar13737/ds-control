import { acceptsFamily, useControllerPreference, useXbox, useXboxPaused } from '../core/controllerFamily'
import { xboxControl, xboxMilestone } from '../bridge'
import { usePadCue } from '../pad/PadLayer'
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { XboxQuickStart } from './XboxQuickStart'
import { ControllerSetup } from './ControllerSetup'
import { Bell, Bluetooth, ChevronDown, Gamepad2, GraduationCap, LaptopMinimal, Lock, LockOpen, RefreshCw, Usb } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { Snapshot } from '../contracts'
import { Button, IconButton } from '../blocks'
import { nameFrom } from '../shell/windowLayout'
import './topbar.css'
import './appName.css'
import { t } from '../i18n'

// TSK-TOPBAR: one quiet row of what is true now, like a console's status corner.
// TASTE-402: the corner is how it is connected, the battery and one count; everything that needs the player is in the
// notice center the count opens (notices/), not in rows under the bar.
const connections: Record<Snapshot['connection']['state'], string> = { connected: t('connection.connected.status'), notDetected: t('connection.missing.status'), ambiguous: t('connection.ambiguous.status'), refreshing: t('connection.refreshing.status'), faulted: t('connection.failed.status'), handedBack: t('connection.handedBack.status') }
const transports = { usb: { icon: Usb, label: 'USB' }, bluetooth: { icon: Bluetooth, label: t('connection.bluetooth.name') }, remote: { icon: LaptopMinimal, label: t('connection.remote.name') } } as const

export type BatteryTone = 'normal' | 'low' | 'critical' | 'charging'
/** The report gives 5, 15 … 95, 100; the tiers match the REMIND voice (≤20 低, ≤10 很低), none while charging. */
export function batteryTone(level: number, charging: boolean): BatteryTone {
  return charging ? 'charging' : level <= 10 ? 'critical' : level <= 20 ? 'low' : 'normal'
}
const batteryWords: Record<BatteryTone, string> = { normal: '', low: t('battery.charge.status'), critical: t('battery.critical.status'), charging: t('battery.charging.status') }

/** A drawn battery: the fill follows the level, a bolt rides on top while charging. */
export function BatteryIcon({ level, charging }: { level: number; charging: boolean }) {
  const fill = Math.max(1.6, 19.6 * Math.min(100, Math.max(0, level)) / 100)
  return <svg className="battery-icon" viewBox="0 0 30 16" aria-hidden="true">
    <rect className="battery-shell" x="1" y="2" width="24" height="12" rx="3.5" />
    <rect className="battery-cap" x="26.2" y="5.5" width="2.6" height="5" rx="1" />
    <rect className="battery-level" x="3.2" y="4.2" width={fill} height="7.6" rx={Math.min(1.6, fill / 2)} />
    {charging && <path className="battery-bolt" d="M14.6 3.2 10.4 8.6h3.3l-1.2 4.2 4.3-5.5h-3.3z" />}
  </svg>
}

export function BatteryChip({ battery }: { battery: { level: number; charging: boolean } | null | undefined }) {
  if (!battery) return null
  const tone = batteryTone(battery.level, battery.charging), words = batteryWords[tone]
  const said = words ? t('battery.note.label', { level: battery.level, note: words }) : t('battery.label', { level: battery.level })
  return <span className="battery-chip" data-tone={tone} role="status" title={said} aria-label={said}>
    <BatteryIcon level={battery.level} charging={battery.charging} /><span className="tb-level">{battery.level}%</span>{words && <small className="tb-words">{words}</small>}</span>
}

declare global { interface Window { __dsControlName?: string } }

/**
 * SHAPE-09 (design.md §3.17 名字在顶栏): the App's own name, as the window has it (the app hands it over at the page's
 * start; the shipped name in a browser). One line, upright: the first word in 字, the rest in 板, then a trailing
 * 「Wireless」 smaller on the same baseline. The name is a sign: not translated, not in the dictionary (docs/ui-rules.md
 * §文字). Its parts wrap out of the bar's one line when the room runs out, 「Wireless」 first (topbar.css).
 */
export function AppName({ name = window.__dsControlName ?? 'DS Control Wireless' }: { name?: string }) {
  const [, main = name, tail] = /^(.*?)(?:\s+(wireless))?$/i.exec(name.trim()) ?? []
  const [first, ...rest] = main.split(/\s+/)
  return <span className="tb-name" aria-hidden="true">
    <i aria-hidden="true" /><b>{first}{rest.length > 0 && <> <em>{rest.join(' ')}</em></>}</b>{tail && <small>{tail}</small>}
  </span>
}

/** Icon-only tools show their name on hover and on focus; the accessible name is the same words (the shared `IconButton`). */
function Tool({ label, icon, disabled, onClick }: { label: string; icon: ReactNode; disabled?: boolean; onClick: () => void }) {
  return <IconButton className="tb-tool" label={label} icon={icon} disabled={disabled} onClick={onClick} />
}

/**
 * F-02: the bar never runs out of the window. When it does not fit (English, no controller; charging in a small window)
 * or would lose the App's name in a window that shows it, it gives up, in this order and only as far as needed: 1 the
 * status words (the icon and its `title` stay), 2 the words
 * of 「刷新连接」, 3 the gaps between its three parts, 4 the room beside each tab's word, 5 the battery's number. Measured, because the tabs' width depends on the language.
 */
function useTightBar(bar: { current: HTMLElement | null }, changes: readonly unknown[]) {
  useLayoutEffect(() => {
    const element = bar.current
    if (!element) return
    const fit = () => {
      const name = element.querySelector('.tb-name'), words = name?.querySelector('b')
      const over = () => element.scrollWidth > element.clientWidth
      // The name's words wrap out of its one line when they have no room (appName.css).
      const nameless = () => !!name && !!words && window.innerWidth >= nameFrom && words.getBoundingClientRect().top >= name.getBoundingClientRect().bottom
      const until = (short: () => boolean) => {
        delete element.dataset.tight
        for (let step = 1; step <= 5 && short(); step++) element.dataset.tight = `${step}`
      }
      until(() => over() || nameless())
      // No step brings the name back: nothing more is given up for it.
      if (nameless()) until(over)
    }
    fit()
    // The room for the name also changes with the traffic lights (`--lights-end`, full screen), without a resize.
    const name = element.querySelector('.tb-name'), watch = typeof ResizeObserver === 'function' ? new ResizeObserver(fit) : null
    if (name) { watch?.observe(name); if (name.parentElement) watch?.observe(name.parentElement, { box: 'border-box' }) }   // its padding is the lights' room
    void document.fonts?.ready.then(() => { if (element.isConnected) fit() })
    window.addEventListener('resize', fit)
    return () => { window.removeEventListener('resize', fit); watch?.disconnect() }
  }, changes)   // eslint-disable-line react-hooks/exhaustive-deps -- `changes` is what the bar says
}

/** TASTE-207: the draft (「应用 N 处修改」) lives on the footer now. TASTE-403 moved re-reading the file and the
 *  defaults off the bar; TASTE-402 holds them in the notice center (notices/NoticeCenter.tsx), with the diagnostics and about.
 *  On the right: the connection, the battery, the desktop lock (B9: deep orange while desktop control is off), the first-run guide, the notice count,
 *  which opens the notice center (`onNotices`) and, pressed again or with ○ (BELL-EXIT, `data-pad-closes`), closes it. */
export function TopBar({ model, count = 0, onNotices, noticesOpen, tabs }: { model: DSControlModel; count?: number; onNotices?: () => void; noticesOpen?: boolean
  /** REFIT §1 页眉只有一行: the page tabs stand in the middle of this bar (design.md §3.5, the mock's `.top`). */
  tabs?: ReactNode }) {
  const { snapshot } = model
  const xbox = useXbox(), paused = useXboxPaused(), cue = usePadCue()
  const preference = useControllerPreference()
  const state = acceptsFamily(snapshot?.controller, preference) ? snapshot?.connection.state : 'notDetected'
  const [quick, setQuick] = useState<'basic' | 'train' | null>(null)
  const canSelect = xbox || window.__dsControllerPreference !== undefined
  useEffect(() => { xboxMilestone(xbox ? 'layoutXbox' : 'layoutSony') }, [xbox])
  useEffect(() => { xboxMilestone(xbox && quick ? 'guideOpen' : 'guideClosed') }, [xbox, quick])
  // An Xbox may be paired while working on a Sony draft. Never steal a
  // recording or an open layer, and only acknowledge after explicit dismissal.
  const ready = xbox && state === 'connected' && !!model.envelope && !model.busy &&
    !model.dirty && !model.question && !snapshot?.recording?.active && !snapshot?.memo?.recording
  useEffect(() => {
    if (!xbox) setQuick(null)
    else if (ready && window.__dsXboxFirstVisit && !document.querySelector('dialog[open]')) setQuick(current => current ?? 'basic')
  }, [ready, xbox])
  // Menu requests may arrive while the first controller is still attaching.
  useEffect(() => {
    if (!xbox || !model.active) return
    const open = () => {
      window.__dsXboxChapters = false
      setQuick('train')
    }
    if (window.__dsXboxChapters) open()
    window.addEventListener('ds-xbox-chapters', open)
    return () => window.removeEventListener('ds-xbox-chapters', open)
  }, [xbox, model.active])
  const closeQuick = () => {
    setQuick(null)
    if (!window.__dsXboxFirstVisit) return
    window.__dsXboxFirstVisit = false
    xboxControl('quickStartSeen')
  }
  const transport = state === 'connected' ? snapshot?.connection.transport ?? null : null
  const link = transport ? transports[transport] : null
  // B9: one lock that always stands in the corner, so the bar never shifts. Desktop control off (the controller moves
  // nothing) turns it deep orange; one press unlocks it. Open, it is quiet and does nothing.
  const locked = snapshot?.desktopEnabled === false || xbox && paused
  const toggle = () => {
    if (model.busy) return
    if (xbox && (paused || !locked)) {
      cue(paused ? 'activate' : 'close')
      xboxControl(paused ? 'resume' : 'pause')
    } else if (locked) void model.enableDesktop()
  }
  // SHAPE-09: the bar is the window's title bar; its empty parts drag the window (AppWindow.swift `TitleBarWebView`).
  const bar = useRef<HTMLDivElement>(null)
  useTightBar(bar, [state, transport, snapshot?.battery?.level, snapshot?.battery?.charging, count, xbox, paused, canSelect])
  const status = state ? connections[state] : t('topbar.loading.status')
  return <><header className="top-bar" data-window-drag="">
    <div ref={bar} className="tb-main">
      {/* The name, right of the window's traffic lights (`--lights-end`); it also balances the corner, so the tabs stay centred. */}
      <div className="tb-brand"><AppName /></div>
      {tabs}
      <div className="tb-corner" aria-label={t('topbar.controller.label')}>
        {canSelect ? <>
          <Button className="tb-family" aria-haspopup="dialog" aria-label={t('controller.setup.title')} disabled={model.busy}
            title={t('controller.setup.action')} size="sm"
            icon={link ? <link.icon size={16} aria-hidden="true" /> : <Gamepad2 size={16} aria-hidden="true" />}
            onClick={() => model.leaveKeys(() => { cue('open'); model.setControllerSetup(true) })}>
            {xbox ? t('xbox.name.xbox') : link || preference === 'dualsense' ? t('xbox.name.dualsense') : t('controller.setup.action')}
            <ChevronDown size={14} aria-hidden="true" />
          </Button>
          {link && <BatteryChip battery={snapshot?.battery} />}
        </> : link ? <>
          <span className="pad-item" title={link.label}><link.icon size={17} aria-hidden="true" /><span className="pad-item-name">{xbox ? t('xbox.name.xbox') : link.label}</span></span>
          <BatteryChip battery={snapshot?.battery} />
        </> : <span className="pad-item" title={status} data-tone={state === 'faulted' || state === 'ambiguous' ? 'warn' : 'off'}>
          <Gamepad2 size={17} aria-hidden="true" /><span className="tb-words">{status}</span></span>}
        <IconButton className="tb-tool tb-lock" data-locked={locked || undefined} aria-disabled={!locked && !xbox || undefined}
          label={xbox ? t(locked ? 'app.xbox.resume.action' : 'app.xbox.pause.action') : t(locked ? 'topbar.desktopLock.status' : 'topbar.desktopOpen.status')}
          hint={xbox ? t('xbox.standard.stop.hint') : locked ? t('topbar.desktopLock.hint') : undefined}
          icon={locked ? <Lock size={17} aria-hidden="true" /> : <LockOpen size={17} aria-hidden="true" />}
          onClick={toggle} />
        {/* ONBOARD: the guide for someone new, one press away; its own window opens beside this one. */}
        {xbox ? <Button className="tb-quick" aria-haspopup="dialog" icon={<GraduationCap size={17} aria-hidden="true" />}
          onClick={() => setQuick('basic')}>{t('xbox.quick.open.action')}</Button>
          : <Tool label={t('guide.title')} icon={<GraduationCap size={18} aria-hidden="true" />} onClick={() => void model.openGuide()} />}
        {onNotices && <button type="button" className="tb-count" data-count={count || undefined} aria-pressed={noticesOpen} data-pad-closes=""
          aria-label={count ? t('notices.count.label', { count }) : t('notices.none.label')} title={t('notices.title')} onClick={onNotices}>
          <Bell size={17} aria-hidden="true" />{count > 0 && <span>{count}</span>}</button>}
        {xbox ? null : link ? <Tool label={t('topbar.refresh.action')} icon={<RefreshCw size={17} aria-hidden="true" />} disabled={model.busy} onClick={() => void model.refresh()} />
          : <Button size="default" disabled={model.busy} icon={<RefreshCw size={15} aria-hidden="true" />} title={t('topbar.refresh.action')} onClick={() => void model.refresh()}><span className="tb-refresh-words">{t('topbar.refresh.action')}</span></Button>}
      </div>
    </div>
  </header>
    {xbox && quick && <XboxQuickStart key={quick} initial={quick} model={model} onClose={closeQuick} />}
    {model.controllerSetup && <ControllerSetup model={model} onClose={() => model.setControllerSetup(false)} />}
  </>
}
