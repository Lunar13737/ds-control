#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/bin"
cat > "$scratch/bin/security" <<'MOCK'
#!/bin/sh
cat "$DS_SIGN_TEST_IDENTITIES"
MOCK
chmod +x "$scratch/bin/security"
export PATH="$scratch/bin:$PATH" DS_SIGN_TEST_IDENTITIES="$scratch/identities"
pick() { bash "$root/scripts/select-signing-identity.sh" "$@"; }

hash_one=0DB68C1AA4C077358AAD76BD4577E1EE1F6CFACA
hash_two=1111111111111111111111111111111111111111
cat > "$DS_SIGN_TEST_IDENTITIES" <<EOF
  1) $hash_one "Apple Development: Example (ABCDEFG123)"
  2) $hash_two "DS Control Wireless Self-Signed"
     2 valid identities found
EOF
[[ "$(pick)" == "$hash_two" ]] || { echo "应选 DS Control 自签名证书" >&2; exit 1; }

cat > "$DS_SIGN_TEST_IDENTITIES" <<EOF
  1) $hash_one "Developer ID Application: Example (ABCDEFG123)"
  2) $hash_two "Apple Development: Example (ABCDEFG123)"
     2 valid identities found
EOF
if pick > "$scratch/out" 2> "$scratch/err"; then
  echo "只有苹果开发者证书时不应自动选用" >&2; exit 1
fi
grep -q -- '--identity' "$scratch/err"

cat > "$DS_SIGN_TEST_IDENTITIES" <<EOF
  1) $hash_one "DS Control Self-Signed"
  2) $hash_two "DS Control Wireless Self-Signed"
     2 valid identities found
EOF
if pick > "$scratch/out" 2> "$scratch/err"; then
  echo "多个自签名身份时应失败" >&2; exit 1
fi
grep -q -- '--identity' "$scratch/err"

# As the system prints it without -v: each list on its own, an untrusted certificate only in the first.
published="$(sed -n 's/^published=//p' "$root/scripts/select-signing-identity.sh")"
cat > "$DS_SIGN_TEST_IDENTITIES" <<EOF
Policy: Code Signing
  Matching identities
  1) $hash_two "DS Control Wireless Self-Signed"
  2) $published "DS Control Public Self-Signed" (CSSMERR_TP_NOT_TRUSTED)
     2 identities found

  Valid identities only
  1) $hash_two "DS Control Wireless Self-Signed"
     1 valid identities found
EOF
[[ "$(pick)" == "$published" ]] || { echo "应选发布用的证书" >&2; exit 1; }

cat > "$DS_SIGN_TEST_IDENTITIES" <<EOF
     0 valid identities found
EOF
if pick > "$scratch/out" 2> "$scratch/err"; then
  echo "没有签名身份时应失败" >&2; exit 1
fi
grep -q -- '--identity' "$scratch/err"

[[ "$(pick "$hash_one")" == "$hash_one" ]] || { echo "显式 --identity 没有保留" >&2; exit 1; }
chosen="$(pick - 2> "$scratch/err")"
[[ "$chosen" == - ]] || { echo "显式临时签名没有保留" >&2; exit 1; }
grep -q '无法稳定保留授权' "$scratch/err"

echo '签名身份选择测试通过'
