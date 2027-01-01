#!/bin/bash
# Deliberate one-time setup. Packaging only reads the existing identity.
# No edits to trust, keychain settings, or existing permissions.
set -euo pipefail
umask 077
PATH=/usr/bin:/bin:/usr/sbin:/sbin
name="DS Control Local Self-Signed"
case "${1:-}" in
  ""|--check) ;;
  *) echo "Usage: bash scripts/create-local-signing-identity.sh [--check]" >&2; exit 64 ;;
esac
[[ $# -le 1 && $EUID -ne 0 ]] || { echo "Run as the signed-in user." >&2; exit 64; }

selector="$(cd "$(dirname "$0")" && pwd -P)/select-signing-identity.sh"
if [[ "${1:-}" == --check ]]; then exec bash "$selector" --local; fi
if existing="$(bash "$selector" --local 2>/dev/null)"; then
  printf '%s\n' "$existing"
  exit 0
else
  status=$?
  [[ $status == 3 ]] || { echo "Could not select one local identity. Check Keychain Access." >&2; exit 1; }
fi

# An existing certificate without a usable key (or an expired one) must
# never be silently replaced. A different certificate means different TCC grants.
if security find-certificate -c "$name" >/dev/null 2>&1; then
  echo "A $name certificate already exists. Check its validity and private key in Keychain Access." >&2
  exit 1
fi
keychain="$(security default-keychain -d user | sed -E 's/^[[:space:]]*"([^"]+)"[[:space:]]*$/\1/')"
[[ "$keychain" == "$HOME/Library/Keychains/login.keychain-db" && -f "$keychain" ]] || {
  echo "The default keychain is not the user login keychain. Create the identity manually." >&2; exit 1;
}
work="$(mktemp -d "${TMPDIR:-/tmp}/ds-control-local.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM HUP
cat > "$work/request.cnf" <<EOF
[req]
prompt = no
distinguished_name = identity
x509_extensions = signing
[identity]
CN = $name
[signing]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF
# No passphrase on the command line. Import the PEM pair from a private
# temporary directory with a non-exportable key and a single allowed tool.
openssl req -newkey rsa:3072 -sha256 -x509 -days 3650 -batch -nodes \
  -config "$work/request.cnf" -keyout "$work/identity.pem" -out "$work/certificate.pem"
fingerprint="$(openssl x509 -in "$work/certificate.pem" -noout -sha1 -fingerprint | cut -d= -f2 | tr -d ':')"
cat "$work/certificate.pem" >> "$work/identity.pem"
security import "$work/identity.pem" -k "$keychain" -f pemseq -x -T /usr/bin/codesign >&2
rm -f "$work/identity.pem"
[[ "$(bash "$selector" --local)" == "$fingerprint" ]] || {
  echo "Imported identity could not be verified. Inspect $name in Keychain Access before continuing." >&2; exit 1;
}
printf '%s\n' "$fingerprint"
