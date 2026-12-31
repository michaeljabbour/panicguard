#!/bin/bash
# Goes through the release's signing on one of GitHub's Macs, with a certificate made here and a stand-in for Apple's answers.
# What it can't show is whether the real keys work. A trial run of the Release workflow does: docs/RELEASING.md
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "This trusts a made-up certificate, so it only runs on GitHub's Macs." >&2; exit 1; }
T="$(mktemp -d)"; export RUNNER_TEMP="$T" GITHUB_ENV="$T/env"; DMG=dist/TheGuard-0.0.0.dmg
trap './scripts/signing-keys.sh remove; security list-keychains -d user -s login.keychain-db; rm -rf "$T" "$DMG"' EXIT
fail() { echo "::error::$*"; exit 1; }
# It has to stop, and for the reason given first.
refuses() { local why=$1 said; shift; if said="$("$@" 2>&1)"; then fail "went on, and should have said: $why"; fi; grep -qF "$why" <<< "$said" || fail "stopped, but not because \"$why\": $said"; }

cat > "$T/ca.cnf" <<'C'
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = Developer ID Application: Stand-in (TEST000000)
[v3]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
C
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -config "$T/ca.cnf" -keyout "$T/key.pem" -out "$T/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$T/key.pem" -in "$T/cert.pem" -passout pass:stand-in -out "$T/made.p12"
sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$T/cert.pem"

mkdir "$T/bin"
cat > "$T/bin/xcrun" <<'X'
#!/bin/bash
echo "$1 $2" >> "$RUNNER_TEMP/asked"
case "$1 $2" in
"notarytool submit") echo "{\"id\":\"1\",\"status\":\"$(cat "$RUNNER_TEMP/answer")\"}" ;;
"notarytool log" | "stapler staple" | "stapler validate") ;;
*) exec /usr/bin/xcrun "$@" ;;
esac
X
printf '#!/bin/bash\n' > "$T/bin/spctl"; chmod +x "$T/bin/"*
MAC_CERTIFICATE_P12="$(base64 -i "$T/made.p12")"
export MAC_CERTIFICATE_P12 MAC_CERTIFICATE_PASSWORD=stand-in NOTARY_KEY_P8=stand-in NOTARY_KEY_ID=stand-in NOTARY_ISSUER_ID=stand-in

refuses "has no NOTARY_KEY_ID" env NOTARY_KEY_ID= ./scripts/signing-keys.sh add
refuses "MAC_CERTIFICATE_PASSWORD doesn't open" env MAC_CERTIFICATE_PASSWORD=wrong ./scripts/signing-keys.sh add
./scripts/signing-keys.sh remove
./scripts/signing-keys.sh add
SIGN_IDENTITY="$(sed -n 's/^SIGN_IDENTITY=//p' "$GITHUB_ENV")"; NOTARY_KEY_PATH="$(sed -n 's/^NOTARY_KEY_PATH=//p' "$GITHUB_ENV")"
export SIGN_IDENTITY NOTARY_KEY_PATH BUILT=yes
[ ! -e "$T/cert.p12" ] || fail "the certificate's file was left behind"

refuses "not 9.9.9" env VERSION=9.9.9 PATH="$T/bin:$PATH" ./scripts/release-mac.sh
/usr/bin/plutil -replace CFBundleShortVersionString -string 0.0.0 dist/TheGuard.app/Contents/Info.plist
export VERSION=0.0.0
refuses "the x86_64 half is missing" env PATH="$T/bin:$PATH" ./scripts/release-mac.sh
# The tests build for one kind of Mac. This copy is never opened, so an empty program does for the other half.
B=dist/TheGuard.app/Contents/MacOS/TheGuard
clang -arch x86_64 -mmacosx-version-min=14.0 -x c -o "$T/other" - <<< 'int main(void) { return 0; }'
lipo -create "$B" "$T/other" -output "$T/both"; mv "$T/both" "$B"
echo Invalid > "$T/answer"
refuses 'Apple answered "Invalid"' env PATH="$T/bin:$PATH" ./scripts/release-mac.sh
[ ! -e "$DMG" ] || fail "kept a download that Apple refused"
echo Accepted > "$T/answer"
PATH="$T/bin:$PATH" ./scripts/release-mac.sh
for f in dist/TheGuard.app "$DMG"; do
  codesign --verify --strict "$f"
  grep -qF "Authority=Developer ID Application: Stand-in" <<< "$(codesign -dvv "$f" 2>&1)" || fail "$f isn't signed with the certificate"
done
grep -q "flags=.*runtime" <<< "$(codesign -dv dist/TheGuard.app 2>&1)" || fail "the app is signed without the hardened runtime"
[ "$(grep -c "stapler staple" "$T/asked")" = 2 ] || fail "the app and the download should each carry a ticket"

./scripts/signing-keys.sh remove
[ ! -e "$T/release.keychain-db" ] && [ ! -e "$T/notary.p8" ] || fail "keys were left behind"
if grep -q Stand-in <<< "$(security find-identity -p codesigning)"; then fail "the certificate can still sign"; fi
echo "Signing goes the whole way, stops where it should and leaves no keys."
