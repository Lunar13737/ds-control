import { useXbox } from '../../core/controllerFamily'
import { xboxControl } from '../../bridge'
import { usePadCue } from '../../pad/PadLayer'
// TASTE-507 · 设置 › 手柄 (the 506 table, §2.1): the controller itself — the ✕ / ○ convention, handing it to games, the
// triggers, the voice coils and the light bar. An 「选项 + 情境」 page: one list of option rows, and on the slab what the
// focused row does, its default and its range. Lists and tables (the games, each trigger use, each event's cue, each
// state's light, each App's colour) and the rarely changed items (「更多」) are one layer in, in place.
import type { SettingsSection } from '../registry'
import type { DSControlModel } from '../../hooks/useDSControl'
import { AmountRow, Button, ChoiceRow, Inline, OpenRow, OptionGroup, SettingsColumn } from '../../blocks'
import { t } from '../../i18n'
import { HandBackList } from '../../components/HandBackPanel'
import { EventTable } from '../../haptics/EventTable'
import { MaterialEditor } from '../../haptics/MaterialEditor'
import { LightAppColors, LightStateList } from '../../lights/LightSettings'
import '../../lights/lights.css'
import { TriggerAppsTable, TriggerUsesTable } from '../../triggers/TriggerUses'
import { useOpenWorkshop } from '../../workshop/navigation'
import { VoiceDriverPanel, useVoiceDriver, voiceDriverState } from '../../voice/VoiceDriver'
import '../diagrams'
import { settingRows } from '../SettingRows'
import { about } from '../context'
import { useOptionPage } from '../optionPage'

/** What people look for on the light bar: on the page itself (SETTINGS-REACH). */
const lightRows = ['light.enabled', 'light.brightness', 'light.followTheme', 'light.breathe', 'light.reactive', 'light.playerLEDs', 'light.micLED', 'light.lowBatteryPercent']
/** Light rows drawn on the page or by the light parts (one layer in); the rest go under 「更多」. */
const lightOwn = [...lightRows, 'light.states', 'light.priority', 'light.apps']
/** The voice coils' rows edited in Workshop 「音圈」 (not here), or drawn by this page itself. */
const coilOwn = ['haptics.enabled', 'haptics.feel', 'haptics.strength', 'haptics.voicing', 'haptics.materials', 'haptics.cues', 'haptics.events', 'haptics.bindings', 'haptics.appBindings']

function ControllerPage({ model }: { model: DSControlModel }) {
  const xbox = useXbox(), cue = usePadCue()
  const built = useOptionPage(model)
  const openWorkshop = useOpenWorkshop()
  const { status: driver, ask } = useVoiceDriver()
  if (!built) return null
  const { items, has, option, layer, more, rest } = built
  const rows = model.envelope!.catalog.settings
  // The voice coils' feel and strength are the native haptics state (not draft rows): they play as they change.
  const haptics = model.snapshot?.haptics
  const feel = async (next: string, strength: number) => { await model.setHaptics(next, strength); model.haptic('speech-release') }
  /** The feel and the strength's items (in the page's order: the panel starts on the first row). */
  const coil = () => {
    if (!haptics) return null
    const shipped = model.envelope!.defaults.haptics as { feel?: string; strength?: number } | undefined
    const feelName = (name: string) => t.has('haptics.feel', `${name}.name`) ? t.of('haptics.feel', `${name}.name`) : name
    items['haptics.feel'] = { about: about('haptics.feel'), diagram: 'coil', default: shipped?.feel ? feelName(shipped.feel) : undefined }
    items['haptics.strength'] = { about: about('haptics.strength'), diagram: 'coil', default: shipped?.strength !== undefined ? `${Math.round(shipped.strength * 100)}%` : undefined, range: '10–150%' }
    return <>
      <ChoiceRow setting="haptics.feel" title={t('haptics.feel.label')} value={haptics.feel} onChange={next => void feel(next, haptics.strength)}
        options={haptics.feels.map(name => ({ value: name, label: feelName(name) }))} />
      <AmountRow setting="haptics.strength" title={t('haptics.strength.label')} unit="%" value={Math.round(haptics.strength * 100)} min={10} max={150} step={5}
        onCommit={next => { if (next !== undefined) void feel(haptics.feel, next / 100) }} />
    </>
  }
  const handBack = Object.keys(model.fullDraft?.handBack ?? {}).length
  const lightOn = rows?.some(entry => entry.path.startsWith('light.'))
  const lightMore = settingRows(rows, ['light.'], lightOwn).map(entry => entry.path)
  const coilMore = settingRows(rows, ['haptics.'], coilOwn).map(entry => entry.path)

  if (xbox) items['xbox.alternate'] = {
    about: t('xbox.alternate.open.hint'), meta: t('xbox.standard.stop.hint'),
  }
  const page = <>
    {xbox && <OptionGroup title={t('xbox.name.xbox')}>
      <OpenRow setting="xbox.alternate" title={t('xbox.alternate.title')} onOpen={() => { cue('open'); xboxControl('open') }} />
    </OptionGroup>}
    {!xbox && driver && !['notNeeded', 'ready'].includes(driver.state) && <OptionGroup>
      {layer('voiceDriver', t('voiceDriver.title'), <VoiceDriverPanel status={driver} ask={ask} />, voiceDriverState(driver))}
    </OptionGroup>}
    {/* SETTINGS-REACH: the lock leads the first page of 设置. The idle time stood on 提醒 › 通用, where nobody found it. */}
    <OptionGroup title={t('settings.group.desktop.title')}>
      {option('parameters.idleSleepMinutes')}
      {option('parameters.lockScreenOnLock')}
      {option('input.desktopAtLaunch')}
    </OptionGroup>
    <OptionGroup>{option('parameters.swapConfirm')}</OptionGroup>
    <OptionGroup title={t('handback.title')}>
      {layer('handBack.apps', t('settings.handBack.apps.label'), <HandBackList model={model} />, handBack ? t('settings.apps.count.label', { count: handBack }) : t('value.none.label'))}
      {more('more.handBack', settingRows(rows, ['handBackRules.']).map(entry => entry.path))}
    </OptionGroup>
    <OptionGroup title={t('settings.group.trigger.title')}>
      {option('parameters.safeThreshold', 'trigger')}
      {!xbox && layer('triggerUses', t('trigger.uses.title'), <TriggerUsesTable model={model} />, undefined, 'trigger')}
      {!xbox && layer('triggerEffects', t('trigger.apps.title'), <>
        <TriggerAppsTable model={model} />
        {openWorkshop && <Inline><Button onClick={() => openWorkshop({ tool: 'trigger', purpose: t('settings.trigger.workshop.hint') })}>{t('settings.workshop.action')}</Button></Inline>}
      </>, undefined, 'trigger')}
      {more('more.trigger', ['parameters.pressThreshold'])}
    </OptionGroup>
    {(haptics || has('haptics.enabled')) && <OptionGroup title={t('settings.group.haptics.title')}>
      {option('haptics.enabled', 'coil')}
      {coil()}
      {layer('haptics.events', t('settings.haptics.events.label'), <EventTable model={model} />, undefined, 'coil')}
      {has('haptics.materials') && layer('haptics.materials', t('settings.haptics.materials.label'), <MaterialEditor model={model} />, undefined, 'coil')}
      {more('more.haptics', coilMore)}
    </OptionGroup>}
    {!xbox && lightOn && <OptionGroup title={t('light.title')}>
      {lightRows.map(path => option(path, 'light'))}
      {layer('light.states', t('light.states.title'), <LightStateList model={model} />, undefined, 'light')}
      {layer('light.apps', t('light.apps.title'), <LightAppColors model={model} />, undefined, 'light')}
      {more('more.light', lightMore)}
    </OptionGroup>}
    {rest()}
  </>
  if (xbox && items['haptics.enabled']) items['haptics.enabled'].meta = t('xbox.standard.rumble.hint')
  if (xbox && items['parameters.swapConfirm']) items['parameters.swapConfirm'].meta = t('xbox.standard.press.hint')
  return <SettingsColumn name={t('settings.tab.controller.name')} context={items}>{page}</SettingsColumn>
}

export const section: SettingsSection = {
  id: 'controller', tab: 'controller', column: 'left', order: 10, page: true,
  render: model => <ControllerPage model={model} />,
}
