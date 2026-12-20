#!/usr/bin/env bash
# Builds build/PortConnect.app (SwiftUI app + portconnect-cli). Requires Xcode 15+ / Swift 5.9+.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO/build/PortConnect.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$REPO/Resources/Info.plist")"
BUILD="$(git -C "$REPO" rev-list --count HEAD 2>/dev/null || echo 1)"

swift build -c release --arch arm64 --package-path "$REPO"
BIN="$(swift build -c release --arch arm64 --package-path "$REPO" --show-bin-path)"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN/PortConnect" "$BIN/portconnect-cli" "$OUT/Contents/MacOS/"
cp "$REPO/Resources/Info.plist" "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$OUT/Contents/Info.plist"
if [[ -f "$REPO/Resources/AppIcon.icns" ]]; then
  cp "$REPO/Resources/AppIcon.icns" "$OUT/Contents/Resources/"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$OUT/Contents/Info.plist" || true
fi
# Ad-hoc signature (required to run on Apple Silicon)
codesign --force --deep --sign - "$OUT"
echo "Built: $OUT ($VERSION build $BUILD)"
