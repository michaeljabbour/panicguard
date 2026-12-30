#!/bin/bash
# Builds dist/TheGuard.app. Checks set BUNDLE_ID, so a test copy never shares your settings or login item.
# Set SIGN_IDENTITY to sign with your own certificate, and SWIFT_FLAGS or SIGN_FLAGS to pass more along.
# shellcheck disable=SC2086  # the FLAGS are meant to split into words
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.6.1}"; APP=dist/TheGuard.app
swift build -c release ${SWIFT_FLAGS:-}
BIN="$(swift build -c release ${SWIFT_FLAGS:-} --show-bin-path)/TheGuard"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TheGuard"; cp -R sounds/mac "$APP/Contents/Resources/sounds"
cp scripts/connect-agents.py integrations/{health,otel,budgets,setup_sessions}.py "$APP/Contents/Resources/"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT; SET="$WORK/AppIcon.iconset"; mkdir -p "$SET"
"$BIN" --icon "$SET/full.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$SET/full.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$SET/full.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
rm "$SET/full.png"; iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID:-io.github.michaeljabbour.theguard}</string>
<key>CFBundleName</key><string>TheGuard</string>
<key>CFBundleExecutable</key><string>TheGuard</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict></plist>
P
codesign --force --options runtime ${SIGN_FLAGS:-} --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP"
