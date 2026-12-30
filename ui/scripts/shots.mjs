#!/usr/bin/env node
// R3-12 / R3-18 · 截图：几处页面 × 几套主题，一张一张存下来（走查表、工作文档里的改前改后）。
// 和 checks.mjs 同一套做法：现有的 vite 预览页（preview.html?check=1，没有横幅）+ 本机的无头 Chrome，不加依赖。
//
//   node scripts/shots.mjs --out /tmp/shots --place 工坊-音圈 --theme redLine
//   node scripts/shots.mjs --out <目录> [--place <名字>]... [--theme <预设 id>]... [--size 最小|默认|最大] [--lean <角度>] [--url http://127.0.0.1:5191]
//   node scripts/shots.mjs --out <目录> --place 工坊-随机 --theme clearSky --rolls 20 --keep 1,4,8,12,16,20
//
// 地方（--place，不给就全部）在下面的 places 里；主题不给就七套预设。文件名：<地方>_<主题>.jpg。
import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ui = join(dirname(fileURLToPath(import.meta.url)), '..')
const args = process.argv.slice(2)
const values = name => args.flatMap((arg, i) => arg === name ? [args[i + 1]] : [])
const out = values('--out')[0]
if (!out) { console.error('要 --out <目录>'); process.exit(2) }
const presets = ['clearSky', 'nightFlight', 'acidRain', 'redLine', 'concrete', 'fogCoast', 'grid']
const themes = values('--theme').length ? values('--theme') : presets
const sizes = { 最小: { width: 960, height: 640 }, 默认: { width: 1180, height: 780 }, 最大: { width: 1728, height: 1080 } }
// MP-01：随手记面板是原生浮窗，`--size 440x560`（默认）/ `320x360`（最小）照它的尺寸截。
const sized = /^(\d+)x(\d+)$/.exec(values('--size')[0] ?? '')
const size = sized ? { width: Number(sized[1]), height: Number(sized[2]) } : sizes[values('--size')[0] ?? '默认']
const lean = values('--lean')[0]
// R3-18：`--paint slab:e41f28` 改一套预设的颜色（只在预览里），截「改后」的样子；文件名后面加 `_改后`。
const paint = values('--paint')[0]
// 12-08：`--tex glow` 让预设换一种质感（只在预览里）；文件名后面加 `_<质感>`。
const tex = values('--tex')[0]
// TASTE-606：「工坊-随机」按骰子 --rolls 次，在 --keep 列的那几次各截一张（文件名 工坊-随机_<主题>_<第几次>.jpg）。
const rolls = Number(values('--rolls')[0] ?? 1)
const keep = new Set((values('--keep')[0] ?? String(rolls)).split(',').map(Number))

// 一处：顶上的页（地址的 at=），可选点开第几个分页（tab，按名字），可选再跑一段（then，在页面里执行，返回前等它）。
// 最里面那个含这段字、看得见的元素（不是包着它的一整列）。
const clickText = (selector, text) => `(() => { const all = [...document.querySelectorAll(${JSON.stringify(selector)})].filter(e => e.offsetParent && e.textContent.includes(${JSON.stringify(text)})); const el = all.find(e => !all.some(o => o !== e && e.contains(o))); (el?.closest('button, [role="button"], [role="option"], [role="tab"], a') ?? el)?.click(); return !!el })()`
const memoText = '明年的社区花园怎么种呢？东边那块地排水慢，去年下雨就积水，要不要先挖一条浅沟，我现在还不确定。\n\n所以种什么后面可能要换。分区图先这样，等土翻过一遍的时候再一起改。'
const longText = Array.from({ length: 8 }, () => memoText).join('\n\n')
const memoPanel = (over, after = '') => `(async () => {
  // 录音时面板每 0.1 秒交来的电平格（10 毫秒一格，0–127）：这里一次交完最后 20 秒，前面的补成安静。
  const cells = Array.from({ length: 2000 }, (_, i) => Math.round(127 * (0.15 + 0.8 * Math.abs(Math.sin(i * 0.013) * Math.cos(i * 0.051)))))
  __dsMemoEditor.level({ seconds: 4448, add: [...new Array(444800 - cells.length).fill(8), ...cells], live: true, reset: true, heading: '12月10日 14:03' })
  __dsMemoEditor.level({ seconds: 4448, add: [], live: false })
  __dsMemoEditor.review(Object.assign({ stamp: '12月10日 14:03', seconds: 4448, title: '2026-12-10 1403 明年社区花园怎么种', text: ${JSON.stringify(memoText)},
    known: ['Bug', 'Idea', '健康', '前端', '测试', '自动开发'], tags: ['Idea'], target: '',
    repositories: [{ id: 'gh:ds', label: 'ds-control' }, { id: 'gl:voice', label: 'ds-control-voicecoil' }] }, ${JSON.stringify(over)}))
  await new Promise(r => setTimeout(r, 300))
  window.__dsControl.receive({ version: 1, type: 'padMode', payload: { active: true, surface: 'memoPanel', swapConfirm: false } })
  await new Promise(r => setTimeout(r, 300))
  ${after}
  return true
})()`
const names = { clearSky: '晴空', nightFlight: '夜航', acidRain: '酸雨', redLine: '红线', concrete: '混凝土', fogCoast: '雾岸', grid: '光网' }
const aidaTalk = { name: '改会议时间', copied: 1, lines: [{ me: true, text: '跟小陈说明天的会改到下午三点，顺便问材料好了没', failed: '' },
  { me: false, text: '写好了：\n\n```text\n小陈，明天的会改到下午三点了。另外，材料准备好了吗？\n```', failed: '' }, { me: true, text: '列出大于 100 兆的文件', failed: '' },
  { me: false, text: '```sh\nfind . -type f -size +100M -exec ls -lh {} +\n```', failed: '' }] }
const aida = (more, then = '') => `(async () => { __dsAida.update(${JSON.stringify({ open: true, shell: '#ffffff', name: '', lines: [], doing: '', writing: '', mood: '', copied: -1, agent: 'codex', agents: ['claude', 'codex', 'zcode', 'deepseek'],
  chats: [{ id: 'a', name: '改会议时间', current: true }, { id: 'b', name: '灯条换成橙色', current: false }], ...more })}); await new Promise(r => setTimeout(r, 1800)); ${then} })()`
const places = {
  // 样张穿的是衣架上点中的那一套（看和穿分开），窗口穿的是地址里的那套：点衣架上同名的一格。
  '样张': { at: 'workshop', tab: '主题', then: theme => clickText('main .b-rack *', names[theme]) },
  '键位': { at: 'keys', tab: '手柄' },
  // 12-08：焦点停在立体的手柄上，四周不该有框。无头 Chrome 里合成的方向键走不动手柄焦点（同「提醒-焦点」），这里直接给它标上
  // 焦点：「figure」是现在的样子；改前（「frame」）用 `--focus frame` 截。
  '键位-焦点在手柄': { at: 'keys', tab: '手柄', then: `(() => { const g = document.querySelector('[data-pad-figure], .controller-semantic-controls'); g?.setAttribute('data-pad-focus', ${JSON.stringify(values('--focus')[0] ?? 'figure')}); return !!g })()` },
  '装备栏': { at: 'wheel' },
  '随手记-清单': { at: 'memo' },
  '随手记-详情': { at: 'memo', then: clickText('main .b-list-detail-list *', '麦克风验收') },
  '随手记-预览': { at: 'memo', then: `(async () => { ${clickText('main .b-list-detail-list *', '麦克风验收')}; await new Promise(r => setTimeout(r, 700)); return ${clickText('main [role="radio"]', '预览')} })()` },
  '提醒': { at: 'reminders' },
  // 按一下方向键，焦点（光）出来，和板色的主动作同屏。
  '提醒-焦点': { at: 'reminders', then: `(async () => { for (const key of ['ArrowDown', 'ArrowRight', 'ArrowDown']) { window.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true })); await new Promise(r => setTimeout(r, 250)) } return true })()` },
  '工坊-语音剪辑': { at: 'workshop', tab: '语音剪辑' },
  '工坊-音圈': { at: 'workshop', tab: '音圈' },
  '工坊-扳机': { at: 'workshop', tab: '扳机' },
  '工坊-灯光': { at: 'workshop', tab: '灯光' },
  '工坊-随机': { at: 'workshop', tab: '主题', rolls: true },
  '宏': { at: 'keys', tab: '宏' },
  '方案': { at: 'keys', tab: '方案' },
  // ISSUES-1222：停用着的方案（预览里的「备忘录」），和它那一行的更多操作。
  '方案-停用': { at: 'keys', tab: '方案', then: `document.querySelector('.profile-entry[data-off]').closest('.b-opt').focus()` },
  '方案-停用-菜单': { at: 'keys', tab: '方案', then: `(() => { const row = document.querySelector('.profile-entry[data-off]').closest('.b-opt'); row.focus(); row.dispatchEvent(new CustomEvent('padoptions', { bubbles: true, cancelable: true })) })()` },
  // HARNESS：AIDA 和录完自动整理各用哪个 Agent、模型、强度。
  '设置-Agent-选择': { at: 'settings', tab: 'Agent', then: `(async () => { document.querySelector('[data-setting="agent.tidy.effort"]')?.scrollIntoView({ block: 'end' }); await new Promise(r => setTimeout(r, 400)); return true })()` },
  '设置-通用': { at: 'settings', tab: '通用' },
  // SHAPE-09：顶栏的左头，照原生窗口画一组假的红绿灯（左 20，三颗 14、间距 6，到 72 为止）并给 --lights-end，和 App 里一样让开。
  '顶栏': { at: 'settings', tab: '通用', then: `(() => { document.documentElement.style.setProperty('--lights-end', '72px'); const l = document.createElement('div'); l.style.cssText = 'position:fixed;z-index:99;left:20px;top:31px;display:flex;gap:6px'; for (const c of ['#ff5f57', '#febc2e', '#28c840']) { const i = document.createElement('i'); i.style.cssText = 'width:14px;height:14px;border-radius:50%;background:' + c; l.append(i) } document.body.append(l); return true })()` },
  '随手记面板': { file: 'memo-editor.html' },
  // AIDA（`--size 408x684`）：空着、聊着（写好的一段已在剪贴板）、正在做、菜单开着。
  'AIDA-空': { file: 'aida.html', then: aida({}) },
  'AIDA-聊着': { file: 'aida.html', then: aida(aidaTalk) },
  'AIDA-正在做': { file: 'aida.html', then: aida({ ...aidaTalk, copied: -1, doing: 'dsctl', mood: 'acting' }) },
  'AIDA-没答成': { file: 'aida.html', then: aida({ name: '灯条', lines: [{ me: true, text: '灯条换成橙色', failed: '' }, { me: false, text: 'HTTP 401', failed: 'signIn' }] }) },
  'AIDA-菜单': { file: 'aida.html', then: aida(aidaTalk, `document.querySelector('details.b-popover').open = true`) },
  // SHAPE-11：虚拟键盘（原生浮窗里的页，780×372，`--size 780x372`）：打开、焦点在 F。
  '虚拟键盘': { file: 'keyboard.html', then: `(async () => { window.__dsKeyboard?.update({ open: true, shift: false, latched: [], chinese: false, swapConfirm: false }); window.__dsKeyboard?.home(); await new Promise(r => setTimeout(r, 300)); return true })()` },
  // 麦克风提醒（`--size 440x52`）：按住说话时用的不是手柄的麦克风。
  '麦克风提醒': { file: 'microphone.html', then: `window.__dsMicrophone.show({ used: 'MacBook Pro 麦克风', controller: 'DualSense Microphone' })` },
  '麦克风提醒-长名字': { file: 'microphone.html', then: `window.__dsMicrophone.show({ used: '麦克风阵列 (适用于数字麦克风的英特尔® 智音技术)', controller: 'Microphone (DualSense Microphone (DS Control))' })` },
  // MP-01：保存面板的几种内容（面板调 review / issue，手柄模式打开，焦点在标题）。
  '随手记面板-一段': { file: 'memo-editor.html', then: memoPanel({}) },
  '随手记面板-很长': { file: 'memo-editor.html', then: memoPanel({ text: longText }) },
  '随手记面板-长标题': { file: 'memo-editor.html', then: memoPanel({ title: '2026-12-10 1403 明年社区花园怎么种，以及东边那块地要不要先挖沟排水、分区图怎么画' }) },
  '随手记面板-多标签': { file: 'memo-editor.html', then: memoPanel({ known: ['Bug', 'Idea', '健康', '前端', '测试', '自动开发', '音圈', '蓝牙', '发布', '文档', '设计'], tags: ['Idea', '音圈'] }) },
  '随手记面板-去向': { file: 'memo-editor.html', then: memoPanel({}, `document.querySelector('details.b-popover').open = true`) },
  '随手记面板-长去向': { file: 'memo-editor.html', then: memoPanel({ target: 'gl:voice' }) },
  '随手记面板-结果-正在提': { file: 'memo-editor.html', then: memoPanel({}, `__dsMemoEditor.issue({ state: 'raising', label: 'ds-control' })`) },
  '随手记面板-结果-提好了': { file: 'memo-editor.html', then: memoPanel({}, `__dsMemoEditor.issue({ state: 'done', label: 'ds-control', link: 'https://github.com/owner/ds-control/issues/128' })`) },
  '随手记面板-结果-没提成': { file: 'memo-editor.html', then: memoPanel({}, `__dsMemoEditor.issue({ state: 'failed', label: 'ds-control', error: 'gh 没有登录' })`) },
}
const wanted = values('--place').length ? values('--place') : Object.keys(places)

async function startServer() {
  const given = values('--url')[0]
  if (given) return { url: given.replace(/\/$/, ''), close: async () => {} }
  const { createServer } = await import('vite')
  const server = await createServer({ root: ui, configFile: join(ui, 'vite.config.ts'), logLevel: 'error', server: { host: '127.0.0.1', port: 5192, strictPort: false } })
  await server.listen()
  return { url: `http://127.0.0.1:${server.httpServer.address().port}`, close: () => server.close() }
}
async function startChrome() {
  const path = [process.env.CHROME, 'C:/Program Files/Google/Chrome/Application/chrome.exe', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/Applications/Chromium.app/Contents/MacOS/Chromium'].find(p => p && existsSync(p))
  if (!path) throw new Error('找不到 Chrome：用 CHROME=/path/to/chrome 指一个')
  const profile = mkdtempSync(join(tmpdir(), 'ds-shots-'))
  const chrome = spawn(path, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--lang=zh-CN', '--no-first-run', '--hide-scrollbars', '--mute-audio', '--enable-unsafe-swiftshader', '--use-angle=swiftshader', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] })
  const endpoint = await new Promise((resolve, reject) => {
    let text = ''
    chrome.stderr.on('data', chunk => { text += chunk; const found = text.match(/DevTools listening on (ws:\/\/\S+)/); if (found) resolve(found[1]) })
    chrome.on('exit', code => reject(new Error(`Chrome 退出了（${code}）`)))
  })
  const port = new URL(endpoint).port
  const first = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find(target => target.type === 'page')
  return { url: first.webSocketDebuggerUrl, close: () => { chrome.kill(); setTimeout(() => rmSync(profile, { recursive: true, force: true }), 500) } }
}
function devtools(url) {
  const socket = new WebSocket(url)
  let next = 0
  const waiting = new Map()
  socket.addEventListener('message', event => {
    const message = JSON.parse(event.data)
    if (message.id && waiting.has(message.id)) { const { resolve, reject } = waiting.get(message.id); waiting.delete(message.id); message.error ? reject(new Error(message.error.message)) : resolve(message.result) }
  })
  const opened = new Promise((resolve, reject) => { socket.addEventListener('open', resolve); socket.addEventListener('error', reject) })
  return { opened, send: (method, params = {}) => new Promise((resolve, reject) => { const id = ++next; waiting.set(id, { resolve, reject }); socket.send(JSON.stringify({ id, method, params })) }) }
}

const server = await startServer()
const chrome = await startChrome()
try {
  const tab = devtools(chrome.url)
  await tab.opened
  await tab.send('Page.enable'); await tab.send('Runtime.enable')
  await tab.send('Emulation.setFocusEmulationEnabled', { enabled: true })
  await tab.send('Page.addScriptToEvaluateOnNewDocument', { source: "try { localStorage.setItem('ds-control.language', 'zh-Hans') } catch {}" })
  await tab.send('Emulation.setDeviceMetricsOverride', { ...size, deviceScaleFactor: 1, mobile: false })
  const evaluate = async expression => {
    const { result, exceptionDetails } = await tab.send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text)
    return result.value
  }
  const pause = ms => new Promise(r => setTimeout(r, ms))
  mkdirSync(out, { recursive: true })
  let n = 0
  for (const name of wanted) {
    const place = places[name]
    if (!place) { console.error(`没有这一处：${name}`); continue }
    for (const theme of themes) {
      const hash = `pending=none&theme=${theme}${lean === undefined ? '' : `&lean=${lean}`}${paint ? `&paint=${paint}` : ''}${tex ? `&tex=${tex}` : ''}`
      const url = place.file ? `${server.url}/${place.file}?n=${++n}#${hash}` : `${server.url}/preview.html?check=1&n=${++n}&at=${place.at}#${hash}`
      await tab.send('Page.navigate', { url })
      if (place.file) {
        for (let i = 0; i < 150 && !(await evaluate('!!document.querySelector("#root")?.childElementCount').catch(() => false)); i++) await pause(100)   // 第一次打开要先编译
        await pause(1500)
      }
      else {
        for (let i = 0; i < 100 && !(await evaluate('!!window.__dsChecks').catch(() => false)); i++) await pause(100)
        await evaluate('__dsChecks.settle(900)')
        // 页面载入后 App 会从（演示的）配置里再穿一次主题：地址的主题再给一遍（hashchange）。
        await evaluate(`location.hash = ${JSON.stringify(hash + '&again=1')}`); await pause(400)
        if (place.tab) { await evaluate(clickText('main [role="tab"]', place.tab)); await evaluate('__dsChecks.settle(900)') }
      }
      if (place.then) { await evaluate(typeof place.then === 'function' ? place.then(theme) : place.then); await (place.file ? pause(800) : evaluate('__dsChecks.settle(900)')) }
      if (place.rolls) {
        for (let r = 1; r <= rolls; r++) {
          await evaluate(clickText('main [data-theme-action="roll"]', '随机')); await evaluate('__dsChecks.settle(500)')
          if (!keep.has(r)) continue
          const { data } = await tab.send('Page.captureScreenshot', { format: 'jpeg', quality: 72 })
          writeFileSync(join(out, `${name}_${theme}_${r}.jpg`), Buffer.from(data, 'base64'))
          process.stderr.write('·')
        }
        continue
      }
      // MP-01：随手记面板的正文纸有多高（标准：默认 ≥ 面板高一半，最小 ≥ 120）。
      if (name.startsWith('随手记面板-') && !name.includes('结果')) process.stderr.write(`\n${name} ${size.width}×${size.height}：正文纸 ${await evaluate("Math.round(document.querySelector('.memo-editor')?.getBoundingClientRect().height ?? 0)")}，其中写字的 ${await evaluate("Math.round(document.querySelector('.memo-editor textarea')?.getBoundingClientRect().height ?? 0)")}，最后一行下沿 ${await evaluate("(() => { const b = document.querySelector('.memo-editor textarea'); if (!b) return 0; const s = getComputedStyle(b), line = parseFloat(s.lineHeight), top = parseFloat(s.paddingTop); return Math.round(b.getBoundingClientRect().top + top + Math.floor((b.clientHeight - top) / line) * line) })()")} / 标签行上沿 ${await evaluate("Math.round(document.querySelector('.memo-editor-foot')?.getBoundingClientRect().top ?? 0)")}\n`)
      const { data } = await tab.send('Page.captureScreenshot', { format: 'jpeg', quality: 72 })
      writeFileSync(join(out, `${name}_${theme}${tex ? `_${tex}` : ''}${values('--focus')[0] ? `_${values('--focus')[0]}` : ''}${paint ? '_改后' : ''}.jpg`), Buffer.from(data, 'base64'))
      process.stderr.write('·')
    }
  }
  process.stderr.write('\n')
} finally { chrome.close(); await server.close() }
process.exit(0)
