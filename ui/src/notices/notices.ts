import { isXbox } from '../core/controllerFamily'
// TASTE-402 · 提醒中心. Everything that is wrong or waiting on the player, in one list (design.md §2 「一类信息一个家」:
// 报错 and what needs the player live in the top-right corner and its notice center, nowhere else).
// Pure: the model's state in, items out. The count on the corner is the items that want something done.
import type { Snapshot } from '../contracts'
import { t, type TextKey } from '../i18n'
import { soundStopLine } from '../blocks/soundStrip'

/** 待处理: the player should do something; 报错: something failed; 状态: worth knowing, nothing to do. Only the first two count. */
export type NoticeGroup = 'todo' | 'error' | 'state'
export type NoticeAction = 'grant' | 'enableDesktop' | 'restartAudio' | 'refresh' | 'relaunch' | 'maintenance'
export interface NoticeItem {
  id: string; group: NoticeGroup; title: string; detail?: string
  /** What the row's button does (`permission` names which one to open), and its words. */
  action?: { kind: NoticeAction; label: string; permission?: string }
}

/** What the center reads: the model's results and the snapshot, without the model's functions. */
export interface NoticeSources {
  snapshot: Snapshot | null | undefined
  error: { message: string } | null | undefined
  stale: boolean
  fields: readonly { path: string; message: string }[]
  diagnostics: readonly { path: string; message: string }[] | undefined
  refresh: { connectionError?: string | null; cleanupPending?: boolean } | null
  /** AC-SAFE: an outside change to config.json that was refused. */
  rejectedChange: boolean
  historyError?: string | null
  /** The clock (ms), for how long a stopped recording stays listed. */
  now?: number
}
/** REC-LEVEL (F1): a recording that stopped on its own stays in the corner this long. */
export const recordingStopShown = 120_000

const permissionNames: readonly (readonly [keyof Snapshot['permissions'], TextKey])[] = [['accessibility', 'permission.accessibility.name'], ['inputMonitoring', 'permission.inputMonitoring.name'], ['microphone', 'permission.microphone.name'], ['bluetoothAudio', 'permission.bluetoothCapture.name'], ['localNetwork', 'permission.localNetwork.name']] as const
const permissionWords: Record<string, TextKey> = { denied: 'permission.denied.status', restricted: 'permission.restricted.status', notRequested: 'permission.notDetermined.status', unknown: 'permission.unknown.status', needsRepair: 'permission.needsRepair.status', needsRestart: 'permission.needsRestart.status' }
const repairReasons: Record<string, TextKey> = { helperDiffers: 'permission.repair.helperDiffers.status', pluginMissing: 'permission.repair.pluginMissing.status', pluginDiffers: 'permission.repair.pluginDiffers.status', notAnswering: 'permission.repair.notAnswering.status' }
const connectionWords = { notDetected: 'connection.missing.status', ambiguous: 'connection.ambiguous.status', faulted: 'connection.failed.status', handedBack: 'connection.handedBack.status' } as const

/** The system audio service stops answering for a minute or two after it restarts; longer than that it is stuck. */
export function audioNote(seconds: number | null | undefined): string {
  const waited = seconds && seconds >= 5 ? (seconds >= 60 ? t('topbar.audio.waitedMinutes.status', { minutes: Math.floor(seconds / 60), seconds: seconds % 60 }) : t('topbar.audio.waited.status', { seconds })) : ''
  return waited + t((seconds ?? 0) < 60 ? 'topbar.audio.settling.status' : 'topbar.audio.stuck.status')
}

export function collectNotices(from: NoticeSources): NoticeItem[] {
  const items: NoticeItem[] = [], { snapshot } = from
  // 待处理
  if (snapshot) {
    const state = snapshot.connection.state
    // Handed back to a game is the player's choice: worth knowing, nothing to do.
    if (state === 'handedBack') items.push({ id: 'connection', group: 'state', title: t(connectionWords.handedBack) })
    else if (state in connectionWords) items.push({ id: 'connection', group: 'todo', title: t(connectionWords[state as keyof typeof connectionWords]),
      detail: t('notices.connection.hint'), action: { kind: 'refresh', label: t('topbar.refresh.action') } })
    for (const [id, name] of permissionNames) {
      if ((snapshot.controller?.family === 'xbox' || isXbox()) && (id === 'inputMonitoring' || id === 'bluetoothAudio')) continue
      const status = snapshot.permissions[id]
      if (!status || status === 'authorized') continue
      const repair = status === 'needsRepair' ? t(repairReasons[snapshot.audioHelper?.check ?? ''] ?? 'permission.repair.unknown.status') : null
      const label = status === 'needsRepair' ? t('topbar.permissions.repair.action') : status === 'unknown' || status === 'restricted' ? t('topbar.permissions.check.action') : t('topbar.permissions.grant.action')
      items.push({ id: `permission.${id}`, group: 'todo', title: t('notices.permission.title', { name: t(name) }),
        detail: repair ? t('topbar.permissions.repair.hint', { reason: repair }) : t('notices.permission.hint', { status: t(permissionWords[status] ?? 'permission.unknown.status') }),
        action: status === 'needsRestart' ? { kind: 'relaunch', label: t('notices.permission.restart.action') } : { kind: 'grant', label, permission: id } })
    }
    if (state === 'connected' && !snapshot.desktopEnabled) items.push({ id: 'desktop', group: 'todo', title: t('topbar.desktopOff.title'), detail: t('topbar.desktopOff.hint'),
      action: { kind: 'enableDesktop', label: t('topbar.desktopOn.action') } })
    if (snapshot.microphone?.busy) {
      const stuck = (snapshot.microphone.stuckSeconds ?? 0) >= 60
      items.push({ id: 'audio', group: stuck ? 'todo' : 'state', title: t('topbar.audio.loading.status'), detail: audioNote(snapshot.microphone.stuckSeconds),
        action: stuck ? { kind: 'restartAudio', label: t('topbar.audio.restart.action') } : undefined })
    }
    if (state === 'connected' && !snapshot.sticksEnabled) items.push({ id: 'sticks', group: 'state', title: t('topbar.sticks.locked.label') })
  }
  if (from.refresh?.cleanupPending) items.push({ id: 'releasing', group: 'state', title: t('diagnostics.releasing.status') })
  // 报错
  if (from.error) items.push({ id: 'operation', group: 'error', title: t('notices.operation.title'), detail: from.error.message })
  if (from.stale) items.push({ id: 'stale', group: 'error', title: t('diagnostics.stale.error'), action: { kind: 'refresh', label: t('topbar.refresh.action') } })
  for (const message of new Set(from.fields.map(field => field.message))) items.push({ id: `field.${message}`, group: 'error', title: t('notices.field.title'), detail: message })
  for (const field of from.diagnostics ?? []) items.push({ id: `diagnostic.${field.path}`, group: 'error', title: t('notices.field.title'), detail: t('reminders.field.error', { path: field.path, message: field.message }) })
  if (from.rejectedChange) items.push({ id: 'rejected', group: 'error', title: t('topbar.configFile.rejected.title'), detail: t('topbar.configFile.rejected.hint'),
    action: { kind: 'maintenance', label: t('notices.maintenance.action') } })
  if (from.refresh?.connectionError) items.push({ id: 'refresh', group: 'error', title: t('notices.refresh.title'), detail: t('diagnostics.connection.error', { message: from.refresh.connectionError }),
    action: { kind: 'refresh', label: t('topbar.refresh.action') } })
  const stop = from.snapshot?.recordingStop
  if (stop && (from.now ?? Date.now()) - stop.at < recordingStopShown) items.push({ id: `recordingStop.${stop.id}`, group: 'error', title: soundStopLine(stop.kind, stop.reason) })
  if (from.historyError) items.push({ id: 'history', group: 'error', title: t('notices.history.title'), detail: t('configStatus.history.error', { error: from.historyError }) })
  return items
}

/** The number on the corner: what wants something done. */
export const noticeCount = (items: readonly NoticeItem[]) => items.filter(item => item.group !== 'state').length
