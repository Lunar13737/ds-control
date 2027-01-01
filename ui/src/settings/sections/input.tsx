import { useXbox } from '../../core/controllerFamily'
// TASTE-508 · 设置 › 光标与按键 (the 506 table, §2.2): the sticks, the keys' timing, the touchpad, the system gestures
// and the web selection. An 「选项 + 情境」 page like 手柄: one list of option rows in groups, the context panel on the
// slab; the system gestures, the browser extension and the rarely changed timings (「更多」) are one layer in, in place.
import type { ReactNode } from 'react'
import type { SettingsSection } from '../registry'
import type { DSControlModel } from '../../hooks/useDSControl'
import { OptionGroup, SettingsColumn } from '../../blocks'
import { t } from '../../i18n'
import { WebColorRow, WebExtensionCard, defaultWebColor } from '../../web/WebExtensionCard'
import { settingValue } from '../SettingRows'
import { parameterGroup } from '../ParameterCard'
import { SystemGestures } from '../SystemGestures'
import { about } from '../context'
import { useOptionPage } from '../optionPage'
import { useParameterRow } from '../ParameterCard'
import { StickTrialFigure, useStickTrial, useTrialOpen } from '../StickTrial'
import { settingItem } from '../context'
import '../diagrams'

const p = (...names: string[]) => names.map(name => `parameters.${name}`)
const cursorRows = p('cursorSpeed', 'scrollSpeed', 'invertScroll', 'swapSticks', 'cursorStick', 'scrollStick', 'cursorDeadzone', 'scrollDeadzone', 'slowReduction', 'fastIncrease')
const cursorMore = p('zoomDeadzone', 'zoomInterval', 'cursorCurve', 'scrollCurve',
  'cursorOuterDeadzone', 'scrollOuterDeadzone', 'cursorAxisDeadzone', 'scrollAxisDeadzone', 'stickEdge')
const keyRows = p('repeatDelay', 'repeatInterval', 'optionsHoldThreshold')
const keyMore = p('comboWindow', 'comboHoldTime', 'comboDoubleWindow', 'l1HoldTime', 'r1HoldTime', 'stickClickTime', 'padShoulderHold')
/** SETTINGS-REACH: what the actions 「输入斜杠文本」 and 「输入 @ 文本」 type. */
const typedTexts = ['slashText', 'atText']
const padRows = p('touchpadSensitivity', 'touchpadDeadzone')
const padMore = p('touchpadAcceleration', 'touchpadHoldThreshold', 'touchpadMaxGap')
const webMore = p('webTapTime', 'webChordWindow', 'webRepeatDelay', 'webPadInterval', 'webStickInterval')
/** ST-14 · 试推光标摇杆: the cursor stick's continuous parameters, with the live trial beside them (the rest keep their rows). */
const trialRows = p('cursorDeadzone', 'cursorOuterDeadzone', 'cursorAxisDeadzone', 'cursorCurve', 'cursorSpeed')
const listed = new Set([...cursorRows, ...cursorMore, ...keyRows, ...keyMore, ...padRows, ...padMore, ...webMore])

/** The trial layer's content: while it is mounted the page has the cursor stick (see StickTrial.tsx). */
function StickTrialLayer({ model, children }: { model: DSControlModel; children: ReactNode }) {
  useStickTrial(model)
  return <>{children}</>
}

function InputPage({ model }: { model: DSControlModel }) {
  const xbox = useXbox()
  const built = useOptionPage(model), parameter = useParameterRow(model), trialOpen = useTrialOpen()
  if (!built) return null
  const { items, has, option, layer, more, rest } = built
  const trial = () => {
    const here = trialRows.filter(has)
    if (!here.length) return null
    return layer('input.stickTrial', t('settings.trial.title'),
      <StickTrialLayer model={model}><OptionGroup title={t('settings.trial.rows.title')}>{here.map(path => parameter(path.slice('parameters.'.length)))}</OptionGroup></StickTrialLayer>,
      undefined, 'stick')
  }
  /** A group's 「更多」 also takes the parameters the native side added to that group and the table does not name yet. */
  const unnamed = (group: 'cursor' | 'repeat' | 'touchpad', web = false) => model.envelope!.catalog.parameters
    .map(entry => entry.path).filter(path => !listed.has(`parameters.${path}`) && parameterGroup(path) === group && path.startsWith('web') === web)
    .map(path => `parameters.${path}`)
  const web = () => {
    const shipped = settingValue(model.envelope!.defaults, 'appearance.web')
    items['appearance.web'] = { about: about('appearance.web'), diagram: 'web', default: String(shipped ?? defaultWebColor) }
    return <WebColorRow model={model} />
  }
  const page = <>
    <OptionGroup title={t('settings.group.cursor.title')}>
      {cursorRows.map(path => option(path, 'stick'))}
      {trial()}
      {more('more.cursor', [...cursorMore, ...unnamed('cursor')])}
    </OptionGroup>
    <OptionGroup title={t('settings.group.keys.title')}>
      {keyRows.map(path => option(path))}
      {xbox && option('parameters.touchpadHoldThreshold')}
      {layer('input.gestures', t('gesture.title'), <SystemGestures model={model} bare />)}
      {more('more.keys', [...keyMore, ...typedTexts, ...unnamed('repeat')])}
    </OptionGroup>
    {!xbox && <OptionGroup title={t('settings.group.touchpad.title')}>
      {padRows.map(path => option(path, 'touchpad'))}
      {more('more.touchpad', [...padMore, ...unnamed('touchpad')])}
    </OptionGroup>}
    <OptionGroup title={t('settings.group.web.title')}>
      {layer('webExtension', t('extension.title'), <WebExtensionCard model={model} bare />, undefined, 'web')}
      {web()}
      {more('more.web', [...webMore, ...unnamed('repeat', true)])}
    </OptionGroup>
    {rest()}
  </>
  // While the trial is open its rows show the live drawing on the context panel (the same rows in 「更多」 too: one key).
  if (trialOpen) for (const path of trialRows.filter(has)) items[path] = { ...(items[path] ?? settingItem(model, path, 'stick')), figure: <StickTrialFigure model={model} /> }
  return <SettingsColumn name={t('settings.tab.input.name')} context={items}>{page}</SettingsColumn>
}

export const section: SettingsSection = {
  id: 'input', tab: 'input', column: 'left', order: 10, page: true,
  render: model => <InputPage model={model} />,
}
