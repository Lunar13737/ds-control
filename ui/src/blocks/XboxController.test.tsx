import { act, fireEvent, render } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { App } from '../App'
import { nativeBridge } from '../bridge'
import { DualSenseScene, type ControllerSceneProps } from '../components/DualSenseScene'
import { DualSenseFirstFrame } from '../components/DualSenseFirstFrame'
import { activeValues, controllerInputIds, type ControllerInputId } from '../contracts'
import type { SceneAnchors } from '../core/controllerPlacement'
import { fixture, gpuBoundary } from '../test/setup'
import { xboxBoxes, xboxSceneInput } from './XboxController'

function family(xbox: boolean) {
  act(() => { window.dispatchEvent(new CustomEvent('ds-xbox', { detail: xbox })) })
}
function scene() {
  const listeners = new Set<() => void>()
  const anchorRef: { current: SceneAnchors | null } = { current: null }
  const props: ControllerSceneProps = {
    selectedInput: null, availableInputs: controllerInputIds,
    activeValuesRef: { current: {} },
    subscribeActiveValues(listener) {
      listeners.add(listener)
      return () => { listeners.delete(listener) }
    },
    onSelect: vi.fn(), onDeselect: vi.fn(), onHover: vi.fn(), onLayout: vi.fn(), anchorRef,
  }
  const view = render(<DualSenseScene {...props} />)
  const draw = (values: Partial<Record<ControllerInputId, number>>) => act(() => {
    props.activeValuesRef.current = values
    listeners.forEach(listener => listener())
  })
  const canvas = () => view.container.querySelector<HTMLDivElement>('.controller-scene-canvas')!
  const channel = (name: string) => view.container.querySelector<SVGGElement>(`[data-channel="${name}"]`)!
  return { ...view, canvas, channel, props, anchorRef, listeners, draw }
}
const point = (x: number, y: number) => ({ button: 0, pointerId: 1, clientX: x, clientY: y })

describe('Xbox controller on the shared DS Control pages', () => {
  beforeEach(() => {
    family(true)
    vi.spyOn(Element.prototype, 'getBoundingClientRect').mockImplementation(function (this: Element) {
      return this.classList.contains('controller-scene-canvas') ? new DOMRect(0, 0, 800, 560) : new DOMRect()
    })
  })
  afterEach(() => { delete window.__dsXbox; vi.restoreAllMocks() })

  it('maps the native live-input contract, keeping Guide, Share and View distinct', () => {
    const live = xboxSceneInput(activeValues({
      sequence: 1, sampledAt: 1, buttons: ['cross', 'circle', 'square', 'triangle', 'options', 'create', 'home', 'touchpad', 'l1', 'r1', 'l3', 'r3', 'up', 'down', 'left', 'right'],
      sticks: { left: { x: -.6, y: .2 }, right: { x: .3, y: -.4 } }, triggers: { l2: .31, r2: .95 }
    }))
    expect(live).toMatchObject({ lx: -.6, ly: .2, rx: .3, ry: -.4, lt: .31, rt: .95 })
    expect(live.buttons.sort()).toEqual(['a', 'b', 'x', 'y', 'menu', 'view', 'guide', 'share', 'lb', 'rb', 'l3', 'r3', 'up', 'down', 'left', 'right', 'rt'].sort())
    expect(xboxSceneInput({ share: 1 }).buttons).toEqual(['view'])
    expect(xboxSceneInput({ touchpad: 1 }).buttons).toEqual(['share'])
  })

  it('projects all physical controls within a wide or narrow letterboxed drawing', () => {
    expect(xboxBoxes(0, 0).size).toBe(0)
    expect(xboxBoxes(400, 480).get('buttonA')).toEqual([282, 216.5, 33, 33])
    expect(xboxBoxes(600, 280).get('buttonA')).toEqual([382, 116.5, 33, 33])
    const view = scene()
    expect(view.props.onLayout).toHaveBeenCalledWith(xboxBoxes(800, 560))
    expect(view.anchorRef.current?.('leftStickRight')).toMatchObject({ x: 201, y: 206 })
    expect(view.anchorRef.current?.('rightStickClick')).toMatchObject({ x: 503, y: 319 })
    expect(view.anchorRef.current?.('view')).toMatchObject({ x: 342, y: 215 })
    expect(view.anchorRef.current?.('touchpad')).toMatchObject({ x: 400, y: 267 })
    const semantic = view.container.querySelectorAll<HTMLButtonElement>('[data-pad-figure] button')
    expect(semantic.length).toBe(controllerInputIds.length - 1)
    for (const button of semantic) expect(parseFloat(button.style.width)).toBeGreaterThan(0)
    view.unmount()
    expect(view.anchorRef.current).toBeNull()
    expect(view.listeners.size).toBe(0)
  })

  it('shows press and release independently of labels and the manual’s mapped keys', () => {
    const view = scene()
    expect(gpuBoundary.loaded).toHaveLength(0)
    expect(view.container.querySelector('canvas, .dualsense-first-frame, [data-mark], [data-down="true"]')).toBeNull()
    view.draw({ buttonA: 1, view: 1, menu: 1, leftTrigger: .73, rightStickRight: .5 })
    for (const channel of ['a', 'view', 'menu']) expect(view.channel(channel).dataset.down).toBe('true')
    expect(view.channel('lt').dataset.value).toBe('0.73')
    expect(view.channel('r3').querySelector<SVGGElement>('.xbox-motion')!.style.transform).toContain('8.5px')
    view.draw({})
    expect(view.container.querySelector('[data-down="true"]')).toBeNull()
    view.rerender(<DualSenseScene {...view.props} still mappedInputs={new Set(['buttonA', 'rightStickLeft'])}
      selectedInput="view" conflictInputs={new Set(['leftShoulder'])} shellColor="#34363d" />)
    expect(view.container.querySelector('[data-mark="view"]')?.getAttribute('data-kind')).toBe('pointed')
    expect(view.container.querySelector('[data-mark="leftShoulder"]')?.getAttribute('data-kind')).toBe('conflict')
    expect(view.container.querySelectorAll('[data-kind="mapped"]')).toHaveLength(2)
    expect(view.container.querySelector<SVGElement>('svg')!.style.getPropertyValue('--x-shell')).toBe('#34363d')
    expect(view.container.querySelector('[data-pad-figure]')).toBeNull()
  })

  it('picks a physical control and resolves stick drags, without activating a cancelled or unavailable control', () => {
    const view = scene()
    const canvas = view.canvas()
    for (const [id, [x, y, width, height]] of xboxBoxes(800, 560)) {
      const at = point(x + width / 2, y + height / 2)
      fireEvent.pointerDown(canvas, at)
      fireEvent.pointerUp(canvas, at)
      expect(view.props.onSelect).toHaveBeenLastCalledWith(id)
    }
    fireEvent.pointerDown(canvas, point(503, 319))
    fireEvent.pointerMove(canvas, point(503, 269))
    expect(view.props.onHover).toHaveBeenLastCalledWith('rightStickUp')
    fireEvent.pointerUp(canvas, point(503, 269))
    expect(view.props.onSelect).toHaveBeenLastCalledWith('rightStickUp')
    fireEvent.pointerDown(canvas, point(342, 215))
    fireEvent.pointerCancel(canvas, point(342, 215))
    fireEvent.pointerUp(canvas, point(342, 215))
    view.rerender(<DualSenseScene {...view.props} availableInputs={['buttonB']} />)
    fireEvent.pointerDown(canvas, point(597, 266))
    fireEvent.pointerUp(canvas, point(597, 266))
    expect(view.props.onSelect).toHaveBeenCalledTimes(xboxBoxes(800, 560).size + 1)
  })

  it('switches the active renderer and first-frame samples in place without losing the semantic focus stop', () => {
    const view = scene()
    const sample = render(<DualSenseFirstFrame />)
    act(() => { nativeBridge.setActivity(true, 1) })
    const field = view.container.querySelector<HTMLButtonElement>('[data-pad-figure] button')!
    act(() => { field.focus() })
    expect(view.container.querySelector('[data-mark="buttonA"]')).not.toBeNull()
    expect(sample.container.querySelector('.b-xbox-scene')).not.toBeNull()
    family(false)
    expect(document.querySelector('.b-xbox-scene')).toBeNull()
    expect(view.container.querySelector('canvas')).not.toBeNull()
    expect(view.anchorRef.current?.('buttonA')).toBeFalsy()
    family(true)
    expect(document.activeElement).toBe(field)
    expect(view.container.querySelector('canvas, .dualsense-first-frame')).toBeNull()
    expect(view.container.querySelector('[data-mark="buttonA"]')).not.toBeNull()
    expect(sample.container.querySelector('.b-xbox-scene')).not.toBeNull()
    act(() => { nativeBridge.setActivity(false, 2) })
  })

  it('opens the upstream binding drawer from the model, preserving live feedback in the main page', async () => {
    const f = fixture()
    const view = render(<App client={f.client} />)
    await act(async () => f.initial())
    const canvas = view.container.querySelector<HTMLDivElement>('.controller-workspace .controller-scene-canvas')!
    const live = { sampledAt: 1, sticks: { left: { x: 0, y: 0 }, right: { x: 0, y: 0 } }, triggers: { l2: 0, r2: 0 } }
    act(() => f.client.receive({ version: 1, type: 'liveInput', payload: { ...live, buttons: ['cross'], sequence: 1 } }))
    expect(canvas.querySelector('[data-channel="a"][data-down="true"]')).not.toBeNull()
    act(() => f.client.receive({ version: 1, type: 'liveInput', payload: { ...live, buttons: [], sequence: 2 } }))
    expect(canvas.querySelector('[data-channel="a"][data-down="true"]')).toBeNull()
    fireEvent.pointerDown(canvas, point(597, 266))
    fireEvent.pointerUp(canvas, point(597, 266))
    expect(document.querySelector('dialog.b-drawer')).not.toBeNull()
    expect(canvas.querySelector('[data-mark="buttonA"]')).not.toBeNull()
    expect(gpuBoundary.loaded).toHaveLength(0)
    view.unmount()
    f.client.dispose()
  })
})
