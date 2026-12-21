#!/bin/zsh
# release.sh [--ad-hoc]: builds a FoxyLock release from this checkout into build/release:
# a Release build for Apple silicon and Intel, signed with FoxyLock's release identity
# (see create-signing-identity.sh), packed as a DMG and a ZIP with SHA-256 checksums.
# Without the identity it stops, because updating to an ad-hoc build asks for
# Accessibility again; --ad-hoc packages one anyway.
set -euo pipefail
cd "${0:A:h}/.."

derived=build/DerivedData
out=build/release
app=$derived/Build/Products/Release/FoxyLock.app

rm -rf "$out"
mkdir -p "$out"
xcodebuild -project FoxyLock.xcodeproj -scheme FoxyLock -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath "$derived" clean build 2>&1 \
  | grep -E "\.swift:[0-9]+:[0-9]+: (warning|error)|BUILD (SUCCEEDED|FAILED)" | sort -u || true
if [[ ! -d $app ]]; then
  echo "The build failed." >&2
  exit 1
fi
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")

signed=0
scripts/sign-app.sh "$app" || signed=$?
if (( signed == 2 )) && [[ ${1:-} == --ad-hoc ]]; then
  echo "Packaging an ad-hoc build."
elif (( signed == 2 )); then
  echo "Updating to an ad-hoc build asks for Accessibility again; pass --ad-hoc to package one anyway." >&2
  exit 1
elif (( signed != 0 )); then
  exit 1
fi
codesign --verify --deep --strict "$app"

ditto -c -k --keepParent "$app" "$out/FoxyLock-$version.zip"
stage=$(mktemp -d)
ditto "$app" "$stage/FoxyLock.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "FoxyLock $version" -srcfolder "$stage" -ov -format UDZO "$out/FoxyLock-$version.dmg"
rm -rf "$stage"
(cd "$out" && shasum -a 256 "FoxyLock-$version.dmg" "FoxyLock-$version.zip" > SHA256SUMS.txt)

echo "FoxyLock $version is in $out:"
cat "$out/SHA256SUMS.txt"
