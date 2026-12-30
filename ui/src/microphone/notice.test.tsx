import { act, render } from '@testing-library/react'
import { expect, it, vi } from 'vitest'
import { t } from '../i18n'
import { MicrophoneNotice } from './notice'

it('names both microphones, and answers the window whether a click met the button', () => {
  const { container } = render(<MicrophoneNotice />)
  act(() => { window.__dsMicrophone!.show({ used: 'MacBook Pro 麦克风', controller: 'DualSense Microphone' }) })
  expect(container.textContent).toContain(t('microphone.notice.title', { name: 'MacBook Pro 麦克风' }))
  expect(container.textContent).toContain(t('microphone.notice.hint', { name: 'DualSense Microphone' }))
  const at = vi.fn<(x: number, y: number) => Element | null>()
  Object.defineProperty(document, 'elementFromPoint', { configurable: true, value: at })
  at.mockReturnValue(container.querySelector('button')!.firstElementChild)
  expect(window.__dsMicrophone!.press(400, 30)).toBe(true)
  at.mockReturnValue(container.querySelector('b'))
  expect(window.__dsMicrophone!.press(40, 30)).toBe(false)
})
