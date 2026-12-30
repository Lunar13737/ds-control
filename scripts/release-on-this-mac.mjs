#!/usr/bin/env node
// The macOS half of a release on the maintainer's own Mac, when GitHub has none free. How to use it: docs/RELEASING.md.
//   node scripts/release-on-this-mac.mjs v<VERSION> [--dry-run]
// Started by hand, and by nothing else: this Mac is no runner of the repository, so no workflow, pull request or tag of
// anybody can have it do anything. It needs the certificate in this Mac's keychain and a `gh` login that may make releases.
import { execFileSync } from 'node:child_process'
import { cpSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

const repository = 'Lunar13737/ds-control', dry = process.argv.includes('--dry-run')
const tag = process.argv.slice(2).find(word => word !== '--dry-run') ?? ''
const stop = text => { throw new Error(text) }   // thrown, so that what was made is cleared away
process.on('uncaughtException', error => { console.error(error.message); process.exit(1) })
const read = (tool, ...words) => execFileSync(tool, words, { stdio: ['ignore', 'pipe', 'inherit'] }).toString().trim()
const json = path => JSON.parse(read('gh', 'api', `repos/${repository}/${path}`))

if (process.platform !== 'darwin') stop('This makes the macOS package: run it on a Mac.')
if (process.env.CI || process.env.GITHUB_ACTIONS) stop('This is for the maintainer to start by hand, not for a workflow.')
if (!/^v\d+\.\d+\.\d+$/.test(tag)) stop('Which release? node scripts/release-on-this-mac.mjs v<VERSION> [--dry-run]')

// Everything that can say no comes before the build, which takes minutes. A dry run uploads nothing and may be made at any time. The list has drafts too, for who may see them.
if (!dry && json('releases?per_page=100').some(release => release.tag_name === tag)) stop(`${tag} has a release or a draft already.`)
const run = json(`actions/workflows/package.yml/runs?event=push&branch=${tag}&per_page=1`).workflow_runs[0]
if (!run) stop(`GitHub has not packaged ${tag}. Push the tag first: the Windows package comes from there.`)
// One that goes on would make a second draft.
if (!dry && run.status !== 'completed') stop(`GitHub is still at ${tag}. Wait, or cancel it once Windows is done: gh run cancel ${run.id} -R ${repository}`)
if (!json(`actions/runs/${run.id}/artifacts`).artifacts.some(one => one.name === 'windows' && !one.expired)) stop(`No Windows package in ${run.html_url}.`)

mkdirSync(join(homedir(), 'Library/Caches'), { recursive: true })
const work = mkdtempSync(join(homedir(), 'Library/Caches/ds-control-release-')), source = join(work, 'source'), packages = join(work, 'packages')
let kept = false
try {
  const here = (tool, ...words) => execFileSync(tool, words, { cwd: source, stdio: 'inherit' })
  // From GitHub and not from a folder on this Mac: what goes out is the tag and nothing else.
  execFileSync('git', ['clone', '-q', '--depth', '1', '--branch', tag, `https://github.com/${repository}.git`, source], { stdio: 'inherit' })
  if (`v${readFileSync(join(source, 'VERSION'), 'utf8').trim()}` !== tag) stop(`VERSION in ${tag} is another one.`)
  if (read('git', '-C', source, 'rev-parse', 'HEAD') !== run.head_sha) stop(`${tag} is not the commit GitHub made the Windows package from.`)
  const published = readFileSync(join(source, 'scripts/select-signing-identity.sh'), 'utf8').match(/^published=([0-9A-F]{40})$/m)?.[1]
  if (!published || read('bash', join(source, 'scripts/select-signing-identity.sh')) !== published)
    stop('The published certificate is not in this Mac’s keychain. With another one macOS asks every user for the permissions again.')

  here('bash', 'scripts/package-app.sh', '--identity', published)
  const latest = join(source, 'dist/latest'), image = readdirSync(latest).find(file => file.endsWith('.dmg'))
  if (!image) stop('No .dmg was made.')
  const mount = join(work, 'image')
  mkdirSync(mount); mkdirSync(packages)
  execFileSync('hdiutil', ['attach', join(latest, image), '-readonly', '-nobrowse', '-quiet', '-mountpoint', mount])
  try {
    here('codesign', '--verify', '--deep', '--strict', join(mount, 'DS Control.app'))
    here(process.execPath, 'scripts/check-package-licenses.mjs', 'mac', join(mount, 'DS Control.app/Contents/Resources'))
  } finally { execFileSync('hdiutil', ['detach', '-quiet', mount]) }
  cpSync(join(latest, image), join(packages, image))
  execFileSync('gh', ['run', 'download', String(run.id), '-R', repository, '-n', 'windows', '-D', join(work, 'windows')], { stdio: 'inherit' })
  for (const file of readdirSync(join(work, 'windows'), { recursive: true }).map(String).filter(file => file.endsWith('.exe')))
    cpSync(join(work, 'windows', file), join(packages, file.split('/').pop()))
  here(process.execPath, 'scripts/publish-by-hand.mjs', 'release', packages, ...dry ? ['--dry-run'] : [])
  kept = dry
  console.log(dry ? `The packages are in ${packages}` : `Sign it (gh workflow run sign.yml -f tag=${tag} -R ${repository}), read the draft, then press Publish: https://github.com/${repository}/releases`)
} finally { if (!kept) rmSync(work, { recursive: true, force: true }) }
