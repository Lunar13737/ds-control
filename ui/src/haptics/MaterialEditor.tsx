// SETTINGS-REACH · 设置 › 手柄 › 音圈 › 材质: the materials the taps are made of (`haptics.materials`), which only `dsctl
// material` could change. One material at a time: its pitch, how it dies away, its noise and overtone. Every change applies at
// once and plays the material, with 「已生效 · 撤销」. A built-in one goes back to how it shipped; one's own can be deleted.
import { useRef, useState } from 'react'
import { RotateCcw, Volume2 } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { Material } from '../contracts/haptics'
import { AddButton, AmountRow, Button, ChoiceRow, DeleteButton, Inline, Notice, OptionGroup } from '../blocks'
import { t } from '../i18n'
import { useUndo } from '../pad/undo'
import { useBridge } from '../workshop/bridge'
import { haptic, hapticEvent } from './bridge'
import { useCatalog, useHapticsConfig } from './HapticStudio'
import { freeName } from './model'
import { materialLabels } from './templates'

const failure = (value: unknown) => value instanceof Error ? value.message : String(value)
const builtInNames = Object.keys(materialLabels)
const nameOf = (name: string) => (materialLabels as Record<string, string>)[name] ?? name
/** Times are stored in seconds and read in milliseconds, the noise as a share and read in percent. */
const thousand = 1000, hundred = 100
const plain = (value: number) => Number(value.toFixed(6))

export function MaterialEditor({ model }: { model: DSControlModel }) {
  const client = useBridge(), offer = useUndo()
  const [catalog, catalogError] = useCatalog(client)
  const { cues, materials, voicing } = useHapticsConfig(model)
  const [chosen, setChosen] = useState<string | null>(null)
  const [problem, setProblem] = useState<string | null>(null)
  const [previewProblem, setPreviewProblem] = useState<string | null>(null)
  const preview = useRef(0)
  // ← → change the value at every step: the material is played once they stop.
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  if (catalogError) return <Notice tone="error">{t('haptics.events.load.error', { reason: catalogError })}</Notice>
  if (!catalog) return null

  const own = Object.keys(materials).filter(name => !builtInNames.includes(name)).sort()
  const names = [...builtInNames, ...own]
  const worn = model.snapshot?.haptics?.feel
  const name = chosen && names.includes(chosen) ? chosen : worn && names.includes(worn) ? worn : names[0]
  const material: Material | undefined = materials[name] ?? catalog.materials[name]
  if (!material) return null
  const { limits } = catalog
  const mine = own.includes(name), changed = !mine && !!materials[name]

  const play = (of: Record<string, Material>, which = name) => {
    const current = ++preview.current
    const report = (message: string | null) => { if (preview.current === current) setPreviewProblem(message) }
    void haptic(client, 'hapticPreview',
      { cue: { layers: [{ hits: [{ kind: 'impact', material: which, amp: 1, pan: 0 }] }] }, cues, materials: of, voicing })
      .then(result => report(result.played ? null : t('haptics.studio.silent.error')), value => report(failure(value)))
  }
  const write = async (next: Record<string, Material>) => {
    const ok = await model.applyParameter('haptics.materials', next)
    setProblem(ok ? null : model.error?.message ?? t('settings.rejected.error'))
    return ok
  }
  const change = (next: Record<string, Material>, said: string) => {
    const before = materials
    void write(next)
    offer(said, () => void write(before))
  }
  const set = (part: Partial<Material>) => {
    const next: Material = { ...material, ...part }
    if (next.partial === undefined) delete next.partial
    const all = { ...materials, [name]: next }
    change(all, t('haptics.material.changed.status', { name: nameOf(name) }))
    clearTimeout(timer.current); timer.current = setTimeout(() => play(all), 400)
  }
  const without = () => { const next = { ...materials }; delete next[name]; return next }
  const add = () => {
    const fresh = freeName(name, names)
    change({ ...materials, [fresh]: { ...material } }, t('haptics.material.added.status', { name: fresh }))
    setChosen(fresh); hapticEvent(client, 'copy')
  }
  const amount = (setting: keyof Material, range: [number, number], unit: string, scale: number, step: number) =>
    <AmountRow key={setting} title={t.of('haptics.material.part', `${setting}.label`)} unit={unit} optional={setting === 'partial'}
      value={material[setting] === undefined ? undefined : plain(material[setting]! * scale)} min={range[0] * scale} max={range[1] * scale} step={step} decimals={step < 1 || scale === thousand ? 1 : 0}
      onCommit={next => set({ [setting]: next === undefined ? undefined : plain(next / scale) })} />

  return <OptionGroup>
    <ChoiceRow title={t('settings.haptics.materials.label')} value={name} options={names.map(id => ({ value: id, label: nameOf(id) }))} onChange={setChosen} />
    {amount('freq', limits.freq, ' Hz', 1, 5)}
    {amount('freqEnd', limits.freq, ' Hz', 1, 5)}
    {amount('decay', limits.decay, t('unit.milliseconds.label'), thousand, 1)}
    {amount('duration', limits.grainDuration, t('unit.milliseconds.label'), thousand, 5)}
    {amount('noise', limits.unit, '%', hundred, 5)}
    {amount('partial', limits.partial, '×', 1, 0.1)}
    <Inline>
      <Button icon={<Volume2 size={14} aria-hidden="true" />} onClick={() => play(materials)}>{t('reminders.try.action')}</Button>
      <AddButton disabled={own.length >= limits.maxMaterials} onClick={add}>{t('haptics.material.add.action')}</AddButton>
      {changed && <Button icon={<RotateCcw size={14} aria-hidden="true" />} onClick={() => change(without(), t('haptics.material.reset.status', { name: nameOf(name) }))}>{t('haptics.material.reset.action')}</Button>}
      {mine && <DeleteButton of={name} onClick={() => change(without(), t('haptics.material.removed.status', { name }))} />}
    </Inline>
    {problem && <Notice tone="error">{problem}</Notice>}
    {previewProblem && <Notice tone="error">{previewProblem}</Notice>}
  </OptionGroup>
}
