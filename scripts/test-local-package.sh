#!/bin/bash
# Read-only validation. Compare SIGNING.txt between builds to check that the
# same client and certificate are presented to macOS, independent of CDHash.
set -euo pipefail
[[ $# -ge 1 && $# -le 3 ]] || { echo "Usage: $0 <DS Control.app> [fingerprint] [arm64|universal]" >&2; exit 64; }
root="$(cd "$(dirname "$0")/.." && pwd -P)"
app="$1"
identity="${2:-$(bash "$root/scripts/create-local-signing-identity.sh" --check)}"
architecture="${3:-arm64}"
[[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "Expected a certificate fingerprint." >&2; exit 64; }
client="local.ds-control.unified"
contents="$app/Contents"
resources="$contents/Resources"
main="$contents/MacOS/DS Control"
check_plist() {
  [[ "$(plutil -extract "$1" raw -o - "$contents/Info.plist")" == "$2" ]] ||
    { echo "Unexpected Info.plist value for $1 (expected $2)." >&2; exit 1; }
}
check_plist CFBundleIdentifier "$client"
check_plist CFBundleExecutable "DS Control"
check_plist CFBundleDisplayName "DS Control"
check_plist DSControlLocalBuild true
[[ -x "$main" && ! -e "$contents/MacOS/XboxDesk" && ! -e "$contents/Helpers/Xbox Desk.app" ]] ||
  { echo "The main application must own Xbox input." >&2; exit 1; }
case "$architecture" in
  arm64) [[ "$(lipo -archs "$main")" == arm64 ]] || { echo "Expected native arm64." >&2; exit 1; } ;;
  universal) lipo -verify_arch arm64 x86_64 "$main" ;;
  *) echo "Unsupported architecture." >&2; exit 64 ;;
esac
for file in "$contents/Info.plist" "$resources"/{en,zh-Hans}.lproj/InfoPlist.strings; do
  for key in NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription NSLocalNetworkUsageDescription; do
    [[ -n "$(plutil -extract "$key" raw -o - "$file")" ]] || { echo "Missing $key in $file." >&2; exit 1; }
  done
done
node --input-type=module - "$resources" <<'JS'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
const resources = process.argv[2]
for (const name of ['Assistant', 'HUD', 'Overlays']) {
  const values = Object.values(JSON.parse(readFileSync(join(resources, name + '.json'), 'utf8')))
  if (!values.length || values.some(pair => !Array.isArray(pair) || pair.length !== 2 ||
      pair.some(value => typeof value !== 'string' || !value.trim()))) throw Error('Invalid Xbox resource ' + name)
}
for (const name of ['index', 'guide', 'wheel', 'keyboard', 'memo-editor', 'xbox']) {
  const page = readFileSync(join(resources, 'ui', name + '.html'), 'utf8')
  const links = [...page.matchAll(/(?:src|href)="\.\/(assets\/[^"]+)"/g)]
  if (!links.some(([, link]) => link.endsWith('.js'))) throw Error('Missing script for ' + name)
  for (const [, link] of links) if (!readFileSync(join(resources, 'ui', link)).length) throw Error('Empty resource ' + link)
}
JS
codesign --verify --deep --strict "$app"
for signed in "$app" "$contents/MacOS"/{dsctl,ds-control-web-host,ds-control-audiod} \
              "$contents/Helpers/DS Control Coils.app" "$contents/Library/Audio/DSControlAudio.driver"; do
  requirement="$(codesign -d -r- "$signed" 2>&1 | sed -n 's/^designated => //p')"
  grep -iFq "certificate leaf = H\"$identity\"" <<< "$requirement" ||
    { echo "Different or missing leaf certificate in $signed." >&2; exit 1; }
  if [[ "$signed" == "$app" ]]; then
    grep -ixFq "identifier \"$client\" and certificate leaf = H\"$identity\"" <<< "$requirement" ||
      { echo "Unexpected designated requirement: $requirement" >&2; exit 1; }
    printf 'designated => %s\n' "$requirement"
  fi
done
