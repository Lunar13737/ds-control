import { isControllerFrame } from '../bridge'
import type { ControllerFrame } from '../contracts/bridge.generated'

export type XboxState = ControllerFrame & {
  admission: 'paused'|'offline'|'accessibility'|'posting'|'stop'|'unlock'|'release'|'focus'|'ready'
  layer: string; mode: string; enabled: boolean; outputBlocked: boolean; enableNonce: string; accessibility: boolean; tested: boolean; stopReady: boolean
  sources: {id: string; name: string}[]; source: string; voice: boolean; memo: boolean
  sound: boolean; ime: boolean; review: boolean; language: string; problem: string; step: number
}

export const initial: XboxState = {
  controller: { family: 'xbox', session: '', state: 'disconnected', link: '' },
  liveInput: { buttons: [], lx: 0, ly: 0, rx: 0, ry: 0, lt: 0, rt: 0 },
  admission:'offline', layer: 'base', mode: 'desktop', enabled: false, outputBlocked: false, enableNonce: '', accessibility: false, tested: false, stopReady: false,
  sources: [], source: '', voice: false, memo: false, sound: false, ime: false, review: false,
  language: '', problem: '', step: 0,
}

// Never carry pressed buttons, permissions or test results across an absent descriptor.
export function snapshot(data: Partial<XboxState>): XboxState {
  const next = { ...initial, ...data }
  if (!isControllerFrame(data)) return { ...initial, language: next.language }
  if (data.controller.family !== 'xbox' || data.controller.state !== 'connected') {
    return { ...next, admission:'offline', enabled:false, enableNonce:'', tested:false, stopReady:false, liveInput: initial.liveInput, layer:'base', mode:'desktop' }
  }
  // A connected Sony controller owns desktop output until it disconnects.
  if (next.outputBlocked) {
    next.enabled = false
    next.admission = 'paused'
  }
  if (!next.accessibility) next.admission = next.admission === 'posting' ? 'posting' : 'accessibility'
  else if (!next.tested) next.admission = 'stop'
  if (next.admission !== 'ready' || typeof next.enableNonce !== 'string' || !next.tested || !next.accessibility || next.enabled || next.step !== 4) {
    next.enableNonce = ''
  }
  return next
}
