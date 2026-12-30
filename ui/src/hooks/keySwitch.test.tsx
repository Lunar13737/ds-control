import { act, fireEvent, render, renderHook, screen, waitFor, within } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { App } from '../App'
import { selectionFromAction } from '../bindings'
import type { Config } from '../contracts'
import { t } from '../i18n'
import { chooseProfile, fixture, openTab } from '../test/setup'
import { useDSControl } from './useDSControl'

vi.mock('../components/DualSenseScene', () => ({ DualSenseScene: () => null }))

async function harness(manualValidation = false) {
  const f = fixture({ manualValidation })
  const view = renderHook(() => useDSControl(f.client))
  await act(async () => f.initial())
  const m = () => view.result.current
  const change = () => m().editBinding('base.cross', null, selectionFromAction('none', m().fullDraft!))
  const writes = () => f.messages.filter(message => message.type === 'applyConfig')
  const last = (type: string) => f.messages.map(message => message.type).lastIndexOf(type)
  const applied = () => f.reply(last('applyConfig'), { ...f.envelope, config: writes().at(-1)!.payload.config,
    revision: { ...f.envelope.revision, counter: 2 } })
  return { f, m, change, writes, last, applied, close: () => { view.unmount(); f.client.dispose() } }
}

describe('Leaving a changed key mapping', () => {
  it('waits for validation and the native commit, keeps the first destination and excludes unrelated drafts', async () => {
    const { f, m, change, last, writes, applied, close } = await harness(true)
    const first = vi.fn(), second = vi.fn()
    act(() => m().edit('handBack', { 'com.game': true }))
    act(() => { void change(); m().leaveKeys(first); m().leaveKeys(second) })
    expect(m().question).toBeNull()
    expect(first).not.toHaveBeenCalled()
    await act(async () => f.reply(last('validateConfig'), { valid: true, fields: [] }))
    const ask = m().question!
    expect(ask.message).toBe(t('keys.switch.question'))
    await act(async () => { ask.answer(true); ask.discard!(); m().leaveKeys(second) })
    expect(writes()).toHaveLength(1)
    const outgoing = writes()[0].payload.config as Config
    expect(outgoing.base.cross).toBe('none')
    expect(outgoing.handBack).toBeUndefined()
    expect(first).not.toHaveBeenCalled()
    await act(async () => applied())
    expect(first).toHaveBeenCalledOnce()
    expect(second).not.toHaveBeenCalled()
    expect(m().dirty).toBe(true)
    expect(m().fullDraft?.handBack).toEqual({ 'com.game': true })
    expect(m().envelope?.config.handBack).toBeUndefined()
    act(() => m().leaveKeys(second))
    expect(second).toHaveBeenCalledOnce()
    close()
  })

  it('keeps the draft on native rejection and cancel, then discards only Keys on request', async () => {
    const { f, m, change, last, writes, close } = await harness()
    const go = vi.fn()
    await act(async () => change())
    act(() => m().edit('slashText', 'other work'))
    act(() => m().leaveKeys(go))
    await act(async () => m().question!.answer(true))
    await act(async () => f.reject(last('applyConfig'), 'INVALID_CONFIG'))
    expect(go).not.toHaveBeenCalled()
    expect(m().notice).toContain('INVALID_CONFIG')
    act(() => m().leaveKeys(go))
    await act(async () => m().question!.answer(false))
    expect(m().draft?.base.cross).toBe('none')
    expect(go).not.toHaveBeenCalled()
    act(() => m().leaveKeys(go))
    await act(async () => m().question!.discard!())
    expect(go).toHaveBeenCalledOnce()
    expect(writes()).toHaveLength(1)
    expect(m().draft?.base.cross).toBe('mouse_left')
    expect(m().draft?.slashText).toBe('other work')
    expect(m().dirty).toBe(true)
    close()
  })

  it('refuses to overwrite a newer external revision even if it arrived during the question', async () => {
    const { f, m, change, writes, close } = await harness()
    const go = vi.fn()
    await act(async () => change())
    act(() => m().leaveKeys(go))
    act(() => f.client.receive({ version: 1, type: 'status', payload: {
      ...f.snapshot, config: { ...f.snapshot.config, revision: { ...f.envelope.revision, counter: 2 } },
    } }))
    await act(async () => m().question!.answer(true))
    expect(m().stale).toBe(true)
    expect(m().notice).toBe(t('diagnostics.stale.error'))
    expect(m().draft?.base.cross).toBe('none')
    expect(writes()).toEqual([])
    expect(go).not.toHaveBeenCalled()
    close()
  })
})

async function page() {
  const f = fixture()
  f.envelope.config.base.cross = 'none'
  f.envelope.config.apps = { 'com.editor': { base: { circle: 'copy' } } }
  const view = render(<App client={f.client} />)
  await act(async () => f.initial())
  const press = async (name: string) => act(async () => {
    const dialog = within(screen.getByRole('dialog', { name: t('action.confirm.action') }))
    fireEvent.click(dialog.getByRole('button', { name }))
  })
  const reset = async (name: string) => {
    fireEvent.click(screen.getByRole('button', { name: t('keys.reset.action') }))
    expect(screen.getByText(t('keys.reset.question', { name }))).toBeTruthy()
    await press(t('action.confirm.action'))
  }
  return { f, press, reset, close: () => { view.unmount(); f.client.dispose() } }
}

describe('Keys navigation and scoped reset', () => {
  it('keeps the differences list on Cancel and closes it only when the profile switch commits', async () => {
    const { f, reset, press, close } = await page()
    await reset(t('profile.global.name'))
    fireEvent.click(screen.getByRole('button', { name: t('keys.diff.apps.action', { count: 1 }) }))
    const list = screen.getByRole('dialog', { name: t('keys.diff.global.title') })
    const all = within(list).getByRole('button', { name: t('keys.diff.all.action') })
    fireEvent.click(all)
    await press(t('action.cancel.action'))
    expect(list.isConnected).toBe(true)
    expect(screen.getByRole('tab', { name: t('keys.section.pad.name') }).getAttribute('aria-selected')).toBe('true')
    fireEvent.click(all)
    await press(t('keys.switch.discard.action'))
    expect(list.isConnected).toBe(false)
    const profiles = screen.getByRole('tab', { name: t('keys.section.profile.name') })
    expect(profiles.getAttribute('aria-selected')).toBe('true')
    await waitFor(() => expect(document.activeElement === profiles).toBe(true))
    expect(f.messages.some(message => message.type === 'applyConfig')).toBe(false)
    close()
  })

  it('stages the defaults, supports cancel at a section and a layer, then discards on a page switch', async () => {
    const { f, reset, press, close } = await page()
    await reset(t('profile.global.name'))
    const key = () => document.querySelector('[data-key="base.cross"]')!
    expect(key().hasAttribute('data-empty')).toBe(false)
    openTab(t('keys.section.combos.name'))
    expect(screen.getByText(t('keys.switch.question'))).toBeTruthy()
    await press(t('action.cancel.action'))
    expect(screen.getByRole('tab', { name: t('keys.section.pad.name') }).getAttribute('aria-selected')).toBe('true')
    fireEvent.click(screen.getByRole('radio', { name: t('keys.layer.hold.name') }))
    await press(t('action.cancel.action'))
    expect(key().hasAttribute('data-empty')).toBe(false)
    openTab(t('app.tab.wheel.name'))
    await press(t('keys.switch.discard.action'))
    expect(screen.getByRole('tab', { name: t('app.tab.wheel.name') }).getAttribute('aria-selected')).toBe('true')
    openTab(t('app.tab.keys.name'))
    expect(key().hasAttribute('data-empty')).toBe(true)
    expect(f.messages.some(message => ['applyConfig', 'resetBlocks'].includes(message.type))).toBe(false)
    close()
  })

  it('guards the profile drawer and only resets the selected app after switching', async () => {
    const { f, reset, press, close } = await page()
    await reset(t('profile.global.name'))
    chooseProfile('com.editor')
    await press(t('keys.switch.discard.action'))
    await reset('com.editor')
    expect(f.messages.some(event => event.type === 'applyConfig')).toBe(false)
    openTab(t('keys.section.combos.name'))
    await press(t('keys.switch.save.action'))
    const sent = f.messages.find(event => event.type === 'applyConfig')!
    expect((sent.payload.config as Config).base.cross).toBe('none')
    expect((sent.payload.config as Config).apps?.['com.editor'].base).toBeUndefined()
    await act(async () => f.reply(f.messages.indexOf(sent), { ...f.envelope, config: sent.payload.config,
      revision: { ...f.envelope.revision, counter: 2 } }))
    expect(screen.getByRole('tab', { name: t('keys.section.combos.name') }).getAttribute('aria-selected')).toBe('true')
    close()
  })
})
