// The app's small windows (AIDA, the note panel) in the preview: `preview.html?window=aida` / `?window=memo`. The window
// around the page is played here, so the page is used from end to end (the controller walk, `npm run checks -- --walk`).
import { useLayoutEffect, useMemo, useRef, useState } from 'react'
import { Chat, type AidaState } from '../aida/Chat'
import { PanelEditor, type PanelMessage } from '../memo/PanelEditor'
import { Guide } from '../guide/Guide'
import { nothing, type GuideState } from '../guide/steps'
import { wearIslands } from '../pick/look'
import { Part, type Contents, type GlowStyle } from '../pick/parts'
import { currentTheme, subscribeTheme } from '../theme'
import '../pick/pick.css'
import '../memo/panel.css'
import '../aida/aida.css'
import '../guide/guide.css'

const talk: AidaState['lines'] = [
  { me: true, text: '跟小陈说明天的会改到下午三点，顺便问材料好了没', failed: '' },
  { me: false, text: '写好了：\n\n```text\n小陈，明天的会改到下午三点了。另外，材料准备好了吗？\n```', failed: '' },
  { me: true, text: '列出大于 100 兆的文件', failed: '' },
  { me: false, text: '```sh\nfind . -type f -size +100M -exec ls -lh {} +\n```', failed: '' },
]
/** `AidaFlow` with an Agent that answers after a moment. */
function aida() {
  const page = window as unknown as { __dsAida?: { update(state: AidaState): void; focus(): void } }
  let chats = [{ id: 'a', name: '改会议时间', agent: 'codex', lines: talk }, { id: 'b', name: '灯条换成橙色', agent: 'claude', lines: talk.slice(0, 2) }]
  let current = 'a', open = true, doing = '', copied = 1, turn: ReturnType<typeof setTimeout> | undefined
  const chat = () => chats.find(one => one.id === current)!
  const push = () => page.__dsAida?.update({ open, shell: '#ffffff', name: chat().name, lines: chat().lines, doing, writing: '', mood: doing ? 'thinking' : '', copied,
    chats: chats.map(({ id, name }) => ({ id, name, current: id === current })), agent: chat().agent, agents: ['claude', 'codex', 'deepseek'] })
  const add = (line: AidaState['lines'][number]) => { chats = chats.map(one => one.id === current ? { ...one, name: one.name || (line.me ? '' : '打个招呼'), lines: [...one.lines, line] } : one) }
  const stop = () => { if (!doing) return; clearTimeout(turn); doing = ''; add({ me: false, text: '', failed: 'stopped' }) }
  const start = (agent: string) => { stop(); chats = [{ id: `${Date.now()}`, name: '', agent, lines: [] }, ...chats.filter(one => one.lines.length)]; current = chats[0].id; copied = -1 }
  return async (message: unknown) => {
    const { type, text = '', line } = message as { type: string; text?: string; line?: number }
    switch (type) {
      case 'ready': break
      case 'send': add({ me: true, text, failed: '' }); doing = 'thinking'; turn = setTimeout(() => { doing = ''; add({ me: false, text: '好了。', failed: '' }); push() }, 1500); break
      case 'stop': stop(); break
      // It is called again at once: what is walked is the open window.
      case 'close': open = false; push(); open = true; setTimeout(() => { push(); page.__dsAida?.focus() }); return null
      case 'new': start(chat().agent); break
      case 'agent': start(text); break
      case 'open': stop(); current = text; copied = -1; break
      case 'rename': chats = chats.map(one => one.id === current && text.trim() ? { ...one, name: text.trim() } : one); break
      case 'copied': copied = line ?? -1; break
      default: return null
    }
    push()
    if (type === 'ready') page.__dsAida?.focus()
    return null
  }
}
/** The note panel after a recording, asking what to do with it. */
function memo() {
  return async (message: PanelMessage) => {
    if (message.type === 'ready') setTimeout(() => window.__dsMemoEditor?.review?.({ stamp: '10:00', seconds: 65, title: '想到一件事', text: '正文', known: ['想法', 'bug'], tags: [], repositories: [{ id: 'gl:ds', label: 'ds-control' }], target: '' }))
    if (message.type === 'issueAccess') return { state: new URLSearchParams(location.hash.slice(1)).get('github') ?? 'ready', kind: 'github', host: 'github.com' }
    return message.type === 'play' || message.type === 'pause' || message.type === 'playback' || message.type === 'seek' ? { playing: false, position: 0, duration: 65 } : {}
  }
}

/** The longest there has been (docs/releases, 0.6.7), and a version before it. */
const brought: GuideState['update']['news'] = [
  { version: '0.6.8', words: { 'zh-Hans': [['Free Dive 能打开软件了', '要用的软件没打开时，它会自己打开，两个系统都可以。出错时，AIDA 会说出真正的原因。'], ['Windows 会记住多机切换的配对口令', '以前退出 DS Control 口令就丢了。这次更新后再填一次，以后就不用了。'], ['浏览器扩展要的权限更少', '不再要书签、历史记录、最近关闭的标签、搜索、网站图标和通知。']],
    en: [['Free Dive opens apps', 'When the app it needs is not open, it now starts it, on both systems. When something fails, AIDA says the actual reason.'], ['Hop on Windows keeps its passphrase', 'It was lost whenever DS Control was closed. Enter it once more after this update, and it stays.'], ['The browser extension asks for less', 'It no longer wants bookmarks, history, recently closed tabs, search, site icons or notifications.']] } },
  { version: '0.6.7', words: { 'zh-Hans': [['', '有些 Windows 电脑用系统策略禁用了多机切换需要的加密。以前只是连不上，现在会说明原因。']], en: [['', 'When a Windows computer’s policy blocks the encryption Hop needs, Hop now says so instead of only not linking.']] } },
]
/** `GuideFlow` on a new computer: `__dsGuideSet({ pad: true })` says what has become true. `#system=win` is the Windows one, `#step=key` opens at that step. */
function guide() {
  const page = window as unknown as { __dsGuide?: { update(state: GuideState): void }; __dsGuideSet?: (more: Partial<GuideState>) => void }
  const asked = new URLSearchParams(location.hash.slice(1)), win = asked.get('system') === 'win'
  let state: GuideState = { ...nothing, open: true, step: asked.get('step') ?? '', pad: asked.has('pad'), system: win ? 'win' : 'mac', shell: '#ffffff', document: '/Applications/DS Control.app/Contents/Resources/agent-setup.md',
    permissions: win ? { microphone: 'denied' } : { accessibility: 'denied', inputMonitoring: 'denied', microphone: 'denied' },
    holdKey: win ? 'rightoption' : 'fn', toggleKey: win ? 'rightoption+space' : 'rightoption', driver: win ? 'missing' : 'notNeeded',
    front: true, browser: win ? 'Microsoft Edge' : 'Google Chrome', folder: win ? 'C:\\Program Files\\DS Control\\browser-extension' : '/Applications/DS Control 浏览器扩展', linked: asked.has('old'), outdated: asked.has('old') ? win ? 'Microsoft Edge' : 'Google Chrome' : '', alone: asked.has('alone'), update: { phase: (asked.get('update') ?? 'none') as GuideState['update']['phase'], version: '0.6.8', percent: 42, news: asked.get('update') === 'offer' ? brought : [] }, asks: asked.get('step') === 'language', microphone: win ? 'DualSense Microphone (DS Control)' : 'DualSense Microphone' }
  const set = (more: Partial<GuideState>) => { state = { ...state, ...more }; page.__dsGuide?.update(state) }
  return async (message: unknown) => {
    const { type, text = '' } = message as { type: string; text?: string }
    if (type === 'language') setTimeout(() => set({ asks: false }))
    if (type === 'step') state = { ...state, step: text }
    if (type === 'ready') { page.__dsGuideSet = set; setTimeout(() => set({})) }
    return null
  }
}

const glow = (rim: number, radius: number): GlowStyle => ({ rim, rimAlpha: 0.45, radius, opacity: 0.42, gain: 1, pulse: { cycle: 1.5, keyTimes: [0, 0.1, 1], radii: [radius, radius * 2, radius], opacities: [0.35, 1, 0.35], lift: [0, 0.5, 0] } })
const accent = '#4b6bfb'
/** The Agent's marks, each where its window would stand (MarksPage.swift places those). */
const marks: { at: [left: number, top: number, width: number, height: number]; kind: keyof Contents; content: Contents[keyof Contents] }[] = [
  { at: [0, 0, 900, 700], kind: 'edge', content: { size: [900, 700], glow: glow(3, 30), color: accent } },
  { at: [20, 250, 404, 440], kind: 'strip', content: { margin: 32, width: 340, still: true, color: accent, why: '把明天的会改到下午三点', warning: '全自动，没有人在旁边', stop: [{ text: '按住' }, { key: 'create' }, { text: '+' }, { key: 'options' }, { text: '急停' }],
    steps: [{ sign: '✓', color: '#8fd0ff', text: '打开日历', times: '', faded: true }, { sign: '✓', color: '#8fd0ff', text: '滚动列表', times: '×3', faded: false },
      { sign: '►', color: '#ffffff', text: '点「保存」这个按钮，它的名字特别长，长到两行也放不下的时候要从中间截断，最后面仍然看得见', times: '', faded: false }] } },
  { at: [40, 40, 360, 200], kind: 'marks', content: { color: accent, dots: [[30, 30], [120, 30], [210, 30]], candidates: [[30, 60, 120, 40]], arrow: { from: [40, 130], to: [260, 170] } } },
  { at: [560, 360, 220, 150], kind: 'ring', content: { box: [60, 60, 90, 30], color: accent, glow: glow(2, 9) } },
  { at: [440, 540, 460, 160], kind: 'bar', content: { margin: 60, title: '替你点', hints: [{ keys: ['cross'], word: '点它' }, { keys: ['circle'], word: '不点' }], label: '保存', labelTitle: '目标' } },
  { at: [380, 120, 520, 260], kind: 'bubble', content: { margin: 60, screen: [430, 700], color: accent, title: '填入文字', text: '把会议改到下午三点，顺便问一下材料准备好了没有。', payloadLabel: '要填的内容', payload: '明天的会改到下午三点', glow: glow(1.5, 14), mark: glow(0, 4) } },
  { at: [500, 0, 300, 150], kind: 'banner', content: { margin: 60, text: 'Agent 想要介入' } },
]
function Marks() {
  const all = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const sheets = [...all.current!.children].map(place => place.firstElementChild as HTMLElement), wear = () => wearIslands(all.current!, currentTheme(), [accent])
    wear()
    sheets.forEach((sheet, i) => { new Part(marks[i].kind, sheet).show(marks[i].content) })
    return subscribeTheme(wear)
  }, [])
  return <div ref={all}>{marks.map(({ at: [left, top, width, height], kind }) => <div key={kind} style={{ position: 'absolute', left, top, width, height }}><div /></div>)}</div>
}

export const windows = ['aida', 'memo', 'guide', 'marks'] as const
export type SmallWindow = typeof windows[number]
export function Window({ name }: { name: SmallWindow }) {
  return name === 'marks' ? <Marks /> : <Panel name={name} />
}
function Panel({ name }: { name: Exclude<SmallWindow, 'marks'> }) {
  const [playing] = useState(name)
  const post = useMemo(() => playing === 'aida' ? { aida: aida() } : playing === 'guide' ? { guide: guide() } : { memo: memo() }, [playing])
  return post.guide ? <Guide post={post.guide} /> : post.aida ? <Chat post={post.aida} /> : <PanelEditor post={post.memo!} />
}
