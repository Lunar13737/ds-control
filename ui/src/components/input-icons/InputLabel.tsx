import { Fragment } from 'react'
import { slotInput } from '../../contracts'
import { inputSymbol, keySymbol, mouseSymbols, slotSymbol, type SymbolInfo } from './registry'
import { t } from '../../i18n'
import { useXbox } from '../../core/controllerFamily'
import { PadKey } from './KeyGlyph'

/**
 * REFIT: a preset icon (public/input-icons) drawn as a mask in the text's colour. The files are white shapes; as
 * pictures they vanished on a light surface. As a mask the same icon reads on the paper, the slab, a card and a focus.
 */
function SymbolIcon({ icon }: { icon: string }) {
  const url = `url("${import.meta.env.BASE_URL}input-icons/${icon}")`
  return <i className="input-symbol-icon" aria-hidden="true" style={{ maskImage: url, WebkitMaskImage: url }} />
}

export function SymbolLabel({ symbol, large = false }: { symbol: SymbolInfo; large?: boolean }) {
  return <span className={`input-symbol${large ? ' input-symbol-large' : ''}`} title={symbol.alias ? `${symbol.label} · ${symbol.alias}` : symbol.label}>
    {symbol.icon && <SymbolIcon icon={symbol.icon} />}
    {symbol.pad && <span aria-hidden="true"><PadKey id={symbol.pad} /></span>}
    <span>{symbol.label}</span>
  </span>
}
export function InputLabel({ id, large = false }: { id: string; large?: boolean }) {
  useXbox()
  return <SymbolLabel symbol={inputSymbol(id)} large={large} />
}
export function SlotLabel({ id, label, group }: { id: string; label: string; group: 'base' | 'macro' }) {
  useXbox()
  const known = Object.hasOwn(slotInput, id)
  return <span className="input-chord" title={group === 'macro' ? t('combo.l1.hint') : undefined}>
    {group === 'macro' && <><InputLabel id="leftShoulder" /><span aria-hidden="true">+</span><span className="sr-only">{t('combo.and.label')}</span></>}
    <SymbolLabel symbol={slotSymbol(id, label)} />
    {known && ['options','optionsHold','touchpad','touchpadHold'].includes(id) && <span>{id.endsWith('Hold') ? t('combo.long.label') : t('combo.short.label')}</span>}
  </span>
}
export function ShortcutLabel({ plan }: { plan: { keyCodes: readonly number[] } }) {
  const symbols = plan.keyCodes.map(keySymbol)
  return <span className="input-chord" title={t('combo.chord.label')}>{symbols.map((symbol, index) => <Fragment key={index}>
    {index > 0 && <span>+</span>}{/* A letter's icon is that same letter in a box: said once. */}
    <SymbolLabel symbol={symbol.label.length === 1 ? { ...symbol, icon: undefined } : symbol} />
  </Fragment>)}</span>
}
export function PageScrollHint({ id }: { id: string | null }) {
  return id && /^rightStick(Up|Down|Left|Right)$/.test(id)
    ? <span className="fixed-input-hint"><SymbolLabel symbol={{ ...mouseSymbols.scroll, label: t('input.scroll.hint') }} /></span> : null
}
