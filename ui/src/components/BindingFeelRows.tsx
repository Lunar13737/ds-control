import { useXbox } from '../core/controllerFamily'
// PROFILE-VIEW §18 (maintainer 2026-11-29: 「默认给他有一个这个手感」): under a key's action, the voice-coil feel it plays
// when it fires (the light default tap, another cue, or none) and, for a place on L2 / R2, that trigger's resting
// effect. Both go into the draft with the key (应用). Global writes `haptics.bindings` / `triggerEffects.global`; an App
// its own `haptics.appBindings.<app>` / `triggerEffects.apps.<app>`, where nothing set follows Global.
import { cueName as builtInName } from '../haptics/model'
import { useEffect, useRef, useState } from 'react'
import { Play, Wand2 } from 'lucide-react'
import type { BridgeClient } from '../bridge'
import type { DSControlModel } from '../hooks/useDSControl'
import type { Catalog, EventSetting } from '../contracts/haptics'
import { defaultFeelEvent, followsGlobal, hasOwnCue, ownFeel, ownResting, placeSides, withFeel, withResting, type Side } from '../core/feels'
import { Button, IconButton, Row, Rows, Select, Slider } from '../blocks'
import { t } from '../i18n'
import { useBridge } from '../workshop/bridge'
import { useOpenWorkshop } from '../workshop/navigation'
import { haptic, hapticEvent } from '../haptics/bridge'
import { useHapticsConfig } from '../haptics/HapticStudio'
import { effectLabel, effectOptions, effectsBlock } from '../triggers/TriggerUses'
import { audition, releaseTriggers } from '../triggers/live'
import { DS_CONTROL_PRESETS, toEffect } from '../triggers/dsControl'
import type { TriggerEffect } from '../triggers/effects'

const inherit = '=inherit', standard = '=default', none = '=off'

// The cue list and limits do not change while the App runs; every key editor on a page shares one request.
const catalogs = new WeakMap<BridgeClient, Promise<Catalog>>()
function useFeelCatalog(client: BridgeClient): Catalog | null {
  const [catalog, setCatalog] = useState<Catalog | null>(null)
  useEffect(() => {
    if (!client.isActive) return
    let live = true, request = catalogs.get(client)
    if (!request) {
      request = haptic(client, 'hapticCatalog', {})
      catalogs.set(client, request)
      request.catch(() => catalogs.delete(client))
    }
    request.then(result => { if (live && Array.isArray(result?.cues) && Array.isArray(result?.events)) setCatalog(result) }, () => undefined)
    return () => { live = false }
  }, [client])
  return catalog
}

function triggerEffect(model: DSControlModel, name: string): TriggerEffect | null {
  if (name === 'off') return null
  const entry = effectsBlock(model).library?.[name]
  if (entry) return entry.effect
  const preset = DS_CONTROL_PRESETS.find(item => item.name === name)
  return preset ? toEffect(preset.trigger) : null
}

/** The key editor's own place: its feel and resting effects read from and written into the draft. */
export function BindingFeelRows({ model, place, app, action, name }: { model: DSControlModel; place: string; app: string | null; action: string; name: string }) {
  const config = model.fullDraft!
  return <FeelRows model={model} place={place} app={app} action={action} name={name}
    feel={ownFeel(config, place, app)} inherited={app !== null && followsGlobal(config, place, app) ? ownFeel(config, place, null) : undefined}
    onFeel={next => model.editDraft(previous => withFeel(previous, place, app, next))}
    resting={side => ownResting(config, side, app)} onResting={(side, value) => model.editDraft(previous => withResting(previous, side, app, value))} />
}

/**
 * The rows themselves, for a place that may not be written yet (添加 keeps them until the key is added).
 * `feel`: the place's own feel here; `inherited`: Global's, which an App that does what Global does plays without one.
 * `resting(side)`: the side's own resting effect here (undefined: Global's, or off in Global).
 */
export function FeelRows({ model, place, app, action, name, feel, inherited, onFeel, resting, onResting }: {
  model: DSControlModel; place: string; app: string | null; action: string; name: string
  feel: EventSetting | undefined; inherited?: EventSetting; onFeel: (next: EventSetting | undefined) => void
  resting: (side: Side) => string | undefined; onResting: (side: Side, value: string | undefined) => void
}) {
  const client = useBridge(), openWorkshop = useOpenWorkshop(), catalog = useFeelCatalog(client)
  const { cues, materials, events, voicing } = useHapticsConfig(model)
  const [trying, setTrying] = useState<Side | null>(null)
  const xbox = useXbox()
  const config = model.fullDraft!, sides = xbox ? [] : placeSides(place)
  useEffect(() => {
    if (xbox && trying) { releaseTriggers(client); setTrying(null) }
  }, [xbox, trying, client])
  // What a side rests at with this choice: its own here, else (an App) Global's, else off.
  const restingNow = (side: Side) => resting(side) ?? (app === null ? undefined : ownResting(config, side, null)) ?? 'off'
  const tried = trying && restingNow(trying)
  const tryingRef = useRef(trying)
  tryingRef.current = trying
  useEffect(() => {
    if (xbox || !trying || !tried) return
    const effect = triggerEffect(model, tried)
    void audition(client, trying === 'l2' ? { L2: effect } : { R2: effect })
  }, [trying, tried, xbox]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => () => { if (tryingRef.current) releaseTriggers(client) }, [client])

  const builtIn = catalog?.cues.map(cue => cue.name) ?? [], mine = Object.keys(cues).sort()
  const defaultCue = events[defaultFeelEvent]?.cue ?? catalog?.events.find(event => event.name === defaultFeelEvent)?.cue ?? 'tick'
  const cueName = (cue: string) => cues[cue] ? t('haptics.events.mine.name', { name: cues[cue].label ?? cue }) : builtInName(cue)
  const own = hasOwnCue(action)
  const plain = own ? t('binding.feel.own.name') : t('binding.feel.default.name', { name: cueName(defaultCue) })
  const describe = (setting: EventSetting) => setting.enabled === false ? t('value.none.label') : setting.cue ? cueName(setting.cue) : plain
  const off = feel?.enabled === false
  const value = !feel ? standard : off ? none : feel.cue ?? standard
  // What a try plays: the chosen cue, else the one in effect without a choice here.
  const playing = feel?.cue ?? (!feel && inherited?.enabled !== false ? inherited?.cue : undefined) ?? defaultCue
  const gain = feel?.gain ?? (!feel ? inherited?.gain : undefined) ?? 1
  const silent = off || !feel && (inherited ? inherited.enabled === false : own)
  const preview = (cue: string, at = gain) => void haptic(client, 'hapticPreview', { name: cue, cues, materials, voicing, gain: at }).catch(() => undefined)
  const choose = (next: string) => {
    const kept = off ? undefined : feel?.gain
    if (next === none) { onFeel({ enabled: false }); hapticEvent(client, 'bind'); return }
    onFeel(next === standard ? (kept === undefined ? undefined : { gain: kept }) : { cue: next, gain: kept })
    preview(next === standard ? defaultCue : next, kept ?? 1)
  }
  const edit = () => openWorkshop?.({
    tool: 'haptic', open: playing, name: cues[playing] ? playing : `feel-${place.toLowerCase().replace(/[^a-z0-9]+/g, '-')}`.slice(0, 40),
    purpose: t('binding.feel.workshop.hint', { name }), onDone: result => onFeel({ cue: result.path, gain: feel?.gain }),
  })
  const pick = (side: Side, next: string) => {
    onResting(side, next === inherit ? undefined : next)
    hapticEvent(client, 'bind')
  }
  const tryOn = (side: Side) => {
    hapticEvent(client, 'bind')
    if (trying) void audition(client, trying === 'l2' ? { L2: null } : { R2: null })
    setTrying(trying === side ? null : side)
  }

  return <Rows>
    {action !== 'none' && <Row title={t('binding.feel.label')} setting={app === null ? `haptics.bindings.${place}` : `haptics.appBindings.${app}.${place}`}>
      <Select label={t('binding.feel.cue.label', { name })} value={value} onValueChange={choose}>
        <option value={standard}>{inherited ? t('binding.feel.global.name', { name: describe(inherited) }) : plain}</option>
        <option value={none}>{t('value.none.label')}</option>
        {mine.map(cue => <option key={`mine:${cue}`} value={cue}>{cueName(cue)}</option>)}
        {builtIn.filter(cue => !cues[cue]).map(cue => <option key={cue} value={cue}>{cueName(cue)}</option>)}
      </Select>
      {catalog && <Slider label={t('haptics.events.gain.label', { name })} min={catalog.limits.eventGain[0]} max={catalog.limits.eventGain[1]} step={0.05} value={gain}
        disabled={silent} format={number => number.toFixed(2)} onCommit={next => onFeel({ ...(feel?.enabled === false ? {} : feel), gain: next })} />}
      <IconButton label={t('haptics.events.try.label', { name })} icon={<Play size={14} aria-hidden="true" />} disabled={silent} onClick={() => preview(playing)} />
      {openWorkshop && <IconButton label={t('haptics.events.edit.label', { name })} icon={<Wand2 size={14} aria-hidden="true" />}
        onClick={() => { hapticEvent(client, 'copy'); edit() }} />}
    </Row>}
    {sides.map(side => {
      const input = side.toUpperCase(), mineHere = resting(side), global = ownResting(config, side, null)
      return <Row key={side} title={t('binding.trigger.label', { input })} hint={t('binding.trigger.shared.hint', { input })}
        setting={app === null ? `triggerEffects.global.${side}` : `triggerEffects.apps.${app}.${side}`}>
        <Select label={t('binding.trigger.cue.label', { name, input })} value={app === null ? mineHere ?? 'off' : mineHere ?? inherit} onValueChange={next => pick(side, next)}>
          {app !== null && <option value={inherit}>{t('binding.feel.global.name', { name: effectLabel(model, global) })}</option>}
          {effectOptions(model)}
        </Select>
        <Button pressed={trying === side} onClick={() => tryOn(side)}>{t('trigger.feel.label')}</Button>
      </Row>
    })}
  </Rows>
}
