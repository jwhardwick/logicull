#!/bin/bash
# Builds a universal Logicull.app, signs it with your Developer ID, has Apple notarize it, and writes
# build/Logicull-<version>.zip for a GitHub release. It doesn't publish anything.
#
# One-time setup:
#   1. Create a "Developer ID Application" certificate (Xcode → Settings → Accounts → Manage Certificates).
#   2. xcrun notarytool store-credentials logicull     (asks for an Apple ID, team ID and app-specific password)
#
# SIGN_IDENTITY picks a certificate if you have several. NOTARY_PROFILE defaults to "logicull".
set -euo pipefail
cd "$(dirname "$0")"

IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    FOUND=$(security find-identity -v -p codesigning \
        | sed -nE 's/^ *[0-9]+\) ([0-9A-F]{40}) "(Developer ID Application: .*)"$/\1 \2/p')
    if [ -z "$FOUND" ]; then
        echo "error: no Developer ID Application certificate with its private key in your keychain." >&2
        exit 1
    fi
    if [ "$(echo "$FOUND" | wc -l)" -gt 1 ]; then
        echo "error: several Developer ID certificates. Set SIGN_IDENTITY to one of:" >&2
        echo "$FOUND" >&2
        exit 1
    fi
    IDENTITY="${FOUND%% *}"
    echo "Signing with ${FOUND#* }"
fi
PROFILE="${NOTARY_PROFILE:-logicull}"
if [ "${SKIP_NOTARIZE:-}" != "1" ] && ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null; then
    echo "error: notarization credentials \"$PROFILE\" don't work (see above)." >&2
    exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
swift test
swift build -c release --arch arm64 --arch x86_64
BINARY="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Logicull"

OUT="build/release"
APP="$OUT/Logicull.app"
ZIP="build/Logicull-$VERSION.zip"
rm -rf "$OUT" "$ZIP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
lipo "$APP/Contents/MacOS/Logicull" -verify_arch arm64 x86_64

if [ "${SKIP_NOTARIZE:-}" = "1" ]; then
    echo "Skipped notarization; $APP is for testing only."
    exit 0
fi

ditto -c -k --keepParent "$APP" "$OUT/upload.zip"
# notarytool can exit 0 for a rejected upload, so check the status it reports.
RESULT=$(xcrun notarytool submit "$OUT/upload.zip" --keychain-profile "$PROFILE" --wait 2>&1 | tee /dev/stderr)
if ! echo "$RESULT" | grep -q "status: Accepted"; then
    echo "error: not notarized. Run: xcrun notarytool log <id above> --keychain-profile $PROFILE" >&2
    exit 1
fi
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
# Without these flags the zip gets hidden ._ files, and plain `unzip` then breaks the signature.
ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"
rm -rf "$OUT"   # only the zip is needed, and macOS could open a second copy of the app
shasum -a 256 "$ZIP"
