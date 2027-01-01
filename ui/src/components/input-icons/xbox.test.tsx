import { act, fireEvent, render } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { comboLabel, comboPath, inputName } from '../../core/combos'
import { InputModeContext } from '../../pad/inputMode'
import { glyphText } from '../../pad/PadLayer'
import { PhysicalConfirmPad } from '../../blocks/confirm'
import { Part } from '../../pick/parts'
import { setLanguage, sourceLanguage, t } from '../../i18n'
import { InputLabel, SlotLabel } from './InputLabel'
import { BoardKey, KeyGlyph, keyWords, padKeys, PadKey, presetIconOf } from './KeyGlyph'
import { inputSymbol, slotSymbol } from './registry'
import { xboxPath } from './xboxGlyph'

function family(xbox: boolean) {
  act(() => { window.dispatchEvent(new CustomEvent('ds-xbox', { detail: xbox })) })
}

afterEach(() => { family(false); setLanguage(sourceLanguage) })

describe('Xbox physical legends', () => {
  it('changes every glyph in place and puts the Sony presets back without changing board keys', () => {
    const { container } = render(<>{padKeys.map(id => <PadKey key={id} id={id} />)}<BoardKey id="enter" /></>)
    const board = container.querySelector('[data-key="enter"]')!.outerHTML
    const sony = container.innerHTML
    expect(sony).toContain('playstation_button_color_cross')
    family(true)
    expect(container.querySelectorAll('[data-xbox] svg path')).toHaveLength(padKeys.length)
    expect(container.innerHTML).not.toContain('playstation')
    expect(container.querySelector('[data-key="enter"]')!.outerHTML).toBe(board)
    expect(presetIconOf('cross')).toBeUndefined()
    family(false)
    expect(container.innerHTML).toBe(sony)
  })

  it.each(['zh-Hans', 'en'])('shows Xbox legends in %s while retaining shared slot identifiers', language => {
    setLanguage(language)
    family(true)
    const slots = ['cross', 'circle', 'square', 'triangle', 'l1', 'r1', 'l2', 'r2', 'l3', 'r3', 'create', 'options', 'touchpad', 'home']
    expect(slots.map(inputName)).toEqual(['A', 'B', 'X', 'Y', 'LB', 'RB', 'LT', 'RT', 'LS', 'RS', 'View', 'Menu', 'Share', 'Xbox'])
    expect(comboLabel('chord:cross+l1+r2')).toBe('A + LB + RT')
    expect(comboLabel('seq:l2Full+r2Full>up')).toMatch(/LT.*RT.*↑/)
    expect(glyphText('confirm', 'pad', true)).toBe('B')
    expect(glyphText('tabs', 'pad', false)).toBe('LB RB')
    expect(glyphText('triggers', 'pad', true)).toBe('LT RT')
    expect(glyphText('lr', 'pad', false)).toBe('← →')
    expect(glyphText('tabs', 'keyboard', false)).toBe('Q E')
    expect(comboPath('seq:l1>cross', ['cross'])).toBe('macro.cross')
    expect(comboPath('hold:touchpad', [])).toBe('base.touchpadHold')
    expect(slots.map(id => slotSymbol(id, '').icon).filter(Boolean)).toEqual([])
    expect(inputSymbol('constructor', 'unknown')).toEqual({ label: 'unknown' })
    expect(xboxPath('__proto__')).toBeUndefined()
  })

  it('follows swapped confirm and back while a physical label stays put', () => {
    const mode = { source: 'pad', swapConfirm: true } as const
    const { container } = render(<InputModeContext.Provider value={mode}>
      <KeyGlyph glyph="confirm" /><KeyGlyph glyph="back" /><InputLabel id="buttonA" />
      <SlotLabel id="options" label="" group="macro" />
    </InputModeContext.Provider>)
    family(true)
    expect(keyWords('{key:confirm} {key:back} {pad:cross}', mode)).toBe('B A A')
    expect([...container.querySelectorAll('[data-xbox]')].map(element => element.getAttribute('aria-label'))).toEqual(['B', 'A', 'A', 'LB', 'Menu'])
    expect(container.textContent).toMatch(/A.*LB.*Menu/)
    expect(container.innerHTML).not.toMatch(/playstation|Options|Cross|L1/)
  })

  it('redraws an unchanged overlay hint for the new controller family', () => {
    const sheet = document.createElement('div')
    const bar = new Part('bar', sheet)
    const content = { margin: 0, title: '', hints: [{ keys: ['cross', 'options'], word: '' }], label: '', labelTitle: '' }
    bar.show(content)
    expect(sheet.innerHTML).toContain('playstation')
    family(true)
    bar.show(content)
    expect(sheet.querySelectorAll('[data-xbox] svg')).toHaveLength(2)
    expect(sheet.innerHTML).not.toContain('playstation')
    family(false)
    bar.show(content)
    expect(sheet.innerHTML).toContain('playstation')
  })

  it('never presents a motion proof on Xbox and keeps cancellation available during a swap', () => {
    const cancel = vi.fn()
    const { container, getByRole } = render(<PhysicalConfirmPad state={{
      active: true, progress: 0.2, remaining: 10, gesture: { magnitude: 0.8, tolerance: 20, band: [0.4, 0.8] },
      sticks: { left: { x: 0, y: 0 }, right: { x: 0, y: 0 } }, triggers: { l2: 0, r2: 0 },
      inRange: { left: false, right: false, l2: false, r2: false },
    }} onCancel={cancel} />)
    expect(getByRole('progressbar')).toBeTruthy()
    family(true)
    expect(container.querySelector('[role=progressbar], [role=meter]')).toBeNull()
    expect(container.textContent).toContain(t('xbox.setup.imu.hint'))
    expect(cancel).not.toHaveBeenCalled()
    fireEvent.click(getByRole('button', { name: t('action.cancel.action') }))
    expect(cancel).toHaveBeenCalledOnce()
  })
})
