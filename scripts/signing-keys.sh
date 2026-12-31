#!/bin/bash
# For GitHub's Macs. `add` puts the release keys in a keychain of their own, `remove` takes them away again. Your own Mac needs neither.
set -euo pipefail
: "${RUNNER_TEMP:?This runs on GitHub, where RUNNER_TEMP is set}"
K="$RUNNER_TEMP/release.keychain-db"; CERT="$RUNNER_TEMP/cert.p12"; NOTARY="$RUNNER_TEMP/notary.p8"
umask 077
stop() { echo "::error::$*"; exit 1; }

case "${1:-}" in
add)
  missing=""
  for v in MAC_CERTIFICATE_P12 MAC_CERTIFICATE_PASSWORD NOTARY_KEY_P8 NOTARY_KEY_ID NOTARY_ISSUER_ID; do [ -n "${!v:-}" ] || missing="$missing $v"; done
  [ -z "$missing" ] || stop "The release environment has no$missing. Add what's missing, then re-run the failed jobs. See docs/RELEASING.md"
  trap 'rm -f "$CERT"' EXIT
  base64 --decode <<< "$MAC_CERTIFICATE_P12" > "$CERT" || stop "MAC_CERTIFICATE_P12 isn't base64"
  P="$(uuidgen)"
  security create-keychain -p "$P" "$K"; security set-keychain-settings -lut 5400 "$K"; security unlock-keychain -p "$P" "$K"
  security import "$CERT" -k "$K" -P "$MAC_CERTIFICATE_PASSWORD" -T /usr/bin/codesign || stop "MAC_CERTIFICATE_PASSWORD doesn't open MAC_CERTIFICATE_P12"
  security set-key-partition-list -S apple-tool:,apple: -s -k "$P" "$K" >/dev/null
  security list-keychains -d user -s "$K" login.keychain-db
  id="$(security find-identity -v -p codesigning "$K" | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"
  [ -n "$id" ] || stop "MAC_CERTIFICATE_P12 has no valid Developer ID Application certificate with its key"
  printf '%s\n' "$NOTARY_KEY_P8" > "$NOTARY"
  { echo "SIGN_IDENTITY=$id"; echo "NOTARY_KEY_PATH=$NOTARY"; } >> "$GITHUB_ENV"
  ;;
remove)
  rm -f "$CERT" "$NOTARY"
  if [ -e "$K" ]; then security delete-keychain "$K"; fi
  ;;
*) echo "Usage: $0 add|remove" >&2; exit 2 ;;
esac
