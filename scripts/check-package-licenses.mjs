#!/usr/bin/env node
// The license texts a package must carry, word for word. Opus was missing from 0.6.5 and 0.6.6 (its license asks for its text in
// every binary copy), and so was this project's own. package.yml runs this on the finished packages; a missing text stops them.
//
//   node scripts/check-package-licenses.mjs mac <Contents/Resources of the App>
//   node scripts/check-package-licenses.mjs windows <the program's folder>
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '..'), [system, folder] = process.argv.slice(2)
/** Path in the package: path in the repository. */
const texts = {
  'DS-Control-MIT.txt': 'LICENSE',
  'Opus-COPYING.txt': 'Vendor/opus/COPYING',
  'THIRD_PARTY_NOTICES.md': 'THIRD_PARTY_NOTICES.md',
  'UI-LICENSE.txt': 'ui/LICENSE',
  'browser-extension/MIT-LICENSE.txt': 'browser-extension/MIT-LICENSE.txt',
  'ui/models/DualSenseController-LICENSE.md': 'ui/public/models/DualSenseController-LICENSE.md',
  // The Swift runtime and the ICU inside it are files of their own on Windows only; macOS has them already.
  ...system === 'windows' && { 'Swift-LICENSE.txt': 'Vendor/licenses/Swift-LICENSE.txt', 'ICU-LICENSE.txt': 'Vendor/licenses/ICU-LICENSE.txt' },
}
if (!['mac', 'windows'].includes(system) || !folder) { console.error('mac or windows, and the folder to look in'); process.exit(64) }
// Git for Windows may check text out with CRLF.
const read = path => readFileSync(path, 'utf8').replaceAll('\r\n', '\n')
const wrong = Object.entries(texts).flatMap(([there, here]) => {
  const path = join(folder, there)
  if (!existsSync(path)) return [`${there} is missing`]
  return read(path) === read(join(root, here)) ? [] : [`${there} is not the same as ${here}`]
})
// What the interface is built from, by its own list of dependencies.
for (const name of Object.keys(JSON.parse(read(join(root, 'ui/package.json'))).dependencies)) {
  const path = join(folder, 'licenses', name)
  if (!existsSync(path) || !readdirSync(path).some(file => /^(licen[sc]e|copying|notice)/i.test(file))) wrong.push(`licenses/${name} has no license`)
}
for (const line of wrong) console.error(line)
console.log(wrong.length ? `${wrong.length} license texts are wrong in ${folder}.` : 'Every license text is in the package.')
process.exit(wrong.length ? 1 : 0)
