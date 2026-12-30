import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { useDSControl } from '../hooks/useDSControl'
import { t } from '../i18n'
import { fixture } from '../test/setup'
import { BridgeProvider } from '../workshop/bridge'
import { EventTable } from './EventTable'
import { MaterialEditor } from './MaterialEditor'
import { eventName } from './model'
import { previewCatalog } from './preview'

async function editor(kind: 'event' | 'material') {
  const host = fixture()
  const Component = kind === 'event' ? EventTable : MaterialEditor
  function Page() {
    const model = useDSControl(host.client)
    return <BridgeProvider client={host.client}><Component model={model} /></BridgeProvider>
  }
  const { container, unmount } = render(<Page />)
  const catalog = previewCatalog()
  await act(async () => {
    host.initial()
    host.reply(host.messages.findIndex(message => message.type === 'hapticCatalog'), catalog)
  })
  if (kind === 'event') for (const header of container.querySelectorAll('.pad-more-head')) fireEvent.click(header)
  const name = kind === 'event' ? t('haptics.events.try.label', { name: eventName(catalog.events[0].name) }) : t('reminders.try.action')
  const play = () => {
    fireEvent.click(screen.getByRole('button', { name }))
    const index = host.messages.length - 1
    expect(host.messages[index].type).toBe('hapticPreview')
    return index
  }
  const reply = async (index: number, played: boolean) => {
    await act(async () => host.reply(index, { seconds: 0.01, left: [.5], right: [.5], played }))
  }
  return { host, play, reply, close: () => { unmount(); host.client.dispose() } }
}

describe.each(['event', 'material'] as const)('%s haptic preview', kind => {
  it('distinguishes a silent render from actual playback and a rejected bridge request', async () => {
    const { host, play, reply, close } = await editor(kind)
    const silent = t('haptics.studio.silent.error')
    await reply(play(), false)
    expect(screen.getByText(silent)).toBeTruthy()
    await reply(play(), true)
    expect(screen.queryByText(silent)).toBeNull()
    const rejected = play()
    await act(async () => host.reject(rejected, 'PREVIEW_FAILED'))
    expect(screen.getByText('PREVIEW_FAILED')).toBeTruthy()
    await reply(play(), true)
    expect(screen.queryByText('PREVIEW_FAILED')).toBeNull()
    expect(host.messages.some(message => message.type === 'applyConfig')).toBe(false)
    close()
  })

  it('does not let a delayed old success hide a newer failed preview', async () => {
    const { play, reply, close } = await editor(kind)
    const first = play(), second = play()
    await reply(second, false)
    await reply(first, true)
    expect(screen.getByText(t('haptics.studio.silent.error'))).toBeTruthy()
    close()
  })
})
