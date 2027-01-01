import type { Catalog, Slot } from '../contracts'
import { systemGestureCatalog } from '../contracts/input'
import { t } from '../i18n'

/** Native may have localized the catalog for a controller that has since left.
 * Re-read only device-specific stock labels. Never rewrite a draft, action ID,
 * user profile, macro, or app-provided label by doing string replacement. */
export function controllerCatalog(catalog: Catalog, xbox: boolean): Catalog {
  const copy = (key: string, original: string): string => {
    if (!t.has('xbox.copy', key)) return original
    const alternative = t.of('xbox.copy', key)
    if (xbox) return alternative
    return original === alternative ? t.of('app.config', key.slice('app.config.'.length)) : original
  }
  const slot = (item: Slot): Slot => {
    const name = `app.config.catalog.${item.id}.name`
    if (t.has('xbox.copy', name)) return { ...item, label: copy(name, item.label) }
    // Single legends such as L1 are emitted as literal physical names by the
    // original catalog. Its descriptors must remain unchanged in saved files.
    const pad = item.id === 'home' ? 'ps' : item.id
    if (!t.has('xbox.copy.keycap.pad', `${pad}.name`)) return item
    const alternative = t.of('xbox.copy.keycap.pad', `${pad}.name`)
    return xbox || item.label === alternative ? { ...item, label: t.of('keycap.pad', `${pad}.name`) } : item
  }
  const system = systemGestureCatalog(catalog)
  return {
    ...catalog,
    baseSlots: catalog.baseSlots.map(slot),
    macroSlots: catalog.macroSlots.map(slot),
    ...(catalog.selfProfile && { selfProfile: { ...catalog.selfProfile, baseSlots: catalog.selfProfile.baseSlots.map(slot) } }),
    parameters: catalog.parameters.map(item => ({ ...item, label: copy(`app.config.input.${item.path}.label`, item.label) })),
    settings: catalog.settings?.map(item => ({ ...item, label: copy(`app.config.${item.path.replace(/^parameters\./, 'input.')}.label`, item.label) })),
    readOnlyGestures: catalog.readOnlyGestures.map(item => ({
      ...item, label: copy(`app.config.input.${item.id}.label`, item.label),
      description: copy(`app.config.input.${item.id}.hint`, item.description),
    })),
    ...(system.length && { systemGestures: system.map(item => ({
      ...item, description: copy(`app.config.input.gesture.${item.action.replace(/^system_|:.*$/g, '')}.hint`, item.description),
    })) }),
  }
}
