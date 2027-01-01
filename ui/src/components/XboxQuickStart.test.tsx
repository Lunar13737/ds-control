import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { App } from '../App'
import { t, currentLanguage, setLanguage } from '../i18n'
import { fixture } from '../test/setup'
import { exercises } from '../guide/steps'
import { practiceGroups, quickBindings } from './XboxQuickStart'

const language = currentLanguage(), webkit = window.webkit
afterEach(() => {
  delete window.__dsXboxFirstVisit
  delete window.__dsXboxChapters
  delete window.__dsXbox
  delete window.__dsXboxPaused
  window.webkit = webkit
  setLanguage(language)
})

function wired() {
  window.__dsXbox = true
  const f = fixture()
  f.snapshot.controller = { family: 'xbox', session: 'test', state: 'connected', link: 'usb' }
  f.snapshot.connection.deviceName = 'Xbox'
  const { config } = f.envelope
  config.base = { ...config.base, circle: 'mouse_right', r1: 'cmd_tab', create: 'shift_tab', touchpadHold: 'dictation' }
  config.triggers = { 'chord:l1+r1': 'aida_toggle', 'chord:r1+triangle': 'user:jump' }
  config.macros.dictation = { mode: 'hold', keyCodes: [63] }
  config.macros['user:jump'] = { steps: [{ open: 'com.openai.codex' }] }
  return f
}

describe('Xbox quick start', () => {
  it('opens the twelve lessons from the menu or drawer and returns to the last category', async () => {
    const f = wired()
    window.__dsXboxChapters = true
    const app = render(<App client={f.client} />)
    await act(async () => f.initial())
    const quick = () => within(screen.getByRole('dialog', { name: t('xbox.quick.title') }))
    const choose = (name: string) => fireEvent.click(quick().getByRole('radio', { name: t.of('xbox.quick.train', name + '.name') }))
    const lesson = (name: string) => quick().getByText(t.of('xbox.quick.train', name + '.name'))
    expect(Object.values(practiceGroups).flat().sort()).toEqual([...exercises].sort())
    for (const [name, items] of Object.entries(practiceGroups)) {
      choose(name)
      for (const id of items) expect(lesson(id)).toBeTruthy()
    }
    choose('pad')
    fireEvent.click(lesson('move'))
    fireEvent.click(lesson('right'))
    expect(f.messages.filter(m => m.type === 'openGuide').map(m => m.payload)).toEqual([{ practice: 'move' }])
    const last = () => f.messages.map(m => m.type).lastIndexOf('openGuide')
    await act(async () => f.reject(last(), 'IO_ERROR'))
    expect(quick().getByText(t('xbox.quick.train.retry.error'))).toBeTruthy()
    choose('voice')
    fireEvent.click(lesson('speak'))
    expect(f.messages[last()].payload).toEqual({ practice: 'speak' })
    await act(async () => f.reply(last(), { opened: true }))
    expect(screen.queryByRole('dialog')).toBeNull()
    act(() => { window.dispatchEvent(new Event('ds-xbox-chapters')) })
    expect(lesson('speak')).toBeTruthy()
    fireEvent.click(quick().getByRole('button', { name: t('xbox.quick.practice.action') }))
    expect(f.messages[last()].payload).toEqual({})
    await act(async () => f.reply(last(), { opened: true }))
    app.unmount(); f.client.dispose()
  })

  it.each(['zh-Hans', 'en'])('shows live global shortcuts on first use, with a persistent entry in %s', async language => {
    setLanguage(language)
    window.__dsXboxFirstVisit = true
    const postMessage = vi.fn()
    window.webkit = { messageHandlers: { dsXbox: { postMessage } } }
    const f = wired()
    const app = render(<App client={f.client} />)
    await act(async () => f.initial())
    const quick = () => within(screen.getByRole('dialog', { name: t('xbox.quick.title') }))
    expect(quick().getByText('RB + Y')).toBeTruthy()
    expect(quick().getByText(t('combo.hold.status', { input: 'View' }))).toBeTruthy()
    fireEvent.click(quick().getByRole('radio', { name: t('xbox.quick.section.talk.name') }))
    expect(quick().getByText(/Fn/)).toBeTruthy()
    expect(quick().getByText('LB + RB')).toBeTruthy()
    fireEvent.click(quick().getByRole('button', { name: t('action.close.action') }))
    expect(postMessage.mock.calls).toEqual([['quickStartSeen']])
    expect(screen.queryByRole('dialog')).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: t('xbox.quick.open.action') }))
    fireEvent.click(quick().getByRole('button', { name: t('xbox.quick.desktop.action') }))
    expect(postMessage.mock.calls).toEqual([['quickStartSeen'], ['desktop']])
    app.unmount(); f.client.dispose()
  })

  it('does not advertise an overridden gesture, hidden follow-up action or remapped Return', () => {
    const f = wired()
    const config = f.envelope.config
    config.base.create = 'selectAll'
    config.macros['user:jump'] = { steps: [{ open: 'com.openai.codex' }, { text: 'another action' }] }
    config.returnGuard = 'backspace'
    const keys = quickBindings(f.envelope)
    expect(keys.agent).toBeUndefined()
    expect(keys.send).toBeUndefined()
    expect(keys.voice).not.toContain('View')
    f.client.dispose()
  })

  it('does not present desktop control without access or show the drawer on Sony', async () => {
    const f = wired()
    f.snapshot.permissions.accessibility = 'denied'
    window.__dsXboxFirstVisit = true
    const app = render(<App client={f.client} />)
    await act(async () => f.initial())
    const guide = screen.getByRole('dialog', { name: t('xbox.quick.title') })
    expect(within(guide).queryByText(t('xbox.quick.desktop.action'))).toBeNull()
    expect(within(guide).getByText(t('topbar.permissions.grant.action'))).toBeTruthy()
    act(() => { window.dispatchEvent(new CustomEvent('ds-xbox', { detail: false })) })
    expect(screen.queryByRole('dialog')).toBeNull()
    expect(screen.queryByText(t('xbox.quick.open.action'))).toBeNull()
    app.unmount(); f.client.dispose()
  })
})
