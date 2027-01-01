import type { Catalog, Config } from '../contracts'
import { letGo } from './feels'
import { same, selfApp } from './profiles'

/** Reset only the three tables edited on the controller and combo boards.
 * The caller validates the resulting draft and decides when to apply it. */
export function resetKeyBindings(config: Config, defaults: Config, scope: string | null, self: Catalog['selfProfile']): Config {
  const next = structuredClone(config)
  if (scope === null) {
    next.base = structuredClone(defaults.base)
    next.macro = structuredClone(defaults.macro)
    if (defaults.triggers) next.triggers = structuredClone(defaults.triggers)
    else delete next.triggers

    // The shipped combos can name a sample macro the user has deleted.
    // Supply missing dependencies only, keeping edited plans and the trash.
    for (const table of [next.base, next.macro, next.triggers ?? {}]) {
      for (const action of Object.values(table)) {
        if (!Object.hasOwn(next.macros, action) && Object.hasOwn(defaults.macros, action)) {
          next.macros[action] = structuredClone(defaults.macros[action])
        }
      }
    }
  } else {
    // A stale selection must never become a Global reset or create a new app.
    if (!next.apps || !Object.hasOwn(next.apps, scope) || scope === selfApp && !self) return config
    const layer = next.apps[scope]
    delete layer.base
    delete layer.macro
    delete layer.triggers
    // The editor shows the app's own navigation keys. withoutSelf strips
    // these again on the way out, leaving just the other profile settings.
    if (scope === self?.id && self.defaults.base) layer.base = structuredClone(self.defaults.base)
  }
  // Use the same lifetime rules as one binding edit for private keyboard
  // plans and feedback. A shortcut still used by a wheel or profile survives.
  return same(config, next) ? config : letGo(config, next, defaults)
}
