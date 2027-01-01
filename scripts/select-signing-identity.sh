#!/bin/bash
set -euo pipefail

# DS Control is signed only with its own self-signed code-signing certificate ("DS Control … Self-Signed",
# maintainer 2026-11-23); no Apple developer certificate is needed. The certificate's hash pins the App's identity,
# so a rebuild can keep the same permission grants.
local_build=false
if [[ "${1:-}" == --local ]]; then local_build=true; shift; fi
if [ "$#" -gt 1 ]; then
  echo "用法：$0 [--local] [签名身份]" >&2
  exit 64
fi
if [ "$#" -eq 1 ]; then
  [ -n "$1" ] || { echo "签名身份不能为空" >&2; exit 64; }
  if [ "$1" = - ]; then
    if $local_build; then echo "A local App requires a reusable certificate." >&2; exit 64; fi
    echo "警告：临时签名无法稳定保留授权；仅适合本地临时测试。" >&2
    printf '%s\n' "$1"
    exit 0
  fi
fi

# The certificate every published version is signed with (also checked by .github/workflows/package.yml). Whoever has it
# gets it, whatever else is in the keychain: with another one macOS asks every user for the permissions again.
published=4ED0C07FA4AC12FD72F83F41616FB8B6B34C48E3
# Without -v: a self-signed certificate nobody marked as trusted is left out there, and codesign takes it all the same.
identities="$(security find-identity -p codesigning)"
# Untrusted self-signed certificates work without changing system trust.
# Expired or otherwise invalid identities are not candidates.
candidates="$(printf '%s\n' "$identities" | sed -nE 's/^[[:space:]]*[0-9]+\)[[:space:]]+([0-9A-Fa-f]{40})[[:space:]]+"(DS Control[^"]*Self-Signed)"([[:space:]]+\(CSSMERR_TP_NOT_TRUSTED\))?[[:space:]]*$/\1 \2/p' | sort -u)"
hashes="$(printf '%s\n' "$candidates" | cut -d' ' -f1 | tr '[:lower:]' '[:upper:]' | sort -u)"
local_name="DS Control Local Self-Signed"
local_hashes="$(printf '%s\n' "$candidates" | awk -v name="$local_name" '$0 == $1 " " name {print toupper($1)}' | sort -u)"
require_local_build() {
  echo "This signing identity is reserved for local builds. Use bash scripts/package-app.sh --local." >&2
  exit 1
}
if $local_build; then
  if [[ $# -eq 1 ]]; then
    requested="$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')"
    [[ "$requested" =~ ^[0-9A-F]{40}$ ]] && grep -Fxq "$requested" <<< "$hashes" ||
      { echo "Supply a valid DS Control self-signed certificate fingerprint." >&2; exit 64; }
    printf '%s\n' "$requested"
    exit 0
  fi
  if [[ -z "$local_hashes" ]]; then
    echo "No $local_name identity. Run bash scripts/create-local-signing-identity.sh once." >&2
    exit 3
  fi
  [[ "$local_hashes" != *$'\n'* ]] || { echo "Multiple local identities. Use --identity with one fingerprint." >&2; exit 1; }
  printf '%s\n' "$local_hashes"
  exit 0
fi
if [[ $# -eq 1 ]]; then
  if [[ -n "$local_hashes" ]] && { grep -ixFq -- "$1" <<< "$local_hashes" || grep -iFq -- "$1" <<< "$local_name"; }; then
    require_local_build
  fi
  printf '%s\n' "$1"
  exit 0
fi
if printf '%s\n' "$hashes" | grep -qx "$published"; then
  printf '%s\n' "$published"
  exit 0
fi
count="$(printf '%s' "$hashes" | grep -c . || true)"
if [ "$count" -eq 1 ]; then
  if grep -Fxq "$hashes" <<< "$local_hashes"; then require_local_build; fi
  printf '%s\n' "$hashes"
  exit 0
fi
if [ "$count" -gt 1 ]; then
  echo "找到 $count 个 DS Control 自签名身份；请用 --identity 明确指定。" >&2
  exit 1
fi
echo "没有找到 DS Control 自签名证书（钥匙串里名为「DS Control … Self-Signed」的代码签名证书）；见 docs/INSTALL.md 创建，或用 --identity 明确指定，--identity - 为临时签名。" >&2
exit 1
