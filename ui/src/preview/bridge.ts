import { BridgeClient } from '../bridge'
import { helloFor } from '../core/hostHello'
import { slotLayout, type WheelSlot } from '../core/wheel'
import type { AidaOptionsState } from '../contracts/agent'
import type { Config, ConfigEnvelope, Handoff, HopComputer, MemoOriginal, MemoTidy, MemoTidyNote, RefreshResult, Snapshot } from '../contracts'
import { shapeCell } from '../contracts'
import { previewDefaults, previewEnvelope, previewSnapshot } from './data'
import { describeKeys } from './keyFacts'
import { previewWorkshop } from '../workshop/preview'
import { previewHaptics } from '../haptics/preview'
import { storedTheme, type ThemeBlock, type OwnTheme } from '../theme/stored'
import { guardTheme } from '../theme/model'

type Request = { version: number; id: string; type: string; payload: Record<string, unknown> }
let envelope: ConfigEnvelope = structuredClone(previewEnvelope)
let snapshot: Snapshot = structuredClone(previewSnapshot)
// A synthetic USB pad for layout checks and a hardware-free preview. Family
// selection stays in this tab. There is no event injector or haptic device.
if (typeof location !== 'undefined' && new URLSearchParams(location.hash.slice(1)).get('controller') === 'xbox') {
  snapshot.controller = { family: 'xbox', session: 'preview', state: 'connected', link: 'usb' }
  snapshot.connection = { state: 'connected', deviceName: 'Xbox Wireless Controller', transport: 'usb', hidCount: 1 }
  snapshot.battery = null
  window.__dsControllerPreference = 'auto'
  window.__dsXbox = true
  window.addEventListener('ds-xbox-preview', event => {
    const command: unknown = (event as CustomEvent).detail
    if (command !== 'family:auto' && command !== 'family:xbox' && command !== 'family:dualsense') return
    window.__dsControllerPreference = command === 'family:auto' ? 'auto' : command === 'family:xbox' ? 'xbox' : 'dualsense'
    window.dispatchEvent(new Event('ds-controller-preference'))
    window.dispatchEvent(new CustomEvent('ds-xbox', { detail: command !== 'family:dualsense' }))
  })
}
const detected = structuredClone(snapshot.connection)
// `#firstRun=1` opens as a new Mac does — no controller, nothing allowed (what is to do stands in the notice centre).
// A refresh finds the controller and 「去打开」 allows the permission a moment later, as the player would in System Settings.
/** 设置 › Agent: who AIDA is (HARNESS). */
const programs: AidaOptionsState['programs'] = { claude: { chosen: null, path: '/Users/me/.local/bin/claude' }, codex: { chosen: null, path: null }, zcode: { chosen: null, path: null },
  deepseek: { chosen: 'F:/DSH/DeepSeek Harness.exe', path: 'F:/DSH/DeepSeek Harness.exe' } }
const aida: { agent: string; options: Record<string, { model: string | null; effort: string | null }> } = { agent: 'deepseek', options: { deepseek: { model: 'deepseek-v4-pro', effort: 'high' } } }
const firstRunPreview = typeof location !== 'undefined' && new URLSearchParams(location.hash.slice(1)).get('firstRun') === '1'
if (firstRunPreview) {
  snapshot = { ...snapshot, connection: { state: 'notDetected', transport: null, deviceName: null, hidCount: 0 },
    permissions: { ...snapshot.permissions, accessibility: 'notRequested', inputMonitoring: 'notRequested' } }
}
// B9: `#desktop=off` opens with desktop control off (the top bar's lock); 「桌面已锁」 turns it on.
if (typeof location !== 'undefined' && new URLSearchParams(location.hash.slice(1)).get('desktop') === 'off') snapshot = { ...snapshot, desktopEnabled: false }
// R3-01: `#pending=none` starts with no recording waiting, so the notes popup does not cover the page being checked.
if (typeof location !== 'undefined' && new URLSearchParams(location.hash.slice(1)).get('pending') === 'none') snapshot = { ...snapshot, memo: { ...snapshot.memo!, pending: [] } }
const pushStatus = () => { previewClient.receive({ version: 1, type: 'status', payload: copy(snapshot) }) }
const copy = <T,>(value: T): T => structuredClone(value)
let keyLogOn = false
let savedFile: unknown
let voiceDriver = (typeof location !== 'undefined' && new URLSearchParams(location.hash.slice(1)).get('voiceDriver')) || 'notNeeded'
// Design VOICE §9: a few notes for the notes tab.
type PreviewNote = { name: string; title: string; time: string; seconds: number; tags: string[]; text: string; modified: number; issues?: string[]; id?: string; tidy?: MemoTidyNote | null }
// TASTE-512: `#memos=none` starts with no notes, for the empty notes tab's shots.
const noNotes = typeof location !== 'undefined' && new URLSearchParams(location.hash.slice(1)).get('memos') === 'none'
let notes: PreviewNote[] = noNotes ? [] : [
  { name: '2026-11-16 1530 麦克风验收.md', title: '2026-11-16 1530 麦克风验收', time: '2026年11月16日 15:30', seconds: 75, tags: ['技术'], text: '明天把麦克风锁定的真机验收补上\n顺便看一下 Voice Memo 的快捷指令', modified: 1, id: 'n-mic', tidy: { state: 'tidied', reason: null, raise: null } },
  { name: '2026-11-15 0810 晨跑.md', title: '2026-11-15 0810 晨跑', time: '2026年11月15日 08:10', seconds: 42, tags: ['健康'], text: '今天跑了五公里，膝盖有点酸', modified: 1, id: 'n-run',
    // SHAPE-07: three issues raised, for the issue row's widest case.
    issues: [12, 13, 128].map(number => `https://github.com/Lunar13737/ds-control-voicecoil/issues/${number}`) },
]
// AC-COVER B10: what the tidied note said before the Agent changed it.
const originals: Record<string, MemoOriginal> = { 'n-mic': { title: '2026-11-16 1530 麦克风验收', text: '嗯明天把那个麦克风锁定的真机验收补上 然后顺便看一下 voice memo 的快捷指令', tags: ['技术'], saved: Date.UTC(2026, 10, 16, 7, 31) } }
const tidyState = (change: Partial<MemoTidy> = {}) => {
  snapshot = { ...snapshot, memo: { ...snapshot.memo!, tidy: { ...snapshot.memo!.tidy!, ...change } } }
  return copy(snapshot.memo!.tidy)
}
const memoStatus = () => { previewClient.receive({ version: 1, type: 'status', payload: copy(snapshot) }) }

/** Icons made up for the preview (native hands over the App's own); Obsidian and DS Control have none and keep their letters. */
const iconColours: Record<string, string> = { 'com.google.Chrome': '#e8a33d', 'com.apple.Preview': '#4a90d9', 'com.apple.finder': '#35a7e8', 'com.apple.Notes': '#f2cf4a', 'com.lemon.lvpro': '#1f1f24', 'com.tencent.xinWeChat': '#3fb950' }
const previewIcon = (id: string) => iconColours[id] ? `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128"><rect x="12" y="12" width="104" height="104" rx="24" fill="${iconColours[id]}"/><circle cx="64" cy="64" r="26" fill="#fff"/><circle cx="64" cy="64" r="12" fill="${iconColours[id]}"/></svg>`)}` : null

export const previewClient = new BridgeClient(raw => {
  const request = raw as Request
  let result: unknown
  switch (request.type) {
  // XP-117: `#host=win` previews the page as the Windows App would show it (key caps).
  case 'hello': result = helloFor(new URLSearchParams(location.hash.slice(1)).get('host') === 'win' ? 'win' : 'mac', { 'audio.virtualMic': true }); break
  case 'getConfig': result = copy(envelope); break
  case 'getInstalledApplications': result = { applications: [
    { id: 'com.apple.Safari', name: 'Safari', path: '/Applications/Safari.app' },
    { id: 'com.apple.Terminal', name: '终端', path: '/System/Applications/Utilities/Terminal.app' },
    { id: 'md.obsidian', name: 'Obsidian', path: '/Applications/Obsidian.app' },
    { id: 'com.google.Chrome', name: 'Google Chrome', path: '/Applications/Google Chrome.app' },
    { id: 'com.apple.Preview', name: 'Preview', path: '/System/Applications/Preview.app' },
    { id: 'com.apple.finder', name: 'Finder', path: '/System/Library/CoreServices/Finder.app' },
    { id: 'com.apple.Notes', name: '备忘录', path: '/System/Applications/Notes.app' },
    { id: 'com.lemon.lvpro', name: '剪映', path: '/Applications/VideoFusion-macOS.app' },
    { id: 'com.tencent.xinWeChat', name: '微信', path: '/Applications/WeChat.app' },
  ], active: 'com.google.Chrome' }; break
  case 'getAppIcon': result = { url: previewIcon(String(request.payload.id)) }; break
  case 'getSnapshot': result = copy(snapshot); break
  case 'validateConfig': result = { valid: true, fields: [] }; break
  case 'describeKeys': result = describeKeys(request.payload.config as Config, envelope.catalog.selfProfile?.defaults.base, envelope.defaults); break
  case 'applyConfig':
    envelope = { ...envelope, config: copy(request.payload.config as Config), source: 'file',
      revision: { ...envelope.revision, counter: envelope.revision.counter + 1 } }
    snapshot = { ...snapshot, config: { ...snapshot.config, revision: envelope.revision, source: 'file' } }
    result = copy(envelope)
    break
  case 'resetBlocks':   // the preview has no blocks of its own: everything goes back
    envelope = { ...envelope, config: copy(previewDefaults), source: 'builtIn',
      revision: { ...envelope.revision, counter: envelope.revision.counter + 1 } }
    snapshot = { ...snapshot, config: { ...snapshot.config, revision: envelope.revision, source: 'builtIn' } }
    result = copy(envelope)
    break
  case 'refreshConnection': {
    if (firstRunPreview) { snapshot = { ...snapshot, connection: copy(detected) }; setTimeout(pushStatus, 600) }
    const refreshed: RefreshResult = {
      connection: { outcome: 'connected', hidCount: 1, error: null },
      configuration: { outcome: 'retained', error: null, revision: envelope.revision },
      finishedAt: new Date().toLocaleString('zh-CN'), cleanupPending: false,
    }
    result = refreshed
    break
  }
  // FILTER: 工坊 › 滤镜 writes the chain; native answers with a status that carries it (the cue plays there).
  case 'setFilter': {
    const chain = copy(request.payload.chain as Snapshot['filter'])
    envelope = { ...envelope, config: { ...envelope.config, filter: { ...envelope.config.filter, current: chain } },
      revision: { ...envelope.revision, counter: envelope.revision.counter + 1 } }
    snapshot = { ...snapshot, filter: chain, config: { ...snapshot.config, revision: envelope.revision } }
    setTimeout(pushStatus, 30)
    result = { chain }
    break
  }
  // R3-08: themes are stored in the preview's configuration, the way AppBridge+Theme.swift stores them in config.json.
  case 'useTheme': case 'saveTheme': {
    const block: ThemeBlock = copy(envelope.config.theme ?? {})
    const id = request.payload.id as string
    if (request.type === 'useTheme') block.current = id
    else if (request.payload.theme === null) { delete block.mine?.[id]; if (block.current === id) block.current = 'clearSky' }
    else { const theme = request.payload.theme as OwnTheme; block.mine = { ...block.mine, [id]: { ...theme, ...guardTheme(theme), name: theme.name } } }
    envelope = { ...envelope, config: { ...envelope.config, theme: block }, revision: { ...envelope.revision, counter: envelope.revision.counter + 1 } }
    snapshot = { ...snapshot, theme: storedTheme(block), config: { ...snapshot.config, revision: envelope.revision } }
    result = request.type === 'useTheme' ? { current: id } : { id }
    setTimeout(pushStatus, 0)
    break
  }
  case 'setAppearance':
    envelope = { ...envelope, appearance: copy(request.payload as ConfigEnvelope['appearance']) }
    result = envelope.appearance
    break
  case 'setHandoff': {
    const previous = snapshot.handoff!
    const passphrase = request.payload.passphrase
    const next: Handoff = { ...previous,
      enabled: passphrase === '' ? false : typeof passphrase === 'string' ? true : previous.enabled,
      edge: request.payload.edge as Handoff['edge'] ?? previous.edge,
      ...typeof request.payload.host === 'string' && { host: request.payload.host,
        hosts: request.payload.host.split(',').filter(Boolean).map(address => previous.hosts?.find(row => row.address === address) ?? { address, peer: null }) },
    }
    snapshot = { ...snapshot, handoff: next }
    result = copy(next)
    break
  }
  case 'setComputers': {
    const previous = snapshot.handoff!, asked = request.payload.computers as { key: string; name: string | null; symbol: string; slot: WheelSlot | null }[]
    const layout = slotLayout(asked.length > 6 ? 8 : 6), taken = new Set<WheelSlot | null>(asked.map(item => item.slot))
    const computers = asked.map(({ key, name, symbol, slot }): HopComputer => {
      const was = previous.computers?.find(item => item.key === key)
      const place = slot && layout.includes(slot) ? slot : layout.find(item => !taken.has(item))!
      taken.add(place)
      return { own: key === '', online: false, here: false, ...was, key, name: name ?? (was?.named === false ? was.name : key), named: name !== null, symbol, slot: place }
    }).sort((a, b) => layout.indexOf(a.slot) - layout.indexOf(b.slot))
    const from = computers.findIndex(item => item.own), round = [...computers.slice(from), ...computers.slice(0, from)]
    const rows = round.filter(item => !item.own)
    snapshot = { ...snapshot, handoff: { ...previous, computers: round, host: rows.map(item => item.key).join(','), hosts: rows.map(item => ({ address: item.key, peer: item.online ? item.name : null })) } }
    result = copy(snapshot.handoff!)
    break
  }
  case 'handoffPassphrase': result = { passphrase: 'demo2-demo3-demo4-demo5' }; break
  case 'reconnectHandoff': result = copy(snapshot.handoff!); break
  case 'openPermissionPane': {
    const pane = request.payload.pane as keyof Snapshot['permissions']
    if (firstRunPreview && pane in snapshot.permissions) setTimeout(() => { snapshot = { ...snapshot, permissions: { ...snapshot.permissions, [pane]: 'authorized' } }; pushStatus() }, 1500)
    result = { opened: firstRunPreview, guidance: '前端预览不会打开系统设置' }; break
  }
  case 'openLogs': result = { opened: false }; break
  case 'playHaptic': result = {}; break
  // Design 12.3/13: pretends the controller pressed one input of the chosen kind, released, and went quiet.
  case 'startRecording': {
    const id = (snapshot.recording?.id ?? 0) + 1
    snapshot = { ...snapshot, recording: { id, active: true } }
    setTimeout(() => {
      if (snapshot.recording?.id !== id || !snapshot.recording.active) return
      const trigger = ({ hold: 'hold:square', double: 'double:circle', chord: 'chord:cross+circle', tap: 'tap:touchpadQ4' } as Record<string, string>)[request.payload.kind as string] ?? 'seq:l1+l2>up,up'
      snapshot = { ...snapshot, recording: { id, active: false, trigger } }
      previewClient.receive({ version: 1, type: 'status', payload: copy(snapshot) })   // native pushes the status when it changes
    }, 2000)
    result = { started: true }
    break
  }
  case 'testMacro': result = { failedStep: null }; break
  case 'exportProfile': savedFile = copy(request.payload.file); result = { saved: true }; break
  case 'importProfile': result = { file: savedFile ?? null }; break   // opens the last exported file
  case 'finishMemo':
    snapshot = { ...snapshot, memo: { ...snapshot.memo!, tags: [...new Set([...snapshot.memo!.tags, ...(request.payload.tags as string[])])].sort(), pending: snapshot.memo!.pending.filter(item => item.id !== request.payload.id) } }
    result = { file: `${snapshot.memo!.folder}/${request.payload.title as string}.md`, note: request.payload.id }; break
  // Design VOICE R8: repositories and issues, answered locally.
  case 'addMemoRepository': {
    const url = new URL(request.payload.link as string), kind = url.hostname === 'github.com' ? 'github' as const : 'gitlab' as const
    const path = url.pathname.split('/-/')[0].replace(/^\/|\/$|\.git$/g, '')
    const repository = { id: `r${Date.now()}`, kind, host: url.hostname, path, label: `${kind === 'gitlab' ? 'GitLab' : 'GitHub'} · ${path}` }
    snapshot = { ...snapshot, memo: { ...snapshot.memo!, repositories: [...snapshot.memo!.repositories ?? [], repository] } }
    result = { id: repository.id, memo: copy(snapshot.memo) }; break
  }
  case 'setMemoFeedback': {
    const feedback = { id: 'ds-control-issues', kind: 'github' as const, host: 'github.com', path: 'Lunar13737/ds-control', label: 'GitHub · Lunar13737/ds-control', builtIn: true }
    const own = (snapshot.memo!.repositories ?? []).filter(item => !item.builtIn)
    snapshot = { ...snapshot, memo: { ...snapshot.memo!, feedback: request.payload.enabled as boolean, repositories: request.payload.enabled ? [feedback, ...own] : own } }
    result = copy(snapshot.memo); break
  }
  case 'deleteMemoRepository':
    snapshot = { ...snapshot, memo: { ...snapshot.memo!, repositories: (snapshot.memo!.repositories ?? []).filter(item => item.id !== request.payload.id) } }
    result = copy(snapshot.memo); break
  // `#github=missing` (or `signedOut`): a computer without GitHub.
  case 'issueAccess': result = { state: new URLSearchParams(location.hash.slice(1)).get('github') ?? 'ready', kind: 'github', host: 'github.com' }; break
  case 'raiseIssue': {
    const name = request.payload.name as string, repository = snapshot.memo!.repositories!.find(item => item.id === request.payload.repository)!
    snapshot = { ...snapshot, memo: { ...snapshot.memo!, issues: { raising: [name], error: null } } }; memoStatus()
    setTimeout(() => {
      notes = notes.map(note => note.name === name ? { ...note, issues: [...note.issues ?? [], `https://${repository.host}/${repository.path}/-/issues/${(note.issues?.length ?? 0) + 1}`], modified: note.modified + 1 } : note)
      const link = notes.find(note => note.name === name)!.issues!.at(-1)!
      snapshot = { ...snapshot, memo: { ...snapshot.memo!, issues: { raising: [], error: null, done: { id: (snapshot.memo!.issues?.done?.id ?? 0) + 1, name, link, error: null } } } }; memoStatus()
    }, 1200)
    result = {}; break
  }
  case 'openIssue': result = { opened: false }; break
  case 'retryMemo': result = { retrying: true }; break
  case 'setMemoTidy': {
    // The preview has no controller: asking stands for two seconds, then counts as confirmed.
    if (!request.payload.enabled) { result = { state: tidyState({ enabled: false, effective: false, unconfirmed: false, asking: null }) }; break }
    const agent = (request.payload.agent as string | undefined) ?? snapshot.memo!.tidy!.agent ?? 'claude'
    result = { started: true, state: tidyState({ asking: agent }) }
    setTimeout(() => { tidyState({ enabled: true, agent, effective: true, unconfirmed: false, asking: null, last: { outcome: 'confirmed', agent, at: Date.now() } }); memoStatus() }, 2000)
    break
  }
  case 'setMemoTidyOptions': {
    const patch: Partial<MemoTidy> = {}
    if ('model' in request.payload) patch.model = (request.payload.model as string | null) || null
    if ('effort' in request.payload) patch.effort = (request.payload.effort as string | null) || null
    result = { state: tidyState(patch) }; break
  }
  case 'aidaOptions': {
    const { agent, model, effort, forAgent } = request.payload as { agent?: string; model?: string | null; effort?: string | null; forAgent?: string }
    if (agent) aida.agent = agent
    const at = forAgent ?? aida.agent, old = aida.options[at] ?? { model: null, effort: null }
    aida.options[at] = { model: model === undefined ? old.model : model, effort: effort === undefined ? old.effort : effort }
    result = { state: copy({ ...aida, agents: snapshot.memo!.tidy!.agents, programs }) }; break
  }
  case 'setAgentProgram': {
    const { agent, path } = request.payload as { agent: string; path?: string }
    if (path !== undefined) programs[agent] = { chosen: path || null, path: path || null }
    result = { state: copy({ ...aida, agents: snapshot.memo!.tidy!.agents, programs }) }; break
  }
  case 'setMemoTidyInstructions': result = { state: tidyState({ instructions: (request.payload.text as string).trim() }) }; break
  case 'retryMemoTidy': {
    const open = snapshot.memo!.tidy!.notes ?? {}, failed = Object.keys(open).filter(id => open[id]?.state === 'failed')
    tidyState({ notes: Object.fromEntries(Object.entries(open).map(([id, note]) => [id, failed.includes(id) ? { state: 'waiting' as const, reason: null, raise: note?.raise ?? null } : note])) })
    memoStatus(); result = { retrying: failed }; break
  }
  case 'resolveMemoTidy': {
    const open = snapshot.memo!.tidy!.notes ?? {}, id = request.payload.id as string
    tidyState({ notes: { ...open, [id]: open[id] ? { ...open[id]!, raise: null } : null } }); memoStatus()
    result = { resolved: !!open[id] }; break
  }
  case 'memoOriginal': {
    const id = notes.find(item => item.name === request.payload.name)?.id
    result = { original: id && originals[id] ? copy(originals[id]) : null }; break
  }
  case 'restoreMemoOriginal': {
    const index = notes.findIndex(item => item.name === request.payload.name), first = originals[notes[index]?.id ?? '']
    notes[index] = { ...notes[index], title: first.title, tags: first.tags, text: first.text, modified: notes[index].modified + 1 }
    result = { name: notes[index].name, modified: notes[index].modified }; break
  }
  case 'setMemoFolder': result = copy(snapshot.memo); break
  case 'listMemos': result = { memos: copy(notes), tags: [...new Set(notes.flatMap(note => note.tags))].sort() }; break
  case 'readMemo': {
    const note = notes.find(item => item.name === request.payload.name)!
    result = { title: note.title, seconds: note.seconds, tags: note.tags, text: note.text, audio: true, modified: note.modified, issues: note.issues ?? [] }; break
  }
  case 'memoShape': {
    const note = notes.find(item => item.name === request.payload.name)!
    // REC-LEVEL: a made-up shape for the player's strip.
    const peaks = Array.from({ length: Math.ceil(note.seconds / shapeCell) }, (_, i) => Math.round((0.15 + 0.8 * Math.abs(Math.sin(i * 0.21)) * (i % 40 < 28 ? 1 : 0.15)) * 100) / 100)
    result = { peaks }; break
  }
  case 'saveMemo': {
    const index = notes.findIndex(item => item.name === request.payload.name), title = request.payload.title as string
    notes[index] = { ...notes[index], title, tags: request.payload.tags as string[], text: request.payload.text as string, name: `${title}.md`, modified: notes[index].modified + 1 }
    result = { name: notes[index].name, modified: notes[index].modified }; break
  }
  case 'trashMemo': notes = notes.filter(item => item.name !== request.payload.name); result = {}; break
  case 'revealMemo': case 'revealMemoFolder': result = { opened: false }; break
  case 'memoMarkdown': {
    const note = notes.find(item => item.name === request.payload.name)!, { title = note.title, tags = note.tags, text = note.text } = request.payload as { title?: string; tags?: string[]; text?: string }
    result = { markdown: ['---', `title: ${JSON.stringify(title)}`, `duration: ${note.seconds}`, `tags: ${JSON.stringify(tags)}`, '---', '', text, ''].join('\n') }; break
  }
  case 'addMemoFiles': result = { markdown: [] }; break   // the preview has no files of its own
  case 'retranscribeMemo': {
    const name = request.payload.name as string
    snapshot = { ...snapshot, memo: { ...snapshot.memo!, retranscribed: { name, text: null, error: null } } }
    setTimeout(() => { snapshot = { ...snapshot, memo: { ...snapshot.memo!, retranscribed: { name, text: '（预览）重新转写后的正文', error: null } } }; memoStatus() }, 1500)
    result = {}; break
  }
  case 'playMemo': {
    const name = request.payload.name as string, action = request.payload.action as string, duration = notes.find(item => item.name === name)?.seconds ?? 60
    const previous = snapshot.memo!.player, rate = typeof request.payload.rate === 'number' ? request.payload.rate : previous?.rate ?? 1
    const position = typeof request.payload.position === 'number' ? request.payload.position : previous?.name === name ? previous.position ?? 0 : 0
    const playing = action === 'play' || ((action === 'seek' || action === 'rate') && !!previous?.playing)
    snapshot = { ...snapshot, memo: { ...snapshot.memo!, player: action === 'stop' || (action === 'rate' && previous?.name !== name) ? { rate } : { name, playing, position, duration, rate } } }
    memoStatus(); result = { player: snapshot.memo!.player }; break
  }
  case 'testReminder':
  case 'reminderTimer':
  case 'previewReminder':
    result = copy(snapshot.reminders); break
  case 'setHaptics':
    snapshot = { ...snapshot, haptics: { ...snapshot.haptics!, feel: request.payload.feel as string, strength: request.payload.strength as number } }
    result = copy(snapshot.haptics); break
  case 'setUpdateCheck':
    snapshot = { ...snapshot, updateCheck: request.payload.enabled === true }
    result = copy({ updateCheck: snapshot.updateCheck }); break
  case 'setStartAtLogin':
    snapshot = { ...snapshot, startAtLogin: { state: request.payload.enabled === true ? 'on' : 'off' } }
    result = copy({ startAtLogin: snapshot.startAtLogin }); break
  case 'setMicLock':
    snapshot = { ...snapshot, microphone: { ...snapshot.microphone!, enabled: request.payload.enabled === true, fallback: request.payload.fallback as string | null } }
    result = copy(snapshot.microphone); break
  case 'enableDesktop': snapshot = { ...snapshot, desktopEnabled: true }; result = {}; break
  case 'openGuide': result = { opened: true }; break
  case 'setFirstRunSeen': snapshot = { ...snapshot, firstRunSeen: true }; result = { seen: true }; break
  case 'relaunchApp': snapshot = { ...snapshot, permissions: { ...snapshot.permissions, inputMonitoring: 'authorized' } }; pushStatus(); result = { relaunching: true }; break
  // XP-310: `#voiceDriver=missing` (or restart, failed …) shows the row as a Windows without the driver would.
  case 'voiceDriver': {
    if (request.payload.action === 'install') { voiceDriver = 'installing'; setTimeout(() => { voiceDriver = 'restart' }, 3000) }
    result = { state: voiceDriver, result: null, holdKey: 'rightalt', toggleKey: 'rightalt+space' }; break
  }
  case 'restartAudio':
    snapshot = { ...snapshot, microphone: { ...snapshot.microphone!, busy: false, stuckSeconds: null } }
    result = copy(snapshot.microphone); break
  case 'setKeyLog': keyLogOn = request.payload.enabled === true; result = { enabled: keyLogOn }; break
  case 'getKeyLog': result = { enabled: keyLogOn, lines: !keyLogOn ? [] : ['15:44:02.130 按下 R1', '15:44:02.190 按下 □', '15:44:02.190 判定 R1+□ → user:打开 GitHub 页面', '15:44:02.400 松开 R1', '15:44:02.410 松开 □'] }; break
  case 'cancelRecording':
    if (snapshot.recording?.active) snapshot = { ...snapshot, recording: { id: snapshot.recording.id, active: false, error: '已取消' } }
    result = {}
    break
  // AC-SAFE: the preview has no controller, so 恢复出厂设置 never starts.
  case 'configStatus': result = { warnings: [], lastExternalChange: null, historyError: null }; break
  // TASTE-519: `#factoryReset=ready` lets the factory reset start in the preview, for its moment's shots.
  case 'factoryResetState': result = { running: false, last: null, unavailable: new URLSearchParams(location.hash.slice(1)).get('factoryReset') === 'ready' ? null : 'noController' }; break
  case 'factoryReset': result = { started: false }; break
  // TASTE-518: two backups for the 整套导出导入 card's list.
  case 'setupBackups': result = { keep: 5, backups: [{ id: '20261203-213000', createdAt: '', bytes: 3 * 1024 * 1024, assets: 12 }, { id: '20261128-090000', createdAt: '', bytes: 2048, assets: 1 }] }; break
  default: result = previewHaptics(request.type, request.payload) ?? previewWorkshop(request.type, request.payload);
  }
  queueMicrotask(() => previewClient.receive({ version: 1, id: request.id, ok: true, result }))
})
