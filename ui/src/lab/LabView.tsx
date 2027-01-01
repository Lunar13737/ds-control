// LAB: the top-level page for experiments (`registry.ts`), shown as small pages on the shared `Sections` bar
// (L2 / R2, [ ], or a click), like Workshop. Only the page showing is told it is active.
import { useState } from 'react'
import { PanelRightClose, PanelRightOpen } from 'lucide-react'
import { boardSlab, Button, centredSlab, Moment, sceneSlab, Sections, useSection, useSlab, useSlabGeometry } from '../blocks'
import { labExperiments, type LabExperiment } from './registry'
import { useXbox } from '../core/controllerFamily'
import { FullButton } from './full'
import './lab.css'
import './frozen.css'
import { t } from '../i18n'

const labSceneSlab = sceneSlab()
/** ST-13 (STAGE §4.6): options put away, the scene takes the whole stage, so the slab runs under all of it (ST-01 `boardSlab`). */
const labFoldedSlab = boardSlab()

/** R3 checks: where the trial's middle is (page px from the top: under the section bar, title to button ≈ 420px tall). */
const trialMiddle = 320

export function LabView({ experiments: all = labExperiments }: { experiments?: LabExperiment[] }) {
  const xbox = useXbox()
  const experiments = xbox ? all.filter(item => !item.requiresMotion) : all
  const labels = experiments.map(item => item.label)
  const [section, setSection] = useSection(t('lab.title'), labels)
  // TASTE-515: the scene full screen (the `FullScreen` block, over the whole window; the bottom bar stays). Leaving the
  // lab ends it (the page unmounts); so does turning to another small page.
  const [full, setFull] = useState(false)
  // ST-13 (STAGE §4.6 画布优先，配置可收起): each scene experiment remembers whether its options are put away while the lab is open.
  const [foldedOf, setFoldedOf] = useState<Record<string, boolean>>({})
  // A scene's page is the scene (REFIT `SceneLayout`): the slab under it, from the left to the side column. The others
  // stand in the middle of the slab (TASTE-515: the confirmation's trial).
  const frame = useSlabGeometry()?.frame
  const showing = experiments.find(item => item.label === section)
  const scene = showing?.scene
  const folded = !!(showing && scene && foldedOf[showing.id])
  useSlab(!experiments.length ? null : scene ? folded ? labFoldedSlab : labSceneSlab : frame ? centredSlab(frame, undefined, trialMiddle) : null)
  const choose = (next: string) => { if (next !== section) setFull(false); setSection(next) }
  // TASTE-521: an empty page is the whole moment.
  if (experiments.length === 0) return <Moment inline label={t('lab.empty.title')} title={t('lab.empty.title')} sentence={t('lab.empty.status')} />
  // ST-13: the way to put the options away and back stands at the end of the section bar (ST-01: the page gives it). While
  // they are away, 全屏 (otherwise in the options) stands beside it.
  const end = showing && scene ? <>
    {folded && <FullButton full={full} setFull={setFull} />}
    <Button icon={folded ? <PanelRightOpen size={14} aria-hidden="true" /> : <PanelRightClose size={14} aria-hidden="true" />}
      onClick={() => setFoldedOf(before => ({ ...before, [showing.id]: !folded }))}>
      {folded ? t('lab.options.show.action') : t('lab.options.hide.action')}
    </Button>
  </> : undefined
  // B7: the triggers the experiment showing uses itself do not turn small pages (pad/engine.ts `switchSection`).
  return <div aria-label={t('app.tab.lab.name')} data-pad-triggers-taken={showing?.triggers?.join(' ') || undefined}>
    <Sections label={t('lab.title')} sections={experiments.map(item => ({ id: item.label, name: item.label }))} value={section} onChange={choose} end={end}
      panels={Object.fromEntries(experiments.map(item => [item.label, <section key={item.id} className="lab-body-panel" aria-label={item.label}>
        {item.render({ active: item.label === section, full: full && item.label === section, setFull, folded: !!(item.scene && foldedOf[item.id]) })}
      </section>]))} />
  </div>
}
