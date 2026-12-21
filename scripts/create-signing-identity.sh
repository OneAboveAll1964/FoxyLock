#!/bin/zsh
# Creates the self-signed certificate FoxyLock releases are signed with. macOS ties
# permissions such as Accessibility to an app's signature, so releases signed with one
# certificate keep them when people update. Run this once, on the Mac that makes releases;
# scripts/release.sh uses it from then on. No Apple developer account is needed.
#
# The identity lives in a keychain of its own: kept out of the keychain search list, locked
# except while signing, with a random password saved in your login keychain. Its private
# key can't be exported. The script never replaces an existing identity, because a new
# certificate would make every Mac ask for Accessibility again.
set -euo pipefail
umask 077

name=${FOXYLOCK_SIGNING_NAME:-FoxyLock Release Signing}
keychain=${FOXYLOCK_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/FoxyLock-Signing.keychain-db}
service=${FOXYLOCK_SIGNING_SERVICE:-FoxyLock Signing Keychain}
passwords=${FOXYLOCK_PASSWORD_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}
account=$(id -un)

if [[ -e $keychain ]]; then
  echo "FoxyLock's signing keychain already exists: $keychain" >&2
  echo "Keep it. A new certificate would make macOS ask for Accessibility again." >&2
  exit 1
fi
if security find-generic-password -a "$account" -s "$service" "$passwords" >/dev/null 2>&1; then
  echo "A \"$service\" password is already saved in $passwords." >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
password=$(openssl rand -base64 32)
transfer=$(openssl rand -hex 16)

cat > "$work/certificate.cnf" <<CONFIG
[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = $name
O = OneAboveAll1964
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CONFIG
openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 7305 -config "$work/certificate.cnf" \
  -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null
openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" \
  -passout "pass:$transfer" -out "$work/identity.p12"

search=("${(@f)$(security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"$//')}")
security create-keychain -p "$password" "$keychain"
security list-keychains -d user -s "${search[@]}"
security unlock-keychain -p "$password" "$keychain"
security import "$work/identity.p12" -k "$keychain" -f pkcs12 -P "$transfer" -x -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security set-keychain-settings -l -u -t 300 "$keychain"
sha1=$(security find-certificate -c "$name" -Z "$keychain" | awk '/SHA-1/ {print $NF}')
security add-generic-password -a "$account" -s "$service" -l "$service" -D "keychain password" \
  -j "Unlocks $keychain for FoxyLock's scripts/release.sh" -w "$password" -T /usr/bin/security "$passwords"
security lock-keychain "$keychain"

echo "Created \"$name\" (SHA-1 $sha1) in $keychain."
echo "Back up that keychain file; its password is saved in your login keychain as \"$service\"."
