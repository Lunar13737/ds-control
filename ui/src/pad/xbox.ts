import { markFocus } from '../blocks/slice'

export function trackXboxFocus() {
  let clear: (() => void) | undefined
  const leave = () => { clear?.(); clear = undefined }
  function enter(event: FocusEvent) {
    leave()
    if (event.target instanceof HTMLElement) clear = markFocus(event.target)
  }
  document.addEventListener('focusin', enter)
  document.addEventListener('focusout', leave)
  return () => {
    leave()
    document.removeEventListener('focusin', enter)
    document.removeEventListener('focusout', leave)
  }
}

// Local Xbox-only host. Native sends edges while this window is foreground.
// Keep navigation inside an open block menu, otherwise follow visible controls.
export function xboxPad(key: string) {
  const menu = document.querySelector<HTMLElement>('[data-pad-menu]')
  const scope = menu ?? document
  const controls = [...scope.querySelectorAll<HTMLElement>('button:enabled, [data-xbox-legend]')]
    .filter(node => node.getClientRects().length > 0)
  // With no focus, lead with the current step rather than the header's Quit button.
  const first = controls.find(node => node.matches('[data-xbox-next]')) ?? controls.find(node => node.closest('.xb-copy')) ?? controls.find(node => !node.closest('header'))
  const at = controls.findIndex(node => node === document.activeElement)
  function focus(node?: HTMLElement) {
    if (!node) return
    node.focus({ preventScroll: true })
    node.scrollIntoView({ block: 'nearest' })
  }
  if (at === -1 && ['a','up','down','left','right','lt','rt','lb','rb'].includes(key)) return focus(first)
  switch (key) {
    case 'up': case 'left': case 'lb': case 'lt': return focus(controls[at <= 0 ? controls.length - 1 : at - 1])
    case 'down': case 'right': case 'rb': case 'rt': return focus(controls[at + 1] ?? controls[0])
    case 'a': return controls[at]?.click()
    case 'b':
      if (menu) menu.querySelector<HTMLElement>('[role=option]')?.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape',bubbles:true}))
      else document.querySelector<HTMLButtonElement>('[data-xbox-back]:enabled')?.click()
      break
    case 'y': if (!menu) document.querySelector<HTMLButtonElement>('[data-xbox-next]:enabled')?.click()
  }
}
