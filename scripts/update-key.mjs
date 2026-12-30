#!/usr/bin/env node
// The key DS Control's updates are signed with. How it is used: docs/RELEASING.md, "The update key".
//   node scripts/update-key.mjs new [--replace]    makes one: the private half goes to GitHub, the public half into UpdateFlow.swift
//   node scripts/update-key.mjs sign <folder> <tag> signs the release in the folder (sign.yml, with UPDATE_SIGNING_KEY)
// The private half is never written to a file and never printed.
import { execFileSync } from 'node:child_process'
import { createHash, createPrivateKey, createPublicKey, generateKeyPairSync, sign, verify } from 'node:crypto'
import { readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { file as news, whatsNew } from './whats-new.mjs'

const repository = 'Lunar13737/ds-control', environment = 'update-signing', secret = 'UPDATE_SIGNING_KEY'
const source = fileURLToPath(new URL('../Sources/DSAudio/UpdateFlow.swift', import.meta.url)), line = /(package static let keys: \[String\] = )\[([^\]]*)\]/
const stop = text => { console.error(text); process.exit(1) }
const trusted = () => [...(readFileSync(source, 'utf8').match(line)?.[2] ?? '').matchAll(/"([^"]+)"/g)].map(found => found[1])
/** x and y, as UpdateFlow has them. */
const point = key => { const { x, y } = key.export({ format: 'jwk' }); return Buffer.concat([x, y].map(half => Buffer.from(half, 'base64url'))).toString('base64') }
const [what, folder, tag] = process.argv.slice(2)

if (what === 'new') {
  const gh = (input, ...words) => execFileSync('gh', words, { input, stdio: ['pipe', 'pipe', 'inherit'] }).toString()
  const there = () => { try { return JSON.parse(gh('', 'api', `repos/${repository}/environments/${environment}/secrets`)).secrets.some(one => one.name === secret) } catch { return false } }
  // The installed versions know only the old one: replacing it leaves them all without updates.
  if (!process.argv.includes('--replace') && (trusted().length || there())) stop('There is a key already. Read docs/RELEASING.md, "The update key", before you replace it.')
  gh(JSON.stringify({ deployment_branch_policy: { protected_branches: false, custom_branch_policies: true } }), 'api', '-X', 'PUT', `repos/${repository}/environments/${environment}`, '--input', '-')
  const policies = JSON.parse(gh('', 'api', `repos/${repository}/environments/${environment}/deployment-branch-policies`)).branch_policies.map(one => `${one.type} ${one.name}`)
  for (const [type, name] of [['tag', 'v*'], ['branch', 'main']])
    if (!policies.includes(`${type} ${name}`)) gh(JSON.stringify({ name, type }), 'api', '-X', 'POST', `repos/${repository}/environments/${environment}/deployment-branch-policies`, '--input', '-')
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' })
  gh(privateKey.export({ type: 'pkcs8', format: 'pem' }), 'secret', 'set', secret, '--env', environment, '-R', repository)
  const text = readFileSync(source, 'utf8')
  if (!line.test(text)) stop(`Add this public key to UpdateFlow.keys by hand: ${point(publicKey)}`)
  writeFileSync(source, text.replace(line, (_, start) => `${start}["${point(publicKey)}"]`))
  console.log(`The private key is in GitHub's environment ${environment}. The public one is in Sources/DSAudio/UpdateFlow.swift: commit it.`)
} else if (what === 'sign' && folder && /^v\d+\.\d+\.\d+$/.test(tag ?? '')) {
  if (!process.env.UPDATE_SIGNING_KEY) stop(`${secret} is not set in the environment ${environment}.`)
  const key = createPrivateKey(process.env.UPDATE_SIGNING_KEY)
  // A key the App does not know would make a release nobody is told about.
  if (!trusted().includes(point(createPublicKey(key)))) stop('UpdateFlow.keys does not have the public half of this key.')
  // The list names every package there is, with its real hash, and all of this version: a signature on anything else would be believed.
  const packages = readdirSync(folder).filter(file => /\.(dmg|exe)$/.test(file)).sort(), said = readFileSync(join(folder, 'SHA256SUMS.txt'), 'utf8').trim().split('\n').map(one => one.split(/\s+\*?/)).filter(([, file]) => file !== news)
  if (said.map(([, file]) => file).sort().join() !== packages.join()) stop('SHA256SUMS.txt does not list the packages of this release.')
  for (const [hash, file] of said) {
    if (createHash('sha256').update(readFileSync(join(folder, file))).digest('hex') !== hash) stop(`${file} is not what SHA256SUMS.txt says.`)
    if (![`DS-Control-Wireless-${tag.slice(1)}.dmg`, `DS-Control-${tag.slice(1)}-windows-x64.exe`].includes(file)) stop(`${file} is not a package of ${tag}.`)
  }
  if (said.length !== 2) stop('One package for each system, no more and no fewer.')
  // What is new goes into the list too, so that the one signature is for both.
  writeFileSync(join(folder, news), whatsNew(tag.slice(1)))
  const list = Buffer.from([...said, [createHash('sha256').update(readFileSync(join(folder, news))).digest('hex'), news]].map(one => one.join('  ')).join('\n') + '\n')
  writeFileSync(join(folder, 'SHA256SUMS.txt'), list)
  // r and s, 32 bytes each: what both systems read.
  const signature = sign('sha256', list, { key, dsaEncoding: 'ieee-p1363' })
  if (!verify('sha256', list, { key: createPublicKey(key), dsaEncoding: 'ieee-p1363' }, signature)) stop('The signature does not hold.')
  writeFileSync(join(folder, 'SHA256SUMS.txt.sig'), signature.toString('base64') + '\n')
  console.log(`Signed ${packages.join(' and ')}.`)
} else stop('new [--replace], or sign <folder> <tag>')
