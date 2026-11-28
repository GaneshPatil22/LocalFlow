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

rm -rf "$OUT" && mkdir -p "$OUT"

# ZIP (ditto preserves the code signature and extended attributes correctly)
ditto -c -k --keepParent "$APP" "$OUT/$NAME.zip"

# DMG with an /Applications shortcut for drag-and-drop install
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "LocalFlow ${VERSION}" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$OUT/$NAME.dmg" >/dev/null
rm -rf "$STAGE"

(cd "$OUT" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > SHA256SUMS.txt)
echo "Built $OUT/$NAME.dmg and $OUT/$NAME.zip"
cat "$OUT/SHA256SUMS.txt"
