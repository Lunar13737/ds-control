// AC-CLI + PICK-AGENT: the `agentSkill` and `agentPermissions` page commands (PageBridge+Agent.swift,
// PageBridge+AgentPick.swift). Imported directly (`../../contracts/agent`), so the shared contracts file stays untouched.
import type { MemoTidyAgent } from './memo'
import type { PhysicalConfirmState } from './physical-confirm'

/** HARNESS: `aidaOptions` (PageBridge+MemoTidy.swift): the Agent AIDA is, and each Agent's model and effort for it. */
export interface AidaOptionsState {
  agent: string | null
  options: Record<string, { model: string | null; effort: string | null }>
  agents: MemoTidyAgent[]
  /** Each Agent's program: where the user said it is, and the one in use (null: none was found). */
  programs: Record<string, { chosen: string | null; path: string | null }>
}

export type AgentSkillState = 'installed' | 'stale' | 'foreign' | 'absent' | 'noAgent'
export interface AgentSkillAgent { id: string; label: string; target: string; state: AgentSkillState }
export interface AgentSkillStatus {
  enabled: boolean
  /** False outside an App bundle (development runs): nothing to install. */
  available: boolean
  /** `dsctl`'s absolute path inside the App. */
  dsctl: string
  stale: boolean
  targets: { id: string; path: string; state: AgentSkillState }[]
  /** The Agents found on this Mac, each with the copy it reads. */
  agents: AgentSkillAgent[]
}
export type AgentSkillAction = 'status' | 'enable' | 'disable'

export type AgentTier = 'direct' | 'confirm' | 'guide'

export interface AgentConfigBlock {
  tier?: AgentTier
  apps?: Record<string, AgentTier>
  domains?: Record<string, AgentTier>
  speech?: boolean
  stillnessGuard?: boolean
}

export interface AgentLooserItem {
  scope: 'global' | 'app' | 'domain'
  target: string | null
  confirmed: AgentTier
  configured: AgentTier
}

export interface AgentPermissionsState {
  configured: {
    tier: AgentTier
    apps: Record<string, AgentTier>
    domains: Record<string, AgentTier>
    speech: boolean
    stillnessGuard?: boolean
  }
  confirmed: {
    tier: AgentTier
    apps: Record<string, AgentTier>
    domains: Record<string, AgentTier>
    stillnessGuard?: boolean
  }
  effectiveStillnessGuard?: boolean
  stillnessUnconfirmed?: boolean
  unconfirmed: boolean
  looser: AgentLooserItem[]
  asking: boolean
  /** What the run in progress confirms: looser tiers, or turning the stillness guard off (three warnings). */
  purpose?: AgentConfirmPurpose | null
  /** The guard-off step's reason (`agent.guardWarning.<id>`): a different one each step. */
  warning?: AgentGuardWarning | null
  confirmStep?: number
  confirmTotal?: number
  last: (NonNullable<PhysicalConfirmState['last']> & {
    /** A guard-off run that ended early: all of it is void and the guard stays on. */
    voided?: boolean
    /** The warning step it reached. */
    step?: number
  }) | null
  unavailable: string | null
  started?: boolean
}

export type AgentConfirmPurpose = 'tiers' | 'guardOff'
export type AgentGuardWarning = 'unattended' | 'stop' | 'injection'
/** `guardOff`: the stillness switch asks the App to run the three warnings; the App writes the configuration itself. */
export type AgentPermissionsAction = 'status' | 'confirm' | 'cancel' | 'guardOff'
