import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { t } from '../i18n'
import { PadProvider } from '../pad/PadLayer'
import { settle } from '../test/setup'
import { workshopFixture } from '../workshop/testing'
import { ConfirmDialog } from './ConfirmDialog'
import { MacroShortcuts } from './MacroShortcuts'

// Real model, guard, bridge and editor. Only the native store is a fixture.
async function editor() {
  const f = workshopFixture()
  f.envelope.config.macros = {
    'user:Alpha': { steps: [{ text: 'First' }] },
    'user:Beta': { steps: [{ text: 'Second' }] },
  }
  function Harness() {
    const model = useDSControl(f.client)
    return <PadProvider client={f.client}>
      <ConfirmDialog question={model.question} />
      <MacroShortcuts model={model} />
    </PadProvider>
  }
  const page = render(<Harness />)
  await settle()
  expect(screen.getByDisplayValue('First')).toBeTruthy()
  return { ...f, close: () => { page.unmount(); f.client.dispose() } }
}

const button = (name: string) => screen.getByRole('button', { name })
const press = async (name: string) => { await act(async () => { fireEvent.click(button(name)) }) }
const change = (field: HTMLElement, value: string) => fireEvent.change(field, { target: { value } })
const editFirst = () => change(screen.getByDisplayValue('First'), 'Edited')
const answer = async (action: 'keys.switch.save.action' | 'keys.switch.discard.action' | 'action.cancel.action') => {
  const dialog = within(screen.getByRole('dialog'))
  expect(dialog.getByText(t('keys.switch.macro.question'))).toBeTruthy()
  await act(async () => { fireEvent.click(dialog.getByRole('button', { name: t(action) })) })
}

describe('Private macro drafts', () => {
  it('keeps the editor on cancel and discards only on an explicit choice', async () => {
    const f = await editor()
    editFirst()
    await press('Beta')
    await answer('action.cancel.action')
    expect(screen.getByDisplayValue('Edited')).toBeTruthy()
    await press('Beta')
    await answer('keys.switch.discard.action')
    expect(screen.getByDisplayValue('Second')).toBeTruthy()
    await press('Alpha')
    expect(screen.getByDisplayValue('First')).toBeTruthy()
    expect(f.messages.some(event => event.type === 'applyConfig')).toBe(false)
    f.close()
  })

  it('stays on failure, retries the edited steps and opens the requested row only after saving', async () => {
    const f = await editor()
    editFirst()
    f.failures.add('applyConfig')
    await press('Beta')
    await answer('keys.switch.save.action')
    expect(screen.getByDisplayValue('Edited')).toBeTruthy()
    expect(f.envelope.config.macros['user:Alpha']).toEqual({ steps: [{ text: 'First' }] })
    f.failures.clear()
    await press('Beta')
    await answer('keys.switch.save.action')
    expect(screen.getByDisplayValue('Second')).toBeTruthy()
    expect(f.envelope.config.macros['user:Alpha']).toEqual({ steps: [{ text: 'Edited' }] })
    f.close()
  })

  it('waits for native validation and ignores another row request until the first switch is settled', async () => {
    const f = await editor()
    editFirst()
    f.held.add('validateConfig')
    await press('Beta')
    await answer('keys.switch.save.action')
    expect(screen.getByDisplayValue('Edited')).toBeTruthy()
    await press(t('macro.add.action'))
    expect(screen.queryByRole('dialog')).toBeNull()
    expect(screen.queryByRole('textbox', { name: t('macro.new.name.label') })).toBeNull()
    const validation = f.messages.filter(event => event.type === 'validateConfig')
    expect(validation).toHaveLength(1)
    await act(async () => { f.reply(validation[0], { valid: true, fields: [] }) })
    expect(f.messages.filter(event => event.type === 'applyConfig')).toHaveLength(1)
    expect(screen.getByDisplayValue('Second')).toBeTruthy()
    f.close()
  })

  it('still requires delete confirmation after saving and trashes the last saved steps', async () => {
    const f = await editor()
    editFirst()
    await press(t('macro.delete.label', { name: 'Alpha' }))
    await answer('keys.switch.save.action')
    const dialog = within(screen.getByRole('dialog'))
    expect(dialog.getByText(t('model.macro.delete.question', { name: 'Alpha' }))).toBeTruthy()
    await act(async () => { fireEvent.click(dialog.getByRole('button', { name: t('action.confirm.action') })) })
    expect(f.envelope.config.macros['user:Alpha']).toBeUndefined()
    expect(f.envelope.config.trash?.['macros.user:Alpha']?.macro).toEqual({ steps: [{ text: 'Edited' }] })
    f.close()
  })

  it('keeps a new macro through incomplete and rejected saves and protects it from the trash switch', async () => {
    const f = await editor()
    const trash = t('trash.open.action', { count: 0 })
    await press(t('macro.add.action'))
    change(screen.getByRole('textbox', { name: t('macro.new.name.label') }), 'Gamma')
    await press(trash)
    await answer('keys.switch.save.action')
    expect(screen.getByText(t('keys.switch.macro.invalid.error'))).toBeTruthy()
    expect(f.messages.some(event => event.type === 'applyConfig')).toBe(false)
    await press(t('macro.step.add.label', { name: t('macro.new.title'), kind: t('macro.step.text.name') }))
    change(screen.getByPlaceholderText(t('macro.step.text.hint')), 'Third')
    f.failures.add('applyConfig')
    await press(trash)
    await answer('keys.switch.save.action')
    expect(screen.getByDisplayValue('Gamma')).toBeTruthy()
    expect(screen.getByDisplayValue('Third')).toBeTruthy()
    f.failures.clear()
    await press(trash)
    await answer('keys.switch.save.action')
    expect(f.envelope.config.macros['user:Gamma']).toEqual({ steps: [{ text: 'Third' }] })
    expect(button(trash).getAttribute('aria-pressed')).toBe('true')
    f.close()
  })

  it('pins the selected macro when sorting and asks only if filtering would remove the edit', async () => {
    const f = await editor()
    editFirst()
    await press('Alpha')
    await press(t('macro.title') + t('list.descending.label'))
    const search = screen.getByPlaceholderText(t('macro.search.hint'))
    change(search, 'Alpha')
    expect(screen.queryByRole('dialog')).toBeNull()
    expect(screen.getByDisplayValue('Edited')).toBeTruthy()
    change(search, 'Beta')
    await settle()
    await answer('action.cancel.action')
    expect(screen.getByDisplayValue('Edited')).toBeTruthy()
    expect(screen.getByDisplayValue('Alpha')).toBeTruthy()
    change(screen.getByDisplayValue('Edited'), 'First')
    change(search, 'Beta')
    await settle()
    expect(screen.getByDisplayValue('Second')).toBeTruthy()
    expect(screen.queryByRole('dialog')).toBeNull()
    f.close()
  })
})
