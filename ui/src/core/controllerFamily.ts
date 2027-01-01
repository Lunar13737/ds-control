import { useSyncExternalStore } from 'react'
import type { Snapshot } from '../contracts'

declare global {
  interface Window {
    __dsXbox?: boolean
    __dsXboxPaused?: boolean
    __dsControllerPreference?: ControllerPreference
  }
}
export type ControllerPreference = 'auto' | 'xbox' | 'dualsense'
const preference = (): ControllerPreference => window.__dsControllerPreference ?? 'auto'
/** The upstream Sony HID stream predates the optional controller descriptor.
 * Only Xbox frames are required to carry it on the main bridge. */
export function acceptsFamily(device: Snapshot['controller'], mode = preference()) {
  if (mode === 'auto') return true
  if (mode === 'xbox') return device?.family === 'xbox'
  return !device || device.family === 'dualsense' || device.family === 'edge'
}
export const useControllerPreference = () => useSyncExternalStore(subscribePreference, preference, preference)
function subscribePreference(listener: () => void) {
  window.addEventListener('ds-controller-preference', listener)
  return () => window.removeEventListener('ds-controller-preference', listener)
}

// Native sets the initial family before page scripts run. Changes are delivered
// in-place so switching controllers never reloads an unsaved editor.
function nativeFlag(name: '__dsXbox' | '__dsXboxPaused', event: string) {
  const read = () => typeof window !== 'undefined' && window[name] === true
  const listeners = new Set<() => void>()
  if (typeof window !== 'undefined') window.addEventListener(event, message => {
    const value: unknown = (message as CustomEvent).detail
    if (typeof value !== 'boolean') return
    if (window[name] !== value) window[name] = value
    listeners.forEach(listener => listener())
  })
  const subscribe = (listener: () => void) => {
    listeners.add(listener)
    return () => { listeners.delete(listener) }
  }
  return { read, subscribe }
}

const family = nativeFlag('__dsXbox', 'ds-xbox')
const paused = nativeFlag('__dsXboxPaused', 'ds-xbox-paused')
export const isXbox = family.read
export const useXbox = () => useSyncExternalStore(family.subscribe, isXbox, isXbox)
export const useXboxPaused = () => useSyncExternalStore(paused.subscribe, paused.read, paused.read)

/** An attachment may predate the WebKit document. Use its native descriptor
 * when the first snapshot arrives, without resetting a disconnected editor. */
export function observeController(status: Snapshot) {
  // A late snapshot from the retired controller must not overwrite a
  // deliberate offline selection. Native owns both discovery and layout.
  if (preference() !== 'auto') return
  if (status.connection.state !== 'connected' || !status.controller) return
  const { family } = status.controller
  if (family !== 'xbox' && family !== 'dualsense' && family !== 'edge') return
  const xbox = family === 'xbox'
  if (xbox !== isXbox()) window.dispatchEvent(new CustomEvent('ds-xbox', { detail: xbox }))
}
