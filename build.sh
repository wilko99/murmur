#!/bin/bash
# Builds Murmur.app, installs it to ~/Applications, and launches it.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Murmur"
BUNDLE_ID="local.murmur.dictation"
INSTALL_DIR="$HOME/Applications"

if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift isn't installed. Install Xcode from the App Store (or run: xcode-select --install), then re-run."
  exit 1
fi

echo "==> Building (first build downloads dependencies and takes a few minutes)…"
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Copy any SwiftPM resource bundles from dependencies.
for b in "$BIN_DIR"/*.bundle; do
  [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"
done

# Sign. A real certificate (free Apple Development cert from Xcode → Settings → Accounts)
# keeps macOS permissions across rebuilds. Without one we sign ad-hoc, which means
# macOS forgets Accessibility/Microphone permission every time you rebuild.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
if [ -n "$IDENTITY" ]; then
  echo "==> Signing with: $IDENTITY"
  codesign --force --deep --sign "$IDENTITY" "$APP"
else
  echo "==> No signing certificate found; signing ad-hoc."
  codesign --force --deep --sign - "$APP"
  # Clear stale permission entries from the previous build so macOS asks again cleanly.
  tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
  tccutil reset Microphone "$BUNDLE_ID" >/dev/null 2>&1 || true
fi

echo "==> Installing to $INSTALL_DIR"
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.5
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$APP" "$INSTALL_DIR/"
open "$INSTALL_DIR/$APP_NAME.app"
echo "==> Done. Look for the microphone icon in your menu bar."
