#!/bin/bash
# Builds, signs and notarises the Mac download. It stops at the first thing that isn't right, so an unsigned build can't be mistaken for a release.
#
#   VERSION=0.6.1 SIGN_IDENTITY="Developer ID Application: Name (TEAM)" \
#   NOTARY_KEY_PATH=AuthKey.p8 NOTARY_KEY_ID=... NOTARY_ISSUER_ID=... ./scripts/release-mac.sh
#
# BUILT=yes signs the app that is already in dist, so that GitHub can build it before the keys are there.
set -euo pipefail
cd "$(dirname "$0")/.."
stop() { echo "Not released: $*" >&2; exit 1; }

for v in VERSION SIGN_IDENTITY NOTARY_KEY_PATH NOTARY_KEY_ID NOTARY_ISSUER_ID; do [ -n "${!v:-}" ] || stop "$v isn't set. See docs/RELEASING.md."; done
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || stop "VERSION should look like 0.6.1, not $VERSION."
[[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]] || stop "SIGN_IDENTITY must be a Developer ID Application certificate. macOS refuses downloads signed with any other kind."
[ -f "$NOTARY_KEY_PATH" ] || stop "there's no key at NOTARY_KEY_PATH."

APP=dist/TheGuard.app; DMG="dist/TheGuard-$VERSION.dmg"
WORK="$(mktemp -d)"; done_=""
# Anything unfinished is removed, whatever went wrong.
trap 'rm -rf "$WORK"; [ -n "$done_" ] || rm -f "$DMG"' EXIT
rm -f "$DMG"

# Sends a file to Apple and waits. notarytool has reported success for a rejected file before, so read the verdict itself.
notarise() {
  local out="$WORK/answer.json" id status
  xcrun notarytool submit "$1" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" --wait --timeout 30m --output-format json > "$out" || { cat "$out" >&2; stop "Apple's service didn't take $(basename "$1")."; }
  status="$(plutil -extract status raw -o - "$out")"; id="$(plutil -extract id raw -o - "$out")"
  if [ "$status" != "Accepted" ]; then
    xcrun notarytool log "$id" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" >&2 || true
    stop "Apple answered \"$status\" for $(basename "$1")."
  fi
}

# One app for Apple silicon and Intel.
if [ "${BUILT:-}" != yes ]; then VERSION="$VERSION" SWIFT_FLAGS="--arch arm64 --arch x86_64" ./scripts/build-app.sh; fi
[ -d "$APP" ] || stop "there's no app in dist."
says="$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
[ "$says" = "$VERSION" ] || stop "the app says it's $says, not $VERSION."
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
for a in arm64 x86_64; do lipo "$APP/Contents/MacOS/TheGuard" -verify_arch "$a" || stop "the $a half is missing."; done
codesign --verify --strict --verbose=2 "$APP"

# The app carries its own ticket, so it opens the first time even without a connection.
ditto -c -k --keepParent "$APP" "$WORK/TheGuard.zip"
notarise "$WORK/TheGuard.zip"
xcrun stapler staple "$APP"

mkdir "$WORK/disk"; ditto "$APP" "$WORK/disk/TheGuard.app"; cp LICENSE "$WORK/disk/"; ln -s /Applications "$WORK/disk/Applications"
hdiutil create -quiet -volname TheGuard -srcfolder "$WORK/disk" -format UDZO -o "$DMG"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
notarise "$DMG"
xcrun stapler staple "$DMG"

# What someone's Mac will ask when they open it.
xcrun stapler validate "$APP"; xcrun stapler validate "$DMG"
spctl --assess --type execute --verbose=2 "$APP"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
done_=yes
echo "Ready: $DMG"
