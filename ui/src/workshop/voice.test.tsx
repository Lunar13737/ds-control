// REC-LEVEL: 语音剪辑 shows the live strip while it records, and (F1) a recording that stopped on its own keeps what was
// recorded and says why in one line.
import { afterEach, describe, expect, it, vi } from 'vitest'
import { act, fireEvent, render, screen, within } from '@testing-library/react'
import { VoiceEditor } from './tools/voice'
import { workshopFixture } from './testing'
import type { DSControlModel } from '../hooks/useDSControl'
import { t } from '../i18n'

afterEach(() => { vi.useRealTimers(); delete window.__dsXbox })

function setup() {
  const fixture = workshopFixture()
  const model = { envelope: fixture.envelope, snapshot: fixture.snapshot, confirmDiscard: async () => true } as unknown as DSControlModel
  const emit = vi.fn()
  render(<VoiceEditor model={model} client={fixture.client} intent={null} emit={emit} done={async () => undefined} changed={() => undefined} />)
  return { fixture, emit }
}
const settle = async (ms = 0) => { await act(async () => { await vi.advanceTimersByTimeAsync(ms) }) }

describe('VoiceEditor recording (REC-LEVEL)', () => {
  it('uses computer audio on Xbox and keeps an explicitly selected output when changing controllers', async () => {
    vi.useFakeTimers()
    window.__dsXbox = true
    const { fixture } = setup()
    await settle()
    const list = () => fireEvent.click(screen.getByRole('combobox', { name: t('voice.output.label') }))
    list()
    expect(screen.queryByRole('option', { name: t('voice.output.controller.name') })).toBeNull()
    fireEvent.click(screen.getByRole('option', { name: t('voice.output.computer.name') }))
    fireEvent.click(screen.getByRole('button', { name: t('voice.import.action') }))
    await settle()
    fireEvent.click(screen.getByRole('button', { name: t('track.playAll.action') }))
    await settle()
    expect(fixture.messages.find(message => message.type === 'workshopPlay')!.payload.output).toBe('computer')
    list()
    fireEvent.click(screen.getByRole('option', { name: 'Headphones' }))
    act(() => { window.dispatchEvent(new CustomEvent('ds-xbox', { detail: false })) })
    expect(screen.getByRole('combobox', { name: t('voice.output.label') }).textContent).toContain('Headphones')
    list()
    expect(screen.getByRole('option', { name: t('voice.output.controller.name') })).toBeTruthy()
  })

  it('polls the level while recording and draws the live strip', async () => {
    vi.useFakeTimers()
    const { fixture } = setup()
    await settle()
    fireEvent.click(screen.getByRole('button', { name: t('voice.record.action') }))
    await settle()
    await settle(250)
    expect(fixture.messages.some(message => message.type === 'workshopRecord' && message.payload.action === 'level')).toBe(true)
    expect(screen.getByRole('img', { name: t('sound.recording.status', { time: '00:00' }) })).toBeTruthy()
  })

  it('F1: stopped on its own — fetches what was recorded, says why, and the App alone plays the cue', async () => {
    vi.useFakeTimers()
    const { fixture, emit } = setup()
    await settle()
    fireEvent.click(screen.getByRole('button', { name: t('voice.record.action') }))
    await settle()
    fixture.state.level.stopped = 'deviceLost'
    await settle(250)
    expect(fixture.messages.filter(message => message.type === 'workshopRecord').map(message => message.payload.action)).toContain('stop')
    expect(screen.getByText(t('sound.stop.line.error', { what: t('sound.stop.recording.name'), why: t('sound.stop.deviceLost.hint') }))).toBeTruthy()
    expect(screen.getByRole('button', { name: t('voice.record.action') })).toBeTruthy()
    expect(emit).not.toHaveBeenCalledWith('record-stop')
  })

  it('has one sound card: running while it records, kept above the track after, played from there', async () => {
    vi.useFakeTimers()
    const { fixture } = setup()
    await settle()
    fixture.state.level.peaks = []; fixture.state.level.seconds = 0
    fireEvent.click(screen.getByRole('button', { name: t('voice.record.action') }))
    await settle(250)
    // Before the first sound the card says what it waits for; the track is out of the way, so nothing can scroll the card off.
    expect(screen.getByText(t('sound.opening.status'))).toBeTruthy()
    expect(document.querySelector('.workshop-audio-track')!.closest('[hidden]')).not.toBeNull()
    fixture.state.level.peaks = [64, 127]; fixture.state.level.seconds = 0.5
    await settle(250)
    expect(screen.queryByText(t('sound.opening.status'))).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: t('voice.record.stop.action') }))
    await settle()
    expect(document.querySelector('.workshop-audio-track')!.closest('[hidden]')).toBeNull()
    const card = document.querySelector<HTMLElement>('.workshop-voice-sound')!
    expect(card.dataset.live).toBe('kept'); expect(card.textContent).toBe('00:02 / 00:02')
    fireEvent.click(within(card).getByRole('button', { name: t('player.play.action') }))
    await settle()
    expect(fixture.messages.filter(message => message.type === 'workshopPlay').map(message => message.payload.from)).toEqual([undefined])   // from the end: over again
    expect(within(card).getByRole('button', { name: t('player.pause.action') })).toBeTruthy()
  })

  it('lists the outputs the computer has now, plays on the chosen one, and leaves one that is unplugged', async () => {
    vi.useFakeTimers()
    const { fixture } = setup()
    await settle()
    const choose = (name: string) => { fireEvent.click(screen.getByRole('combobox', { name: t('voice.output.label') })); fireEvent.click(screen.getByRole('option', { name })) }
    fireEvent.click(screen.getByRole('combobox', { name: t('voice.output.label') }))
    expect(screen.getAllByRole('option').map(option => option.textContent)).toEqual([t('voice.output.controller.name'), t('voice.output.computer.name'), 'Speakers (Realtek)', 'Headphones'])
    fireEvent.click(screen.getByRole('option', { name: 'Headphones' }))
    fireEvent.click(screen.getByRole('button', { name: t('voice.import.action') }))
    await settle()
    fireEvent.click(screen.getByRole('button', { name: t('track.playAll.action') }))
    await settle()
    expect(fixture.messages.find(message => message.type === 'workshopPlay')!.payload.output).toBe('device:hp')
    fixture.state.outputs = [{ id: 'spk', name: 'Speakers (Realtek)' }]
    await settle(3100)
    expect(screen.getByRole('combobox', { name: t('voice.output.label') }).textContent).toContain(t('voice.output.computer.name'))
    expect(screen.getByText(t('voice.output.gone.status'))).toBeTruthy()
    choose('Speakers (Realtek)')
  })
})
