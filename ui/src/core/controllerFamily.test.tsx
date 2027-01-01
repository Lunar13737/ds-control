import { act, fireEvent, render, renderHook, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { App } from '../App'
import { glyphOf } from '../components/KeyOverview'
import { inputDisplayNames } from '../contracts'
import { confirmKeyGlyph } from '../contracts/wheel'
import { useDSControl } from '../hooks/useDSControl'
import { demoForController, guideForController, nothing, steps } from '../guide/steps'
import { collectNotices } from '../notices/notices'
import { fixture } from '../test/setup'
import { currentLanguage, setLanguage, t } from '../i18n'
import { entryPath } from './profileEntries'
import { hasTouchZone, isXboxStop } from './xboxGestures'
import { isXbox } from './controllerFamily'
import { controllerCatalog } from './controllerCatalog'

const native = (flag: 'ds-xbox' | 'ds-xbox-paused', detail: unknown) =>
  act(() => { window.dispatchEvent(new CustomEvent(flag, { detail })) })
const language = currentLanguage()
const originalWebkit = window.webkit
afterEach(() => {
  delete window.__dsXbox; delete window.__dsXboxPaused
  delete window.__dsXboxDiagnostics
  window.webkit = originalWebkit
  setLanguage(language)
})
const device = (session: string) => ({ family: 'xbox' as const, state: 'connected', session, link: 'ble' })

describe('Xbox in the main application', () => {
  it.each(['usb', 'ble'])('recovers from stale boot flags with a connected %s snapshot', async link => {
    const postMessage = vi.fn()
    window.webkit = { messageHandlers: { dsXbox: { postMessage } } }
    window.__dsXboxDiagnostics = true
    window.__dsXbox = false
    const f = fixture()
    f.snapshot.controller = { ...device('one'), link }
    f.snapshot.connection.state = 'connected'
    const app = render(<App client={f.client} />)
    await act(async () => f.initial())
    expect(app.container.querySelector('.ds-app[data-xbox]')).toBeTruthy()
    expect(screen.getByRole('button', { name: t('xbox.quick.open.action') })).toBeTruthy()
    expect(postMessage).toHaveBeenCalledWith('layoutXbox')
    act(() => f.client.receive({ version: 1, type: 'status', payload: {
      ...f.snapshot, controller: undefined, connection: { ...f.snapshot.connection, state: 'notDetected' },
    } }))
    expect(isXbox()).toBe(true)
    act(() => f.client.receive({ version: 1, type: 'status', payload: {
      ...f.snapshot, controller: { ...device('two'), family: 'dualsense' },
    } }))
    expect(app.container.querySelector('.ds-app[data-xbox]')).toBeNull()
    expect(screen.queryByRole('button', { name: t('xbox.quick.open.action') })).toBeNull()
    app.unmount(); f.client.dispose()
  })

  it('shows stick tilt, presses and zoom directions as distinct controls and restores the original icons', () => {
    const { container } = render(<>{glyphOf('l3')}{glyphOf('leftStick')}{glyphOf('r3')}{glyphOf('rightStick')}{glyphOf('rightStickUp')}{glyphOf('rightStickDown')}</>)
    const original = container.innerHTML
    native('ds-xbox', true)
    const paths = Array.from(container.querySelectorAll('svg path'), path => path.getAttribute('d'))
    expect(new Set(paths).size).toBe(6)
    expect(screen.getByRole('img', { name: t('app.config.catalog.rightStickUp.name') })).toBeTruthy()
    native('ds-xbox', false)
    expect(container.innerHTML).toBe(original)
  })

  it('demonstrates the Xbox guarded squeeze and omits the Sony pairing chord', () => {
    const send = steps.find(step => step.id === 'send'), pair = steps.find(step => step.id === 'pair')
    expect(demoForController(pair, true)).toBeUndefined()
    expect(demoForController(pair, false)).toBe(pair!.demo)
    const beats = demoForController(send, true)!
    expect(beats.filter(beat => beat.keys.includes('rightTrigger')).map(beat => beat.rightTrigger ?? 1)).toEqual([.5, 1])
    expect(beats[1].keys).toEqual(['leftShoulder', 'dpadDown'])
    expect(demoForController(send, false)).toBe(send!.demo)
  })

  it('changes family without losing drafts or retaining stale presses, and allows the new sequence to restart', async () => {
    const f = fixture()
    const view = renderHook(() => useDSControl(f.client))
    const status = (session?: string) => act(() => {
      f.client.receive({ version: 1, type: 'status', payload: {
        ...f.snapshot, controller: session ? device(session) : undefined,
        connection: { ...f.snapshot.connection, state: session ? 'connected' : 'notDetected' },
      } })
    })
    const sample = (session: string, sequence: number, buttons: string[]) => act(() => {
      f.client.receive({ version: 1, type: 'liveInput', payload: {
        controller: device(session), sequence, sampledAt: 1, buttons, triggers: { l2: .3, r2: .5 },
        sticks: { left: { x: .4, y: .5 }, right: { x: 0, y: 0 } },
      } })
    })
    await act(async () => f.initial())
    act(() => view.result.current.edit('slashText', 'Keep L1 + Options in this macro'))
    native('ds-xbox', true)
    status('one'); sample('one', 100, ['cross'])
    expect(view.result.current.envelope!.catalog.baseSlots[0].label).toBe('A')
    expect(view.result.current.activeValuesRef.current).toMatchObject({ buttonA: 1, leftTrigger: .3, leftStickUp: .5 })
    status()
    expect(view.result.current.activeValuesRef.current).toEqual({})
    sample('one', 101, ['circle'])
    expect(view.result.current.activeValuesRef.current).toEqual({})
    status('two'); sample('two', 0, ['square'])
    sample('one', 102, ['cross'])
    expect(view.result.current.activeValuesRef.current.buttonX).toBe(1)
    expect(view.result.current.activeValuesRef.current.buttonA).toBeUndefined()
    expect(view.result.current.dirty).toBe(true)
    expect(view.result.current.draft!.slashText).toBe('Keep L1 + Options in this macro')
    native('ds-xbox', false)
    expect(view.result.current.envelope!.catalog.baseSlots[0].label).toBe('Cross')
    view.unmount(); f.client.dispose()
  })

  it('uses the main window controls and waits for native acknowledgement before showing a changed pause state', async () => {
    const postMessage = vi.fn()
    window.webkit = { messageHandlers: { dsXbox: { postMessage } } }
    window.__dsXbox = true
    const f = fixture()
    f.snapshot.controller = device('one')
    const app = render(<App client={f.client} />)
    await act(async () => f.initial())
    const button = (key: 'app.xbox.pause.action' | 'app.xbox.resume.action' | 'xbox.alternate.action') =>
      screen.getByRole('button', { name: t(key) })
    fireEvent.click(button('app.xbox.pause.action'))
    expect(postMessage).toHaveBeenLastCalledWith('pause')
    expect(button('app.xbox.pause.action')).toBeTruthy()
    native('ds-xbox-paused', true)
    fireEvent.click(button('app.xbox.resume.action'))
    native('ds-xbox-paused', false)
    fireEvent.click(screen.getByRole('button', { name: t('controller.setup.title') }))
    fireEvent.click(button('xbox.alternate.action'))
    expect(postMessage.mock.calls).toEqual([['pause'], ['resume'], ['open']])
    native('ds-xbox', 'false')
    expect(isXbox()).toBe(true)
    native('ds-xbox', false)
    expect(screen.queryByRole('button', { name: t('xbox.alternate.action') })).toBeNull()
    app.unmount(); f.client.dispose()
  })

  it.each(['zh-Hans', 'en'])('updates %s button names, loadout keys and native settings while preserving the original catalog', language => {
    setLanguage(language)
    const f = fixture()
    const catalog = f.envelope.catalog
    catalog.parameters[0] = { ...catalog.parameters[0], path: 'slowReduction', label: t('app.config.input.slowReduction.label') }
    const before = structuredClone(catalog)
    native('ds-xbox', true)
    expect(Object.values(confirmKeyGlyph)).toEqual(['A', 'X', 'Y', 'B', 'LB', 'RB'])
    expect(inputDisplayNames.menu).toBe('Menu')
    expect(inputDisplayNames.view).toBe('View')
    expect(inputDisplayNames.home).toBe('Xbox')
    const adapted = controllerCatalog(catalog, true)
    expect(adapted.parameters[0].label).toContain('LT')
    expect(adapted.baseSlots.map(slot => slot.label)).toEqual(['A', 'B'])
    expect(catalog).toEqual(before)
    native('ds-xbox', false)
    expect(controllerCatalog(adapted, false).parameters[0].label).toContain('L2')
    expect(confirmKeyGlyph.cross).toBe('✕')
    f.client.dispose()
  })

  it('keeps Accessibility and recording prompts without asking for the Sony driver or raw HID permission', () => {
    const f = fixture()
    const permissions = { accessibility: 'denied', microphone: 'denied', bluetoothAudio: 'needsRepair', inputMonitoring: 'denied' } as const
    const state = { ...nothing, permissions, driver: 'missing' }
    expect(guideForController(state, false)).toBe(state)
    const guided = guideForController(state, true)
    expect(guided.driver).toBe('notNeeded')
    expect(guided.permissions).toEqual({ accessibility: 'denied', microphone: 'denied' })
    const notices = collectNotices({
      snapshot: { ...f.snapshot, controller: device('one'), permissions },
      error: null, stale: false, fields: [], diagnostics: [], refresh: null, rejectedChange: false,
    })
    expect(notices.map(item => item.action?.permission)).toEqual(['accessibility', 'microphone'])
    f.client.dispose()
  })

  it('supports the shared Share slot and excludes regional touch bindings and the emergency chord', () => {
    native('ds-xbox', true)
    expect(entryPath('tap:touchpad', ['touchpad'], [])).toBe('base.touchpad')
    expect(hasTouchZone('double:touchpad')).toBe(false)
    expect(hasTouchZone('hold:touchpadQ4')).toBe(true)
    expect(isXboxStop('chord:options+create')).toBe(true)
    expect(isXboxStop('seq:create>options')).toBe(true)
    expect(isXboxStop('seq:l1>create')).toBe(false)
    expect(isXboxStop('seq:l2>options,create')).toBe(false)
  })
})
