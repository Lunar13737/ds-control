#!/bin/bash
set -euo pipefail

# DS Control is signed only with its own self-signed code-signing certificate ("DS Control … Self-Signed",
# maintainer 2026-11-23); no Apple developer certificate is needed. The certificate's hash pins the App's identity,
# so system permissions survive every rebuild.
if [ "$#" -gt 1 ]; then
  echo "用法：$0 [签名身份]" >&2
  exit 64
fi
if [ "$#" -eq 1 ]; then
  [ -n "$1" ] || { echo "签名身份不能为空" >&2; exit 64; }
  if [ "$1" = - ]; then
    echo "警告：临时签名无法稳定保留授权；仅适合本地临时测试。" >&2
  fi
  printf '%s\n' "$1"
  exit 0
fi

# The certificate every published version is signed with (also checked by .github/workflows/package.yml). Whoever has it
# gets it, whatever else is in the keychain: with another one macOS asks every user for the permissions again.
published=4ED0C07FA4AC12FD72F83F41616FB8B6B34C48E3
# Without -v: a self-signed certificate nobody marked as trusted is left out there, and codesign takes it all the same.
identities="$(security find-identity -p codesigning)"
hashes="$(printf '%s\n' "$identities" | sed -nE 's/^[[:space:]]*[0-9]+\)[[:space:]]+([0-9A-Fa-f]{40})[[:space:]]+"DS Control[^"]*Self-Signed"([[:space:]]+\([A-Z_]+\))?[[:space:]]*$/\1/p' | sort -u)"
if printf '%s\n' "$hashes" | grep -qx "$published"; then
  printf '%s\n' "$published"
  exit 0
fi
count="$(printf '%s' "$hashes" | grep -c . || true)"
if [ "$count" -eq 1 ]; then
  printf '%s\n' "$hashes"
  exit 0
fi
if [ "$count" -gt 1 ]; then
  echo "找到 $count 个 DS Control 自签名身份；请用 --identity 明确指定。" >&2
  exit 1
fi
echo "没有找到 DS Control 自签名证书（钥匙串里名为「DS Control … Self-Signed」的代码签名证书）；见 docs/INSTALL.md 创建，或用 --identity 明确指定，--identity - 为临时签名。" >&2
exit 1
