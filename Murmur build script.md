---
tags: [murmur, script]
source: ~/dev/murmur/build.sh
---

# Murmur build script (`build.sh`)

This script turns the Murmur source code into a Mac app and launches it. To run it, enter this in Terminal:

```bash
cd ~/dev/murmur && bash build.sh
```

## What each part does

1. **Checks for Swift.** If Apple's command line tools aren't installed, it stops and tells you how to install them.
2. **Compiles the code.** It runs `swift build` in release mode for Apple Silicon. The first build also downloads WhisperKit.
3. **Packages it as an app.** It creates `Murmur.app` and copies in the compiled program and the `Info.plist` settings file. That file hides the Dock icon and holds the text macOS shows when it asks for microphone access.
4. **Signs it.** If you have an Apple Development certificate, it signs with that, so macOS remembers the app's permissions after you rebuild. If not, it signs "ad-hoc" and resets the old permission entries, so macOS asks again cleanly.
5. **Installs and launches it.** It quits any Murmur that's already running, copies the new app to `~/Applications`, and opens it.

## The script

```bash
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

# Sign. A real certificate keeps macOS permissions across rebuilds.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
if [ -n "$IDENTITY" ]; then
  echo "==> Signing with: $IDENTITY"
  codesign --force --deep --sign "$IDENTITY" "$APP"
else
  echo "==> No signing certificate found; signing ad-hoc."
  codesign --force --deep --sign - "$APP"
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
```

## Quick glossary

- **`bash`**: the program that runs the script's commands one after another.
- **`set -euo pipefail`**: stop the moment any step fails, so you never end up with a half-built app.
- **`$HOME`**: your home folder (`~`, e.g. `/Users/<you>`).
- **`codesign`**: Apple's tool for signing apps, which lets macOS recognize the app and its permissions.
- **`tccutil`**: resets macOS privacy permissions for an app.
