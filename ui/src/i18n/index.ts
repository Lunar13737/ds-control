// UNIFY: every user-visible string comes from `locales/<language>.json` by key (docs/ui-rules.md §文字).
// The app (`Sources/ds-pad/Localization.swift`) reads the same files and follows the same rules.
import source from '../../../locales/zh-Hans.json'
import { isXbox } from '../core/controllerFamily'
import { hostSystem } from '../core/hostKeys'

export const sourceLanguage = 'zh-Hans'
export type TextKey = keyof typeof source
/** What fills a `{name}`; nothing (`null`, `undefined`, `false`) fills it with nothing. */
export type TextValues = Record<string, string | number | null | undefined | false>
type Table = Record<string, string>

const files = import.meta.glob<Table>('../../../locales/*.json', { eager: true, import: 'default' })
export const tables: Record<string, Table> = Object.fromEntries(Object.entries(files).map(([path, table]) => [path.split('/').pop()!.replace(/\.json$/, ''), table]))

/** A language whose file has every key of the source language. Only these are picked, as in the app
 * (`L10n.isComplete`): a partial file would show some lines in it and the rest in Chinese. */
export function isComplete(table: Table, fallback: Table = tables[sourceLanguage] ?? {}): boolean {
  return Object.keys(fallback).every(key => key.includes('#') || key in table)
}
export const completeLanguages = () => Object.keys(tables).filter(name => name === sourceLanguage || isComplete(tables[name]))

/** The first preferred language that has a file: exact tag, then its base (`en-US` → `en`, `zh-CN` → `zh-Hans`). */
export function pickLanguage(preferred: readonly string[], available: readonly string[] = completeLanguages()): string {
  for (const tag of preferred) {
    if (available.includes(tag)) return tag
    const base = tag.split('-')[0]
    const match = available.find(name => name === base) ?? available.find(name => name.split('-')[0] === base)
    if (match) return match
  }
  return sourceLanguage
}

/** TASTE-703: 设置 › 通用 › 语言 (`appearance.language`): `zh-Hans` or `en` locks the language, `system` follows the Mac.
 *  The page keeps the lock it last saw, so it starts in that language before the configuration arrives. */
const lockKey = 'ds-control.language'
const storedLock = () => { try { return globalThis.localStorage?.getItem(lockKey) ?? null } catch { return null } }
const systemLanguages = () => typeof navigator === 'undefined' ? [] : navigator.languages?.length ? [...navigator.languages] : [navigator.language]
/** The lock first, then the system's: a lock to a language that is not complete yet falls back along the system's. */
export const preferredLanguages = (lock: string | null, system: readonly string[]) => lock && lock !== 'system' ? [lock, ...system] : [...system]

/** TASTE-703 (fix-language-loop): what the App's window tells the page before any of its scripts run
 *  (`AppWindowLanguage` in Sources/DSRuntime/AppWindow.swift): the lock to start in, and the lock the page last asked to
 *  start again in. In the App the page's web storage is new on every load, so this is what survives a restart. */
type Handed = { lock: string; asked: string | null; at: string | null }
const handed = (): Handed | null => {
  const value = (globalThis as { __dsControlLanguage?: Partial<Handed> }).__dsControlLanguage
  return value && typeof value.lock === 'string'
    ? { lock: value.lock, asked: typeof value.asked === 'string' ? value.asked : null, at: typeof value.at === 'string' ? value.at : null } : null
}
/** A browser (the preview) restarts at `?language=<lock>`, which is how it remembers what it asked for. */
const askedInAddress = () => { try { return new URLSearchParams(globalThis.location?.search ?? '').get('language') } catch { return null } }
const inAddress = (name: string) => { try { return new URLSearchParams(globalThis.location?.search ?? '').get(name) } catch { return null } }
/** A place in the app, as it travels across the restart: `page/section/setting`, each part a plain name. */
const placePattern = /^[A-Za-z0-9._-]{1,48}(\/[A-Za-z0-9._-]{0,48}){0,2}$/
/**
 * REFIT (语言原地换): where the player was when the page started again for another language — the page, its small page
 * and the row in focus — so the new page opens there and not on the home page. Null on an ordinary start.
 */
export function startPlace(): { page: string; section: string | null; setting: string | null } | null {
  const at = handed()?.at ?? inAddress('at')
  if (!at || !placePattern.test(at)) return null
  const [page, section, setting] = at.split('/')
  return { page, section: section || null, setting: setting || null }
}
/** The App's word first, then the address the page started again at, then what this page kept. */
const startLock = () => handed()?.lock ?? askedInAddress() ?? storedLock()

let language = pickLanguage(preferredLanguages(startLock(), systemLanguages()))
export const currentLanguage = () => language
/** Tests pin the language; the app follows the system. */
export function setLanguage(next: string) { language = tables[next] ? next : sourceLanguage }
/** The configuration's lock has arrived: keep it, and say whether the page must start again to show another language
 *  (much of the interface reads its text once, when it is built). */
export function lockLanguage(lock: string | undefined): boolean {
  try { if (lock && lock !== 'system') globalThis.localStorage?.setItem(lockKey, lock); else globalThis.localStorage?.removeItem(lockKey) } catch { /* private mode */ }
  return pickLanguage(preferredLanguages(lock ?? null, systemLanguages())) !== language
}

/**
 * Start the page again in `lock`'s language (after `lockLanguage` said it must). At most once for the same lock: a page
 * that was already started again for it and still shows another language stays as it is and says so on the console,
 * instead of starting again for ever (rc1: the App's page kept no storage, so every start was in the system's language
 * and asked again). Returns whether it went.
 */
export function restartInLanguage(lock: string | undefined, go: (address: string) => void = address => globalThis.location.replace(address), at?: string | null): boolean {
  const value = lock && lock !== 'system' ? lock : 'system'
  if ((handed()?.asked ?? askedInAddress()) === value) {
    console.error(`[i18n] started again for the language lock ${value}, still showing ${language}: staying as it is`)
    return false
  }
  const address = new URL(globalThis.location.href)
  // The place rides along (`startPlace`), so the new page opens where this one was.
  address.search = `?language=${encodeURIComponent(value)}${at && placePattern.test(at) ? `&at=${encodeURIComponent(at)}` : ''}`
  go(address.href)
  return true
}

const plural = (count: number) => { try { return new Intl.PluralRules(language).select(count) } catch { return 'other' } }

/**
 * The text for `key` in the current language, else in Chinese, else the key itself; `{name}` filled from `values`.
 * XP-118: in each language `key@mac` / `key@win` (the host's system, core/hostKeys) comes before `key`, and a numeric
 * `count` picks `#one` / `#other` within either; the App's `L10n.resolve` is the same rule.
 */
export function translate(key: string, values?: TextValues): string {
  const table = tables[language] ?? {}, fallback = tables[sourceLanguage] ?? {}
  const form = typeof values?.count === 'number' ? `#${plural(values.count)}` : null
  // Override only known dictionary keys. Never substitute inside user text, macro names, or payloads.
  if (isXbox() && t.has('xbox.copy', key)) key = `xbox.copy.${key}`
  const own = `${key}@${hostSystem()}`
  const names = form ? [own + form, own, key + form, key] : [own, key]
  const found = (from: Table) => names.find(name => name in from)
  const hit = found(table), text = hit !== undefined ? table[hit] : (fallback[found(fallback) ?? ''] ?? key)
  return values ? text.replace(/\{(\w+)\}/g, (whole, name: string) => name in values ? String(values[name] ?? '').replace(/^false$/, '') : whole) : text
}

/** `t('wheel.settings.confirm.label')`; `t.of('light.state', id)` for one of a family of keys (`light.state.<id>`). */
export const t = Object.assign((key: TextKey, values?: TextValues) => translate(key, values), {
  of: (prefix: string, id: string, values?: TextValues) => translate(`${prefix}.${id}`, values),
  /** Whether the family has this member (an id the dictionary does not know shows as itself). */
  has: (prefix: string, id: string) => `${prefix}.${id}` in (tables[sourceLanguage] ?? {}),
})
