#!/usr/bin/env bash
# Packages dist/AudioToText.app (built by build-app.sh) into a drag-to-install
# DMG and a zip, named with the version: dist/AudioToText-<version>.{dmg,zip}.
set -euo pipefail

cd "$(dirname "$0")/.."
APP=dist/AudioToText.app
[[ -d "$APP" ]] || { echo "Run scripts/build-app.sh first" >&2; exit 1; }

VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
NAME="AudioToText-$VERSION"

rm -f "dist/$NAME.zip" "dist/$NAME.dmg"
ditto -c -k --sequesterRsrc --keepParent "$APP" "dist/$NAME.zip"

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$APP" "$staging/AudioToText.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "AudioToText $VERSION" -srcfolder "$staging" -fs HFS+ -format UDZO -ov "dist/$NAME.dmg" >/dev/null

if [[ -n "${SIGN_IDENTITY:-}" && "${SIGN_IDENTITY}" != "-" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" --timestamp "dist/$NAME.dmg"
fi

ls -lh "dist/$NAME.zip" "dist/$NAME.dmg"
