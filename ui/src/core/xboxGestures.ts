import { isKeyPlan, type Config } from '../contracts/config'
import { parseCombo } from './combos'

/**
 * The configuration part of ConnectionRuntime.viewVoiceTarget. Supply an
 * effective profile if the caller is showing one. Runtime ownership and
 * permissions still decide whether a press can start a recording.
 */
export function canUseViewDictation(config: Config): boolean {
  const plan = config.macros.dictation
  if (config.base.create !== 'shift_tab' || config.base.touchpadHold !== 'dictation' ||
      !isKeyPlan(plan) || plan.mode !== 'hold') return false
  const usesView = (key: string) => {
    const { prefix, inputs } = parseCombo(key)
    return prefix.includes('create') || inputs.includes('create')
  }
  return !Object.keys(config.triggers ?? {}).some(usesView) &&
    !Object.entries(config.input?.gestures ?? {}).some(([key, action]) => action !== 'none' && usesView(key))
}

/** Keep Sony touch regions intact on disk but out of Xbox gesture choices. */
export const hasTouchZone = (key: string) => /touchpad(?:Q[1-4]|Left|Right)/.test(key)

/** When the pair overlaps, native emergency stop takes priority over any mapping. */
export function isXboxStop(key: string): boolean {
  const { gesture, prefix, inputs } = parseCombo(key)
  const both = (held: string[]) => held.includes('create') && held.includes('options')
  if (gesture === 'seq') return inputs.some(id => both([...prefix, id]))
  return (gesture === 'chord' || gesture === 'hold') && both(inputs)
}
