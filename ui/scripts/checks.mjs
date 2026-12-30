#!/usr/bin/env node
// R3-01 · 切线检查、杂色扫描和形状扫描（SHAPE-01），一条命令跑完：`npm run checks`（在 ui/ 里）。
//
// 每一页（顶上的每个页签 × 页里的每个分页，自动列出来）× 斜度 −20° / 0° / +20° × 窗口最小 / 默认 / 最大，
// 在预览页（preview.html?check=1）里取数（ui/src/rules/checks/collect.ts），打出一张文字表，
// 硬性的：任何一处压线或杂色 → 退出码 1。R3-19 把两份清单清零，RULES-DEBT 把清单文件（checks-pending.json）也删了：
// 压线要修好；杂色要修好，或者是内容自带的颜色就登记进 ui/src/rules/ownColors.ts、写明为什么。
// 形状扫描（design.md §3.17 的 S1–S10，规则在 ui/src/rules/checks/shapeRules.ts）：每条规则一个开关，开着的任何一处 → 退出码 1；
// 关着的照样量、照样打出处数，等对应的卡做完打开。除了每一页，还查几处点开的状态（states：抽屉、下拉、浮层、清单选中一条）。
// 手柄走查（UI-0.6.1，ui/src/rules/checks/walk.ts）：每一页和几个小窗口（windows）用手柄的导航事件走一遍：每一站走得到、
// 按得动、打开的每一层走得完、退得出来，焦点不丢。和斜度、窗口大小无关，只在 0°、默认窗口走一次；任何一处 → 退出码 1。
//
// 不加依赖：预览服务器用现有的 vite，浏览器用本机的 Chrome（无头），用 Node 自带的 WebSocket 走 DevTools 协议。
//
//   npm run checks                         全部跑
//   npm run checks -- --page 提醒           只跑名字里有「提醒」的页（可以写几次）
//   npm run checks -- --quick              只跑 0°、默认窗口（约 20 秒；平时改完跑这个，一批改完、打包前跑全部）
//   npm run checks -- --walk               只跑手柄走查
//   npm run checks -- --detail             每一处都列出来（默认每页的数，加要修的那几处）
//   npm run checks -- --url http://127.0.0.1:5183/   用已经开着的预览服务器
//   npm run checks -- --shots ../shots     每种情形存一张截图，报出来的地方画框（红：压线，橙：离边太近，紫虚线：杂色，蓝：形状）
//   npm run checks -- --lanes 2            同时开几个标签页（默认 18；每 3 个一个 Chrome：一个 Chrome 的画图进程只用得上一个核）
//   CHROME=/path/to/chrome npm run checks  另一个 Chrome
//   ANGLE=swiftshader npm run checks       没有显卡的机器上用软件画（慢三倍）
import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ui = join(dirname(fileURLToPath(import.meta.url)), '..')

// ── 参数 ────────────────────────────────────────────────────────────────────
const args = process.argv.slice(2)
const flag = name => args.includes(name)
const values = name => args.flatMap((arg, i) => arg === name ? [args[i + 1]] : [])
const pagesWanted = values('--page')
const quick = flag('--quick'), detail = flag('--detail'), walkOnly = flag('--walk')
const given = values('--url')[0]
const shots = values('--shots')[0]
if (flag('--write') || flag('--baseline')) { console.error('没有清单了（RULES-DEBT）：检查是硬性的。压线要修好；杂色要修好，或者是内容自带的颜色就登记进 ui/src/rules/ownColors.ts、写明为什么'); process.exit(2) }

// 窗口：AppWindow.swift 的最小 960×640、默认 1180×780；最大取 16 寸 MacBook Pro 全屏的可用区 1728×1080。
const sizes = [
  { id: '最小', width: 960, height: 640 },
  { id: '默认', width: 1180, height: 780 },
  { id: '最大', width: 1728, height: 1080 },
]
const leans = [-20, 0, 20]
const cases = (quick ? leans.filter(l => l === 0) : leans).flatMap(lean => (quick ? sizes.filter(s => s.id === '默认') : sizes).map(size => ({ lean, size, id: `${lean > 0 ? '+' : ''}${lean}°${size.id}` })))
// 顶上的页签（App.tsx 的 tabs）和右上角进的诊断。
// 诊断从右上角进，地址打不开它（startPlace 只认页签），这一版不查。
const topPages = ['keys', 'wheel', 'memo', 'reminders', 'workshop', 'lab', 'settings']
// Run the same focus and layout rules on the Xbox model and profile labels.
const xboxPages = ['手柄', '组合键', '方案'].map((title, i) => ({
  name: `Xbox › ${title}`, at: 'keys', hash: 'controller=xbox', index: [0, 1, 3][i],
}))
// 默认看不到的几处（SHAPE-01）：载入这一页（tab：再点第几个分页），在页面里跑 then（点开），等它停下来再查。点不到算失败。
// 焦点不在这里：形状扫描在每一页上把焦点逐个放到每个控件上量（ui/src/rules/checks/shape.ts 的 walkFocus）。
const click = (selector, text = '') => `(() => { const all = [...document.querySelectorAll(${JSON.stringify(selector)})].filter(e => e.checkVisibility() && e.textContent.includes(${JSON.stringify(text)})); const el = all.find(e => !all.some(o => o !== e && e.contains(o))); const hit = el?.closest('button, [role="button"], [role="option"], [role="tab"], [role="combobox"], summary, a') ?? el; hit?.click(); return !!hit })()`
const xboxChoice = (opener, label) => `(async () => {
  if (!${click(opener)}) return false
  await __dsChecks.settle(450)
  return ${click('dialog[open] [role="radio"]', label)}
})()`
const states = [
  { name: 'Xbox › 手柄与方案', at: 'keys', hash: 'controller=xbox', then: click('.tb-family') },
  { name: 'Xbox › 扩展方案', at: 'keys', hash: 'controller=xbox', then: xboxChoice('.tb-family', '扩展方案') },
  { name: 'Xbox › 快速上手', at: 'keys', hash: 'controller=xbox', then: click('.tb-quick') },
  { name: 'Xbox › 练习目录', at: 'keys', hash: 'controller=xbox', then: xboxChoice('.tb-quick', '练习目录') },
  { name: '随手记 › 选中一条', at: 'memo', then: click('main .b-list-detail-list .b-opt', '麦克风验收') },
  { name: '提醒 › 打开一条', at: 'reminders', then: click('main .b-list-detail-list .b-opt', '喝水') },
  // SHAPE-FIX：玻璃的板（辉光、全息）中间不是一块平的色，垫在板上的底（动作排）要和它一样；12-11 维护人那套紫色是辉光。
  { name: '随手记 › 选中一条 · 辉光', at: 'memo', hash: 'theme=clearSky&tex=glow&paint=slab:5b4cf0,acid:c9a7dc', then: click('main .b-list-detail-list .b-opt', '麦克风验收') },
  { name: '键位 › 手柄 › 抽屉', at: 'keys', then: click('main .b-keylabel') },
  { name: '工坊 › 音圈 › 下拉', at: 'workshop', index: 1, then: click('main [role="combobox"]') },
  { name: '键位 › 外观浮层', at: 'keys', then: click('main details.b-popover > summary', '手柄外观') },
  // XP-310：没装语音键盘驱动的 Windows，设置里多出的那一行点进去。
  { name: '设置 › 手柄 › 语音键盘驱动', at: 'settings', index: 0, hash: 'voiceDriver=missing', then: click('main [data-setting="voiceDriver"]') },
  // ST-03：工坊 › 主题的另外三个场景（样章那个是分页本身），每个场景的件和取色点都过一遍压线、杂色和形状。
  ...['键位', '提醒', '设置'].map(scene => ({ name: `工坊 › 主题 › ${scene}`, at: 'workshop', index: 5, then: click('main .b-sample-head [role="radio"]', scene) })),
]

// 几个小窗口（ui/src/preview/windows.tsx 在预览页里扮演窗口那一头）：只做手柄走查。大小照两边的原生窗口；新手引导只走
// 按钮多的、有框的、要滚的几步。清单和 walk-webkit.swift 共用一份。
const windows = JSON.parse(readFileSync(join(ui, 'scripts/windows.json'), 'utf8')).map(({ width, height, ...one }) => ({ ...one, size: { width, height } }))

// ── 预览服务器和 Chrome ───────────────────────────────────────────────────────
async function startServer() {
  if (given) return { url: given.replace(/\/$/, ''), close: async () => {} }
  const { createServer } = await import('vite')
  const server = await createServer({ root: ui, configFile: join(ui, 'vite.config.ts'), logLevel: 'error', server: { host: '127.0.0.1', port: process.platform === 'win32' ? 15190 : 5190, strictPort: false } })
  await server.listen()
  const address = server.httpServer.address()
  return { url: `http://127.0.0.1:${address.port}`, close: () => server.close() }
}

const chromePaths = [process.env.CHROME, 'C:/Program Files/Google/Chrome/Application/chrome.exe', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/Applications/Chromium.app/Contents/MacOS/Chromium', '/usr/bin/google-chrome', '/usr/bin/chromium']
async function startChrome() {
  const path = chromePaths.find(p => p && existsSync(p))
  if (!path) throw new Error('找不到 Chrome：用 CHROME=/path/to/chrome 指一个')
  const profile = mkdtempSync(join(tmpdir(), 'ds-checks-'))
  const chrome = spawn(path, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--lang=zh-CN', '--accept-lang=zh-CN',
    '--no-first-run', '--no-default-browser-check', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows', '--hide-scrollbars', '--mute-audio', ...(process.platform === 'win32' ? ['--use-angle=d3d11'] : process.env.ANGLE === 'swiftshader' ? ['--enable-unsafe-swiftshader', '--use-angle=swiftshader'] : ['--use-angle=metal']), 'about:blank'],
  { stdio: ['ignore', 'ignore', 'pipe'] })
  // 中途被打断时 Chrome 不会跟着退，会一直留在后台占着机器。
  for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => { chrome.kill(); setImmediate(() => process.exit(1)) })
  const endpoint = await new Promise((resolve, reject) => {
    let text = ''
    // 云端的机器第一次开 Chrome 能超过 20 秒（2026-12-29）。
    const timer = setTimeout(() => reject(new Error(`Chrome 90 秒没有起来：${text.slice(-600) || '它什么也没说'}`)), 90_000)
    chrome.stderr.on('data', chunk => {
      text += chunk
      const found = text.match(/DevTools listening on (ws:\/\/\S+)/)
      if (found) { clearTimeout(timer); resolve(found[1]) }
    })
    chrome.on('exit', code => reject(new Error(`Chrome 退出了（${code}）`)))
  })
  const port = new URL(endpoint).port
  const first = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find(target => target.type === 'page')
  /** 再开一个标签页，给并行的那几路用。 */
  const open = async () => (await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json()).webSocketDebuggerUrl
  return { first: first.webSocketDebuggerUrl, open, close: () => { chrome.kill(); setTimeout(() => rmSync(profile, { recursive: true, force: true }), 500) } }
}

function devtools(url) {
  const socket = new WebSocket(url)
  let next = 0
  const waiting = new Map(), listeners = []
  socket.addEventListener('message', event => {
    const message = JSON.parse(event.data)
    if (message.id && waiting.has(message.id)) {
      const { resolve, reject } = waiting.get(message.id); waiting.delete(message.id)
      message.error ? reject(new Error(message.error.message)) : resolve(message.result)
    } else if (message.method) for (const listen of listeners) listen(message)
  })
  const opened = new Promise((resolve, reject) => { socket.addEventListener('open', resolve); socket.addEventListener('error', reject) })
  return {
    opened,
    send: (method, params = {}) => new Promise((resolve, reject) => { const id = ++next; waiting.set(id, { resolve, reject }); socket.send(JSON.stringify({ id, method, params })) }),
    on: listen => listeners.push(listen),
    close: () => socket.close(),
  }
}

// ── 跑一遍 ──────────────────────────────────────────────────────────────────
// 同时开几个标签页，各自取下一种「页 × 情形」来查。
const lanes = Math.max(1, Number(values('--lanes')[0] ?? 18))
const errors = []
/** 形状扫描的规则和开关（shapeRules.ts，从页面上读）。 */
let rules = []

/** 一个标签页：载入、点分页、取数、截图。 */
async function lane(socket, server) {
  const tab = devtools(socket)
  await tab.opened
  tab.on(message => { if (message.method === 'Runtime.exceptionThrown') errors.push(message.params.exceptionDetails.exception?.description ?? message.params.exceptionDetails.text) })
  await tab.send('Runtime.enable')
  await tab.send('Page.enable')
  // 并行的几路里只有一个是前台：让每一路都当自己在前台（动画帧照常走，不被节流）。
  await tab.send('Emulation.setFocusEmulationEnabled', { enabled: true })
  await tab.send('Page.addScriptToEvaluateOnNewDocument', { source: "try { localStorage.setItem('ds-control.language', 'zh-Hans') } catch {}" })
  const evaluate = async expression => {
    const { result, exceptionDetails } = await tab.send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text)
    return result.value
  }
  const resize = size => tab.send('Emulation.setDeviceMetricsOverride', { width: size.width, height: size.height, deviceScaleFactor: 1, mobile: false })
  // 每种情形都重新打开这一页（先定窗口大小，地址带斜度）：页面的排法和之前拖过的窗口有关（有的列量过一次就不再变），
  // 在同一页上换大小再查，两次跑出来能差几十 px。`n=` 让地址每次不同，保证是真的重新载入。
  let loads = 0
  const load = async (at, lean, size = sizes[1], hash = '', window = '') => {
    await resize(size)
    await tab.send('Page.navigate', { url: `${server.url}/preview.html?check=1&n=${++loads}&${window ? `window=${window}` : `at=${at}`}#pending=none&lean=${lean}${hash ? `&${hash}` : ''}` })
    for (let i = 0; i < 400 && !(await evaluate('!!window.__dsChecks').catch(() => false)); i++) await new Promise(r => setTimeout(r, 100))
    const settled = await evaluate('__dsChecks.settle(900)')
    if (hash === 'controller=xbox' && !await evaluate('!!document.querySelector(".b-xbox-scene")')) {
      throw new Error('Xbox preview did not render an Xbox controller')
    }
    return settled
  }
  const check = async ({ at, index, name, lean, size, id, then, hash }) => {
    let settled = await load(at, lean, size, hash)
    if (index !== null && index !== undefined) settled = await evaluate(`__dsChecks.openTab(${index})`)
    if (then) {
      if (!(await evaluate(then))) throw new Error(`点不到：${name}`)
      settled = await evaluate('__dsChecks.settle(700)')
    }
    const report = await evaluate(`__dsChecks.run(${settled})`)
    if (shots) {
      await evaluate(`__dsChecks.mark(${JSON.stringify(report)})`)
      const { data } = await tab.send('Page.captureScreenshot', { format: 'jpeg', quality: 80 })
      mkdirSync(shots, { recursive: true })
      writeFileSync(join(shots, `${name.replace(/\s*›\s*/g, '-')}_${id}.jpg`), Buffer.from(data, 'base64'))
    }
    return { page: name, caseId: id, report }
  }
  /** 手柄走一遍。三维画面先停住：它不影响走，只占时间。 */
  const walk = async ({ at, index, name, window, size, hash = '' }) => {
    await load(at, 0, size, hash, window)
    if (index !== null && index !== undefined) await evaluate(`__dsChecks.openTab(${index})`)
    return { page: name, walk: await evaluate('(__dsChecks.still(), __dsChecks.walk(__dsChecks.receive))') }
  }
  /** 顶上这一页有哪几个分页。 */
  const pagesOf = async at => {
    await load(at, 0)
    const top = await evaluate('__dsChecks.pageName()') || at
    const subs = await evaluate('__dsChecks.tabs()')
    return subs.length > 1 ? subs.map((name, index) => ({ at, name: `${top} › ${name}`, index })) : [{ at, name: top, index: null }]
  }
  const rules = async () => { await load(topPages[0], 0); return evaluate('__dsChecks.shapeRules') }
  return { check, walk, pagesOf, rules, close: () => tab.close() }
}

async function main() {
  const server = await startServer()
  const chromes = [await startChrome()]
  const tabs = [await lane(chromes[0].first, server)]
  try {
    for (let i = 1; i < lanes; i++) {
      const fresh = i % 3 === 0
      if (fresh) chromes.push(await startChrome())
      const chrome = chromes.at(-1)
      tabs.push(await lane(fresh ? chrome.first : await chrome.open(), server))
    }
    const pages = []
    const lists = await Promise.all(topPages.map(async (at, i) => { const own = tabs[i]; return own ? own.pagesOf(at) : null }))
    for (const [i, at] of topPages.entries()) pages.push(...(lists[i] ?? await tabs[0].pagesOf(at)).filter(page => !pagesWanted.length || pagesWanted.some(want => page.name.includes(want))))
    pages.push(...xboxPages.filter(page => !pagesWanted.length || pagesWanted.some(want => page.name.includes(want))))
    const walks = [...pages, ...windows.filter(one => !pagesWanted.length || pagesWanted.some(want => one.name.includes(want)))].map(page => ({ ...page, id: '手柄', walks: true }))
    if (!pagesWanted.length || flag('--states')) pages.push(...states.filter(state => !pagesWanted.length || pagesWanted.some(want => state.name.includes(want))))
    rules = await tabs[0].rules()
    // 走查一页要几秒到十几秒，排在前面，免得最后只等它。
    const jobs = [...walks, ...walkOnly ? [] : pages.flatMap(page => cases.map(({ lean, size, id }) => ({ ...page, lean, size, id })))]
    process.stderr.write(walkOnly ? `手柄走查 ${walks.length} 页，${tabs.length} 路并行：` : `${pages.length} 页 × ${cases.length} 种情形，手柄走查 ${walks.length} 页，${tabs.length} 路并行：`)
    const results = [], walked = []
    let next = 0
    await Promise.all(tabs.map(async tab => {
      while (next < jobs.length) {
        const job = jobs[next++]
        // 页面中途被重开（改了文件，vite 重新载入）时重查一次。
        const run = async () => { if (job.walks) walked.push(await tab.walk(job)); else results.push(await tab.check(job)) }
        try { await run() } catch (error) { process.stderr.write(`（重查 ${job.name} ${job.id}：${error.message.split('\n')[0]}）`); await run() }
        process.stderr.write('·')
      }
    }))
    process.stderr.write('\n')
    const order = new Map(jobs.map((job, i) => [`${job.name}|${job.id}`, i]))
    return {
      results: results.sort((a, b) => order.get(`${a.page}|${a.caseId}`) - order.get(`${b.page}|${b.caseId}`)),
      walked: walked.sort((a, b) => order.get(`${a.page}|手柄`) - order.get(`${b.page}|手柄`)),
    }
  } finally {
    for (const tab of tabs) tab.close()
    for (const chrome of chromes) chrome.close()
    await server.close()
    if (errors.length) process.stderr.write(`页面报错 ${errors.length} 次，第一条：${errors[0].split('\n')[0]}\n`)
  }
}

// ── 汇总 ────────────────────────────────────────────────────────────────────
// cut:   { 页: { "名字|边": [情形…] } }    一处压线在哪些情形下出现
// color: { 页: { "名字|属性|颜色": 情形数 } }  颜色和斜度、窗口几乎无关，只记出现在几种情形里
const gaps = new Map()   // "页|名字|边|情形" → 离边多少 px（负数是压进去多少），只给人看
// shape: { 页: { "规则|名字": [情形…] } }
function tally(results) {
  const cut = {}, color = {}, shape = {}
  for (const { page, caseId, report } of results) {
    for (const item of report.cut) {
      const key = item.kind === 'shake' ? `${item.what}|整页` : `${item.what}|${item.edge === 'l' ? '左边' : '右边'}`, seen = ((cut[page] ??= {})[key] ??= [])
      if (!seen.includes(caseId)) seen.push(caseId)
      const at = `${page}|${key}|${caseId}`
      gaps.set(at, Math.min(gaps.get(at) ?? Infinity, item.gap))
    }
    for (const item of report.color) { const key = `${item.what}|${item.prop}|${item.color}`; (color[page] ??= {})[key] = ((color[page] ?? {})[key] ?? 0) + 1 }
    for (const item of report.shape) { const key = `${item.rule}|${item.what}|${item.detail.replace(/-?\d+(\.\d+)?/g, '#')}`, seen = ((shape[page] ??= {})[key] ??= []); if (!seen.includes(caseId)) seen.push(caseId) }
  }
  return { cut, color, shape }
}
// ── 表 ──────────────────────────────────────────────────────────────────────
const width = text => [...text].reduce((sum, c) => sum + (c.charCodeAt(0) > 0x2e7f ? 2 : 1), 0)
const pad = (text, size) => text + ' '.repeat(Math.max(0, size - width(text)))
function table(rows) {
  const sizes = rows[0].map((_, i) => Math.max(...rows.map(row => width(String(row[i])))))
  return rows.map(row => row.map((cell, i) => pad(String(cell), sizes[i])).join('  ').trimEnd()).join('\n')
}

function print(results, now) {
  const ids = cases.map(c => c.id)
  const pages = [...new Set(results.map(r => r.page))]
  const count = (page, id, kind) => results.find(r => r.page === page && r.caseId === id)?.report[kind].length ?? '-'
  console.log(`\n切线检查：文字和控件压在板边上（或离边不到留白 − 1px）的处数。明细里括号中是离边的 px，负数是压进去的深度`)
  console.log(table([['页', ...ids], ...pages.map(page => [page, ...ids.map(id => count(page, id, 'cut'))])]))
  console.log(`\n杂色扫描：不在主题派生色、透明度变体、豁免表里的颜色（处数）`)
  console.log(table([['页', ...ids], ...pages.map(page => [page, ...ids.map(id => count(page, id, 'color'))])]))
  const show = (title, items) => {
    if (!items.length) return
    console.log(`\n${title}`)
    for (const { kind, page, key, value } of items) {
      const [what, a, b] = key.split('|')
      const cases = Array.isArray(value) ? value.map(c => { const gap = gaps.get(`${page}|${what}|${a}|${c}`); return gap === undefined ? c : `${c}(${gap})` }).join(' ') : ''
      if (kind === 'shape') { console.log(`  形状 ${what}  ${page} · ${a}：${b}  ${value.join(' ')}`); continue }
      console.log(kind === 'cut' ? (a === '整页' ? `  抖动  ${page} · ${what}  ${(value ?? []).join(' ')}` : `  压线  ${page} · ${what}（板的${a}）  ${cases}`) : `  杂色  ${page} · ${what}  ${a} ${b}`)
    }
  }
  const shapeIds = rules.filter(rule => !rule.native).map(rule => rule.id)
  const places = (page, rule) => Object.keys(now.shape[page] ?? {}).filter(key => key.startsWith(`${rule}|`)).length
  // 走：方向键 ↓ 真走到的站数（各种情形里最多的那次；SHAPE-05）。
  const walked = page => Math.max(0, ...results.filter(r => r.page === page).map(r => r.report.walked ?? 0))
  console.log(`\n形状扫描：每页每条规则的处数（各种情形合在一起；* 是开着的规则，算失败；走：方向键 ↓ 真走到的站数）`)
  console.log(table([['页', ...shapeIds.map(id => rules.find(rule => rule.id === id).on ? `${id}*` : id), '走'], ...pages.map(page => [page, ...shapeIds.map(id => places(page, id) || '·'), walked(page)])]))
  const all = []
  for (const kind of ['cut', 'color']) for (const [page, items] of Object.entries(now[kind])) for (const [key, value] of Object.entries(items)) all.push({ kind, page, key, value })
  for (const [page, items] of Object.entries(now.shape)) for (const [key, value] of Object.entries(items)) {
    const on = rules.find(rule => rule.id === key.split('|')[0])?.on
    if (on || detail) all.push({ kind: 'shape', page, key, value, on })
  }
  show(detail ? '全部：' : '要修的（任何一处都算失败）：', detail ? all : all.slice(0, 40))
}

function printWalks(walked) {
  console.log(`\n手柄走查：每页的站数、打开过的层数、按过的次数，和手柄做不到的处数（任何一处都算失败）`)
  console.log(table([['页', '站', '层', '按', '做不到'], ...walked.map(({ page, walk }) => [page, walk.stops, walk.layers, walk.pressed, walk.items.length || '·'])]))
  for (const { page, walk } of walked) for (const { at, why } of walk.items) console.log(`  手柄  ${page} · ${at}：${why}`)
}

const { results, walked } = await main()
printWalks(walked)
const stuck = walked.reduce((sum, { walk }) => sum + walk.items.length, 0)
if (walkOnly) { console.log(`\n共 ${walked.length} 页：手柄做不到 ${stuck} 处。`); process.exit(stuck ? 1 : 0) }
const now = tally(results)
const ranPages = new Set(results.map(r => r.page))
print(results, now)

const total = kind => Object.values(now[kind]).reduce((sum, items) => sum + Object.keys(items).length, 0)
const shapeOn = Object.values(now.shape).reduce((sum, items) => sum + Object.keys(items).filter(key => rules.find(rule => rule.id === key.split('|')[0])?.on).length, 0)
console.log(`\n形状规则：${rules.map(rule => `${rule.id} ${rule.on ? '开' : `关（${rule.card}）`}`).join('，')}`)
console.log(`\n共 ${ranPages.size} 页 × ${cases.length} 种情形：压线 ${total('cut')} 处，杂色 ${total('color')} 处，形状（开着的规则）${shapeOn} 处；手柄走查 ${walked.length} 页，做不到 ${stuck} 处。`)
// 硬性失败：任何一处都不放过。
process.exit(total('cut') + total('color') + shapeOn + stuck ? 1 : 0)
