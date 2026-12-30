// 认控件，和每种控件在提示条上写什么（规范第 3 节每个组件的「键」，3.12）。
import type { PadFocusKind } from './protocol'
import { t } from '../i18n'

export type ControlKind = 'value' | 'tab' | 'segment' | 'button' | 'switch' | 'select' | 'option' | 'number' | 'slider' | 'text' | 'group' | 'menuitem' | 'practice' | 'widget'

/** 能停焦点的东西。`[data-pad-group]` 是「一站」（3D 手柄等），进去才在里面走。 */
export const focusableSelector = [
  'button', 'a[href]', 'summary', 'textarea', 'input:not([type="hidden"])',
  '[role="tab"]', '[role="switch"]', '[role="option"]', '[role="menuitem"]', '[role="menuitemradio"]', '[role="menuitemcheckbox"]',
  '[contenteditable="true"]', '[tabindex]:not([tabindex="-1"])', '[data-pad-group]',
].join(', ')

const textTypes = new Set(['', 'text', 'search', 'url', 'email', 'tel', 'password'])
export const isTextField = (element: Element | null): element is HTMLElement => !!element && (
  element.tagName === 'TEXTAREA' || (element as HTMLElement).isContentEditable || element.getAttribute('contenteditable') === 'true' ||
  (element.tagName === 'INPUT' && textTypes.has((element as HTMLInputElement).type) && !isNumberField(element)))
/** UNIFY：积木里的输入框（blocks/fields.tsx）。文本、多行、整数、小数走同一个「编辑中」。 */
export const isField = (element: Element | null): element is HTMLInputElement | HTMLTextAreaElement => !!element && ['text', 'multiline', 'integer', 'decimal'].includes(element.getAttribute('data-field') ?? '')
/** 还没换成积木的旧数字框（拿起来 ← → 改值）；积木的数字框不算。 */
export const isNumberField = (element: Element | null): element is HTMLInputElement => !!element && element.tagName === 'INPUT' && !isField(element) && (
  (element as HTMLInputElement).type === 'number' || ['decimal', 'numeric'].includes(element.getAttribute('inputmode') ?? ''))
export const isDisabled = (element: Element) => (element as HTMLButtonElement).disabled === true || element.getAttribute('aria-disabled') === 'true' || element.getAttribute('data-disabled') !== null && element.getAttribute('data-disabled') !== 'false'

/** 顶上页签所在的那一排（3.1）；别的 tablist 当分段选择（3.6）。 */
export const mainTabs = (root: ParentNode = document) => root.querySelector<HTMLElement>('[data-pad-tabs]')
/** UNIFY：翻页条——顶上页签（data-pad-tabs）和小分页（data-pad-sections）是同一种东西，行为一样。 */
/**
 * PF-01: a page turns to one of its own sections and hands the focus to that tab on the section bar (the row pressed is
 * gone with its panel). Called as the page asks for the turn; the focus moves once the new section is drawn.
 */
export const focusSectionTab = (id: string, root: ParentNode = document) => void setTimeout(() => {
  const tabs = root.querySelectorAll<HTMLElement>('[data-pad-page] [data-pad-sections] [data-tab]')
  Array.from(tabs).find(tab => tab.dataset.tab === id)?.focus()
})
export const tabBarOf = (element: Element | null) => element?.closest<HTMLElement>('[data-pad-tabs], [data-pad-sections]') ?? null

export function kindOf(element: Element | null): ControlKind {
  if (!element) return 'button'
  const role = element.getAttribute('role')
  if (element.hasAttribute('data-pad-group')) return 'group'
  if (element.hasAttribute('data-pad-widget')) return 'widget'
  // TASTE-204：选项行。← → 直接改值（engine 发 `padadjust`），✕ 照行自己说的做（data-pad-adjust）。
  if (element.hasAttribute('data-pad-adjust')) return 'value'
  if (element.getAttribute('data-pad-keyboard') === 'native' && element.hasAttribute('tabindex')) return 'practice'
  if (role === 'tab') return tabBarOf(element) ? 'tab' : 'segment'
  if (element.closest('[data-pad-segments]')) return 'segment'
  if (role === 'option') return 'option'
  if (role === 'combobox') return 'select'
  if (role?.startsWith('menuitem')) return 'menuitem'
  if (role === 'switch' || (element as HTMLInputElement).type === 'checkbox' || (element as HTMLInputElement).type === 'radio') return 'switch'
  if ((element as HTMLInputElement).type === 'range') return 'slider'
  if (isNumberField(element)) return 'number'
  if (isTextField(element)) return 'text'
  return 'button'
}

/** 7.2 padFocus：告诉 Swift 焦点在下拉、数字还是文字上。 */
export const focusKindOf = (kind: ControlKind): PadFocusKind => kind === 'select' ? 'select' : kind === 'number' || kind === 'slider' ? 'number' : kind === 'text' ? 'text' : 'other'

export type Glyph = 'confirm' | 'back' | 'primary' | 'options' | 'lr' | 'ud' | 'down' | 'tabs' | 'triggers' | 'r2' | 'tabPrev' | 'tabNext' | 'sectionPrev' | 'sectionNext'
  /** TB-03: a page's save (□ on the controller, a button the page claims; ⌘S on the keyboard). */
  | 'save'
export type Hint = [Glyph, string]

const glyphs = new Set<Glyph>(['confirm', 'back', 'primary', 'options', 'lr', 'ud', 'down'])
/** `data-pad-hints="lr:选点;ud:调高低;confirm:抓住"`: a widget's own hints (up to five), as it is right now. */
export function widgetHints(element: HTMLElement): Hint[] | null {
  const text = element.dataset.padHints
  if (!text) return null
  return text.split(';').map(part => part.split(':')).filter(([glyph, label]) => glyphs.has(glyph as Glyph) && label)
    .map(([glyph, label]) => [glyph as Glyph, label] as Hint).slice(0, 5)
}

/** TB-03: `data-pad-keys="save:保存;primary:用这套"` on a page: keys that work wherever the focus is on it (the footer lists
 *  them after the focused control's own). */
export function pageKeys(element: HTMLElement | null): Hint[] {
  const text = element?.closest<HTMLElement>('[data-pad-keys]')?.dataset.padKeys
  if (!text) return []
  return text.split(';').map(part => part.split(':')).filter(([glyph, label]) => (glyph === 'save' || glyph === 'primary') && label)
    .map(([glyph, label]) => [glyph as Glyph, label] as Hint)
}

/** What ✕ does on a value row (TASTE-204). */
const valueConfirm: Record<string, 'pad.hint.toggle.action' | 'pad.hint.next.action' | 'pad.hint.edit.action'> = { toggle: 'pad.hint.toggle.action', next: 'pad.hint.next.action', type: 'pad.hint.edit.action' }

/** 提示条右边：当前焦点控件能用的 2–3 个键。 */
export function hintsFor(kind: ControlKind, state: { typing: boolean; editing?: boolean; inGroup: boolean; disabled: boolean; back: string; held?: boolean; row?: 'closed' | 'open'
  /** A value row: what ✕ does there (`data-pad-adjust`). */
  adjust?: string }): Hint[] {
  const back: Hint = ['back', state.back]
  if (state.disabled) return [back]
  if (state.editing) return [['confirm', t('pad.hint.confirm.action')], ['back', t('pad.hint.discard.action')]]
  if (state.typing) return [['back', t('pad.hint.endTyping.action')]]
  // 第二版：数字框、滑块要先「拿起来」才改（design-v2 第一条）。
  if (state.held) return [['lr', t('pad.hint.nudge.action')], ['confirm', t('edit.drop.action')], ['back', t('edit.restore.action')]]
  if (state.row === 'closed') return [['confirm', t('pad.hint.expand.action')], back]
  switch (kind) {
    case 'value': return [['lr', t('pad.hint.change.action')], ['confirm', t(valueConfirm[state.adjust ?? ''] ?? 'pad.hint.press.action')], back]
    case 'tab': return [['lr', t('pad.hint.turn.action')], ['down', t('pad.hint.enter.action')], back]
    case 'segment': return [['lr', t('pad.hint.move.action')], ['confirm', t('pad.hint.select.action')], back]
    case 'switch': return [['confirm', t('pad.hint.toggle.action')], back]
    case 'select': return [['confirm', t('pad.hint.expand.action')], back]
    case 'option': return [['ud', t('pad.hint.move.action')], ['confirm', t('pad.hint.select.action')], ['back', t('pad.hint.collapse.action')]]
    case 'menuitem': return [['ud', t('pad.hint.move.action')], ['confirm', t('pad.hint.select.action')], ['back', t('pad.hint.collapse.action')]]
    case 'number': case 'slider': return [['confirm', t('pad.hint.pickUp.action')], back]
    case 'text': return [['confirm', t('pad.hint.edit.action')], back]
    case 'group': return [['confirm', t('pad.hint.enter.action')], back]
    case 'practice': return [['confirm', t('pad.hint.practice.action')], back]
    case 'widget': return [['confirm', t('pad.hint.edit.action')], back]
    default: return [['confirm', state.inGroup ? t('pad.hint.select.action') : t('pad.hint.press.action')], back]
  }
}
