// ST-06 · 键位 › 手柄 的作用域对照（STAGE §4.1）：全局 → App → 全局，层、标签的位置和中间的结果不变；标签分清未设、沿用、
// 覆盖和停用；差异总数打开明细，明细的一行进到那个键的编辑抽屉；长动作名不吃掉 App 数。
import { act, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { fixture } from '../test/setup'

vi.mock('./DualSenseScene', () => ({ DualSenseScene: () => <div data-testid="scene" /> }))
const { App } = await import('../App')
const { shortName } = await import('./KeyOverview')

async function page() {
  const f = fixture()
  f.envelope.config.apps = { 'com.cut': { base: { cross: 'copy' } }, 'com.stop': { base: { cross: 'none' } } }
  f.envelope.config.base = { cross: 'mouse_left', circle: 'none' }
  const view = render(<App client={f.client} />)
  await act(async () => f.initial())
  return { f, view }
}
const labelOf = (path: string) => document.querySelector<HTMLButtonElement>(`.b-keylabel[data-key="${path}"]`)!
const scopeSwitch = () => screen.getByRole('radiogroup', { name: '对照方案' })
const layerSwitch = () => screen.getByRole('radiogroup', { name: '按法' })
const result = () => document.querySelector('.keys-result')!.textContent

describe('ST-06 键位 › 手柄: scope and differences', () => {
  it('leaves a full unit for the ellipsis only when the app name would exceed the scope switch', () => {
    expect(shortName('Google Chrome')).toBe('Google Chr…')
    expect(shortName('abcdefghijkl')).toBe('abcdefghijkl')
    expect(shortName('编辑器 abcde')).toBe('编辑器 abcde')
    expect(shortName('这是很长的应用名称')).toBe('这是很长的…')
  })

  it('Global: each label says what Global does, and how many apps differ in a short mark (◇N) the text cannot cut', async () => {
    const { f, view } = await page()
    expect(within(labelOf('base.cross')).getByRole('img', { name: '2 个 App 另设' }).textContent).toBe('2')
    expect(labelOf('base.circle').hasAttribute('data-empty'), '全局未设').toBe(true)
    expect(labelOf('base.circle').querySelector('.b-keylabel-mark'), 'no app differs on ○').toBeNull()
    // The count over every layer, one per app (not folded): ✕ differs in two apps.
    expect(screen.getByRole('button', { name: '2 处另设' })).toBeTruthy()
    view.unmount(); f.client.dispose()
  })

  it('全局 → App → 全局 keeps the layer, the labels\' places and the key shown; the labels tell own, off and inherited apart', async () => {
    const { f, view } = await page()
    const places = () => [...document.querySelectorAll<HTMLElement>('.b-keylabel')].map(label => `${label.dataset.key}@${label.style.top}`)
    const before = places()
    fireEvent.focus(labelOf('base.cross'))
    expect(result()).toContain('全局')
    fireEvent.click(within(layerSwitch()).getByRole('radio', { name: '单按' }))

    // To com.cut: ✕ is its own (◆), ○ is unset everywhere, the layer stays.
    fireEvent.click(within(scopeSwitch()).getByRole('radio', { name: 'com.cut' }))
    expect(within(labelOf('base.cross')).getByRole('img', { name: '此 App 另设' })).toBeTruthy()
    expect(labelOf('base.circle').hasAttribute('data-empty')).toBe(true)
    expect(result(), 'the same key, now with where it comes from').toMatch(/com\.cut 另设 · 全局为/)
    expect(places()).toEqual(before)
    expect(within(layerSwitch()).getByRole('radio', { name: '单按' }).getAttribute('aria-checked')).toBe('true')
    expect(screen.getByRole('button', { name: /^方案：com\.cut/ }), 'the profile mark follows the scope').toBeTruthy()
    view.unmount(); f.client.dispose()
  })

  it('an app that stops a Global key says 停用 with ⊘; one that only inherits is quieter and unmarked', async () => {
    const { f, view } = await page()
    // The switch offers the first app by name (com.cut); 方案 chooses any other.
    fireEvent.click(screen.getByRole('button', { name: /^方案：/ }))
    fireEvent.click(within(screen.getByRole('dialog', { name: '改哪个方案' })).getByRole('button', { name: 'com.stop' }))
    expect(within(labelOf('base.cross')).getByRole('img', { name: '此 App 停用' })).toBeTruthy()
    expect(labelOf('base.cross').textContent).toContain('停用')
    // macro ✕ (按住 L1) is not set by com.stop: inherited, quieter, no mark. The layer switch keeps the scope.
    fireEvent.click(within(layerSwitch()).getByRole('radio', { name: '按住 L1' }))
    expect(labelOf('macro.cross').hasAttribute('data-quiet')).toBe(true)
    expect(labelOf('macro.cross').querySelector('.b-keylabel-mark')).toBeNull()
    expect(within(scopeSwitch()).getByRole('radio', { name: 'com.stop' }).getAttribute('aria-checked')).toBe('true')
    // Back to Global: the layer stays 按住 L1.
    fireEvent.click(within(scopeSwitch()).getByRole('radio', { name: '全局' }))
    expect(within(layerSwitch()).getByRole('radio', { name: '按住 L1' }).getAttribute('aria-checked')).toBe('true')
    view.unmount(); f.client.dispose()
  })

  it('the count opens the differences; a row opens that key\'s drawer on its own layer', async () => {
    const { f, view } = await page()
    fireEvent.click(within(scopeSwitch()).getByRole('radio', { name: 'com.cut' }))
    fireEvent.click(within(layerSwitch()).getByRole('radio', { name: '长按' }))
    const count = screen.getByRole('button', { name: '1 处不同' })
    act(() => count.focus())
    fireEvent.click(count)
    const list = screen.getByRole('dialog', { name: 'com.cut 和全局的不同' })
    const row = within(list).getByRole('button', { name: 'Cross' })
    expect(row.textContent).toMatch(/全局/)
    act(() => row.focus())
    fireEvent.click(row)
    const editor = screen.getByRole('dialog', { name: 'Cross' })
    expect(within(layerSwitch()).getByRole('radio', { name: '单按' }).getAttribute('aria-checked'), 'on the key\'s layer').toBe('true')
    fireEvent(editor, new Event('cancel', { cancelable: true }))
    await waitFor(() => expect(editor.isConnected).toBe(false))
    expect(list.isConnected).toBe(true)
    expect(document.activeElement).toBe(row)
    fireEvent(list, new Event('cancel', { cancelable: true }))
    await waitFor(() => expect(list.isConnected).toBe(false))
    expect(document.activeElement).toBe(count)
    view.unmount(); f.client.dispose()
  })
})
