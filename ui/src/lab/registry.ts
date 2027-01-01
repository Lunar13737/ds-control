// LAB: experiments that are not part of the office mapping, one file each in `lab/experiments/`, collected like
// Workshop's tools. A new experiment is one new file exporting `experiment`; LabView is never edited for it.
import type { ReactNode } from 'react'
import { collectTools } from '../workshop/registry'

export interface LabContext {
  active: boolean; full: boolean; setFull: (on: boolean) => void
  /** ST-13 (STAGE §4.6 画布优先，配置可收起): a scene experiment's options are put away; it passes this to `SceneLayout folded`.
   *  The way back is the lab's (the section bar's end). The scene instance stays the same either way. */
  folded?: boolean
}

export interface LabExperiment {
  id: string
  label: string
  /** Requires a genuine motion report; sticks cannot stand in for one. */
  requiresMotion?: boolean
  /** Smaller first. */
  order: number
  /** Its page is a `SceneLayout` (the scene on the slab from the left, one side column): the lab puts the slab there. */
  scene?: boolean
  /**
   * B7 (issue #23): the triggers the experiment uses on its own (air drawing holds R2). While its small page shows, a
   * quick pull of these does not turn the small page (the engine reads `data-pad-triggers-taken`, LabView sets it).
   * Both together (the dice's zero gravity) never turn one anyway (native `PadTranslator`).
   */
  triggers?: readonly ('l2' | 'r2')[]
  /** `active`: its small page is the one showing (hidden ones stay mounted; stop sensors, effects and loops).
   *  `full` / `setFull` (TASTE-515): the scene fills the window (the `FullScreen` block over everything; the bottom bar stays).
   *  `folded` (ST-13): the options column is put away (scene experiments only). */
  render: (context: LabContext) => ReactNode
}

const modules = import.meta.glob<{ experiment?: LabExperiment }>('./experiments/*.tsx', { eager: true })
export const labExperiments: LabExperiment[] = collectTools(Object.values(modules).flatMap(module => module.experiment ? [module.experiment] : []))
