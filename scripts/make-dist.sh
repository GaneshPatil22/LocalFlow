#!/bin/bash
# Builds a Release LocalFlow.app and packages it as a DMG (drag-to-Applications) and a ZIP in dist/.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(grep -E 'CFBundleShortVersionString' project.yml | sed -E 's/.*"([^"]+)".*/\1/')
APP=build/Build/Products/Release/LocalFlow.app
OUT=dist
NAME="LocalFlow-${VERSION}"

xcodegen generate >/dev/null
xcodebuild -project LocalFlow.xcodeproj -scheme LocalFlow -configuration Release -derivedDataPath build -quiet clean build
codesign --verify --deep --strict "$APP"

test -f "$APP/Contents/Resources/LICENSE" || { echo "LICENSE missing from app bundle" >&2; exit 1; }

rm -rf "$OUT" && mkdir -p "$OUT"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

# Common payload: the app plus the license next to it.
mkdir -p "$STAGE/$NAME"
ditto "$APP" "$STAGE/$NAME/LocalFlow.app"
cp LICENSE "$STAGE/$NAME/LICENSE.txt"

# ZIP: unzips to a LocalFlow-x.y.z folder. No AppleDouble (._) entries: CLI `unzip` would
# drop them into the bundle as files and break the signature (which lives in _CodeSignature/).
ditto -c -k --norsrc --noextattr --noacl --keepParent "$STAGE/$NAME" "$OUT/$NAME.zip"

# DMG: adds an /Applications shortcut for drag-and-drop install.
ln -s /Applications "$STAGE/$NAME/Applications"
hdiutil create -volname "LocalFlow ${VERSION}" -srcfolder "$STAGE/$NAME" -ov -format UDZO -fs HFS+ "$OUT/$NAME.dmg" >/dev/null

(cd "$OUT" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > SHA256SUMS.txt)
echo "Built $OUT/$NAME.dmg and $OUT/$NAME.zip"
cat "$OUT/SHA256SUMS.txt"
