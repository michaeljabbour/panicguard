#!/bin/bash
# One-time trial: how the cask behaves when the app is updated by brew, or by itself.
set -uxo pipefail
NAME=michaeljabbour/tap/theguard; APP=/Applications/TheGuard.app; T="$(brew --repository)/Library/Taps/michaeljabbour/homebrew-tap/Casks/theguard.rb"
ver() { defaults read $APP/Contents/Info CFBundleShortVersionString; }
procs() { ps -axo pid=,lstart=,args= | grep '[T]heGuard.app/Contents/MacOS'; }
mkdir -p "$(dirname "$T")"; cp trial/Casks/theguard.rb "$T"; git -C "$(dirname "$T")/.." init -q; brew trust --cask $NAME
export HOMEBREW_NO_AUTO_UPDATE=1
old() { sed -i '' -e 's/version "0.6.1"/version "0.5.4"/' -e 's/sha256 ".*"/sha256 "d368b51c257a62fd2228d3ecd9040dcd32f14ff917ba2982a99d92ec35fd1c74"/' "$T"; }
new() { cp trial/Casks/theguard.rb "$T"; }
if [ "$1" = A ]; then
echo "=== A: brew upgrade from 0.5.4 while open, keeping quarantine but approved"
old; brew install --cask $NAME; ver
q="$(xattr -p com.apple.quarantine $APP)"; echo "$q"
flags=$(printf '%04x' $(( 0x${q%%;*} | 0x40 ))); xattr -w com.apple.quarantine "$flags;${q#*;}" $APP; xattr -p com.apple.quarantine $APP
perl -e 'alarm 20; exec @ARGV' open $APP; sleep 8; procs    # the path shows whether macOS runs it from a copy it can't update
perl -e 'alarm 20; exec @ARGV' $APP/Contents/MacOS/TheGuard --open-at-login on
new; brew outdated --cask; brew upgrade --cask $NAME; ver; sleep 8; procs
xattr -p com.apple.quarantine $APP

brew uninstall --cask $NAME; sleep 2; procs
fi
if [ "$1" = B ]; then
echo "=== B: the app replaced itself, brew still has 0.5.4 on record"
old; brew install --cask $NAME; ver
curl -sSLo /tmp/n.dmg https://github.com/michaeljabbour/theguard/releases/download/v0.6.1/TheGuard-0.6.1.dmg
hdiutil attach -quiet -nobrowse -mountpoint /tmp/n /tmp/n.dmg; rm -rf $APP; ditto /tmp/n/TheGuard.app $APP; ls -ld $APP; ver
echo "--- cask still old: must not downgrade"; brew outdated --cask; brew upgrade --cask --dry-run; ver
echo "--- cask now new: must not reinstall"; new; brew outdated --cask; brew upgrade --cask --dry-run; ver; brew list --cask --versions
brew uninstall --cask $NAME; ls -d $APP
fi
if [ "$1" = C ]; then
curl -sSLo /tmp/n.dmg https://github.com/michaeljabbour/theguard/releases/download/v0.6.1/TheGuard-0.6.1.dmg; hdiutil attach -quiet -nobrowse -mountpoint /tmp/n /tmp/n.dmg
echo "=== C: installed by hand first"
ditto /tmp/n/TheGuard.app $APP; brew install --cask $NAME; brew install --cask --adopt $NAME; brew list --cask --versions; brew uninstall --cask $NAME
fi
