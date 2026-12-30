import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { Config, Snapshot } from '../contracts'
import type { ControllerPreference } from '../core/controllerFamily'
import { useDSControl, type DSControlModel } from '../hooks/useDSControl'
import { currentLanguage, setLanguage, t } from '../i18n'
import { fixture } from '../test/setup'
import { TopBar } from './TopBar'

const language = currentLanguage(), webkit = window.webkit
afterEach(() => {
  delete window.__dsControllerPreference
  delete window.__dsXbox
  delete window.__dsXboxPaused
  delete window.__dsXboxPlan
  window.webkit = webkit
  setLanguage(language)
})

function publish(mode: ControllerPreference, xbox: boolean) {
  act(() => {
    const previous = window.__dsControllerPreference, family = window.__dsXbox
    window.__dsControllerPreference = mode
    window.__dsXbox = xbox
    if (previous !== mode) window.dispatchEvent(new Event('ds-controller-preference'))
    if (family !== xbox) window.dispatchEvent(new CustomEvent('ds-xbox', { detail: xbox }))
  })
}

function controller(family: 'dualsense' | 'xbox', session = 'connection') {
  return { family, session, link: 'usb', state: 'connected' }
}

async function mount(options: { config?: Config; counter?: number; sony?: boolean; offline?: boolean } = {}) {
  const postMessage = vi.fn()
  window.webkit = { messageHandlers: { dsXbox: { postMessage } } }
  window.__dsControllerPreference = 'auto'
  window.__dsXbox = !options.sony
  const f = fixture()
  const { config, catalog, revision } = f.envelope
  revision.counter = options.counter ?? 1
  f.snapshot.config.revision = revision
  f.snapshot.controller = options.offline ? undefined : controller(options.sony ? 'dualsense' : 'xbox')
  f.snapshot.connection.deviceName = options.sony ? 'DualSense' : 'Xbox'
  if (options.offline) f.snapshot.connection.state = 'notDetected'
  f.snapshot.desktopEnabled = false
  config.base.r3 = 'none'; config.macro.l3 = 'none'
  config.base.triangle = 'backspace'
  config.triggers = { 'chord:r1+triangle': 'user:jump', 'hold:l3+r3': 'keyboard_toggle' }
  config.macros['user:jump'] = { steps: [{ open: 'com.example.assistant' }] }
  f.envelope.defaults = structuredClone(config)
  catalog.baseSlots.push({ id: 'r3', label: 'R3', allowedActions: ['none', 'cmd_grave', 'escape'] })
  catalog.macroSlots.push({ id: 'l3', label: 'L3', allowedActions: ['none', 'keyboard_toggle'] })
  for (const id of ['cmd_grave', 'keyboard_toggle', 'paste', 'undo', 'redo', 'selectAll', 'cmd_tab', 'escape']) {
    catalog.actions.push({ id, label: id })
  }
  if (options.config) f.envelope.config = structuredClone(options.config)
  let model: DSControlModel
  function Page() {
    model = useDSControl(f.client)
    return <TopBar model={model} />
  }
  const view = render(<Page />)
  await act(async () => f.initial())
  fireEvent.click(screen.getByRole('button', { name: t('controller.setup.title') }))
  const drawer = () => within(screen.getByRole('dialog', { name: t('controller.setup.title') }))
  const radio = (name: string) => drawer().getByRole('radio', { name })
  const button = (name: string) => drawer().getByRole('button', { name })
  const status = (patch: Partial<Snapshot>) => act(() => {
    f.client.receive({ version: 1, type: 'status', payload: { ...f.snapshot, ...patch } })
  })
  const writes = () => f.messages.filter(message => message.type === 'applyConfig')
  const last = () => f.messages.map(message => message.type).lastIndexOf('applyConfig')
  const outgoing = () => writes().at(-1)!.payload.config as Config
  const accept = async () => {
    await act(async () => f.reply(last(), {
      ...f.envelope, config: structuredClone(outgoing()), revision: { ...revision, counter: revision.counter + 1 },
    }))
  }
  const close = () => { view.unmount(); f.client.dispose() }
  return { f, model: () => model, postMessage, drawer, radio, button, status, writes, last, outgoing, accept, close }
}

describe('TopBar controller selection', () => {
  it.each(['zh-Hans', 'en'])('requires host acknowledgement and leaves desktop control untouched in %s', async locale => {
    setLanguage(locale)
    const page = await mount({ sony: true, offline: true })
    const { radio, drawer, postMessage, status, f } = page
    const auto = t('controller.mode.auto.name'), xb = t('xbox.name.xbox'), sony = t('xbox.name.dualsense')
    expect(radio(auto).getAttribute('aria-checked')).toBe('true')
    fireEvent.click(radio(xb))
    expect(postMessage.mock.calls).toEqual([['family:xbox']])
    expect(radio(auto).getAttribute('aria-checked')).toBe('true')
    publish('xbox', true)
    expect(radio(xb).getAttribute('aria-checked')).toBe('true')
    expect(drawer().getByText(t('controller.mode.wait.status'))).toBeTruthy()
    expect(radio(t('controller.plan.basic.name'))).toBeTruthy()
    fireEvent.click(radio(sony))
    publish('dualsense', false)
    expect(radio(sony).getAttribute('aria-checked')).toBe('true')
    expect(drawer().queryByText(t('controller.plan.basic.name'))).toBeNull()
    fireEvent.click(radio(auto))
    publish('auto', false)
    status({ connection: { ...f.snapshot.connection, state: 'connected' }, controller: controller('xbox', 'new') })
    expect(radio(t('controller.plan.basic.name'))).toBeTruthy()
    expect(radio(auto).getAttribute('aria-checked')).toBe('true')
    expect(postMessage.mock.calls).toEqual([['family:xbox'], ['family:dualsense'], ['family:auto']])
    expect(f.messages.some(message => ['applyConfig', 'enableDesktop'].includes(message.type))).toBe(false)
    page.close()
  })

  it('does not mistake a late connected Sony snapshot for the selected offline Xbox', async () => {
    const page = await mount({ sony: true, offline: true })
    publish('xbox', true)
    page.status({ connection: { ...page.f.snapshot.connection, state: 'connected' }, controller: controller('dualsense', 'retired') })
    expect(page.radio(t('xbox.name.xbox')).getAttribute('aria-checked')).toBe('true')
    expect(page.radio(t('controller.plan.basic.name'))).toBeTruthy()
    expect(page.drawer().getByText(t('controller.mode.wait.status'))).toBeTruthy()
    expect(page.button(t('xbox.alternate.action')).matches(':disabled,[aria-disabled="true"]')).toBe(true)
    expect(page.postMessage).not.toHaveBeenCalled()
    page.status({ connection: { ...page.f.snapshot.connection, state: 'connected', deviceName: 'Xbox' }, controller: controller('xbox', 'fresh') })
    expect(page.drawer().getByText(t('controller.mode.manual.status'))).toBeTruthy()
    page.close()
  })

  it('keeps a forced Sony layout when an old Xbox status arrives and accepts the new Sony connection', async () => {
    const page = await mount({ offline: true })
    publish('dualsense', false)
    page.status({ connection: { ...page.f.snapshot.connection, state: 'connected' }, controller: controller('xbox', 'old') })
    expect(page.radio(t('xbox.name.dualsense')).getAttribute('aria-checked')).toBe('true')
    expect(page.drawer().queryByText(t('controller.plan.plus.name'))).toBeNull()
    expect(page.drawer().getByText(t('controller.mode.wait.status'))).toBeTruthy()
    page.status({ connection: { ...page.f.snapshot.connection, state: 'connected', deviceName: 'DualSense' }, controller: controller('dualsense', 'new') })
    expect(page.drawer().getByText(t('controller.mode.manual.status'))).toBeTruthy()
    // Main-window Sony frames use the original untagged HID contract.
    page.status({ connection: { ...page.f.snapshot.connection, state: 'connected', deviceName: 'DualSense' }, controller: undefined })
    expect(page.drawer().getByText(t('controller.mode.manual.status'))).toBeTruthy()
    expect(page.postMessage).not.toHaveBeenCalled()
    page.close()
  })

  it('rejects stale live input from the retired family even after its late connected status', async () => {
    const page = await mount({ sony: true, offline: true })
    publish('xbox', true)
    const sample = (source: ReturnType<typeof controller>, sequence: number) => act(() => {
      page.f.client.receive({ version: 1, type: 'liveInput', payload: {
        controller: source, sequence, sampledAt: 1, buttons: ['cross'], triggers: { l2: 0, r2: 0 },
        sticks: { left: { x: .45, y: 0 }, right: { x: 0, y: 0 } },
      } })
    })
    const old = controller('dualsense', 'old'), fresh = controller('xbox', 'fresh')
    page.status({ connection: { ...page.f.snapshot.connection, state: 'connected' }, controller: old })
    sample(old, 127)
    expect(page.model().activeValuesRef.current).toEqual({})
    page.status({ connection: { ...page.f.snapshot.connection, state: 'connected', deviceName: 'Xbox' }, controller: fresh })
    sample(fresh, 0)
    expect(page.model().activeValuesRef.current).toMatchObject({ buttonA: 1, leftStickRight: .45 })
    page.close()
  })

  it('does not take over a hand-back or bypass a hard pause', async () => {
    const page = await mount()
    const sony = () => page.radio(t('xbox.name.dualsense'))
    page.status({ connection: { ...page.f.snapshot.connection, state: 'handedBack' } })
    expect(page.drawer().getByText(t('controller.mode.locked.status'))).toBeTruthy()
    fireEvent.click(sony())
    page.status({})
    act(() => { window.dispatchEvent(new CustomEvent('ds-xbox-paused', { detail: true })) })
    expect(page.drawer().getByText(t('controller.mode.blocked.status'))).toBeTruthy()
    fireEvent.click(sony())
    expect(page.postMessage).not.toHaveBeenCalled()
    expect(page.writes()).toHaveLength(0)
    page.close()
  })
})

describe('ControllerSetup plan writes through useDSControl', () => {
  it('previews, commits exactly once, and reverts only untouched additions using the receipt after remount', async () => {
    const page = await mount()
    const { f, drawer, button, radio, postMessage, writes, outgoing } = page
    const before = structuredClone(f.envelope.config)
    fireEvent.click(radio(t('controller.plan.plus.name')))
    expect(drawer().getByText(t('controller.plan.preview.label'))).toBeTruthy()
    expect(drawer().getByText(t('controller.plan.active.status', { name: t('controller.plan.basic.name') }))).toBeTruthy()
    expect(writes()).toHaveLength(0)
    expect(postMessage).not.toHaveBeenCalled()
    expect(page.model().dirty).toBe(false)
    const apply = button(t('controller.plan.apply.action'))
    fireEvent.click(apply)
    fireEvent.click(apply)
    expect(writes()).toHaveLength(1)
    expect(writes()[0].payload.expectedRevision).toEqual(f.envelope.revision)
    expect(outgoing().base).toEqual({ ...before.base, r3: 'cmd_grave' })
    expect(outgoing().macro).toEqual({ ...before.macro, l3: 'keyboard_toggle' })
    expect(outgoing().triggers).toEqual(before.triggers)
    expect(Object.keys(outgoing().wheel!)).toHaveLength(6)
    expect(window.__dsXboxPlan).toBeUndefined()
    expect(postMessage).not.toHaveBeenCalled()
    await page.accept()
    expect(writes()).toHaveLength(1)
    expect(page.model().envelope!.revision.counter).toBe(2)
    expect(page.model().dirty).toBe(false)
    expect(drawer().getByText(t('controller.plan.active.status', { name: t('controller.plan.plus.name') }))).toBeTruthy()
    expect(window.__dsXboxPlan).toHaveLength(8)
    expect(postMessage).toHaveBeenCalledTimes(1)
    expect(postMessage).toHaveBeenCalledWith('plan:' + JSON.stringify(window.__dsXboxPlan))
    // Simulate a new document and changes made after enabling the plan.
    const restoredReceipt = JSON.parse(postMessage.mock.calls[0][0].slice('plan:'.length))
    const modified = structuredClone(outgoing())
    modified.base.r3 = 'escape'
    modified.wheel!.up!.name = 'Renamed'
    modified.wheel!.down!.symbol = 'star'
    modified.apps = { 'com.example.editor': { base: { triangle: 'copy' } } }
    page.close()
    window.__dsXboxPlan = restoredReceipt
    const next = await mount({ counter: 9, config: modified })
    expect(next.radio(t('controller.plan.plus.name')).getAttribute('aria-checked')).toBe('true')
    fireEvent.click(next.radio(t('controller.plan.basic.name')))
    expect(next.drawer().getByText(t('controller.plan.remove.label'))).toBeTruthy()
    expect(next.writes()).toHaveLength(0)
    fireEvent.click(next.button(t('controller.plan.restore.action')))
    expect(next.writes()).toHaveLength(1)
    expect(next.writes()[0].payload.expectedRevision).toEqual(next.f.envelope.revision)
    expect(next.outgoing()).toEqual({
      ...modified, macro: before.macro, wheel: { up: modified.wheel!.up, down: modified.wheel!.down },
    })
    expect(window.__dsXboxPlan).toEqual(restoredReceipt)
    expect(next.postMessage).not.toHaveBeenCalled()
    await next.accept()
    expect(next.postMessage.mock.calls).toEqual([['plan:[]']])
    expect(window.__dsXboxPlan).toEqual([])
    expect(next.radio(t('controller.plan.basic.name')).getAttribute('aria-checked')).toBe('true')
    next.close()
  })

  it('keeps Basic and the preview after a rejected write and allows an explicit retry', async () => {
    const page = await mount()
    const { f, radio, button, drawer, writes, postMessage } = page
    fireEvent.click(radio(t('controller.plan.plus.name')))
    fireEvent.click(button(t('controller.plan.apply.action')))
    await act(async () => f.reject(page.last(), 'INVALID_CONFIG'))
    expect(drawer().getByText('INVALID_CONFIG')).toBeTruthy()
    expect(drawer().getByText(t('controller.plan.active.status', { name: t('controller.plan.basic.name') }))).toBeTruthy()
    expect(page.model().envelope!.revision.counter).toBe(1)
    expect(window.__dsXboxPlan).toBeUndefined()
    expect(postMessage).not.toHaveBeenCalled()
    fireEvent.click(button(t('controller.plan.apply.action')))
    expect(writes()).toHaveLength(2)
    expect(writes()[1].payload.expectedRevision).toEqual(f.envelope.revision)
    await page.accept()
    expect(postMessage).toHaveBeenCalledTimes(1)
    expect(drawer().queryByText('INVALID_CONFIG')).toBeNull()
    page.close()
  })

  it('keeps the persisted receipt on rejected restoration so the user can retry', async () => {
    const page = await mount()
    fireEvent.click(page.radio(t('controller.plan.plus.name')))
    fireEvent.click(page.button(t('controller.plan.apply.action')))
    await page.accept()
    const receipt = structuredClone(window.__dsXboxPlan)
    fireEvent.click(page.radio(t('controller.plan.basic.name')))
    fireEvent.click(page.button(t('controller.plan.restore.action')))
    expect(page.writes()[1].payload.expectedRevision).toEqual({ ...page.f.envelope.revision, counter: 2 })
    await act(async () => page.f.reject(page.last(), 'SAVE_DENIED'))
    expect(page.drawer().getByText('SAVE_DENIED')).toBeTruthy()
    expect(page.drawer().getByText(t('controller.plan.active.status', { name: t('controller.plan.plus.name') }))).toBeTruthy()
    expect(page.model().envelope!.config.base.r3).toBe('cmd_grave')
    expect(page.postMessage).toHaveBeenCalledTimes(1)
    expect(window.__dsXboxPlan).toEqual(receipt)
    page.close()
  })

  it('makes no writes when the user only previews and dismisses the drawer', async () => {
    const page = await mount()
    fireEvent.click(page.radio(t('controller.plan.plus.name')))
    fireEvent.click(page.button(t('action.close.action')))
    expect(screen.queryByRole('dialog')).toBeNull()
    expect(page.writes()).toHaveLength(0)
    expect(page.postMessage).not.toHaveBeenCalled()
    expect(page.model().dirty).toBe(false)
    expect(window.__dsXboxPlan).toBeUndefined()
    page.close()
  })

  it('never applies a plan over unsaved edits or a newer native revision', async () => {
    const page = await mount()
    fireEvent.click(page.radio(t('controller.plan.plus.name')))
    act(() => page.model().edit('slashText', 'keep this draft'))
    expect(page.drawer().getByText(t('controller.plan.dirty.status'))).toBeTruthy()
    fireEvent.click(page.button(t('controller.plan.apply.action')))
    expect(page.writes()).toHaveLength(0)
    const { config } = page.f.snapshot
    page.status({ config: { ...config, revision: { ...config.revision, counter: 2 } } })
    expect(page.drawer().getByText(t('xbox.quick.stale.status'))).toBeTruthy()
    expect(page.drawer().queryByRole('button', { name: t('controller.plan.apply.action') })).toBeNull()
    expect(page.model().fullDraft?.slashText).toBe('keep this draft')
    expect(page.postMessage).not.toHaveBeenCalled()
    page.close()
  })

  it('retains an unrelated edit made after submission and records only the accepted plan', async () => {
    const page = await mount()
    fireEvent.click(page.radio(t('controller.plan.plus.name')))
    fireEvent.click(page.button(t('controller.plan.apply.action')))
    act(() => page.model().edit('slashText', 'new draft'))
    await page.accept()
    expect(page.writes()).toHaveLength(1)
    expect(page.outgoing().slashText).toBe(page.f.envelope.config.slashText)
    expect(page.model().fullDraft?.slashText).toBe('new draft')
    expect(page.model().fullDraft?.base.r3).toBe('cmd_grave')
    expect(page.model().dirty).toBe(true)
    expect(page.model().envelope!.revision.counter).toBe(2)
    expect(window.__dsXboxPlan).toHaveLength(8)
    expect(page.postMessage).toHaveBeenCalledTimes(1)
    page.close()
  })
})
