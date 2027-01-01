import { act, fireEvent, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { currentLanguage, setLanguage, t } from '../i18n'
import { mountApp } from '../test/padRig'
import { fixture } from '../test/setup'

const language = currentLanguage(), webkit = window.webkit
afterEach(() => {
  delete window.__dsXbox
  window.webkit = webkit
  setLanguage(language)
})

describe('Xbox grip test on the Controller toolbar', () => {
  it.each(['zh-Hans', 'en'])('offers a single-click test next to Reset in %s with no extra pad cue', async locale => {
    setLanguage(locale)
    const postMessage = vi.fn()
    window.webkit = { messageHandlers: { dsXbox: { postMessage } } }
    const host = fixture()
    host.snapshot.controller = { family: 'xbox', session: 'wired', state: 'connected', link: 'usb' }
    host.snapshot.connection.deviceName = 'Xbox'
    const pad = await mountApp(host)
    const label = t('xbox.pulse.action')
    const test = screen.getByRole('button', { name: label })
    expect(test.textContent).toBe(label)
    expect(screen.getByRole('button', { name: t('keys.reset.action') }).nextElementSibling).toBe(test)
    fireEvent.click(test)
    expect(postMessage.mock.calls).toEqual([['testGrips']])
    pad.mode()
    await pad.pad('down') // The first direction makes controller focus visible.
    act(() => test.focus())
    expect(await pad.press('confirm')).toEqual({ now: [], later: [] })
    expect(postMessage.mock.calls).toEqual([['testGrips'], ['testGrips']])
    fireEvent.click(screen.getByRole('tab', { name: t('keys.section.combos.name') }))
    expect(screen.queryByRole('button', { name: label })).toBeNull()
    fireEvent.click(screen.getByRole('tab', { name: t('keys.section.pad.name') }))
    expect(screen.getByRole('button', { name: label })).toBeTruthy()
    act(() => { window.dispatchEvent(new CustomEvent('ds-xbox', { detail: false })) })
    expect(screen.queryByRole('button', { name: label })).toBeNull()
    expect(screen.getByRole('button', { name: t('keys.reset.action') })).toBeTruthy()
    host.client.dispose()
  })
})
