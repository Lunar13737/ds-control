// UNIFY · 翻页条（docs/ui-rules.md §积木 › 翻页）。顶上的页签和一页里的小分页是同一个组件，只差 `level`：
//   page    顶上页签，L1 / R1（键盘 Q / E）
//   section 小分页，L2 / R2（键盘 [ ]）
// 行为完全一样：两头是键帽，按一下就翻，两头循环；条本身是一站，停在上面 ← → 换页（走到头也循环），↓ 或 ✕ 进入这一页
// 上次停的位置。走法在 pad/engine.ts，这里只管画和点。
// TASTE-401（design.md §3.5）：页签选中的是一块板色斜片，翻页时滑过去（300ms，和内容滑入同一个节奏）；小分页带自己的一块
// 底色（板滑到它身后时是板被切掉一个缺口），选中的是字加一条底线（SHAPE-03）。样式在 tabs.css。
import { createContext, useContext, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import type { Glyph } from '../pad/controls'
import { KeyGlyph } from '../components/input-icons/KeyGlyph'
import { t } from '../i18n'
import { Button } from './buttons'
import './tabs.css'
import './sectionsEnd.css'

export interface Tab<T extends string> { id: T; name: ReactNode; icon?: ReactNode }

/** 翻页条两头的键帽：画此刻翻页的那个键（206）；按它翻，鼠标点它也翻。焦点不停在它上面。 */
export function Keycap({ glyph, label, disabled, onPress }: { glyph: Glyph; label: string; disabled?: boolean; onPress: () => void }) {
  return <button type="button" className="pad-keycap" tabIndex={-1} data-pad-skip="" aria-label={label} title={label} disabled={disabled} onClick={onPress}><KeyGlyph glyph={glyph} /></button>
}

/** Where the selected tab is inside its list, for the plate that slides under it. */
function usePlate(list: React.RefObject<HTMLDivElement | null>, value: string, count: number) {
  const [at, setAt] = useState<{ left: number; width: number } | null>(null)
  useLayoutEffect(() => {
    const element = list.current
    if (!element) return
    const measure = () => {
      const tab = element.querySelector<HTMLElement>('[role="tab"][aria-selected="true"]')
      setAt(tab ? { left: tab.offsetLeft, width: tab.offsetWidth } : null)
    }
    measure()
    const watch = new ResizeObserver(measure)
    watch.observe(element)
    return () => watch.disconnect()
  }, [list, value, count])
  return at
}

export function TabBar<T extends string>({ level, label, tabs, value, onChange }: { level: 'page' | 'section'; label: string; tabs: readonly Tab<T>[]
  /** The open tab; one that is not in `tabs` (a page opened from elsewhere, like 诊断) selects none. */
  value: T | string; onChange: (next: T) => void }) {
  const list = useRef<HTMLDivElement>(null)
  const at = tabs.findIndex(tab => tab.id === value), single = tabs.length < 2
  const turn = (step: -1 | 1) => { if (!single) onChange(tabs[at < 0 ? (step > 0 ? 0 : tabs.length - 1) : (at + step + tabs.length) % tabs.length].id) }
  const plate = usePlate(list, String(value), tabs.length)
  const page = level === 'page'
  return <div className={page ? 'b-tabbar pad-tabbar' : 'b-sectionbar pad-sectionbar'} data-level={level} {...(page ? { 'data-pad-tabs': '' } : { 'data-pad-sections': '' })}>
    <Keycap glyph={page ? 'tabPrev' : 'sectionPrev'} label={t('tabs.previous.action')} disabled={single} onPress={() => turn(-1)} />
    <div ref={list} role="tablist" aria-label={label} className={page ? 'b-tabbar-tabs pad-tabbar-tabs' : 'b-sectionbar-tabs pad-sectionbar-tabs'}>
      {plate && <i className="b-tab-plate" aria-hidden="true" style={{ left: plate.left, width: plate.width }} />}
      {tabs.map(tab => <button key={tab.id} type="button" role="tab" data-tab={tab.id} aria-selected={tab.id === value} tabIndex={tab.id === value || (at < 0 && tab === tabs[0]) ? 0 : -1} onClick={() => onChange(tab.id)}>
        <span className="b-tab-label">{tab.icon}{tab.name}</span>
      </button>)}
    </div>
    <Keycap glyph={page ? 'tabNext' : 'sectionNext'} label={t('tabs.next.action')} disabled={single} onPress={() => turn(1)} />
  </div>
}

/** 每条小分页条上次停在哪一页：换页签、进出教程（整页重新挂上）回来还在原来那页，像游戏菜单。 */
const lastSection = new Map<string, string>()
/** 测试之间清掉（模块级的记忆会跨测试留下来）。 */
export const forgetSections = () => lastSection.clear()
/** Where a section bar opens next time it mounts (another page sending the user to a group). */
export const rememberSection = (name: string, section: string) => { lastSection.set(name, section) }
/** The small page a bar last showed, if it has been turned (REFIT: to open there again after a restart). */
export const rememberedSection = (name: string): string | null => lastSection.get(name) ?? null

export function useSection<T extends string>(name: string, sections: readonly T[]): [T, (next: T) => void] {
  const [value, setValue] = useState<T>(() => (lastSection.get(name) as T | undefined) ?? sections[0])
  const choose = (next: T) => { lastSection.set(name, next); setValue(next) }
  return [sections.includes(value) ? value : sections[0], choose]
}

/**
 * 一页里的小分页：条 + 各页的内容。别的页只是藏起来（hidden），不卸掉：翻回来焦点落在上次停的地方，
 * 搜索、排序、展开的行也都还在。
 */
/** R3-18: every section stays mounted while another is open. A section that puts something on the whole window (工坊 ›
 *  主题 wears the theme it shows; a footer draft) asks whether it is the one open. Outside `Sections`: always. */
const SectionShown = createContext(true)
export const useSectionShown = (): boolean => useContext(SectionShown)

export function Sections<T extends string>({ label, sections, value, onChange, panels, reset, end, hideBar }: {
  label: string; value: T; onChange: (next: T) => void; panels: Record<T, ReactNode>
  /** A draft on an unavailable device stays mounted but cannot be reached from the bar or pad. */
  sections: readonly (Tab<T> & { hidden?: boolean })[]
  /** AC-SAFE: the open section's own 恢复默认, at the end of its bar (what it puts back is the page's). */
  reset?: { label: string; onReset: (section: T) => void; disabled?: boolean }
  /** TASTE-403: a mark at the right end of the bar that holds for every section (the keys page's 「方案 全局」). */
  end?: ReactNode
  /** blocks-bench-lab: the bar is put away (a scene full screen); every panel stays mounted, so nothing on the others is lost. */
  hideBar?: boolean
}) {
  const tabs = sections.filter(section => !section.hidden)
  return <>
    {hideBar ? null : reset || end ? <div className="b-sections-bar">
      <TabBar level="section" label={label} tabs={tabs} value={value} onChange={onChange} />
      {/* Both stand at the right end on a strip of the page's paper (sectionsEnd.css): a slab may be under them, and ink
          on a slab of the ink's own colour (混凝土) cannot be read. */}
      {(reset || end) && <div className="b-sections-end">
        {reset && <Button kind="quiet" disabled={reset.disabled} onClick={() => reset.onReset(value)}>{reset.label}</Button>}
        {end}
      </div>}
    </div> : <TabBar level="section" label={label} tabs={tabs} value={value} onChange={onChange} />}
    {sections.map(section => {
      const shown = !section.hidden && section.id === value
      return <div key={section.id} className="pad-section" data-pad-section={section.id} role="tabpanel" aria-label={typeof section.name === 'string' ? section.name : section.id} hidden={!shown}>
        <SectionShown.Provider value={shown}>{panels[section.id]}</SectionShown.Provider>
      </div>
    })}
  </>
}
