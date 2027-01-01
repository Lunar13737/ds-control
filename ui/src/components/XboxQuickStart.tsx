import { useRef, useState } from 'react'
import { Button, Drawer, Hint, Inline, Notice, OpenRow, Rows, Segmented, Steps, useSection } from '../blocks'
import { xboxControl } from '../bridge'
import { isKeyPlan, systemGestureCatalog, type ConfigEnvelope } from '../contracts'
import { gestureSentence, systemBindings } from '../core/combos'
import { useXboxPaused } from '../core/controllerFamily'
import { canUseViewDictation, hasTouchZone, isXboxStop } from '../core/xboxGestures'
import type { DSControlModel } from '../hooks/useDSControl'
import { t } from '../i18n'
import { usePadCue } from '../pad/PadLayer'
import { KeyText } from './input-icons/KeyGlyph'
import { keySymbol } from './input-icons/registry'

// Read the saved Global configuration, never an unapplied edit or a tutorial fixture.
// Keep only real, reachable gestures. An app-opening shortcut is shown only when
// the bound macro consists of that one step, with no hidden submit or other effect.
export function quickBindings({ config, catalog }: ConfigEnvelope) {
  const bindings = [
    ...Object.entries(config.base).map(([key, action]) => [
      key.endsWith('Hold') ? 'hold:' + key.slice(0, -4) : 'tap:' + key, action,
    ]),
    ...Object.entries(config.macro).map(([key, action]) => ['seq:l1>' + key, action]),
    ...Object.entries(config.triggers ?? {}),
    ...systemBindings(config, systemGestureCatalog(catalog)),
  ].filter(([key, action]) => action && action !== 'none' && !hasTouchZone(key) && !isXboxStop(key))
  const find = (action: string) => bindings.find(([, bound]) => bound === action)?.[0]
  const label = (key?: string) => key ? gestureSentence(key) : t('xbox.quick.unbound.status')
  const agent = bindings.find(([, action]) => {
    const plan = config.macros[action]
    if (!plan || !('steps' in plan) || plan.steps.length !== 1) return false
    const step = plan.steps[0]
    return 'open' in step && step.open === 'com.openai.codex'
  })
  const speech = config.macros.dictation
  const hold = isKeyPlan(speech) && speech.mode === 'hold' && speech.keyCodes.length === 1
  const voice = !hold ? undefined : canUseViewDictation(config) ? 'hold:create' : find('dictation')
  const enter = config.returnGuard === undefined || config.returnGuard === 'return' ? find('system_returnArm') : undefined
  return {
    key: (action: string) => label(find(action)), agent: agent && label(agent[0]),
    click: !!find('mouse_left'), switcher: !!find('cmd_tab'),
    voice: label(voice), voiceKey: voice && hold ? keySymbol(speech.keyCodes[0]).label : undefined,
    send: enter && label(enter), autoSend: config.dictation?.autoSend === true,
  }
}

const sections = ['basic', 'train', 'talk', 'more'] as const
type Section = typeof sections[number]
const categories = ['pad', 'voice', 'tools'] as const
export const practiceGroups = {
  pad: ['parts', 'move', 'right', 'zoom'],
  voice: ['speak', 'send', 'edit', 'keyboard'],
  tools: ['apps', 'memo', 'reach', 'call'],
} as const

export function XboxQuickStart({ model, onClose, initial = 'basic' }: { model: DSControlModel; onClose: () => void; initial?: 'basic' | 'train' }) {
  const [section, setSection] = useState<Section>(initial)
  const [category, setCategory] = useSection('xbox-practice', categories)
  const opening = useRef(false)
  const [failed, setFailed] = useState(false)
  const cue = usePadCue(), paused = useXboxPaused()
  const { snapshot, envelope } = model
  const saved = envelope && quickBindings(envelope)
  const access = snapshot?.permissions.accessibility
  const restart = access === 'needsRestart'
  const connected = snapshot?.connection.state === 'connected'
  const action = (callback: () => void) => () => { cue('activate'); callback() }
  const start = async (lesson?: string) => {
    if (opening.current) return
    opening.current = true
    setFailed(false)
    cue('open')
    if (await model.openGuide(lesson)) onClose()
    else { setFailed(true); cue('deny') }
    opening.current = false
  }
  return <Drawer title={t('xbox.quick.title')} onClose={onClose}>
    <Segmented label={t('xbox.quick.section.label')} options={sections.map(value => ({
      value, label: t.of('xbox.quick.section', value + '.name'),
    }))} value={section} onChange={value => { cue('activate'); setSection(value) }} />
    {!connected ? <Notice>{t('xbox.quick.connect.status')}</Notice>
      : access !== 'authorized' ? <Inline spread>
        <Hint tone="warning">{t(restart ? 'xbox.quick.restart.status' : 'xbox.quick.access.status')}</Hint>
        <Button onClick={action(() => restart ? void model.relaunch() : void model.openPermission('accessibility'))}>
          {t(restart ? 'guide.perm.relaunch.action' : 'topbar.permissions.grant.action')}
        </Button>
      </Inline> : paused || !snapshot.desktopEnabled ? <Inline spread>
        <Hint tone="warning">{t('xbox.quick.rest.status')}</Hint>
        <Button onClick={action(() => paused ? xboxControl('resume') : void model.enableDesktop())}>{t('app.xbox.resume.action')}</Button>
      </Inline> : !snapshot.sticksEnabled ? <Notice>{t('xbox.quick.lock.status')}</Notice> : null}
    {section === 'train' ? <>
      <Hint>{t('xbox.quick.train.help.text')}</Hint>
      <Segmented label={t('xbox.quick.train.label')} options={categories.map(value => ({
        value, label: t.of('xbox.quick.train', value + '.name'),
      }))} value={category} onChange={value => { cue('activate'); setCategory(value) }} />
      <Rows>{practiceGroups[category].map(lesson =>
        <OpenRow key={lesson} title={t.of('xbox.quick.train', lesson + '.name')}
          value={t('xbox.quick.train.start.action')} onOpen={() => void start(lesson)} />)}
        {category === 'pad' && connected && !paused && access === 'authorized' &&
          <OpenRow title={t('xbox.pulse.action')} value={t('xbox.quick.grips.name')} onOpen={() => xboxControl('testGrips')} />}
      </Rows>
    </> : !saved || model.stale ? <Notice>{t(model.stale ? 'xbox.quick.stale.status' : 'topbar.loading.status')}</Notice> : <>
      {section === 'basic' && <>
        <Hint>{t('xbox.quick.desktop.text')}</Hint>
        <Rows>
          <OpenRow title={t('xbox.quick.pointer.label')} value={t('xbox.quick.sticks.name')} />
          <OpenRow title={t('xbox.quick.click.label')} value={t('xbox.quick.click.text', { left: saved.key('mouse_left'), right: saved.key('mouse_right') })} />
          <OpenRow title={t('xbox.quick.apps.label')} value={saved.key('cmd_tab')} />
          {saved.agent && <OpenRow title={t('xbox.quick.agent.label')} value={saved.agent} />}
          <OpenRow title={t('xbox.quick.speech.label')} value={saved.voice} />
          <OpenRow title={t('xbox.quick.stop.label')} value={<KeyText text={t('xbox.quick.stop.text')} />} />
        </Rows>
        <Hint>{t('xbox.quick.resume.text')}</Hint>
      </>}
      {section === 'talk' && <>
        <Steps title={t('xbox.quick.talk.title')} items={[
          saved.agent ? t('xbox.quick.bring.text', { keys: saved.agent }) : saved.switcher
            ? t('xbox.quick.switch.text', { keys: saved.key('cmd_tab') }) : t('xbox.quick.openApp.text'),
          saved.click ? t('xbox.quick.focus.text', { keys: saved.key('mouse_left') }) : t('xbox.quick.manualFocus.text'),
          ...(saved.autoSend ? [t('xbox.quick.auto.text')] : []),
          saved.voiceKey ? t('xbox.quick.speak.text', { keys: saved.voice }) : t('xbox.quick.bind.text'),
          ...(saved.autoSend ? [] : saved.send ?
            [t('xbox.quick.send.text', { keys: saved.send }), t('xbox.quick.press.text')] : [t('xbox.quick.manual.text')]),
        ]} />
        {saved.voiceKey && <Hint>{t('xbox.quick.ime.text', { key: saved.voiceKey })}</Hint>}
        <Rows><OpenRow title={t('xbox.quick.aida.label')} value={saved.key('aida_toggle')} /></Rows>
        <Hint>{t('xbox.quick.aida.text')}</Hint>
      </>}
      {section === 'more' && <Rows>
        <OpenRow title={t('xbox.quick.window.label')} value={saved.key('cmd_grave')} />
        <OpenRow title={t('xbox.quick.copy.label')} value={saved.key('copy')} />
        <OpenRow title={t('xbox.quick.paste.label')} value={saved.key('paste')} />
        <OpenRow title={t('xbox.quick.memo.label')} value={saved.key('memo_record')} />
        <OpenRow title={t('xbox.quick.wheel.label')} value={saved.key('system_wheel:main')} />
        <OpenRow title={t('xbox.quick.keyboard.label')} value={saved.key('keyboard_toggle')} />
        <OpenRow title={t('xbox.quick.stickLock.label')} value={saved.key('system_sticks')} />
      </Rows>}
      <Hint>{t('xbox.quick.scope.text')}</Hint>
    </>}
    {failed && <Notice>{t('xbox.quick.train.retry.error')}</Notice>}
    <Inline spread>
      <Button kind="quiet" onClick={() => void start()}>{t('xbox.quick.practice.action')}</Button>
      <Button kind="quiet" onClick={() => { cue('close'); onClose() }}>{t('action.close.action')}</Button>
      {connected && access === 'authorized' && !paused && snapshot.desktopEnabled &&
        <Button onClick={action(() => { onClose(); xboxControl('desktop') })}>{t('xbox.quick.desktop.action')}</Button>}
    </Inline>
  </Drawer>
}
