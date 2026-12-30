import { act, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { Guide } from './Guide'
import { exercises, nothing, type GuideState } from './steps'
import { t } from '../i18n'

type Host = { update(state: GuideState): void; held(names: string[]): void }
afterEach(() => { delete window.__dsXbox })

function open(step: string, initial: Partial<GuideState> = {}) {
  window.__dsXbox = initial.xbox ?? true
  const post = vi.fn(async (_message: unknown) => undefined)
  const { container } = render(<Guide post={post} />)
  const host = (window as unknown as { __dsGuide: Host }).__dsGuide
  const state = { ...nothing, step, open: true, pad: true, front: true, ...initial }
  act(() => host.update(state))
  return {
    container, host, state, post,
    update: (...states: Partial<GuideState>[]) => act(() => states.forEach(extra => host.update({ ...state, ...extra }))),
    sample: (...frames: string[][]) => act(() => frames.forEach(keys => host.held(keys))),
    passed: () => !!container.querySelector('.guide-foot [data-on]'),
    title: () => container.querySelector('.guide-say')?.textContent,
    progress: () => container.querySelectorAll('.guide-parts [data-on]').length,
  }
}

describe('practice with the Xbox guide bridge', () => {
  it.each([['move', 0], ['right', 2]] as const)('accepts a real %s press and release on the model even without a click or menu', (id, button) => {
    const guide = open(id), target = guide.container.querySelector('.guide-body[data-target]')!
    const outside = guide.container.querySelector('.guide-page')!
    guide.sample(['leftStickRight'], ['cross'], [], ['circle'], [])
    fireEvent.mouseDown(outside, { button })
    fireEvent.mouseUp(target, { button })
    fireEvent.mouseDown(target, { button: 2 - button })
    fireEvent.mouseUp(target, { button: 2 - button })
    expect(guide.passed()).toBe(false)
    fireEvent.mouseDown(target, { button })
    expect(guide.passed()).toBe(false)
    fireEvent.mouseUp(target, { button })
    expect(guide.passed()).toBe(true)
    if (button === 0) fireEvent.click(target)
    else fireEvent.contextMenu(target, { button })
    expect(guide.post.mock.calls.filter(([m]) => (m as { text?: string }).text === 'tutorial-success')).toHaveLength(1)
  })

  it('keeps ordinary click and context menu support on the matching step', () => {
    const guide = open('move'), target = guide.container.querySelector('.guide-body')!
    fireEvent.contextMenu(target, { button: 2 })
    expect(guide.passed()).toBe(false)
    fireEvent.click(target)
    expect(guide.passed()).toBe(true)
    fireEvent.click(guide.container.querySelector('.guide-acts button')!)
    expect(guide.title()).toBe(t('guide.right.title'))
    fireEvent.click(target)
    expect(guide.passed()).toBe(false)
    fireEvent.contextMenu(target, { button: 2 })
    expect(guide.passed()).toBe(true)
  })

  it('keeps short physical edges in order across focus loss and batched callbacks', () => {
    const guide = open('parts')
    act(() => (guide.container.querySelector('.guide-parts') as HTMLElement).blur())
    guide.sample([], ['circle'], [], ['cross'], [], ['circle'], [])
    expect(guide.progress()).toBe(2)
    guide.sample(['leftStickUp'], [])
    expect(guide.progress()).toBe(2)
    guide.sample(['up'], [], ['leftStickDown'], [], ['rightStickLeft'], [], ['r1'], [], ['l2'], [])
    expect(guide.passed()).toBe(true)
  })

  it('recognizes both zoom directions delivered in the same callback turn', () => {
    const guide = open('zoom')
    guide.sample(['rightStickUp'], [])
    expect(guide.progress()).toBe(0)
    guide.sample(['l1', 'rightStickUp'], ['l1'], ['l1', 'rightStickDown'], [])
    expect(guide.passed()).toBe(true)
  })

  it('waits for committed words and ignores an uncommitted composition', () => {
    vi.useFakeTimers()
    const guide = open('speak'), box = guide.container.querySelector('textarea')!
    fireEvent.compositionStart(box)
    fireEvent.input(box, { target: { value: 'ni' }, isComposing: true })
    act(() => vi.advanceTimersByTime(1500))
    expect(guide.passed()).toBe(false)
    fireEvent.compositionEnd(box, { data: '你', target: { value: '你' } })
    fireEvent.input(box, { target: { value: '你好' } })
    act(() => vi.advanceTimersByTime(1201))
    expect(guide.passed()).toBe(true)
  })

  it('measures the quiet interval from the last words, even as the host refreshes its status', () => {
    vi.useFakeTimers()
    const guide = open('speak'), box = guide.container.querySelector('textarea')!
    guide.sample(['create'], [], ['touchpad'], [])
    fireEvent.input(box, { target: { value: '   ' } })
    act(() => vi.advanceTimersByTime(1500))
    expect(guide.passed()).toBe(false)
    fireEvent.input(box, { target: { value: '一' } })
    act(() => vi.advanceTimersByTime(900))
    fireEvent.input(box, { target: { value: '一句话' } })
    for (let i = 0; i < 5; i++) {
      expect(guide.passed()).toBe(false)
      guide.update({ listening: i % 2 === 0 })
      act(() => vi.advanceTimersByTime(250))
    }
    expect(guide.passed()).toBe(true)
  })

  it('does not submit an unfinished composition as a guarded Return', () => {
    const guide = open('send'), box = guide.container.querySelector('textarea')!
    fireEvent.compositionStart(box)
    fireEvent.input(box, { target: { value: 'ni' }, isComposing: true })
    fireEvent.keyDown(box, { key: 'Enter' })
    expect(guide.passed()).toBe(false)
    fireEvent.compositionEnd(box, { data: '你', target: { value: '你' } })
    fireEvent.keyDown(box, { key: 'Enter' })
    expect(guide.passed()).toBe(true)
  })

  it('never treats swapped confirm or ambiguous directional navigation as physical Xbox answers', () => {
    const guide = open('parts')
    const key = (key: string) => fireEvent(guide.container.querySelector('.guide-parts')!, new CustomEvent('padkey', {
      detail: { key, repeat: false }, cancelable: true,
    }))
    key('confirm')
    expect(guide.progress()).toBe(0)
    guide.sample(['cross'], ['cross'], [], ['circle'], [], ['down'], [])
    key('down')
    expect(guide.progress()).toBe(3)
    guide.sample(['l3'], [], ['leftStickRight'], [])
    expect(guide.progress()).toBe(4)
  })

  it('retains the parts step through provisional attachment, disconnect, hide and family changes', () => {
    const guide = open('parts', { pad: false })
    guide.sample(['cross'], [])
    expect(guide.progress()).toBe(0)
    guide.update({ pad: true, xbox: true })
    guide.sample(['cross'])
    expect(guide.progress()).toBe(1)
    guide.update({ pad: false })
    guide.sample(['circle'], [])
    guide.update({ open: false, pad: true })
    guide.sample(['circle'], [])
    expect(guide.progress()).toBe(1)
    guide.update({ pad: true, xbox: false })
    expect(window.__dsXbox).toBe(false)
    guide.sample(['circle'])
    expect(guide.progress()).toBe(2)
    guide.update({ pad: true, xbox: true })
    expect(window.__dsXbox).toBe(true)
    guide.sample(['up'])
    expect(guide.progress()).toBe(3)
  })

  it.each([['memo', 'recording'], ['reach', 'picking']] as const)('recognizes a brief %s before React repaints', (step, field) => {
    const guide = open(step)
    guide.update({ [field]: true }, { [field]: false })
    expect(guide.passed()).toBe(true)
  })

  it('skips pairing with a connected Xbox once permissions are granted', () => {
    const guide = open('pair', { xbox: true, permissions: { accessibility: 'authorized' } })
    expect(guide.title()).toBe(t('guide.parts.cross.title'))
  })

  it('keeps unknown permissions visible, even with a connected Xbox', () => {
    const guide = open('pair', { xbox: true })
    expect(guide.title()).toBe(t('guide.perm.title'))
  })

  it('keeps the pairing lesson available for the original controller', () => {
    const guide = open('pair', { xbox: false })
    expect(guide.title()).toBe(t('guide.pair.linked.title'))
  })

  it('waits for the host to identify a controller before skipping a saved parts lesson', () => {
    const guide = open('parts', { pad: false, xbox: false })
    guide.update({ pad: false, xbox: false }, { pad: true, xbox: true })
    guide.sample(['cross'], [])
    expect(guide.progress()).toBe(1)
  })

  it('does not require an OS-reserved Xbox button or ask to power off a wired controller', () => {
    const guide = open('home', { xbox: true })
    expect(guide.title()).toBe(t('guide.what.title'))
  })

  it('recognizes the keyboard appearing and disappearing even if the guide paints only once', () => {
    const guide = open('keyboard')
    guide.update({ keyboard: true }, { keyboard: false })
    expect(guide.passed()).toBe(true)
  })

  it('displays the actual pointer block only during the pointer exercise', () => {
    const guide = open('move', { pointerBlock: 'access' })
    expect(guide.container.querySelector('.guide-foot > span')?.textContent).toBe(t('guide.pointer.access.status'))
    guide.update({ pointerBlock: 'neutral' })
    expect(guide.container.querySelector('.guide-foot > span')?.textContent).toBe(t('guide.pointer.neutral.status'))
    guide.update({ pointerBlock: '' })
    expect(guide.container.querySelector('.guide-foot > span')?.textContent).toBe(t('guide.move.wait.status'))
    expect(screen.getByText(t('guide.pointer.ready.text'))).toBeTruthy()
  })
})

describe('standalone guide exercises', () => {
  it.each(exercises)('can start %s over a completed saved guide without writing another step', id => {
    const guide = open('speak+', { practice: id, practiceEpoch: 4 })
    expect(guide.post).toHaveBeenCalledWith({ type: 'step', text: id })
    expect(guide.post).not.toHaveBeenCalledWith({ type: 'step', text: 'speak+' })
    expect(screen.queryByText(t('guide.skip.action'))).toBeNull()
    expect(screen.getByRole('button', { name: t('guide.pause.action') })).toBeTruthy()
  })

  it('supports retry after success, holds the result, returns to chapters, then resumes the original guide', () => {
    vi.useFakeTimers()
    const guide = open('speak+')
    fireEvent.click(screen.getByText(t('guide.chapters.action')))
    expect(guide.post).toHaveBeenCalledWith({ type: 'chapters' })
    const request = { practice: 'move', practiceEpoch: 12 }
    guide.update(request)
    fireEvent.click(guide.container.querySelector('.guide-body')!)
    act(() => vi.advanceTimersByTime(12000))
    expect(guide.passed()).toBe(true)
    expect(screen.queryByText(t('guide.next.action'))).toBeNull()
    fireEvent.click(screen.getByText(t('guide.retry.action')))
    expect(guide.passed()).toBe(false)
    expect(guide.post.mock.calls.filter(([message]) => (message as { text?: string }).text === 'move')).toHaveLength(2)
    fireEvent.click(guide.container.querySelector('.guide-body')!)
    fireEvent.click(screen.getByText(t('guide.chapters.return.action')))
    guide.update({ ...request, open: false })
    act(() => vi.advanceTimersByTime(12000))
    expect(guide.post).not.toHaveBeenCalledWith({ type: 'step', text: 'right' })
    guide.update({ practice: undefined, step: 'speak+' })
    expect(guide.title()).toBe(t('guide.speak.title'))
    expect(guide.post).toHaveBeenLastCalledWith({ type: 'cue', text: 'tutorial-tick' })
  })

  it('ignores repeats of a request while honouring a new request for the same step or a different one', () => {
    const guide = open('speak+', { practice: 'parts', practiceEpoch: 3 })
    guide.sample(['cross'], [])
    guide.update({ practiceEpoch: 3, front: false }, { practiceEpoch: 3, front: true })
    expect(guide.progress()).toBe(1)
    guide.update({ practiceEpoch: 4 })
    expect(guide.progress()).toBe(0)
    guide.sample(['cross'], [])
    expect(guide.progress()).toBe(1)
    guide.update({ practice: 'right', practiceEpoch: 5 })
    expect(guide.title()).toBe(t('guide.right.title'))
    fireEvent.click(screen.getByText(t('guide.stuck.action')))
    fireEvent.click(screen.getByText(t('guide.retry.action')))
    expect(screen.queryByText(t('guide.retry.action'))).toBeNull()
    expect(guide.passed()).toBe(false)
  })

  it('completes a real LB+RB hide/show, never an ordinary status update', () => {
    const guide = open('call', { practice: 'call', practiceEpoch: 2 })
    guide.update({ open: true })
    expect(guide.passed()).toBe(false)
    guide.update({ open: false }, { open: true })
    expect(guide.passed()).toBe(true)
  })
})
