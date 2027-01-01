import { useXbox } from '../core/controllerFamily'
// R3-09 · 键位页的外观 (design.md §3.13 E). A horizontal sheet on the page area's lower edge, two rows one line high:
// the themes (the workshop's rack, R3-08; its last place goes to 工坊 › 主题), then the shell colours and 「跟着手柄转」.
// Here it is dressing, not editing: the theme the focus comes to is worn at once, and ○ leaves the last one on.
// While it is open the controller moves up out of its way (`onOpen`, KeyOverview).
import { useEffect, useRef } from 'react'
import { SlidersHorizontal } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { Inline, Popover, SwatchField, Switch } from '../blocks'
import { ThemeRack } from '../blocks/themeRack'
import { useOpenWorkshop } from '../workshop/navigation'
import { storedTheme } from '../theme'
import { themeEntries } from '../theme/entries'
import { t } from '../i18n'

/** The shell colours Sony sells. */
export const shellPresets = [
  { id: 'white', name: t('color.shell.white.name'), value: '#ffffff' }, { id: 'black', name: t('color.shell.black.name'), value: '#34363d' },
  { id: 'blue', name: t('color.shell.blue.name'), value: '#4f7fe0' }, { id: 'red', name: t('color.shell.red.name'), value: '#d8433b' },
  { id: 'pink', name: t('color.shell.pink.name'), value: '#f08cb5' }, { id: 'purple', name: t('color.shell.purple.name'), value: '#8a63d2' },
  { id: 'camo', name: t('color.shell.camo.name'), value: '#8d9488' },
] as const

/** How long the focus rests on a theme before it is worn: a held arrow running along the rack wears only where it stops. */
const WEAR_AFTER = 120

export function ScenePalette({ model, onOpen }: { model: Pick<DSControlModel, 'appearance' | 'setAppearance' | 'envelope' | 'snapshot' | 'wearTheme'>
  onOpen?: (panel: DOMRect | null) => void }) {
  const xbox = useXbox()
  const { shell, follow } = model.appearance
  const preset = shellPresets.find(colour => colour.value === shell)
  const block = model.envelope?.config.theme
  const worn = model.snapshot?.theme ?? storedTheme(block)
  const openWorkshop = useOpenWorkshop()
  const timer = useRef(0)
  useEffect(() => () => window.clearTimeout(timer.current), [])
  const wear = (id: string) => {
    window.clearTimeout(timer.current)
    if (id !== worn.id) timer.current = window.setTimeout(() => void model.wearTheme(id), WEAR_AFTER)
  }
  return <Popover across label={t('scene.palette.label')} onOpen={onOpen}
    head={<><span>{t('scene.palette.title')}</span><span className="scene-current-colour"><i style={{ background: shell }} />{preset ? preset.name : t('scene.palette.custom.name')}</span></>}
    rows={[
      <ThemeRack key="themes" label={t('scene.palette.themes.label')} themes={themeEntries(block)} looking={worn.id} worn={worn.id} onLook={wear} onPick={wear}
        end={openWorkshop ? { label: t('scene.palette.workshop.action'), icon: <SlidersHorizontal size={22} />, onPress: () => openWorkshop({ tool: 'theme' }) } : undefined} />,
      <><SwatchField named label={t('scene.palette.colors.label')} colors={shellPresets} value={shell} onCommit={colour => model.setAppearance({ shell: colour })} />
        {!xbox && <Inline><span>{t('scene.follow.action')}</span><Switch label={t('scene.follow.action')} checked={follow} onChange={next => model.setAppearance({ follow: next })} /></Inline>}</>,
    ]} />
}
