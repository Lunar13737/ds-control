#!/usr/bin/env node
// What is new in each version, as AIDA shows it when she asks about an update (docs/RELEASING.md, "What is new"). It is read out of the
// release pages in docs/releases, so it is written once. sign.yml puts it in the release as WHATS-NEW.json.
//
//   node scripts/whats-new.mjs             reads every page; exit status 1 when one cannot be shown (CI)
//   node scripts/whats-new.mjs v<VERSION>  that version has one (package.yml, before anything is built)
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const pages = fileURLToPath(new URL('../docs/releases/', import.meta.url))
/** Pages before this one were written before there was a form for it. */
const first = '0.6.6'
/** So many versions back: who left out more reads the release page. */
const back = 10
export const file = 'WHATS-NEW.json'
/** What UpdateFlow reads at most. */
const most = 65_536
const order = (a, b) => a.split('.').map((part, i) => part - b.split('.')[i]).find(Boolean) ?? 0
const plain = text => text.replace(/\[([^\]]+)\]\([^)]*\)/g, '$1').replace(/[`*]/g, '').replace(/\s+/g, ' ').replace(/(?<=[\u3000-\u9fff\uff00-\uffef]) (?=[\u3000-\u9fff\uff00-\uffef])/g, '').trim()

/** `**New in 1.2.3**` and then a list (`- **Title.** Text`), or after a colon one paragraph. Each as [title, text]; the title may be empty. */
export function section(page, head) {
  const lines = page.split(/\r?\n/), at = lines.findIndex(line => line.startsWith(`**${head}**`))
  if (at < 0) return []
  const rest = lines[at].slice(head.length + 4).replace(/^\s*[:：]\s*/, ''), body = [rest, ...lines.slice(at + 1)]
  const from = body.findIndex(line => line.trim()), end = body.findIndex((line, i) => i > from && !line.trim())
  const items = []
  for (const line of body.slice(from, end < 0 ? undefined : end)) if (/^- /.test(line) || !items.length) items.push(line.replace(/^- /, '')); else items.push(items.pop() + ' ' + line.trim())
  return items.map(item => { const [, title = '', text] = item.match(/^(?:\*\*(.+?)\*\*)?\s*([^]*)$/); const words = plain(text); return [plain(title).replace(/[.。]$/, ''), title ? words : words.charAt(0).toUpperCase() + words.slice(1)] })
}
function read(version) {
  const page = readFileSync(join(pages, `wireless-${version}.md`), 'utf8'), en = section(page, `New in ${version}`), zh = section(page, `${version} 更新`)
  if (!en.length || en.length !== zh.length || [...en, ...zh].some(([title, text]) => !title && !text))
    throw new Error(`docs/releases/wireless-${version}.md: "**New in ${version}**" and "**${version} 更新**" are to have the same list. See docs/RELEASING.md, "What is new".`)
  return { version, en, 'zh-Hans': zh }
}
/** The file for one release: that version and those before it, the newest first. */
export function whatsNew(version) {
  if (!existsSync(join(pages, `wireless-${version}.md`))) throw new Error(`docs/releases/wireless-${version}.md is not there. AIDA tells people from it what is new.`)
  const versions = readdirSync(pages).map(name => name.match(/^wireless-(\d+\.\d+\.\d+)\.md$/)?.[1]).filter(one => one && order(one, first) >= 0 && order(one, version) <= 0)
  const text = JSON.stringify({ versions: versions.sort((a, b) => order(b, a)).slice(0, back).map(read) }) + '\n'
  if (Buffer.byteLength(text) > most) throw new Error(`${file} is over ${most} bytes.`)
  return text
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const newest = readdirSync(pages).map(name => name.match(/^wireless-(\d+\.\d+\.\d+)\.md$/)?.[1]).filter(Boolean).sort(order).at(-1)
  try { process.stdout.write(whatsNew(process.argv[2]?.replace(/^v/, '') ?? newest)) } catch (error) { console.error(error.message); process.exit(1) }
}
