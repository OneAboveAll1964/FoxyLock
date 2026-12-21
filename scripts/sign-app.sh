#!/bin/zsh
# sign-app.sh <app or tool>: signs it with FoxyLock's release identity (see
# create-signing-identity.sh), keeping its entitlements and the hardened runtime.
# Exits 2 without touching it when this Mac has no identity.
set -euo pipefail

target=${1:?usage: sign-app.sh <app or tool>}
name=${FOXYLOCK_SIGNING_NAME:-FoxyLock Release Signing}
keychain=${FOXYLOCK_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/FoxyLock-Signing.keychain-db}
service=${FOXYLOCK_SIGNING_SERVICE:-FoxyLock Signing Keychain}
passwords=${FOXYLOCK_PASSWORD_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}

if [[ ! -e $keychain ]]; then
  echo "No FoxyLock signing identity on this Mac ($keychain); scripts/create-signing-identity.sh makes one." >&2
  exit 2
fi

entitlements=$(mktemp)
trap 'rm -f "$entitlements"; security lock-keychain "$keychain" 2>/dev/null || true' EXIT
codesign -d --entitlements - --xml "$target" > "$entitlements" 2>/dev/null || true
arguments=(--force --options runtime --timestamp=none)
[[ -s $entitlements ]] && arguments+=(--entitlements "$entitlements")

password=$(security find-generic-password -a "$(id -un)" -s "$service" -w "$passwords")
security unlock-keychain -p "$password" "$keychain"
identity=$(security find-certificate -c "$name" -Z "$keychain" | awk '/SHA-1/ {print $NF}')
if [[ -z $identity ]]; then
  echo "No \"$name\" certificate in $keychain." >&2
  exit 1
fi
codesign "${arguments[@]}" --keychain "$keychain" --sign "$identity" "$target"
codesign --verify --strict "$target"
echo "Signed ${target:t} with $name."
