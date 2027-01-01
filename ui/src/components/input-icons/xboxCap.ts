import { isXbox } from '../../core/controllerFamily'
import { t } from '../../i18n'
import { xboxPadId, xboxPath } from './xboxGlyph'
import keyTable from './keys.json'

// Keep the upstream symbols, including the short direction arrows, in one
// table for combo sentences and plain-text hints. Button IDs never change.
const symbols = Object.fromEntries(Object.entries(keyTable.keys).flatMap(([id, key]) => 'symbol' in key ? [[id, key.symbol]] : []))

export function padSymbol(id: string): string | undefined {
  return xboxCap(id) ?? (Object.hasOwn(symbols, id) ? symbols[id] : undefined)
}

/** Key names for plain text. Keep the short direction arrows in combo sentences. */
export function xboxCap(id: string): string | undefined {
  if (!isXbox() || !xboxPath(id) || ['up', 'down', 'left', 'right'].includes(id)) return undefined
  return t.of('keycap.pad', `${xboxPadId(id)}.name`)
}
