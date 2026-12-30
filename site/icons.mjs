// 浏览器标签页、书签和手机主屏幕上的图标，从应用图标裁出来。改了 assets/icon 就重跑：node site/icons.mjs（要 playwright 和本机的 Chromium）
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
const here = dirname(fileURLToPath(import.meta.url)), out = join(here, 'icons'), { chromium } = createRequire(import.meta.url)('playwright')
const swap = (text, from, to) => { if (!text.includes(from)) throw new Error(`应用图标变了，找不到：${from}`); return text.replace(from, to) }
// 应用图标四周留了一圈空（macOS 的规矩），标签页里只有 16 个点，裁掉才够大
const crop = f => swap(readFileSync(join(here, '../assets/icon', f), 'utf8'), 'viewBox="0 0 1024 1024"', 'viewBox="100 100 824 824"')
const small = crop('app-small.svg'), full = swap(crop('app.svg'), ' rx="185"', '') // 手机自己切圆角，给它满格的
mkdirSync(out, { recursive: true }); writeFileSync(join(out, 'icon.svg'), small)
const b = await chromium.launch()
for (const [name, svg, size] of [['icon-96.png', small, 96], ['apple-touch-icon.png', full, 180]]) {
  const p = await b.newPage({ viewport: { width: size, height: size } })
  await p.setContent(`<style>body { margin: 0; } svg { display: block; width: ${size}px; height: ${size}px; }</style>${svg}`)
  await p.screenshot({ path: join(out, name), omitBackground: true })
}
await b.close()
