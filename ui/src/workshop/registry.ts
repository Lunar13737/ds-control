// CFG-REMIND · Workshop: the tools, one file each in `workshop/tools/`, collected with Vite's `import.meta.glob` (as the
// settings sections are). A new tool is one new file exporting `tool`; WorkshopView is never edited for it.
import type { ReactNode } from 'react'
import type { SlabPlace } from '../blocks'
import type { BridgeClient } from '../bridge'
import type { DSControlModel } from '../hooks/useDSControl'
import type { WorkshopEvent } from '../contracts/workshop'

/** Why Workshop was opened from elsewhere: make or edit something and hand it back (a reminder's voice). */
export interface WorkshopIntent {
  tool: string
  /** What to open first (for the voice editor: `assets/voice/….wav`); absent: start empty. */
  open?: string | null
  /** Said on the page: 「做好后用于提醒「喝水」」. */
  purpose?: string
  /** A name to start from (what it will be saved as). */
  name?: string
  /** ST-11: the reminder that asked (its rule ID): the result goes to it and to no other. */
  reminderID?: string
}
/** What a tool hands back when the intent is done. */
export interface WorkshopResult { path: string; seconds?: number; warning?: string | null
  /** ST-11: the reminder chosen in the tool instead, when the one that asked was deleted meanwhile. */
  reminderID?: string }

export interface WorkshopContext {
  model: DSControlModel
  client: BridgeClient
  /** Set when Workshop was opened for this tool from elsewhere. */
  intent: WorkshopIntent | null
  /** Plays the action's voice-coil cue (maintainer rule: every action has one). */
  emit: (event: WorkshopEvent) => void
  /** Hands the result back to whoever opened Workshop and goes back there. */
  done: (result: WorkshopResult) => void | Promise<void>
  /** Goes back without a result. */
  cancel: () => void
  /** Protect unsaved work when leaving Workshop: the question names this tool (its label), or `name` when given
   *  (TB-01; 主题 can say which theme). */
  changed: (dirty: boolean, name?: string) => void
}

export interface WorkshopTool {
  /** Unique; what an intent names. */
  id: string
  label: string
  /** Requires hardware or rendering features that the Xbox view cannot preview. */
  dualSenseOnly?: boolean
  /** Smaller first. */
  order: number
  render: (context: WorkshopContext) => ReactNode
  /** Where this tool wants the slab while it is shown; else off the page (`noSlab`). Null: none (FIX-1207: 主题 draws its own,
   *  in the sample that is its page). */
  slab?: SlabPlace | null
}

/** Sorted by order; a repeated id is an error (two files claiming one tool). */
export function collectTools<T extends { id: string; order: number }>(tools: T[]): T[] {
  const seen = new Set<string>()
  for (const tool of tools) {
    if (seen.has(tool.id)) throw new Error(`tool ${tool.id} is defined twice`)
    seen.add(tool.id)
  }
  return [...tools].sort((a, b) => a.order - b.order || a.id.localeCompare(b.id))
}

const modules = import.meta.glob<{ tool?: WorkshopTool }>('./tools/*.tsx', { eager: true })
/** A file in `tools/` without `tool` (a helper) is skipped. */
export const workshopTools: WorkshopTool[] = collectTools(Object.values(modules).flatMap(module => module.tool ? [module.tool] : []))
