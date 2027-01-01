import { padClaims, padKeys, type BridgeError, type NativeEvent, type PadEvent } from './contracts'
import { t } from './i18n'
import { controllerButtons, controllerFamilies, controllerSticks, controllerTriggers, type ControllerFrame } from './contracts/bridge.generated'

declare global {
  interface Window {
    /** WebView2 has one way out of the page; the channel says which handler it is for (WindowsAppWindow.swift). */
    chrome?: { webview?: { postMessage: (message: unknown) => void } }
    webkit?: { messageHandlers?: { dsXbox?: { postMessage: (message: string) => void }; xbox?: { postMessage: (message: unknown) => void }; dsControl?: { postMessage: (message: unknown) => void }; dsControlLifecycle?: { postMessage: (message: unknown) => void } } }
    readonly __dsControlPageID?: string
    __dsXboxFirstVisit?: boolean
    __dsXboxDiagnostics?: boolean
    __dsXboxChapters?: boolean
    __dsControl?: { receive: (message: unknown) => void; activity: (active: boolean, generation: number, pageID: string) => { pageID: string; generation: number; active: boolean; applied: boolean } }
  }
}
/** Main-window controls are intentionally distinct from the optional layout's channel. */
export function xboxControl(command: 'open' | 'pause' | 'resume' | 'quickStartSeen' | 'desktop' | 'testGrips' |
    'family:auto' | 'family:xbox' | 'family:dualsense' | `plan:${string}`): void {
  if (typeof window === 'undefined') return
  const channel = window.webkit?.messageHandlers?.dsXbox
  if (channel) channel.postMessage(command)
  else if (import.meta.env.DEV) window.dispatchEvent(new CustomEvent('ds-xbox-preview', { detail: command }))
}

/** Opt-in local build only. Never report actual button names or values. */
export function xboxMilestone(event: 'layoutXbox' | 'layoutSony' | 'guideOpen' | 'guideClosed' | 'modelSeen' | 'modelInput') {
  if (typeof window !== 'undefined' && window.__dsXboxDiagnostics) window.webkit?.messageHandlers?.dsXbox?.postMessage(event)
}

/** Only the Xbox panel owns this channel. Never forward to the main window's bridge. */
export function xboxPost(action: string, value?: string): void {
  if (typeof window === 'undefined') return
  window.webkit?.messageHandlers?.xbox?.postMessage(value === undefined ? { action } : { action, value })
}

export class NativeError extends Error implements BridgeError {
  constructor(public code: string, message: string, public fields: BridgeError['fields'] = []) { super(message) }
}
type Pending = { resolve: (value: unknown) => void; reject: (error: NativeError) => void; timer: ReturnType<typeof setTimeout> }
const object = (value: unknown): value is Record<string, unknown> => !!value && typeof value === 'object' && !Array.isArray(value)
const revision = (value: unknown): boolean => object(value) && typeof value.sessionID === 'string' && Number.isSafeInteger(value.counter)
const status = (value: unknown): boolean => object(value) && object(value.config) && revision(value.config.revision) && object(value.connection) && object(value.permissions)
const live = (value: unknown): boolean => object(value) && typeof value.sequence === 'number' && Array.isArray(value.buttons) && value.buttons.every(button => typeof button === 'string') && object(value.triggers) && object(value.sticks) && ['left', 'right'].every(side => object(value.sticks) && object(value.sticks[side]) && ['x', 'y'].every(axis => typeof (value.sticks as Record<string, Record<string, unknown>>)[side][axis] === 'number'))
const bool = (value: unknown): value is boolean => typeof value === 'boolean'
const finite = (value: unknown): value is number => typeof value === 'number' && Number.isFinite(value)
/** Validate the paired session and input before displaying a live frame. */
export function isControllerFrame(value: unknown): value is ControllerFrame {
  if (!object(value)) return false
  const { controller, liveInput } = value
  if (!object(controller) || !object(liveInput)) return false
  const inRange = (axis: unknown, min: number) => finite(axis) && axis >= min && axis <= 1
  return controllerFamilies.some(family => family === controller.family)
    && typeof controller.session === 'string' && typeof controller.link === 'string' && typeof controller.state === 'string'
    && Array.isArray(liveInput.buttons) && liveInput.buttons.every(button => controllerButtons.some(known => known === button))
    && controllerSticks.every(axis => inRange(liveInput[axis], -1))
    && controllerTriggers.every(axis => inRange(liveInput[axis], 0))
}

const exact = (value: unknown, keys: string[]): value is Record<string, unknown> =>
  object(value) && Object.keys(value).length === keys.length && keys.every(key => key in value)
/** Spec §7.1, field by field; anything else is dropped. */
export function padEvent(value: Record<string, unknown>): PadEvent | null {
  const payload = value.payload
  switch (value.type) {
    case 'padMode': return exact(payload, ['active', 'surface', 'swapConfirm']) && bool(payload.active) && bool(payload.swapConfirm) &&
      (payload.surface === 'window' || payload.surface === 'memoPanel' || payload.surface === 'aida') ? value as unknown as PadEvent : null
    case 'pad': return exact(payload, ['key', 'repeat']) && padKeys.includes(payload.key as never) && bool(payload.repeat) ? value as unknown as PadEvent : null
    case 'padScroll': return exact(payload, ['dx', 'dy']) && finite(payload.dx) && finite(payload.dy) ? value as unknown as PadEvent : null
    case 'padButton': return exact(payload, ['button']) && padClaims.includes(payload.button as never) ? value as unknown as PadEvent : null
    default: return null
  }
}

/** Thin transport only. Configuration semantics stay in Swift. */
export class BridgeClient {
  private counter = 0
  private pending = new Map<string, Pending>()
  private listeners = new Set<(event: NativeEvent) => void>()
  private padListeners = new Set<(event: PadEvent) => void>()
  /** Spec §7.3: after `padMode.active = false`, `pad` and `padScroll` are dropped until the mode comes back. */
  private padActive = false
  private errors = new Set<(error: NativeError) => void>()
  private disposed = false
  private generation = -1
  private activityListeners = new Set<(active: boolean) => void>()
  private active = true
  get isActive(): boolean { return this.active && !this.disposed }
  /** Native lifecycle messages are ordered by generation, independently of replies. */
  setActivity(active: boolean, generation: number): boolean {
    if (this.disposed || !Number.isSafeInteger(generation) || generation < this.generation) return false
    if (generation === this.generation) return active === this.active
    this.generation = generation
    if (active === this.active) return true
    this.active = active
    if (!active) this.rejectPending(new NativeError('PAUSED', t('bridge.paused.unconfirmed.error')))
    for (const listener of this.activityListeners) listener(active)
    return true
  }
  subscribeActivity(listener: (active: boolean) => void): () => void {
    this.activityListeners.add(listener)
    return () => { this.activityListeners.delete(listener) }
  }
  private rejectPending(error: NativeError): void {
    for (const pending of this.pending.values()) { clearTimeout(pending.timer); pending.reject(error) }
    this.pending.clear()
  }
  constructor(private post: (message: unknown) => void, private timeout = 10000, initiallyActive = true) { this.active = initiallyActive }
  request<T>(type: string, payload: object = {}): Promise<T> {
    if (this.disposed) return Promise.reject(new NativeError('UNAVAILABLE', t('bridge.closed.error')))
    if (!this.active) return Promise.reject(new NativeError('PAUSED', t('bridge.paused.error')))
    if (this.pending.size >= 64) return Promise.reject(new NativeError('BUSY', t('bridge.busy.error')))
    const id = `ui-${++this.counter}`
    const message = { version: 1, id, type, payload }
    try {
      if (new TextEncoder().encode(JSON.stringify(message)).length > 262144) return Promise.reject(new NativeError('PAYLOAD_TOO_LARGE', t('bridge.tooLarge.error')))
    } catch { return Promise.reject(new NativeError('INVALID_MESSAGE', t('bridge.encode.error'))) }
    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => { this.pending.delete(id); reject(new NativeError('UNCONFIRMED', t('bridge.unconfirmed.error'))) }, this.timeout)
      this.pending.set(id, { resolve: resolve as (value: unknown) => void, reject, timer })
      try { this.post(message) } catch { clearTimeout(timer); this.pending.delete(id); reject(new NativeError('UNAVAILABLE', t('bridge.disconnected.error'))) }
    })
  }
  receive(message: unknown): void {
    if (!this.isActive || !message || typeof message !== 'object') return
    const value = message as Record<string, unknown>
    if (value.version !== 1) { for (const listener of this.errors) listener(new NativeError('INVALID_MESSAGE', t('bridge.version.error'))); return }
    if (typeof value.id === 'string') {
      const pending = this.pending.get(value.id)
      if (!pending || typeof value.ok !== 'boolean') return
      this.pending.delete(value.id); clearTimeout(pending.timer)
      if (value.ok && 'result' in value && !('error' in value)) pending.resolve(value.result)
      else {
        const error = value.error as Partial<BridgeError> | undefined
        pending.reject(new NativeError(error?.code ?? 'INVALID_MESSAGE', error?.message ?? t('bridge.invalid.error'), error?.fields ?? []))
      }
    } else if (typeof value.type === 'string' && value.type.startsWith('pad')) {
      const event = padEvent(value)
      if (!event) return
      if (event.type === 'padMode') this.padActive = event.payload.active
      // UNIFY: while a field is edited the mode is off (ordinary mappings) but confirm / back still come; the pad
      // layer takes them only if it is in fact editing. Everything else that arrives with the mode off is dropped.
      else if (!this.padActive && !(event.type === 'pad' && (event.payload.key === 'confirm' || event.payload.key === 'back'))) return
      for (const listener of this.padListeners) listener(event)
    } else if ((value.type === 'status' && status(value.payload)) || (value.type === 'liveInput' && live(value.payload))) {
      for (const listener of this.listeners) listener(value as unknown as NativeEvent)
    }
  }
  subscribe(listener: (event: NativeEvent) => void): () => void { this.listeners.add(listener); return () => { this.listeners.delete(listener) } }
  /** The controller's navigation (spec §7.1): `padMode`, `pad`, `padScroll`. */
  onPad(listener: (event: PadEvent) => void): () => void { this.padListeners.add(listener); return () => { this.padListeners.delete(listener) } }
  subscribeErrors(listener: (error: NativeError) => void): () => void { this.errors.add(listener); return () => { this.errors.delete(listener) } }
  dispose(): void {
    this.disposed = true
    this.rejectPending(new NativeError('UNAVAILABLE', t('bridge.disposed.error')))
    this.listeners.clear(); this.errors.clear(); this.activityListeners.clear(); this.padListeners.clear()
  }
}
const post = (channel: 'dsControl' | 'dsControlLifecycle', message: unknown): boolean => {
  const handler = window.webkit?.messageHandlers?.[channel], view = window.chrome?.webview
  if (handler) handler.postMessage(message)
  else if (view) view.postMessage({ channel, message })
  else return false
  return true
}
export const nativeBridge = new BridgeClient(message => {
  if (!post('dsControl', message)) throw new Error('No native transport')
}, 10000, false)
if (typeof window !== 'undefined') {
  const pageID = window.__dsControlPageID
  window.__dsControl = {
    receive: message => nativeBridge.receive(message),
    activity: (active, generation, identity) => ({ pageID: identity, generation, active,
      applied: typeof pageID === 'string' && identity === pageID && nativeBridge.setActivity(active, generation) })
  }
  if (typeof pageID === 'string') post('dsControlLifecycle', { type: 'ready', pageID })
}
