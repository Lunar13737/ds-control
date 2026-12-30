import { act, fireEvent, render, screen } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { SetupPanel } from './SetupPanel'
import { initial, snapshot, type XboxState } from './session'
import { t } from '../i18n'

const sample: XboxState = {
  ...initial, language: 'en', enableNonce:'current', step: 4, tested: true, accessibility: true, layer: 'lb',
  controller: {family:'xbox', state:'connected', session:'local', link:'bluetooth'},
  liveInput: {...initial.liveInput, buttons:['a','lb'], lx:0.8, lt:0.5},
}
function frame(data:Partial<XboxState>) {
  act(() => window.xboxUpdate!(data))
}

describe('T12 · Xbox family and permission UI', () => {
  it('shows the live layer and clears pressed glyphs and privileges on family or state change', () => {
    const {container} = render(<SetupPanel/>)
    frame(sample)
    expect(container.querySelector('.b-xbox-scene[data-layer="lb"] [data-channel="a"][data-down="true"]')).toBeTruthy()
    expect(screen.getByRole('button',{name:'Enable'}).hasAttribute('disabled')).toBe(false)
    for (const family of ['edge','dualsense'] as const) {
      frame({...sample, controller:{...sample.controller, family, session:family}})
      expect(container.querySelector('.b-xbox-scene')).toBeNull()
      expect(screen.getByRole('heading', {name:t.of('xbox.name', family)})).toBeTruthy()
      expect(screen.queryByRole('button',{name:'Enable'})).toBeNull()
    }
    frame({...sample,controller:{...sample.controller,state:'disconnected'}})
    expect(container.querySelector('[data-down="true"]')).toBeNull()
    expect(screen.getByRole('button',{name:'Enable'}).hasAttribute('disabled')).toBe(true)
  })
  it('rejects an absent descriptor or invalid analog data without carrying a held button across sessions', () => {
    expect(snapshot({...sample,controller:undefined})).toEqual({...initial,language:'en'})
    expect(snapshot({...sample,liveInput:{...sample.liveInput,lx:NaN}}).tested).toBe(false)
  })
  it('does not re-enable with an edge queued before a pause or session switch', () => {
    const previous = window.webkit
    const postMessage = vi.fn()
    window.webkit = { messageHandlers: { xbox: { postMessage } } }
    try {
      render(<SetupPanel/>)
      frame({...sample,enableNonce:''})
      expect(screen.getByRole('button',{name:'Enable'}).hasAttribute('disabled')).toBe(true)
      frame(sample)
      postMessage.mockClear()
      act(() => window.xboxPad!('y','stale'))
      expect(postMessage).not.toHaveBeenCalled()
      act(() => window.xboxPad!('y','current'))
      expect(postMessage.mock.calls).toEqual([[{action:'enable',value:'current'}]])
      frame({...sample,controller:{...sample.controller,session:'new'},enableNonce:'fresh'})
      act(() => window.xboxPad!('y','current'))
      expect(postMessage).toHaveBeenCalledTimes(1)
      fireEvent.click(screen.getByRole('button',{name:'Enable'}))
      expect(postMessage).toHaveBeenLastCalledWith({action:'enable',value:'fresh'})
    } finally {
      window.webkit = previous
    }
  })
  it('offers Save on Y and no navigation that would silently discard a pending memo', () => {
    const previous = window.webkit
    const postMessage = vi.fn()
    window.webkit = { messageHandlers: { xbox: { postMessage } } }
    try {
      render(<SetupPanel/>)
      frame({...sample,enabled:true,review:true})
      expect(screen.queryByRole('button',{name:t('xbox.hide.action')})).toBeNull()
      act(() => window.xboxPad!('y',''))
      expect(postMessage).toHaveBeenLastCalledWith({action:'saveMemo'})
    } finally {
      window.webkit = previous
    }
  })
  it('keeps the stop test inert and never chooses Quit by default', () => {
    render(<SetupPanel/>)
    frame({...sample,step:1,tested:false})
    const buttons = screen.getAllByRole('button')
    for (const button of buttons) {
      Object.defineProperty(button,'getClientRects',{value:()=>[button.getBoundingClientRect()]})
      button.scrollIntoView = vi.fn()
    }
    act(() => window.xboxPad!('rt',''))
    expect(document.activeElement).toBe(document.body)
    frame({...sample,step:1,tested:true})
    act(() => window.xboxPad!('rt',''))
    expect(document.activeElement).toBe(screen.getByRole('button',{name:t('xbox.setup.next.action')}))
  })
  it('requires the stop check again when resuming setup in another session', () => {
    render(<SetupPanel/>)
    frame({...sample,step:3,tested:false})
    expect(screen.getByText(t('xbox.setup.stop.hint'))).toBeTruthy()
    expect(screen.getByRole('button',{name:t('xbox.setup.done.action')}).hasAttribute('disabled')).toBe(true)
  })
  it('previews media in a foreground panel without executing a command', () => {
    const {container} = render(<SetupPanel/>)
    const update = (buttons:string[],lt:number) => frame({...sample, layer:'base',liveInput:{...initial.liveInput,buttons,lt}})
    update(['lb'],0)
    update(['lb'],0.7)
    update([],0)
    expect(container.querySelector('.b-xbox-scene[data-layer="media"]')).toBeTruthy()
    update(['a'],0)
    expect(container.querySelector('.b-xbox-scene[data-layer="base"]')).toBeTruthy()
  })
  it('does not offer media after a conflicting trigger, off-center stick or consumed LB gesture', () => {
    const {container} = render(<SetupPanel/>)
    const send = (sampleInput:Partial<XboxState['liveInput']>) =>
      frame({...sample,layer:'base',liveInput:{...initial.liveInput,...sampleInput}})
    for (const interruption of [{rt:.4}, {lx:.11}, {ry:.13}, {buttons:['lb','x']}]) {
      send({buttons:['lb']})
      send({buttons:['lb'],...interruption})
      send({buttons:['lb'],lt:.8})
      send({})
      expect(container.querySelector('.b-xbox-scene[data-layer="base"]')).toBeTruthy()
    }
    send({buttons:['lb']})
    send({buttons:['lb'],lt:.7})
    send({lt:.6,rx:.4})
    send({})
    expect(container.querySelector('.b-xbox-scene[data-layer="base"]')).toBeTruthy()
  })
  it.each(['zh-Hans','en'])('%s gates onboarding on the stop test and shows unavailable capabilities', language => {
    render(<SetupPanel/>)
    frame({...sample,step:1,tested:false,language})
    expect(screen.getByRole('button',{name:t('xbox.setup.next.action')}).hasAttribute('disabled')).toBe(true)
    frame({...sample,step:1,language})
    expect(screen.getByRole('button',{name:t('xbox.setup.next.action')}).hasAttribute('disabled')).toBe(false)
    frame({...sample,step:3,language})
    expect(screen.getByText(t('xbox.setup.imu.hint'))).toBeTruthy()
    expect(screen.getByText(t('xbox.setup.hardware.hint'))).toBeTruthy()
    frame({...sample,accessibility:false,language})
    expect(screen.getByRole('button',{name:t('xbox.enable.action')}).hasAttribute('disabled')).toBe(true)
    fireEvent.click(screen.getByRole('radio',{name:t('xbox.tab.probes')}))
    expect(screen.getByText(t.of('xbox.probe','8'))).toBeTruthy()
  })
})
