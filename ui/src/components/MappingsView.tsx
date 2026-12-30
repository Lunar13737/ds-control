// Upstream mapping-browser layout: the two native slot groups, each as binding cards.
import { useState } from 'react'
import { Vibrate } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { Slot } from '../contracts'
import type { BindingItem } from './BindingCards'
import { SlotLabel, slotSearchText } from './input-icons'
import { fixedNotes } from './MappingInspector'
import { ComboOverview } from './CombosPanel'
import { MacroShortcuts, macroSlab } from './MacroShortcuts'
import { KeyOverview } from './KeyOverview'
import { ProfileMark, ProfilePanel, profileSlab } from './ProfileBar'
import { xboxControl } from '../bridge'
import { useXbox } from '../core/controllerFamily'
import { XboxPlanButton } from './ControllerSetup'
import { focusSectionTab } from '../pad/controls'
import { usePadHeard } from '../pad/PadLayer'
import { Button, Sections, boardSlab, useSection, useSlab } from '../blocks'
import { windowLayout } from '../shell/windowLayout'
import { selfApp } from '../core/profiles'
import { t } from '../i18n'

export const slotItems = (model: DSControlModel, group: 'base' | 'macro', slots: Slot[]): BindingItem[] => slots.map(slot => ({
  path: `${group}.${slot.id}`, label: <SlotLabel id={slot.id} label={slot.label} group={group} />, name: slot.label, search: slotSearchText(slot.id, slot.label),
  target: slot, holdAllowed: !model.envelope?.catalog.holdUnsupportedSlots?.[group]?.includes(slot.id),
  note: group === 'base' ? fixedNotes[slot.id] : slot.id === 'down' ? t('mapping.reserved.status') : undefined,
}))

/** 按键卡片：全局的格子，再加上只有 DS Control 自己才有的两个摇杆格（TSK-PAD-NATIVE）。 */
function baseItems(model: DSControlModel): BindingItem[] {
  const global = model.envelope!.catalog.baseSlots
  const own = model.baseSlots(selfApp).filter(slot => !global.some(item => item.id === slot.id))
  return [...slotItems(model, 'base', global), ...slotItems(model, 'base', own).map(item => ({ ...item, selfOnly: true }))]
}

/** TASTE-401：宏并进键位的小分页。 */
const keySections = ['pad', 'combos', 'macros', 'profile'] as const
/** The keys page's section bar (its memory key for `rememberSection`). */
export const keysBar = 'keys'

/** ST-06 (STAGE 整幅展示): 手柄 is a board, the slab over the whole page, centred on the controller's upright place.
 *  ST-07: 组合键 stands on the same board (TASTE-404's slab under the controller, `keys.slab`, is no longer drawn here). */
const keysBoard = boardSlab(frame => { const keys = windowLayout(frame.width, frame.height, { l: 0, r: 0 }).keys; return keys.padTop + keys.padH / 2 })

/** 第二版键位页：三组「手柄 · 组合键 · Profile」，L2 / R2 翻（design-v2 第二节）。 */
export function KeysPage({ model }: { model: DSControlModel }) {
  const xbox = useXbox(), heard = usePadHeard()
  const [section, setSection] = useSection(keysBar, keySections)
  const [board, setBoard] = useState<string | null>(model.profile)
  const choose = (next: typeof section, closeList?: () => void) => {
    if (next === section) return
    model.leaveKeys(() => {
      closeList?.()
      setSection(next)
      if (closeList) focusSectionTab(next)
    })
  }
  // TASTE-503: on 宏 the slab moves right, behind the chosen macro; 手柄 and 组合键 keep it under the controller.
  // REFIT: 方案 is laid out as 宏 is (the list on the paper, what it is about on the slab); PF-01: its list is narrower (240 / 210).
  useSlab(section === 'macros' ? macroSlab : section === 'profile' ? profileSlab : keysBoard)
  if (!model.envelope || !model.fullDraft) return null
  // TASTE-403：正在改哪个方案，是小分页那一行右端的一个标记；PF-01：方案分页本身就在挑方案，不放它。
  return <Sections label={t('keys.sections.label')} sections={keySections.map(id => ({ id, name: t.of('keys.section', `${id}.name`) }))} value={section} onChange={choose}
    reset={section === 'macros' ? undefined : { label: t('keys.reset.action'), disabled: model.busy || !!model.question,
      onReset: id => { void model.resetKeys(id === 'profile' ? board : model.profile) } }}
    end={section === 'profile' ? undefined : <>
      {xbox && section === 'pad' && <Button icon={<Vibrate size={16} aria-hidden="true" />} onClick={() => {
        // The grip test is the feedback. A confirm cue could interrupt it.
        heard(); xboxControl('testGrips')
      }}>{t('xbox.pulse.action')}</Button>}
      {xbox && section === 'pad' && <XboxPlanButton model={model} />}
      <ProfileMark model={model} />
    </>} panels={{
    // TASTE-501: the overview replaces the one-row-per-key list; the drawer holds every edit the list had.
    pad: <KeyOverview model={model} active={section === 'pad'} lists={{ base: baseItems(model), macro: slotItems(model, 'macro', model.envelope.catalog.macroSlots) }}
      onAll={close => choose('profile', close)} />,
    // TASTE-502: the same overview and drawer as 手柄; mounted only while shown, so one 3D scene draws at a time.
    combos: section === 'combos' ? <ComboOverview model={model} /> : null,
    macros: <MacroShortcuts model={model} />,
    // PF-01: ✕ on a profile (改键位) makes it the one edited and turns to 手柄.
    profile: <ProfilePanel model={model} onBoard={setBoard} onEdit={() => {
      setSection('pad')
      // The row pressed is gone with its page: the focus goes to 手柄 on the section bar (○ from there leaves the page, ✕ enters it).
      focusSectionTab('pad')
    }} />,
  }} />
}
