import { useState } from 'react'
import { Segmented } from '../blocks'
import { BindingLegend } from '../blocks/XboxStage'
import { t } from '../i18n'
import type { XboxState } from './session'

const cards: Record<string, [string,string][]> = {
  base: [
    ['LS','point'], ['LT / RT','speed'], ['RS','scroll'], ['A','click'], ['B','right'],
    ['X','break'], ['Y','delete'], ['↑ ↓ ← →','arrow'], ['L3','middle'], ['Menu','menu'],
    ['View','voice'], ['View × 1','voiceStop'],
  ],
  lb: [
    ['LB','leftClick'], ['LB + LS','scroll'], ['LB + L3','drag'], ['LB + ← / →','history'],
    ['LB + ↑','reach'], ['LB + ↓','return'], ['→ RT','guard'], ['LB + X / Y','tabs'],
    ['LB + A','window'], ['LB + B','close'], ['LB + Menu','prev'], ['LB + RS / R3','zoom'],
  ],
  rb: [
    ['RB','app'], ['RB × 2','memo'], ['RB + LS','switch'], ['RB + A','paste'],
    ['RB + B','cut'], ['RB + X','copy'], ['RB + Y','all'], ['RB + ← / →','undo'],
    ['RB + ↑','interrupt'], ['RB + Menu','save'], ['RB + RT','@'], ['RB + R3','/'],
  ],
  media: [
    ['LB → LT','media'], ['↑ / ↓','volume'], ['← / →','track'], ['A','play'],
    ['B','mute'], ['X / Y','capture'], ['Menu','cancel'],
  ],
  more: [
    ['View + Menu','stop'], ['LB + RB','aida'], ['LT + RT','wheel'],
    ['L3 + R3','keyboard'], ['R3 → RT','lock'], ['L3 → LT','stick'], ['Menu + Y','home'],
  ],
}

export function Bindings({state}: {state:XboxState}) {
  const [selected, select] = useState('base')
  const live = state.layer !== 'base' && !!cards[state.layer]
  const layer = live ? state.layer : selected
  return <>
    <Segmented label={t('xbox.layer.label')} options={Object.keys(cards).map(value => ({
      value, label:t.of('xbox.layer',value),
    }))} value={layer} onChange={select} disabled={live}/>
    <BindingLegend pressed={state.liveInput.buttons} items={cards[layer].map(([cap,key]) =>
      [cap, key === 'stop' ? t('xbox.stop.label') : key.length === 1 ? key : t.of('xbox.bind',key)])}/>
  </>
}
