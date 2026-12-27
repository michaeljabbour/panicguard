#!/bin/bash
# Builds dist/PanicGuard.app. Set SIGN_IDENTITY to sign with your own certificate.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.1.0}"; APP=dist/PanicGuard.app
swift build -c release
BIN="$(swift build -c release --show-bin-path)/PanicGuard"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PanicGuard"
SET="$(mktemp -d)/AppIcon.iconset"; mkdir -p "$SET"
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
<key>CFBundleIdentifier</key><string>io.github.michaeljabbour.panicguard</string>
<key>CFBundleName</key><string>PanicGuard</string>
<key>CFBundleExecutable</key><string>PanicGuard</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict></plist>
P
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP"
