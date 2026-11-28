#!/bin/bash
# Builds Logicull.app, installs it to ~/Applications and launches it.
#
# Signing: macOS ties Input Monitoring / Accessibility grants to the app's code signature.
# An ad-hoc signature changes on every build, so you'd have to re-grant Accessibility each time.
# Set SIGN_IDENTITY to a certificate name, or we use the first "Apple Development" identity found.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Logicull.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Logicull "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"

IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -nE 's/^ *[0-9]+\) ([0-9A-F]{40}) "Apple Development.*$/\1/p' | head -1)
fi
if [ -n "$IDENTITY" ]; then
    codesign --force --sign "$IDENTITY" "$APP"
else
    echo "warning: no signing identity found; signing ad-hoc." >&2
    echo "         macOS will forget the Accessibility permission after every rebuild." >&2
    codesign --force --sign - "$APP"
fi

mkdir -p "$HOME/Applications"
pkill -x Logicull 2>/dev/null && sleep 0.5 || true
rm -rf "$HOME/Applications/Logicull.app"
cp -R "$APP" "$HOME/Applications/"
echo "Installed to ~/Applications/Logicull.app"
if [ "${NO_LAUNCH:-}" != "1" ]; then open "$HOME/Applications/Logicull.app"; fi
