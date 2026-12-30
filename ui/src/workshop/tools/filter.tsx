// FILTER · 工坊 › 滤镜: the chain of filters laid over the controller.
// - On the canvas: the controller itself, drawn with the chain (grab it to turn it). The title is the chain.
// - Beside it: which filters are on (the order they are turned on is the order they are drawn in), then one group per
//   layer — move it earlier or later, and its numbers. No share text here (2026-12-07, the maintainer: not for now;
//   `dsctl filter export / import` has it).
// - Every change is drawn at once and written to config.json (`model.setFilter`); a slider draws while it is dragged
//   and is written when it is put down. The one `activate` cue plays when native's status brings the chain back
//   (`filter/stored.ts` `followStoredChain`), so this page plays none of its own.
import { useEffect, useRef, useState } from 'react'
import { ArrowDown, ArrowUp } from 'lucide-react'
import type { WorkshopContext, WorkshopTool } from '../registry'
import { ActionRow, Button, Card, IconButton, Notice, Row, Rows, SlabPanel, Slider, ToggleChips, noSlab } from '../../blocks'
import { useShown } from '../../lights/model'
import { DualSenseScene } from '../../components/DualSenseScene'
import { currentChain, setCurrentChain, subscribeChain } from '../../filter/current'
import { filterIds, filterNameKeys, filterParams, paramOf, type Chain, type FilterId, type FilterStep } from '../../filter/model'
import { readChain } from '../../filter/stored'
import { t, type TextKey } from '../../i18n'

const nameOf = (id: FilterId): string => t(filterNameKeys[id])
/** Each number's name, by the name it has in `filterParams` (`levels` is 色阶 for 像素 and 美漫 alike). */
const paramKeys: Record<string, TextKey> = {
  size: 'filter.param.size.label', levels: 'filter.param.levels.label', cell: 'filter.param.cell.label', ink: 'filter.param.ink.label',
  dots: 'filter.param.dots.label', radius: 'filter.param.radius.label', swirl: 'filter.param.swirl.label', light: 'filter.param.light.label',
}
const paramLabel = (name: string): string => paramKeys[name] ? t(paramKeys[name]) : name
const none = () => undefined
const noInputs = new Set<never>()

function useChain(): Chain {
  const [chain, setChain] = useState(currentChain)
  useEffect(() => subscribeChain(setChain), [])
  return chain
}

const same = (a: Chain, b: Chain) => JSON.stringify(a) === JSON.stringify(b)

function FilterBench({ model }: Pick<WorkshopContext, 'model'>) {
  const chain = useChain()
  const root = useRef<HTMLDivElement>(null)
  /** ST-12: the chain as it was when this tool was turned to; 「放回原样」 goes back to it. Null: not shown yet. */
  const [before, setBefore] = useState<Chain | null>(null)
  /** A slider is being dragged (drawn, not written yet): the chain it started from. */
  const dragFrom = useRef<Chain | null>(null)
  useShown(root, shown => {
    if (shown) { setBefore(old => old ?? currentChain()); return }
    // Turned away in the middle of a drag: what is drawn goes back to what is stored, so no trial value stays on.
    if (dragFrom.current) { setCurrentChain(dragFrom.current); dragFrom.current = null }
    setBefore(null)
  })
  const [message, setMessage] = useState<{ text: string; error?: boolean } | null>(null)
  const values = useRef({})

  /** Draws `next` now and writes it; when native refuses, the stored chain is drawn again. */
  const wear = async (next: Chain) => {
    dragFrom.current = null
    setCurrentChain(next)
    const ok = await model.setFilter(next)
    if (!ok) {
      setCurrentChain(readChain(model.snapshot?.filter ?? []) ?? [])
      setMessage({ text: t('filter.write.error'), error: true })
    }
    return ok
  }
  const toggle = (ids: FilterId[]) => { setMessage(null); void wear(ids.map(id => chain.find(step => step.id === id) ?? { id, params: {} })) }
  const withStep = (at: number, step: FilterStep) => chain.map((item, i) => i === at ? step : item)
  const withParam = (at: number, name: string, value: number) => withStep(at, { ...chain[at], params: { ...chain[at].params, [name]: value } })
  const move = (at: number, by: -1 | 1) => {
    const next = [...chain], [step] = next.splice(at, 1)
    next.splice(at + by, 0, step)
    void wear(next)
  }

  const title = chain.length ? chain.map(step => nameOf(step.id)).join(' › ') : t('filter.none.title')
  // ST-12 (STAGE 编辑画布): the controller as it is drawn is the canvas; beside it which filters are on, then the layers in
  // the order they are drawn, each with its numbers; under it back to how it was, and all off. Changes are written at once.
  return <div ref={root}>
    <SlabPanel canvas label={t('workshop.tool.filter.name')} title={title} hint={chain.length ? t('filter.order.hint') : t('filter.none.hint')}
      foot={<>
        {message && <Notice tone={message.error ? 'error' : undefined}>{message.text}</Notice>}
        <ActionRow spread>
          <Button size="default" disabled={!before || same(before, chain)} onClick={() => { if (before) { setMessage(null); void wear(before) } }}>{t('filter.restore.action')}</Button>
          <Button size="default" disabled={!chain.length} onClick={() => { setMessage(null); void wear([]) }}>{t('filter.clear.action')}</Button>
        </ActionRow>
      </>}
      side={<>
        <Card title={t('filter.chain.label')}>
          <ToggleChips label={t('filter.chain.label')} values={chain.map(step => step.id)} onChange={toggle}
            options={filterIds.map(id => ({ value: id, label: nameOf(id) }))} />
        </Card>
        {chain.map((step, at) => <Card key={step.id} title={t('filter.step.title', { index: at + 1, name: nameOf(step.id) })}
          actions={chain.length > 1 && <>
            <IconButton label={t('filter.step.earlier.action')} disabled={at === 0} icon={<ArrowUp size={15} aria-hidden="true" />} onClick={() => move(at, -1)} />
            <IconButton label={t('filter.step.later.action')} disabled={at === chain.length - 1} icon={<ArrowDown size={15} aria-hidden="true" />} onClick={() => move(at, 1)} />
          </>}>
          <Rows>
            {Object.entries(filterParams[step.id]).map(([name, spec]) =>
              <Row key={name} title={paramLabel(name)}>
                <Slider label={paramLabel(name)} value={paramOf(step, name)} min={spec.min} max={spec.max} step={spec.step}
                  onPreview={value => { dragFrom.current ??= currentChain(); setCurrentChain(withParam(at, name, value)) }}
                  onCommit={value => void wear(withParam(at, name, value))} />
              </Row>)}
          </Rows>
        </Card>)}
      </>}>
      <DualSenseScene selectedInput={null} activeValuesRef={values} subscribeActiveValues={model.subscribeActiveValues}
        attitudeRef={model.appearance.follow ? model.attitudeRef : undefined} shellColor={model.appearance.shell}
        availableInputs={[]} mappedInputs={noInputs} onSelect={none} onDeselect={none} />
    </SlabPanel>
  </div>
}

export const tool: WorkshopTool = {
  id: 'filter', label: t('workshop.tool.filter.name'), order: 50, slab: noSlab, dualSenseOnly: true,
  render: ({ model }) => <FilterBench model={model} />,
}
