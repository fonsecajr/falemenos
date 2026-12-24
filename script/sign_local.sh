#!/usr/bin/env bash
# Dedicated identity for local development. No changes to certificate trust.
set -euo pipefail
umask 077
app="${1:?Indique o aplicativo preparado}"
[[ -d "$app/Contents/MacOS" ]]
store="$HOME/Library/Developer/FaleMenos/Signing"
mkdir -p "$store"
chmod 700 "$store"
tmp="$(mktemp -d "$store/build.XXXXXX")"
keychain="$tmp/local.keychain-db"
cleanup() {
  if [[ -e "$keychain" ]]; then security delete-keychain "$keychain" || return 1; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
# The file is private to the user. Never put this identity in the app or repo.
identity="$store/FaleMenos.p12"
if [[ ! -e "$identity" ]]; then
  /usr/bin/openssl rand -hex 32 > "$tmp/password"
  cat > "$tmp/config" <<'CONFIG'
[req]
distinguished_name = dn
prompt = no
x509_extensions = extensions
[dn]
CN = FaleMenos Local
[extensions]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CONFIG
  /usr/bin/openssl req -new -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
    -config "$tmp/config" -keyout "$tmp/key" -out "$tmp/cert"
  /usr/bin/openssl pkcs12 -export -in "$tmp/cert" -inkey "$tmp/key" \
    -out "$tmp/local.p12" -passout "file:$tmp/password"
  ln "$tmp/password" "$store/password"
  ln "$tmp/local.p12" "$identity"
fi
password="$(/usr/bin/openssl rand -hex 32)"
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$identity" -k "$keychain" -P "$(cat "$store/password")" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
fingerprint="$(security find-certificate -c 'FaleMenos Local' -Z "$keychain" | awk '/^SHA-1 hash:/{print $3}')"
[[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]]
requirement="identifier \"com.github.fonsecajr.falemenos\" and certificate leaf = H\"$fingerprint\""
codesign --force --timestamp=none --entitlements Resources/FaleMenos.entitlements \
  --keychain "$keychain" --sign "$fingerprint" -r="designated => $requirement" "$app"
codesign --verify --strict -R="$requirement" "$app"
