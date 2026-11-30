#!/bin/bash
# Builds Logicull.app, installs it and launches it. It replaces the copy in /Applications if there is one,
# and otherwise goes in ~/Applications.
#
# Signing: macOS ties Input Monitoring / Accessibility grants to the app's code signature.
# An ad-hoc signature changes on every build, so you'd have to re-grant Accessibility each time.
# Set SIGN_IDENTITY to a certificate name, or we use the first "Developer ID Application" identity found
# (so your builds share permissions with your releases), or else the first "Apple Development" one.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Logicull.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Logicull "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

IDENTITY="${SIGN_IDENTITY:-}"
for KIND in "Developer ID Application" "Apple Development"; do
    if [ -z "$IDENTITY" ]; then
        IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
            | sed -nE "s/^ *[0-9]+\) ([0-9A-F]{40}) \"$KIND.*$/\1/p" | head -1)
    fi
done
if [ -n "$IDENTITY" ]; then
    codesign --force --sign "$IDENTITY" "$APP"
else
    echo "warning: no signing identity found; signing ad-hoc." >&2
    echo "         macOS will forget the Accessibility permission after every rebuild." >&2
    codesign --force --sign - "$APP"
fi

DEST="$HOME/Applications"
if [ -d "/Applications/Logicull.app" ]; then DEST="/Applications"; fi
mkdir -p "$DEST"
pkill -x Logicull 2>/dev/null && sleep 0.5 || true
rm -rf "$DEST/Logicull.app"
mv "$APP" "$DEST/"   # not a copy: macOS could open a second one, with its own permissions
echo "Installed to $DEST/Logicull.app"
if [ "${NO_LAUNCH:-}" != "1" ]; then open "$DEST/Logicull.app"; fi
