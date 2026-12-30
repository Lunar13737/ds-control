import { useXbox } from '../../core/controllerFamily'
// TASTE-511 · 设置 › 通用 (the 506 table, §2.5): an 「选项 + 情境」 page — the look (601: the themes one layer in),
// the microphone and dictation, the ways to what other pages keep (随手记, 提醒), the whole configuration out and in (the 配置 group, `SetupPanel`), and looking after
// the App (`Maintenance`: the configuration file, the diagnostics, the factory reset, 关于).
import type { SettingsSection } from '../registry'
import { openSettings } from '../open'
import type { DSControlModel } from '../../hooks/useDSControl'
import { ChoiceRow, Hint, OpenRow, OptionGroup, Row, SettingsColumn, SwatchField, SwitchRow } from '../../blocks'
import { ThemeRack } from '../../blocks/themeRack'
import { shellPresets } from '../../components/ScenePalette'
import { usePadCue } from '../../pad/PadLayer'
import { isComplete, tables, t } from '../../i18n'
import { useOpenWorkshop } from '../../workshop/navigation'
import { themeEntries, useWornThemeName } from '../../theme/entries'
import { storedTheme } from '../../theme'
import { SetupPanel, setupItems } from '../../setup/SetupPanel'
import { Maintenance, maintenanceItems } from '../Maintenance'
import { settingRows } from '../SettingRows'
import { about } from '../context'
import { useOptionPage } from '../optionPage'

/** The dictation rows on the page itself; the rest (the delays, and any the App adds later) go under 「更多」. */
const dictationOwn = ['dictation.micLock', 'dictation.micNotice', 'dictation.memoFeedback', 'dictation.autoSend', 'dictation.memoLocale']

function GeneralPage({ model }: { model: DSControlModel }) {
  const xbox = useXbox()
  const built = useOptionPage(model)
  // R3-10: the name of the theme being worn, from the one source every place reads (theme/current.ts).
  const wornName = useWornThemeName(model.envelope?.config.theme)
  const openWorkshop = useOpenWorkshop()
  const cue = usePadCue()
  if (!built) return null
  const { items, option, more, rest } = built
  const rows = model.envelope!.catalog.settings

  // 外观 (FIX-1208 · 2): the themes as a rack, one tap wears one; making and changing a theme is 工坊 › 主题, reached by
  // 「改这套」 (looking at the worn one) or the rack's last place 「新的一套」 (a copy of the worn one, ready to change).
  items.theme = { about: about('theme') }
  items['theme.edit'] = { about: about('theme.edit') }
  for (const key of ['appearance.shell', 'appearance.follow', 'elsewhere.memo', 'elsewhere.reminders']) items[key] = { about: about(key) }
  const block = model.envelope?.config.theme
  const worn = model.snapshot?.theme ?? storedTheme(block)
  const wear = (id: string) => {
    if (id === worn.id) return
    cue('activate')
    void model.wearTheme(id, true).then(ok => { if (!ok) cue('deny') })
  }
  // TASTE-703: a language whose dictionary is not complete is not picked; the panel says so, and that it shows on restart.
  const unfinished = tables.en && !isComplete(tables.en) ? t('settings.language.unfinished.status') : null

  // LOGIN-START: whether the App starts with the session is the system's to keep, not a configuration row.
  const startAtLogin = model.snapshot?.startAtLogin
  items['startup.login'] = { about: about('startup.login'), default: t(startAtLogin?.default ? 'value.on.label' : 'value.off.label'), meta: startAtLogin?.state === 'blocked' ? t('startup.login.blocked.status') : undefined }

  const updateCheck = model.snapshot?.updateCheck ?? null
  items['startup.update'] = { about: about('startup.update'), default: t('value.on.label') }

  // 麦克风: the lock and the device without a controller are the App's state (not configuration rows).
  const microphone = model.snapshot?.microphone
  const micRows = () => {
    if (!microphone) return null
    const name = (uid: string | null) => microphone.devices.find(device => device.uid === uid)?.name
    const controller = !xbox && microphone.devices.some(device => /dualsense/i.test(device.name))
    const lock = !microphone.enabled ? '' : t(controller ? 'microphone.locked.controller.status' : microphone.fallback && name(microphone.fallback) ? 'microphone.locked.device.status' : 'microphone.locked.none.status')
    const now = t('microphone.current.status', { name: name(microphone.current) ?? t('value.none.label') }) + lock
    items['microphone.lock'] = { about: about('microphone.lock'), default: t('value.off.label'), meta: now }
    items['microphone.fallback'] = { about: about('microphone.fallback'), default: t('microphone.fallback.none.name'), meta: now }
    const devices = microphone.devices.filter(device => !/dualsense/i.test(device.name)).map(device => ({ value: device.uid, label: device.name }))
    const missing = microphone.fallback && !name(microphone.fallback) ? [{ value: microphone.fallback, label: t('microphone.fallback.missing.name') }] : []
    return <>
      <SwitchRow setting="microphone.lock" title={t('microphone.lock.label')} checked={microphone.enabled}
        onChange={enabled => { void model.setMicLock(enabled, microphone.fallback); return false }} />
      <ChoiceRow setting="microphone.fallback" title={t('microphone.fallback.label')} value={microphone.fallback ?? ''}
        options={[{ value: '', label: t('microphone.fallback.none.name') }, ...missing, ...devices]}
        onChange={next => void model.setMicLock(microphone.enabled, next || null)} />
    </>
  }
  const dictationMore = settingRows(rows, ['dictation.'], dictationOwn).map(entry => entry.path)
  Object.assign(items, setupItems(), maintenanceItems())

  const page = <>
    {(startAtLogin || updateCheck !== null) && <OptionGroup title={t('settings.group.startup.title')}>
      {startAtLogin && <SwitchRow setting="startup.login" title={t('startup.login.label')} checked={startAtLogin.state === 'on'}
        onChange={enabled => { void model.setStartAtLogin(enabled); return false }} />}
      {updateCheck !== null && <SwitchRow setting="startup.update" title={t('startup.update.label')} checked={updateCheck}
        onChange={enabled => { void model.setUpdateCheck(enabled); return false }} />}
    </OptionGroup>}
    <OptionGroup title={t('theme.appearance.title')}>
      <Row setting="theme" title={t('settings.theme.label')} wide>
        <ThemeRack label={t('settings.theme.label')} themes={themeEntries(block)} looking={worn.id} worn={worn.id} onLook={() => {}} onPick={wear}
          end={openWorkshop ? { label: t('theme.workshop.new.action'), onPress: () => openWorkshop({ tool: 'theme', open: 'new' }) } : undefined} />
      </Row>
      <OpenRow setting="theme.edit" title={t('settings.theme.edit.label')} value={wornName} onOpen={openWorkshop ? () => openWorkshop({ tool: 'theme' }) : undefined} />
      <Row setting="appearance.shell" title={t('scene.palette.colors.label')} wide>
        <SwatchField named label={t('scene.palette.colors.label')} colors={shellPresets} value={model.appearance.shell} onCommit={shell => model.setAppearance({ shell })} />
      </Row>
      {!xbox && <SwitchRow setting="appearance.follow" title={t('scene.follow.action')} checked={model.appearance.follow} onChange={follow => model.setAppearance({ follow })} />}
      {option('appearance.language')}
    </OptionGroup>
    <OptionGroup title={t('settings.group.microphone.title')}>
      {xbox && <Hint>{t('xbox.standard.voice.hint')}</Hint>}
      {micRows()}
      {!xbox && option('dictation.micNotice')}
      {option('dictation.autoSend')}
      {option('dictation.memoLocale')}
      {more('more.dictation', dictationMore)}
    </OptionGroup>
    {/* SETTINGS-REACH: these stay with their page; whoever looks for them here gets there in one press. */}
    <OptionGroup title={t('settings.group.elsewhere.title')}>
      {model.snapshot?.memo && <OpenRow setting="elsewhere.memo" title={t('settings.elsewhere.memo.label')} onOpen={() => openSettings('memo')} />}
      <OpenRow setting="elsewhere.reminders" title={t('settings.elsewhere.reminders.label')} onOpen={() => openSettings('reminders.general')} />
    </OptionGroup>
    <SetupPanel model={model} />
    <Maintenance model={model} />
    {rest(<OpenRow key="setup.legacy" setting="setup.legacy" title={t('setup.legacy.action')} onOpen={() => void model.importProfile()} />)}
  </>
  if (items['appearance.language']) items['appearance.language'].meta = <>
    <span className="b-context-line">{t('settings.language.restart.status')}</span>
    {unfinished && <span className="b-context-line">{unfinished}</span>}
  </>
  return <SettingsColumn name={t('settings.tab.general.name')} context={items}>{page}</SettingsColumn>
}

export const section: SettingsSection = {
  id: 'general', tab: 'general', column: 'left', order: 10, page: true,
  render: model => <GeneralPage model={model} />,
}
