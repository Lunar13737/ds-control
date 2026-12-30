// 设置 › Agent (TASTE-509, an 「选项 + 情境」 page): Agent interaction tiers (PICK-AGENT) and the ds-control Skill in
// local Agents (AC-CLI). The confirmations (the physical one, the three warnings to turn the stillness guard off) are the
// App's runs, shown on a moment; this page only starts them and relays 取消 — unchanged by TASTE-509.
import { useCallback, useEffect, useState } from 'react'
import type { SettingsSection } from '../registry'
import type { DSControlModel } from '../../hooks/useDSControl'
import type {
  AgentConfigBlock,
  AgentGuardWarning,
  AgentPermissionsAction,
  AgentPermissionsState,
  AgentSkillAction,
  AgentSkillStatus,
  AgentTier,
} from '../../contracts/agent'
import type { PhysicalConfirmState } from '../../contracts/physical-confirm'
import {
  AddButton,
  AmountRow,
  ChoiceRow,
  DeleteButton,
  LayerRow,
  OptionGroup,
  SettingsColumn,
  type ContextItem,
  Hint,
  FieldError,
  Inline,
  Moment,
  Notice,
  OpenRow,
  PhysicalConfirmPad,
  Row,
  Rows,
  Select,
  SwitchRow,
  TextField,
  confirmFailureText,
} from '../../blocks'
import { AidaAgentGroup, TidyAgentGroup } from '../../components/AgentChoiceGroups'
import { InstalledAppPicker } from '../../components/InstalledAppPicker'
import { usePhysicalConfirm } from '../../hooks/usePhysicalConfirm'
import { selfApp } from '../../core/profiles'
import { NativeError } from '../../bridge'
import { t } from '../../i18n'
import { KeyText } from '../../components/input-icons/KeyGlyph'
import { usePadCue } from '../../pad/PadLayer'
import { useBridge } from '../../workshop/bridge'
import { about, layerItem } from '../context'

const TIER_ORDER: readonly AgentTier[] = ['direct', 'confirm', 'guide']

const unavailableText = (code: string | null | undefined): string => {
  if (!code) return ''
  const map: Record<string, string> = {
    noController: t('confirm.unavailable.noController.status'),
    remoteOnly: t('confirm.unavailable.remoteOnly.status'),
    forwarding: t('confirm.unavailable.forwarding.status'),
    busy: t('confirm.unavailable.busy.status'),
  }
  return map[code] ?? t('agent.permissions.unavailableOther.status')
}

/**
 * Why the Skill switch failed, in words: the App's own sentence for a known problem (it comes from the dictionary);
 * otherwise (a write error's raw text, a dropped link) one sentence from the dictionary, never the raw error.
 */
const skillProblem = (error: unknown, enabling: boolean): string => {
  if (error instanceof NativeError && error.code !== 'SKILL_WRITE' && error.message) return error.message
  return t(enabling ? 'agent.skill.installFailed.error' : 'agent.skill.removeFailed.error')
}

/** Normalizes a typed domain or pasted URL (`https://gist.github.com/foo` -> `gist.github.com`); null when invalid. */
export function normalizeAgentDomain(raw: string): string | null {
  let candidate = raw.trim().toLowerCase()
  if (!candidate) return null
  if (candidate.includes('://')) {
    try {
      const parsed = new URL(candidate)
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return null
      candidate = parsed.hostname.toLowerCase()
    } catch {
      return null
    }
  } else {
    const slash = candidate.indexOf('/')
    if (slash >= 0) candidate = candidate.slice(0, slash)
    if (!candidate.includes('[')) {
      const colon = candidate.lastIndexOf(':')
      if (colon >= 0) candidate = candidate.slice(0, colon)
    }
  }
  while (candidate.endsWith('.')) candidate = candidate.slice(0, -1)
  if (!candidate || candidate.length > 253) return null
  if (candidate === 'localhost') return candidate
  if (!candidate.includes('.')) return null
  const labels = candidate.split('.')
  if (
    labels.length === 4 &&
    labels.every(label => {
      if (!/^[0-9]{1,3}$/.test(label)) return false
      if (label.length > 1 && label.startsWith('0')) return false
      const n = Number(label)
      return n >= 0 && n <= 255
    })
  ) {
    return candidate
  }
  for (const label of labels) {
    if (!label || label.length > 63) return null
    if (label.startsWith('-') || label.endsWith('-')) return null
    if (!/^[a-z0-9-]+$/.test(label)) return null
  }
  const tld = labels[labels.length - 1]
  if (!/[a-z]/.test(tld)) return null
  return candidate
}

const tierName = (tier: AgentTier) => t.of('agent.tier', `${tier}.action`)
const tierHint = (tier: AgentTier) => <KeyText text={t.of('agent.tier', `${tier}.hint`)} />
const warningTitle = (id: AgentGuardWarning) => t.of('agent.guardWarning', `${id}.title`)
const warningReason = (id: AgentGuardWarning) => t.of('agent.guardWarning', `${id}.reason`)

type Last = NonNullable<AgentPermissionsState['last']>
/** Why a run ended without confirming, in words, or null when the outcome says it all. */
function endedWhy(last: Last): string | null {
  const reason = last.reason as string | undefined
  if (reason === 'changed') return t('agent.permissions.changed.error')
  if (last.outcome === 'untrusted') return confirmFailureText(last)
  if (last.outcome === 'cancelled') return reason === 'timeout' ? t('confirm.outcome.timeout.status')
    : reason === 'controllerLost' ? t('confirm.outcome.controllerLost.status') : t('confirm.outcome.cancelled.status')
  return null
}

/**
 * N2 / PICK-GUARD: the confirmation the App is running, centred over the page. The App owns the run (its steps, its
 * time limits, what voids it); this only shows it and relays 取消. Turning the stillness guard off is three warnings,
 * each with its own reason, on a moment in 警; looser tiers are one confirmation on a plain moment.
 */
function AgentConfirmDialog({ perm, state, onCancel }: { perm: AgentPermissionsState; state: PhysicalConfirmState | null; onCancel: () => void }) {
  const guardOff = perm.purpose === 'guardOff'
  const title = guardOff ? t('agent.guardOff.title') : t('agent.permissions.confirm.prompt')
  const step = perm.confirmStep ?? 1, total = perm.confirmTotal ?? 1
  // Its one control is 取消 (the confirmation's own), where the focus lands; ○ cancels too.
  // TASTE-208: a moment — the whole window; a warning is 警, its step, its reason as the title, one sentence, the dials.
  const warning = guardOff ? perm.warning : undefined
  return <Moment label={title} tone={guardOff ? 'danger' : undefined} onClose={onCancel}
    step={warning ? { label: t('agent.guardOff.step.label', { step, total }), step, total } : null}
    title={warning ? warningTitle(warning) : title} sentence={warning ? warningReason(warning) : undefined}
    note={guardOff ? t('agent.guardOff.void.hint') : undefined}>
    <PhysicalConfirmPad state={state} onCancel={onCancel} countdown={guardOff}
      title={guardOff ? t('agent.guardOff.confirm.prompt') : t('confirm.title')} />
  </Moment>
}

export function AgentPermissions({ model, skill }: { model: DSControlModel; skill?: AgentSkill }) {
  const client = useBridge()
  const cue = usePadCue()
  const [perm, setPerm] = useState<AgentPermissionsState | null>(null)
  const [pickingApp, setPickingApp] = useState(false)
  const [domainInput, setDomainInput] = useState('')
  const [domainError, setDomainError] = useState<string | null>(null)
  const [since, setSince] = useState<number | null>(null)

  const askPerm = useCallback((action: AgentPermissionsAction) =>
    client.request<AgentPermissionsState>('agentPermissions', { action })
      .then(reply => reply && typeof reply === 'object' && 'unconfirmed' in reply ? reply : null)
      .catch(() => null), [client])

  const refreshPerm = useCallback(async () => {
    if (!client.isActive) return null
    const next = await askPerm('status')
    if (next) setPerm(next)
    return next
  }, [askPerm, client.isActive])

  const rawConfig = model.fullDraft as (Record<string, unknown> & {
    agent?: AgentConfigBlock
    parameters?: Record<string, unknown>
  }) | null
  // The reaction window's bounds come from the App's catalog and its value from the App's configuration (which holds
  // the default when nothing was set): nothing about it is written here. An App that sends neither shows no row.
  const stepSpec = model.envelope?.catalog.parameters.find(p => p.path === 'agentStepDelay')
  const rawStepDelay = rawConfig?.parameters?.agentStepDelay
  const defaultStepDelay = model.envelope?.defaults?.parameters?.agentStepDelay
  const stepBounds = stepSpec && typeof stepSpec.min === 'number' && typeof stepSpec.max === 'number'
    ? { min: stepSpec.min, max: stepSpec.max } : null
  const stepDelay = stepBounds && typeof rawStepDelay === 'number'
    ? Math.min(stepBounds.max, Math.max(stepBounds.min, rawStepDelay)) : null
  const agentCfg: Required<AgentConfigBlock> = {
    tier: rawConfig?.agent?.tier ?? 'confirm',
    apps: rawConfig?.agent?.apps ?? {},
    domains: rawConfig?.agent?.domains ?? {},
    speech: rawConfig?.agent?.speech ?? false,
    stillnessGuard: rawConfig?.agent?.stillnessGuard ?? true,
  }
  const hasDirectRule = agentCfg.tier === 'direct'
    || Object.values(agentCfg.apps).includes('direct')
    || Object.values(agentCfg.domains).includes('direct')

  const appKeys = Object.keys(agentCfg.apps).sort()
  const domainKeys = Object.keys(agentCfg.domains).sort()

  useEffect(() => {
    if (appKeys.length > 0 && !model.applications.length) void model.listApplications(false)
  }, [appKeys.length]) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    void refreshPerm()
  }, [refreshPerm, model.envelope?.revision.counter])

  const asking = !!perm?.asking
  const confirm = usePhysicalConfirm(asking)

  // The App moves the run along (next warning, done, void); the page reads it again when the confirmation it shows
  // changes: a new request (new targets) or one that ended. No timer of its own.
  const targetKey = confirm.state?.targets ? `${confirm.state.targets.left}:${confirm.state.targets.right}` : ''
  const confirmActive = !!confirm.state?.active
  useEffect(() => {
    if (asking && confirm.state) void refreshPerm()
  }, [asking, confirmActive, targetKey, confirm.state?.last?.at]) // eslint-disable-line react-hooks/exhaustive-deps

  if (!rawConfig) return null

  const saveAgent = async (next: AgentConfigBlock) => {
    const nextTier = next.tier ?? 'confirm'
    const nextApps = next.apps && Object.keys(next.apps).length > 0 ? next.apps : undefined
    const nextDomains = next.domains && Object.keys(next.domains).length > 0 ? next.domains : undefined
    const nextHasDirect = nextTier === 'direct'
      || Object.values(nextApps ?? {}).includes('direct')
      || Object.values(nextDomains ?? {}).includes('direct')
    const clean: AgentConfigBlock = {
      tier: nextTier,
      apps: nextApps,
      domains: nextDomains,
      speech: next.speech ? true : undefined,
      stillnessGuard: nextHasDirect && next.stillnessGuard === false ? false : undefined,
    }
    const ok = await model.applyParameter('agent', clean)
    if (ok) {
      cue('activate')
      await refreshPerm()
    } else {
      cue('deny')
    }
  }

  /** Starts a run in the App (`confirm`: what the configuration loosened; `guardOff`: the three warnings). */
  const start = async (action: 'confirm' | 'guardOff') => {
    setSince(Date.now() - 1000)
    const reply = await askPerm(action)
    if (reply) {
      setPerm(reply)
      cue(reply.started ? 'open' : 'deny')
    } else cue('deny')
  }

  const cancelConfirm = async () => {
    const reply = await askPerm('cancel')
    if (reply) setPerm(reply)
  }

  const commitDomain = () => {
    const normalized = normalizeAgentDomain(domainInput)
    if (!normalized) {
      setDomainError(t('agent.domains.invalid.error'))
      cue('deny')
      return
    }
    if (agentCfg.domains[normalized]) {
      setDomainError(t('agent.domains.duplicate.error'))
      cue('deny')
      return
    }
    setDomainError(null)
    setDomainInput('')
    void saveAgent({ ...agentCfg, domains: { ...agentCfg.domains, [normalized]: 'confirm' } })
  }

  const appName = (bundle: string) => model.applications.find(app => app.id === bundle)?.name ?? bundle
  const looserGlobal = perm?.looser.find(item => item.scope === 'global')
  const looserForApp = (bundle: string) => perm?.looser.find(item => item.scope === 'app' && item.target === bundle)
  const looserForDomain = (domain: string) => perm?.looser.find(item => item.scope === 'domain' && item.target === domain)

  const tierOptions = TIER_ORDER.map(value => ({ value, label: tierName(value) }))
  const whyUnavailable = perm?.unavailable ? unavailableText(perm.unavailable) : ''
  const pending = !!perm?.unconfirmed && !asking
  // The switch shows whether the guard works now: on until the App has confirmed it off.
  const guardOn = !hasDirectRule || (perm?.effectiveStillnessGuard ?? agentCfg.stillnessGuard)

  let lastNotice: { text: string; error: boolean; detail?: string | null } | null = null
  const last = perm?.last
  if (last && since !== null && last.at >= since && !asking) {
    if (last.voided) lastNotice = { text: t('agent.guardOff.voided.error', { step: last.step ?? 1 }), error: true, detail: endedWhy(last) }
    else switch (last.outcome) {
      case 'confirmed':
        if (!perm?.unconfirmed) lastNotice = { text: t('agent.permissions.confirmed.status'), error: false }
        break
      case 'cancelled':
        lastNotice = { text: t('agent.permissions.cancelled.status'), error: false, detail: endedWhy(last) }
        break
      case 'untrusted':
        lastNotice = { text: t('agent.permissions.untrusted.error'), error: true, detail: endedWhy(last) }
        break
      case 'unavailable':
        lastNotice = { text: t('agent.permissions.unavailable.error', { why: unavailableText(last.reason) }), error: true }
        break
    }
  }
  const pendingText = perm?.stillnessUnconfirmed ? t('agent.guardOff.pending.status')
    : t('agent.permissions.unconfirmed.status', { count: perm?.looser.length ?? 0 })

  // TASTE-509: the context panel's items, in page order (the panel starts on the default tier).
  const ruleCount = (count: number) => count ? t('settings.apps.count.label', { count }) : t('value.none.label')
  const items: Record<string, ContextItem> = {
    'agent.tier': { about: about('agent.tier'), default: tierName('confirm'), meta: tierHint(agentCfg.tier) },
    'agent.speech': { about: about('agent.speech'), default: t('value.off.label') },
    'agent.apps': layerItem('agent.apps'),
    'agent.domains': layerItem('agent.domains'),
    'agent.stillnessGuard': { about: about(hasDirectRule ? 'agent.stillnessGuard' : 'agent.stillnessGuard.directOnly'), default: t('value.on.label'),
      meta: t('agent.permissions.limits.hint') },
    'agent.pending': { about: about('agent.pending') },
    ...(stepBounds && stepDelay !== null ? {
      'parameters.agentStepDelay': { about: about('parameters.agentStepDelay'), range: t('agent.stepDelay.range.label', { min: stepBounds.min, max: stepBounds.max }),
        default: typeof defaultStepDelay === 'number' ? t('unit.secondsValue.label', { value: defaultStepDelay }) : undefined },
    } : {}),
    'agent.skill': { about: skill?.status ? t('agent.hint', { path: skill.status.dsctl }) : about('agent.skill') },
    'agent.agents': { about: about('agent.agents') },
    'agent.aida.agent': { about: about('agent.aida.agent') },
    'agent.aida.model': { about: about('agent.aida.model'), default: t('memo.tidy.model.default.label') },
    'agent.aida.effort': { about: about('agent.aida.effort'), default: t('memo.tidy.effort.default.label') },
    'agent.programs': layerItem('agent.programs'),
    'agent.tidy.agent': { about: about('agent.tidy.agent') },
    'agent.tidy.model': { about: about('agent.tidy.model'), default: t('memo.tidy.model.default.label') },
    'agent.tidy.effort': { about: about('agent.tidy.effort'), default: t('memo.tidy.effort.default.label') },
    'agent.tidy.off': { about: about('agent.tidy.off') },
  }

  const page = <>
    <OptionGroup>
      <ChoiceRow title={t('agent.tier.label')} setting="agent.tier" options={tierOptions} value={agentCfg.tier} disabled={asking}
        mark={looserGlobal ? <small>{t('agent.permissions.pendingMark.status', { tier: tierName(looserGlobal.confirmed) })}</small> : undefined}
        onChange={tier => void saveAgent({ ...agentCfg, tier })} />
      <SwitchRow title={t('agent.speech.label')} setting="agent.speech" checked={agentCfg.speech} disabled={asking}
        onChange={speech => void saveAgent({ ...agentCfg, speech })} />
    </OptionGroup>
    {skill && <AidaAgentGroup />}
    {skill && <TidyAgentGroup model={model} />}
    <OptionGroup title={t('agent.rules.title')}>
      <LayerRow setting="agent.apps" title={t('agent.apps.title')} value={ruleCount(appKeys.length)}>
        {appKeys.length > 0 && <Rows label={t('agent.apps.title')}>
          {appKeys.map(bundle => {
            const name = appName(bundle)
            const looser = looserForApp(bundle)
            return <Row key={bundle} title={name}
              hint={looser ? t('agent.permissions.pendingMark.status', { tier: tierName(looser.confirmed) }) : undefined}>
              <Select label={t('agent.apps.tier.label', { name })} value={agentCfg.apps[bundle]} disabled={asking}
                onValueChange={next => void saveAgent({ ...agentCfg, apps: { ...agentCfg.apps, [bundle]: next as AgentTier } })}>
                {TIER_ORDER.map(tier => <option key={tier} value={tier}>{tierName(tier)}</option>)}
              </Select>
              <DeleteButton of={name} disabled={asking} onClick={() => {
                const nextApps = { ...agentCfg.apps }
                delete nextApps[bundle]
                void saveAgent({ ...agentCfg, apps: nextApps })
              }} />
            </Row>
          })}
        </Rows>}
        <Inline><AddButton disabled={asking} onClick={() => setPickingApp(true)}>{t('agent.apps.add.action')}</AddButton></Inline>
      </LayerRow>
      <LayerRow setting="agent.domains" title={t('agent.domains.title')} value={ruleCount(domainKeys.length)}>
        {domainKeys.length > 0 && <Rows label={t('agent.domains.title')}>
          {domainKeys.map(domain => {
            const looser = looserForDomain(domain)
            return <Row key={domain} title={domain}
              hint={looser ? t('agent.permissions.pendingMark.status', { tier: tierName(looser.confirmed) }) : undefined}>
              <Select label={t('agent.domains.tier.label', { domain })} value={agentCfg.domains[domain]} disabled={asking}
                onValueChange={next => void saveAgent({ ...agentCfg, domains: { ...agentCfg.domains, [domain]: next as AgentTier } })}>
                {TIER_ORDER.map(tier => <option key={tier} value={tier}>{tierName(tier)}</option>)}
              </Select>
              <DeleteButton of={domain} disabled={asking} onClick={() => {
                const nextDomains = { ...agentCfg.domains }
                delete nextDomains[domain]
                void saveAgent({ ...agentCfg, domains: nextDomains })
              }} />
            </Row>
          })}
        </Rows>}
        <Inline>
          <TextField label={t('agent.domains.input.label')} value={domainInput} live disabled={asking}
            placeholder={t('agent.domains.placeholder.label')} autoComplete="off" spellCheck={false}
            onCommit={text => { setDomainInput(text); if (domainError) setDomainError(null) }}
            onEnter={commitDomain} />
          <AddButton disabled={asking || !domainInput.trim()} onClick={commitDomain}>{t('agent.domains.add.action')}</AddButton>
        </Inline>
        <FieldError>{domainError}</FieldError>
      </LayerRow>
    </OptionGroup>
    <OptionGroup title={t('settings.group.safety.title')}>
      {/* Off is never set here: it starts the App's three warnings (false: not set yet). */}
      <SwitchRow title={t('agent.stillnessGuard.label')} setting="agent.stillnessGuard" checked={guardOn} disabled={asking || !hasDirectRule}
        onChange={on => { if (on) { void saveAgent({ ...agentCfg, stillnessGuard: true }); return } void start('guardOff'); return false }} />
      {!guardOn && <Notice tone="error">{t('agent.stillnessGuard.offActive.error')}</Notice>}
      {pending && <OpenRow title={t('agent.permissions.confirmNow.action')} setting="agent.pending" value={whyUnavailable || pendingText}
        disabled={!!perm?.unavailable} onOpen={() => void start('confirm')} />}
      {lastNotice && <Notice tone={lastNotice.error ? 'error' : undefined}>{lastNotice.text}</Notice>}
      {lastNotice?.detail && <Hint>{lastNotice.detail}</Hint>}
      <Hint>{t('agent.permissions.takeover.hint')}</Hint>
    </OptionGroup>
    {skill && <AgentSkillGroup skill={skill} />}
    {/* UI-0.6.1: like every settings page, the rarely changed rows are the page's last group. */}
    {stepBounds && stepDelay !== null && <OptionGroup title={t('settings.rare.title')}>
      <AmountRow title={t('agent.stepDelay.label')} setting="parameters.agentStepDelay" value={stepDelay} min={stepBounds.min} max={stepBounds.max} step={0.05}
        unit={t('unit.seconds.label')} disabled={asking}
        onCommit={next => {
          if (next === undefined) return
          void model.applyParameter('parameters.agentStepDelay', Number(next.toFixed(2)))
            .then(ok => cue(ok ? 'activate' : 'deny'))
        }} />
    </OptionGroup>}
  </>

  return <div data-agent-tier={agentCfg.tier}>
    <SettingsColumn name={t('settings.tab.agent.name')} context={items}>{page}</SettingsColumn>

    {asking && perm && <AgentConfirmDialog perm={perm} state={confirm.state} onCancel={() => void cancelConfirm()} />}

    {pickingApp && <InstalledAppPicker model={model} title={t('agent.apps.picker.title')} note={t('agent.apps.picker.hint')}
      used={[selfApp, ...appKeys]}
      onPick={bundle => {
        setPickingApp(false)
        void saveAgent({ ...agentCfg, apps: { ...agentCfg.apps, [bundle]: 'confirm' } })
      }}
      onClose={() => setPickingApp(false)} />}
  </div>
}

/** AC-CLI: whether the ds-control Skill is installed for the local Agents, and switching it. Null status: the App has
 *  no such command (or a page test's stand-in bridge answers without `agents`), and there is no group then. */
export function useAgentSkill() {
  const client = useBridge(), cue = usePadCue()
  const [status, setStatus] = useState<AgentSkillStatus | null>(null)
  const [problem, setProblem] = useState<string | null>(null)
  const ask = (action: AgentSkillAction) => client.request<AgentSkillStatus>('agentSkill', { action })
    .then(reply => Array.isArray(reply?.agents) ? reply : null)

  useEffect(() => {
    if (client.isActive) void ask('status').then(setStatus).catch(() => undefined)
  }, [client]) // eslint-disable-line react-hooks/exhaustive-deps

  const toggle = async (next: boolean) => {
    setProblem(null)
    try { const reply = await ask(next ? 'enable' : 'disable'); if (reply) setStatus(reply); cue('activate') }
    catch (error) { setProblem(skillProblem(error, next)); cue('deny') }
  }
  return { status, problem, toggle }
}
export type AgentSkill = ReturnType<typeof useAgentSkill>

/** 本机 Agent: the Skill's switch, then each Agent found on this Mac with its state. */
export function AgentSkillGroup({ skill: { status, problem, toggle } }: { skill: AgentSkill }) {
  if (!status) return null
  return <OptionGroup title={t('settings.group.agents.title')}>
    {/* The switch follows the App's answer (false: not set until it says so). */}
    <SwitchRow title={t('agent.skill.label')} setting="agent.skill" checked={status.enabled} disabled={!status.available}
      onChange={next => { void toggle(next); return false }} />
    {status.agents.length === 0 && <OpenRow title={t('agent.none.label')} setting="agent.agents" value={<span role="status">{t('agent.none.status')}</span>} />}
    {status.agents.map(agent => <OpenRow key={agent.id} title={agent.label} setting="agent.agents"
      value={<span data-agent={agent.id}>{t.of('agent.state', `${agent.state}.status`)}</span>} />)}
    {!status.available && <Notice>{t('agent.unavailable.status')}</Notice>}
    {problem && <Notice tone="error">{problem}</Notice>}
  </OptionGroup>
}

/** The Skill's group on its own (the tests'). */
export function AgentSkills() {
  return <AgentSkillGroup skill={useAgentSkill()} />
}

/** TASTE-509 · 设置 › Agent (the 506 table, §2.3): one 「选项 + 情境」 page. */
function AgentPage({ model }: { model: DSControlModel }) {
  const skill = useAgentSkill()
  return <AgentPermissions model={model} skill={skill} />
}

export const section: SettingsSection = {
  id: 'agent',
  tab: 'agent',
  column: 'left',
  order: 10,
  page: true,
  render: model => <AgentPage model={model} />,
}
