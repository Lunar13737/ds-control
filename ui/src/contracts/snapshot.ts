import type { ControllerDescriptor } from './bridge.generated'
// CFG-CORE: the native status the page shows (connection, permissions, haptics, microphone, reminders, handoff).
import type { Revision, FieldError, RefreshResult } from './config'
import type { Memo } from './memo'
import type { LiveInput } from './input'
import type { StoredTheme } from '../theme/stored'
import type { WheelSlot } from '../core/wheel'
import type { StoredStep } from '../filter/stored'
export type Permission = 'authorized' | 'denied' | 'restricted' | 'notRequested' | 'unknown' | 'needsRepair' | 'needsRestart'
/** BT-REPAIR: what the Bluetooth audio component's self-check found (`AudioHelper.Check`). */
export type AudioHelperCheck = 'ok' | 'missing' | 'helperDiffers' | 'pluginMissing' | 'pluginDiffers' | 'notAnswering'
export interface Snapshot {
  controller?: ControllerDescriptor
  connection: { state: 'connected' | 'notDetected' | 'ambiguous' | 'refreshing' | 'faulted' | 'handedBack'; transport: 'usb' | 'bluetooth' | 'remote' | null; deviceName: string | null; hidCount: number }
  desktopEnabled: boolean; sticksEnabled: boolean
  /** `bluetoothAudio`: the packaged App's Bluetooth audio helper, installed once with a password; absent outside the App.
   * `needsRepair` (only there): installed, but its self-check failed; `audioHelper.check` says why. */
  permissions: { accessibility: Permission; inputMonitoring: Permission; microphone: Permission; bluetoothAudio?: Permission; localNetwork?: Permission }
  version: string
  /** TASTE-902: the App has shown the first-run guide on this Mac; absent from older native builds (the page's own mark then). */
  firstRunSeen?: boolean
  /** `inputMonitoring: needsRestart` (TASTE-902): given after launch; only a reopened App reads the controller. */
  /** BT-REPAIR: the Bluetooth audio component; absent outside the packaged App and from older native builds. */
  audioHelper?: { service: 'enabled' | 'requiresApproval' | 'needsRepair' | 'notRegistered'; connected: boolean; build: string | null; check: AudioHelperCheck | null } | null
  config: { revision: Revision; source: 'builtIn' | 'file'; phase: 'idle' | 'preparing' | 'releasing' | 'committing' | 'cleanupPending'; diagnostics: FieldError[] }
  lastRefresh: { finishedAt: string; result: RefreshResult } | null; uiAvailable: boolean
  /** TASTE-105: the theme stored in the configuration (a preset's id or one of the player's own); absent from older native builds. */
  theme?: StoredTheme
  /** FILTER: the chain stored in the configuration, as config.json writes it; absent from older native builds. */
  filter?: StoredStep[]
  /** Two-Mac handoff; absent from older native builds. `target` is who this Mac's controller drives, or `controlled` when the other Mac drives this one. */
  handoff?: Handoff
  /** Design COIL: the voice-coil feel (a lab material or `motor`) and its strength 0.1–1.5; absent from older native builds. */
  haptics?: Haptics
  /** Design VOICE R1; absent from older native builds. `current` is the system input's device id. */
  microphone?: Microphone
  /** LOGIN-START: whether the App starts with the session. `blocked`: switched off in the system's own list. null: this build cannot; absent from older native builds. */
  startAtLogin?: StartAtLogin | null
  /** Whether it looks for a newer version. null: this build cannot; absent from older native builds. */
  updateCheck?: boolean | null
  /** Design VOICE R2–R7: the recording running, and recordings waiting for review. */
  memo?: Memo
  /** REC-LEVEL (F1): the last recording or recognition that stopped on its own; `id` grows, `at` is ms since 1970. */
  recordingStop?: RecordingStopNote | null
  /** Controller recording (design 12.3): `id` counts recordings; a finished one has `trigger` or `error`. */
  recording?: { id: number; active: boolean; trigger?: string; error?: string }
  /** TSK-TEACH R2: the trigger stage's last decisions, oldest first; `id` grows, so each is handled once. */
  combo?: ComboEvent[]
  /** TSK-REMIND R3: the controller's battery (10% steps), null while no controller sends reports. */
  battery?: { level: number; charging: boolean } | null
  /** TSK-REMIND-2: the workday and the reminders on the clock. */
  reminders?: Reminders
}
export type RecordingStopReason = 'deviceLost' | 'permission' | 'error' | 'timeout' | 'controllerLost'
export interface RecordingStopNote { id: number; kind: 'memo' | 'workshop' | 'dictation' | 'transcribe'; reason: RecordingStopReason; at: number }
export type ReminderKind = 'battery-critical' | 'battery-low' | 'stand' | 'water'
export type { ReminderEntry as ScheduledReminder, ReminderStatus as Reminders } from './reminders'
import type { ReminderStatus as Reminders } from './reminders'
/** `step`: the prefix is held and `steps` match so far; `fired`: `trigger` went off; `wrong`: `steps` begin no combo;
 * `reversed`: the prefix's keys went down in the wrong order; `shallow`: L2 was pulled but not past half. */
export interface ComboEvent { id: number; kind: 'step' | 'fired' | 'wrong' | 'reversed' | 'shallow'; trigger?: string; prefix?: string[]; steps?: string[] }
/** `default`: installing DS Control switches it on (Windows). */
export interface StartAtLogin { state: 'off' | 'on' | 'blocked'; default?: boolean }
export interface Haptics { feel: string; strength: number; feels: string[] }
export interface Microphone { enabled: boolean; fallback: string | null; current: string | null; devices: { uid: string; name: string }[]
  /** The system audio service has not answered for a while (it restarts after an install or update). */
  busy?: boolean; loaded?: boolean
  /** Seconds since the system audio service stopped answering quickly; null while it answers. */
  stuckSeconds?: number | null }
export type HandoffEdge = 'none' | 'left' | 'right' | 'top' | 'bottom'
/** Multi-Mac (multi-mac-forwarding.md): `controllerLink` is the controller's real link on the Mac it is connected to, while one Mac drives the other. */
/** HANDOFF-RECONNECT: why the two Macs do not link (only while there is no link). */
export type HandoffProblem = 'passphrase' | 'refused' | 'unreachable' | 'denied' | 'cipher'
/** HOP-MANY: one typed address: the computer linked there, or why none is. */
export interface HandoffHost { address: string; peer: string | null; problem?: HandoffProblem | null; peerVersion?: number | null }
/** HOP-WHEEL: a computer of the round, this one (`own`) included, clockwise from it. `key`: `""` this one, its address, or `=name`
 *  for one only found on the network. `name` is what to call it (`named`: the person's own name for it). */
export interface HopComputer { key: string; name: string; named: boolean; symbol: string; slot: WheelSlot; own: boolean; online: boolean; here: boolean; problem?: HandoffProblem | null; peerVersion?: number | null }
/** `peer`: the computer driven or driving, else the first linked; `peers`: all linked, in the order the switch key goes
 *  round; `host`: the typed addresses joined by commas; `hosts`: how each of them stands. */
export interface Handoff { peers?: string[]; /** Absent from older native builds. */ computers?: HopComputer[]; hosts?: HandoffHost[]; problem?: HandoffProblem | null; listening?: boolean; /** Windows (XP-307): whether Windows Firewall lets the other computer in. */ firewall?: 'ask' | 'allowed' | 'blocked' | null; enabled: boolean; edge: HandoffEdge; peer: string | null; target: 'local' | 'remote' | 'controlled'; host?: string; addresses?: string[]; controllerLink?: 'usb' | 'bluetooth' | null
  /** The other Mac has the right passphrase but another protocol version (another build); `version` is this one's. */
  peerVersion?: number | null; version?: number }
export type NativeEvent = { version: 1; type: 'status'; payload: Snapshot } | { version: 1; type: 'liveInput'; payload: LiveInput }
