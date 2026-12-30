// CFG-REMIND · Workshop tool: 语音剪辑 — make a reminder's voice. Import (the open panel or a drop), record, see the
// waveform, select / keep / delete / split, join and reorder pieces, play all or the selection on the controller's
// speaker or any output of the computer, and save a 48 kHz mono wav of at most 20 s into `assets/voice/`. Audio stays in the App: this
// edits a list of pieces and sends it (WorkshopAudio.swift renders it). The App refuses over 20 s whatever this shows.
import { useEffect, useMemo, useRef, useState, type DragEvent } from 'react'
import { Circle, FolderOpen, Save, Square } from 'lucide-react'
import type { BridgeClient } from '../../bridge'
import type { OutputDevice, Segment, Source, VoiceEntry, VoiceOutput, WorkshopEvent } from '../../contracts/workshop'
import { voiceLimit } from '../../contracts/workshop'
import type { RecordingStopReason } from '../../contracts/snapshot'
import { ActionRow, Button, FieldError, Inline, Notice, Select, SlabPanel, SoundStrip, TextField, noSlab, soundStopLine } from '../../blocks'
import { workshop } from '../bridge'
import type { WorkshopContext, WorkshopTool } from '../registry'
import { append, begin, commit, drop, keep, length, move, offsets, redo, remove, split, trim, undo, whole, type History } from '../parts/edit'
import { speech } from '../parts/activity'
import { flatten, type Range } from '../parts/Waveform'
import { AudioTrack } from '../parts/AudioTrack'
import { More } from '../../pad/More'
import { usePlayhead } from '../parts/usePlayhead'
import { SelectionControls } from '../parts/SelectionControls'
import { bindVoice, reminderGone, reminderItems, sameVoice } from '../../reminders/bindVoice'
import { t } from '../../i18n'
import { useXbox } from '../../core/controllerFamily'

/** The same rule as `Workshop.checkName`: 1–40 characters, none of / \ : ~ * ? " < > |, not starting with a dot. */
export function nameProblem(name: string): string | null {
  const trimmed = name.trim()
  if (!trimmed) return t('haptics.name.missing.error')
  if ([...trimmed].length > 40) return t('voice.name.long.error')
  if (/[/\\:~*?"<>|]/.test(trimmed) || trimmed.startsWith('.')) return t('voice.name.chars.error')
  return null
}
const seconds = (value: number) => t('unit.secondsValue.label', { value: value.toFixed(1) })
const failure = (value: unknown) => value instanceof Error ? value.message : String(value)
/** ST-10: the App says the microphone is refused (the system's answer; `notRequested` still asks when recording starts). */
export const refused = (model: Pick<WorkshopContext['model'], 'snapshot'>): boolean =>
  ['denied', 'restricted'].includes(model.snapshot?.permissions?.microphone ?? '')
const baseName = (path: string) => path.split('/').pop()?.replace(/\.[^.]+$/, '') ?? path

/** The voice with only the speech of each piece (activity.ts), in order. */
export function onlySpeech(list: Segment[], sources: Record<string, Source>): Segment[] {
  return list.flatMap(piece => {
    const source = sources[piece.source]
    if (!source) return [piece]
    return speech(source.rms).flatMap(([a, b]) => {
      const start = Math.max(a, piece.start), end = Math.min(b, piece.end)
      return end - start >= 0.01 ? [{ ...piece, start, end }] : []
    })
  })
}

export function VoiceEditor({ model, client, intent, emit, done, changed }: Pick<WorkshopContext, 'model' | 'client' | 'intent' | 'emit' | 'done' | 'changed'>) {
  const [sources, setSources] = useState<Record<string, Source>>({})
  const [history, setHistory] = useState<History>(() => begin())
  const [selection, setSelection] = useState<Range | null>(null)
  const playback = usePlayhead(), { playhead, seek: setPlayhead } = playback
  const [name, setName] = useState(intent?.name ?? (intent?.open ? baseName(intent.open) : ''))
  const [voices, setVoices] = useState<VoiceEntry[]>([])
  const [limit, setLimit] = useState(voiceLimit)
  const [recording, setRecording] = useState(false)
  /** REC-LEVEL: the live strip while it records (peaks 0–1 per 10 ms, seconds so far). */
  const [live, setLive] = useState<{ peaks: number[]; seconds: number }>({ peaks: [], seconds: 0 })
  const playing = playback.playing
  const [target, setTarget] = useState('')
  const latestModel = useRef(model); latestModel.current = model
  const xbox = useXbox()
  const [preferredOutput, setOutput] = useState<VoiceOutput>('controller')
  const output = xbox && preferredOutput === 'controller' ? 'computer' : preferredOutput
  /** The computer's outputs, asked for again while this is on show: one plugged in or out changes the list by itself. */
  const [devices, setDevices] = useState<OutputDevice[] | null>(null)
  const [message, setMessage] = useState<{ text: string; error?: boolean } | null>(null)
  const [busy, setBusy] = useState(false)
  const [modified, setModified] = useState(false)
  const list = history.present, total = length(list), over = total > limit + 1e-9
  const wasOver = useRef(false)
  /** ST-11: the file this voice is (opened, or saved once): saving over it is its own save; over another voice asks. */
  const own = useRef<string | null>(null)
  // ST-11: where the result goes: the reminder that asked, or — it was deleted meanwhile — one chosen here.
  const gone = reminderGone(model, intent?.reminderID), returning = !!intent && !gone
  // ST-11: coming from another page, the button that led here is gone: the focus starts on what to do first.
  const canvas = useRef<HTMLDivElement>(null), recorder = useRef<HTMLButtonElement>(null)
  const [opened, setOpened] = useState(false)
  useEffect(() => {
    if (!opened || !intent || (document.activeElement && document.activeElement !== document.body)) return
    ((list.length ? canvas.current?.querySelector<HTMLElement>('[tabindex="0"]') : null) ?? recorder.current)?.focus({ preventScroll: true })
  }, [opened]) // eslint-disable-line react-hooks/exhaustive-deps
  const active = useRef({ recording: false, playing: false })
  active.current = { recording, playing }
  const autoStop = useRef<() => void>(() => undefined)
  useEffect(() => { changed(modified || recording); return () => changed(false) }, [modified, recording, changed])

  useEffect(() => () => {
    if (!client.isActive) return
    if (active.current.playing) void workshop(client, 'workshopStop', {}).catch(() => undefined)
    if (active.current.recording) void workshop(client, 'workshopRecord', { action: 'stop' }).catch(() => undefined)
  }, [client])
  useEffect(() => {
    if (!recording) return
    const timer = window.setTimeout(() => autoStop.current(), 300_000)
    return () => window.clearTimeout(timer)
  }, [recording])
  // REC-LEVEL: poll the App for the new cells; F1 — when it stopped on its own (the microphone went away, the length
  // limit), fetch what was recorded and say why. The App has already played the cue.
  useEffect(() => {
    if (!recording) return
    let cells = 0, asking = false
    setLive({ peaks: [], seconds: 0 })
    const timer = window.setInterval(() => {
      if (asking) return
      asking = true
      void workshop(client, 'workshopRecord', { action: 'level', from: cells }).then(result => {
        const added = (result.peaks ?? []).map(peak => peak / 127); cells += added.length
        setLive(previous => ({ peaks: added.length ? [...previous.peaks, ...added] : previous.peaks, seconds: result.seconds ?? previous.seconds }))
        if (result.stopped) lost.current(result.stopped)
      }).catch(() => undefined).finally(() => { asking = false })
    }, 100)
    return () => window.clearInterval(timer)
  }, [recording, client])

  useEffect(() => {
    if (!client.isActive) return
    void workshop(client, 'workshopList', {}).then(result => { setVoices(result.voices); setLimit(result.limit || voiceLimit) }).catch(() => undefined)
    void open(intent?.open ?? null).then(() => setOpened(true))
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])
  useEffect(() => {
    let asking = false
    const look = () => {
      if (asking || !client.isActive || canvas.current?.checkVisibility?.() === false) return
      asking = true
      void workshop(client, 'workshopOutputs', {}).then(({ outputs }) => setDevices(previous => JSON.stringify(previous) === JSON.stringify(outputs) ? previous : outputs))
        .catch(() => undefined).finally(() => { asking = false })
    }
    look()
    const timer = window.setInterval(look, 3000)
    return () => window.clearInterval(timer)
  }, [client])
  // The chosen output was unplugged: back to the computer's own, and say so.
  useEffect(() => {
    if (!devices || !output.startsWith('device:') || devices.some(device => `device:${device.id}` === output)) return
    setOutput('computer'); setMessage({ text: t('voice.output.gone.status') })
  }, [devices, output])
  // The cue the moment the voice goes over the limit (not again while it stays over).
  useEffect(() => { if (over && !wasOver.current) emit('too-long'); wasOver.current = over }, [over, emit])

  const run = async (work: () => Promise<void>) => {
    setBusy(true)
    try { await work() } catch (value) { setMessage({ text: failure(value), error: true }) } finally { setBusy(false) }
  }
  const haltPlayback = (force = false) => {
    if (!force && !active.current.playing) return
    active.current.playing = false
    playback.stop(); void workshop(client, 'workshopStop', {}).catch(() => undefined); emit('stop')
  }
  const seek = (at: number) => { haltPlayback(); setPlayhead(at) }
  const change = (next: Segment[], event: WorkshopEvent) => {
    if (next === list) return
    haltPlayback()
    setModified(true)
    setHistory(previous => commit(previous, next)); setSelection(null)
    setPlayhead(at => Math.min(at, length(next))); emit(event); setMessage(null)
  }
  const restore = (next: History) => {
    haltPlayback()
    setHistory(next); setSelection(null); setModified(true); setPlayhead(at => Math.min(at, length(next.present))); emit('undo')
  }
  const add = (added: Source[], event: WorkshopEvent = 'splice') => {
    if (!added.length) return
    setSources(previous => ({ ...previous, ...Object.fromEntries(added.map(source => [source.id, source])) }))
    change(append(list, added.map(whole)), event)
  }
  /** A recording: the strip stays as it was left, "now" at the end, as a note's does. */
  const addRecording = (recorded: Source) => { add([recorded]); setPlayhead(total + recorded.seconds) }
  const importFiles = (source: 'panel' | 'drop') => run(async () => add((await workshop(client, 'workshopImport', { source })).sources))
  const record = () => run(async () => {
    if (!recording) {
      // ST-10: no microphone permission — say so and where to fix it, with the refusal cue; nothing starts, nothing changes.
      if (refused(latestModel.current)) { emit('save-failed'); setMessage({ text: soundStopLine('workshop', 'permission'), error: true }); return }
      try { await workshop(client, 'workshopRecord', { action: 'start' }) } catch (value) { emit('save-failed'); throw value }
      setRecording(true); emit('record-start'); setMessage(null); return
    }
    const result = await workshop(client, 'workshopRecord', { action: 'stop' })
    setRecording(false)
    emit('record-stop')
    if (result.source) addRecording(result.source)
  })
  autoStop.current = () => void record()
  const lost = useRef<(reason: RecordingStopReason) => void>(() => undefined)
  lost.current = reason => void run(async () => {
    if (!active.current.recording) return
    active.current.recording = false
    const result = await workshop(client, 'workshopRecord', { action: 'stop' })
    setRecording(false)
    if (result.source) addRecording(result.source)
    setMessage({ text: soundStopLine('workshop', reason), error: true })
  })
  async function open(path: string | null) {
    if (modified && !await model.confirmDiscard(t('voice.switch.question'))) return
    await run(async () => {
      haltPlayback()
      let opened
      try { opened = await workshop(client, 'workshopOpen', { path }) } catch (value) { emit('save-failed'); throw value }
      own.current = path
      setSources(Object.fromEntries(opened.sources.map(source => [source.id, source])))
      setHistory(begin(opened.segments)); setSelection(null); setPlayhead(0)
      playback.stop(); emit('open')
      setName(path ? opened.name || baseName(path) : intent?.name ?? '')
      setModified(false)
    })
  }
  const play = (range: Range | null) => run(async () => {
    if (!list.length) return
    const payload = range ? { segments: list, from: range[0], to: range[1], output } : { segments: list, output }
    const result = await workshop(client, 'workshopPlay', payload)
    active.current.playing = result.seconds > 0; playback.start(range?.[0] ?? 0, result.seconds); emit('play')
    if (result.output !== output && result.output !== 'none') setMessage({ text: t(output === 'controller' ? 'voice.speaker.computer.status' : 'voice.output.gone.status') })
  })
  const stop = () => haltPlayback(true)
  const problem = nameProblem(name)
  const save = async () => {
    const taken = voices.find(voice => sameVoice(voice.path, `assets/voice/${name.trim()}.wav`))
    if (taken && !(own.current && sameVoice(taken.path, own.current)) && !await model.confirmDiscard(t('voice.replace.question', { name: taken.name }))) return
    await run(store)
  }
  const store = async () => {
    try {
      const saved = await workshop(client, 'workshopSave', { name: name.trim(), segments: list })
      own.current = saved.path
      setMessage({ text: t('voice.saved.status', { path: saved.path, seconds: seconds(saved.seconds), warning: saved.warning ? t('list.semicolon.label') + saved.warning : '' }) })
      setVoices(previous => [...previous.filter(voice => voice.path !== saved.path),
        { path: saved.path, name: name.trim(), seconds: saved.seconds, project: true }].sort((a, b) => a.name.localeCompare(b.name)))
      if (returning) await done(saved)
      else if (target && intent) await done({ ...saved, reminderID: target })
      else if (target) await bindVoice(latestModel.current, target, saved.path)
      setModified(false)
      emit('saved')
    } catch (value) { emit('save-failed'); throw value }
  }
  const select = (range: Range | null) => { setSelection(range) }
  const choosePiece = (index: number) => {
    const start = offsets(list)[index]
    select([start, start + (list[index].end - list[index].start)]); seek(start); emit('select')
  }
  const dropped = (event: DragEvent<HTMLDivElement>) => { if (event.defaultPrevented) return; event.preventDefault(); void importFiles('drop') }

  // ST-10 (STAGE 编辑画布): the head on the paper (the voice's name, the total, the big reading: the selection when
  // there is one, else the length against the limit), the track as the canvas across the stage, and under it the tools
  // (new, import, record, which saved voice, where it plays, its name and reminder) and the one row of actions.
  const chosen = selection && selection[1] - selection[0] >= 0.01 ? selection[1] - selection[0] : null
  const reading = chosen != null ? t('voice.selected.reading.label', { length: seconds(chosen) }) : t('voice.length.reading.label', { length: seconds(total), limit })
  const blocked = busy || recording
  const shape = useMemo(() => flatten(sources, list).peaks, [sources, list])
  return <div className="workshop-voice" onDragOver={event => event.preventDefault()} onDrop={dropped}>
    <SlabPanel canvas title={name.trim() || t('voice.untitled.name')} label={t('workshop.tool.voice.name')}
      hint={chosen != null ? t('voice.length.reading.label', { length: seconds(total), limit }) : undefined}
      reading={reading}
      foot={<>
        <Inline>
          <Button disabled={blocked} onClick={() => void open(null)}>{t('voice.new.action')}</Button>
          <Button disabled={blocked} icon={<FolderOpen size={14} aria-hidden="true" />} onClick={() => void importFiles('panel')}>{t('voice.import.action')}</Button>
          <Button ref={recorder} disabled={busy} aria-pressed={recording} icon={recording ? <Square size={14} aria-hidden="true" /> : <Circle size={14} aria-hidden="true" />} onClick={() => void record()}>
            {recording ? t('voice.record.stop.action') : t('voice.record.action')}</Button>
          {voices.length > 0 && <Select label={t('voice.open.label')} value="" disabled={blocked} onValueChange={path => path && void open(path)}>
            <option value="">{t('voice.open.placeholder.label')}</option>
            {voices.map(voice => <option key={voice.path} value={voice.path}>{t(voice.project ? 'voice.entry.name' : 'voice.entry.whole.name', { name: voice.name, seconds: seconds(voice.seconds) })}</option>)}
          </Select>}
          <Select label={t('voice.output.label')} value={output} onValueChange={next => setOutput(next as VoiceOutput)}>
            {!xbox && <option value="controller">{t('voice.output.controller.name')}</option>}
            <option value="computer">{t('voice.output.computer.name')}</option>
            {devices?.map(device => <option key={device.id} value={`device:${device.id}`}>{device.name}</option>)}
          </Select>
          {/* What it is saved as and for, on the same line, so the canvas keeps the height. Live: save waits for a usable name. */}
          <TextField live label={t('voice.name.label')} placeholder={t('voice.name.label')} value={name} onCommit={next => { setName(next); setModified(true) }} />
          {!returning && <Select label={t('voice.bind.label')} value={target} onValueChange={setTarget}>
            <option value="">{t('voice.saveOnly.name')}</option>{reminderItems(model).map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
          </Select>}
        </Inline>
        {name && problem && <FieldError>{problem}</FieldError>}
        {over && <FieldError>{t('voice.length.over.status', { length: seconds(total), limit, over: seconds(total - limit) })}</FieldError>}
        {message && <Notice tone={message.error ? 'error' : undefined}>{message.text}</Notice>}
        <More label={t('voice.precise.label')}>
          <SelectionControls total={total} playhead={playhead} selection={selection} playing={playing} onSelect={select} onSeek={seek} onCommit={() => emit('select')} />
          <Inline><Button disabled={!list.length || busy} onClick={() => change(onlySpeech(list, sources), 'cut')}>{t('voice.trimSilence.action')}</Button></Inline>
        </More>
        <ActionRow spread>
          <Button disabled={blocked || !chosen} onClick={() => { select(null); emit('select') }}>{t('voice.selection.reset.action')}</Button>
          <Button kind="primary" size="default" data-pad-primary="" disabled={blocked || !list.length || total <= 0 || over || !!problem} icon={<Save size={14} aria-hidden="true" />} onClick={() => void save()}>{returning || target ? t('voice.saveBind.action') : t('action.save.action')}</Button>
        </ActionRow>
      </>}>
      <div ref={canvas} className="workshop-voice-canvas">
        {/* The same card as a note's: the running bars while it records, kept once it is over, played from there. The track
            waits out of the way meanwhile: it is taller than the canvas, and a card above a scrolled one was out of sight. */}
        {(recording || total > 0) && <SoundStrip tone="acid" label={recording ? t('sound.live.label') : t('player.position.label')} className="workshop-voice-sound" live={recording} kept={!recording}
          peaks={recording ? live.peaks : shape} seconds={recording ? live.seconds : total} heading={recording && !live.peaks.length ? t('sound.opening.status') : undefined}
          position={recording ? undefined : playhead} playing={playing} disabled={busy} onSeek={recording ? undefined : seek}
          onPlay={() => playing ? stop() : void play(playhead < total - 0.01 ? [playhead, total] : null)} />}
        <div hidden={recording}><AudioTrack sources={sources} list={list} selection={selection} playhead={playhead} playing={playing} disabled={blocked} limit={limit}
          canUndo={!!history.past.length} canRedo={!!history.future.length} onSelect={select} onSeek={seek} onChoose={choosePiece} onCommit={() => emit('select')}
          onSplit={at => change(split(list, at), 'split')} onKeep={() => selection && change(keep(list, ...selection), 'cut')}
          onRemove={() => selection && change(remove(list, ...selection), 'cut')} onMove={(from, to) => change(move(list, from, to), 'splice')}
          onDelete={index => change(drop(list, index), 'remove')} onUndo={() => restore(undo(history))} onRedo={() => restore(redo(history))}
          onPlay={() => void play(null)} onPlaySelection={() => void play(selection)} onPlayRange={range => void play(range)} onStop={stop}
          onTrim={(index, from, to) => change(trim(list, index, from, to), 'cut')} /></div>
      </div>
    </SlabPanel>
  </div>
}

export const tool: WorkshopTool = {
  id: 'voice', label: t('workshop.tool.voice.name'), order: 10,
  // ST-10: the canvas page has no slab (the canvas wears its colours); the window's slab goes off to the right.
  slab: noSlab,
  render: context => <VoiceEditor model={context.model} client={context.client as BridgeClient} intent={context.intent} emit={context.emit} done={context.done} changed={context.changed} />,
}
