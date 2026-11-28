#!/bin/bash
# Builds a Release LocalFlow.app and packages it in dist/:
#   LocalFlow-x.y.z.dmg   drag-to-Applications installer (first install)
#   LocalFlow-x.y.z.zip   same payload, also the in-app update archive
#   appcast.xml           Sparkle update feed, EdDSA-signed with the key in your Keychain
#   SHA256SUMS.txt        checksums
#
# Release notes for the update window come from release-notes/<version>.md (optional).
# DOWNLOAD_URL_PREFIX overrides where the appcast points (used for local update testing).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(grep -E 'CFBundleShortVersionString' project.yml | sed -E 's/.*"([^"]+)".*/\1/')
APP=build/Build/Products/Release/LocalFlow.app
OUT=${OUT:-dist}
NAME="LocalFlow-${VERSION}"
REPO_URL="https://github.com/GaneshPatil22/LocalFlow"
DOWNLOAD_URL_PREFIX=${DOWNLOAD_URL_PREFIX:-"$REPO_URL/releases/download/v$VERSION"}
SPARKLE_BIN=build/SourcePackages/artifacts/sparkle/Sparkle/bin

xcodegen generate >/dev/null
xcodebuild -project LocalFlow.xcodeproj -scheme LocalFlow -configuration Release -derivedDataPath build -quiet clean build
codesign --verify --deep --strict "$APP"
test -f "$APP/Contents/Resources/LICENSE" || { echo "LICENSE missing from app bundle" >&2; exit 1; }
BUILD_NUMBER=$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")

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

# Sparkle appcast: signs the ZIP with the EdDSA private key stored in the login Keychain.
SIGNATURE_ATTRS=$("$SPARKLE_BIN/sign_update" --account LocalFlow "$OUT/$NAME.zip")
python3 -I scripts/make-appcast.py \
    --version "$VERSION" --build "$BUILD_NUMBER" \
    --url "$DOWNLOAD_URL_PREFIX/$NAME.zip" \
    --signature-attrs "$SIGNATURE_ATTRS" \
    --notes "release-notes/$VERSION.md" \
    --release-page "$REPO_URL/releases/tag/v$VERSION" \
    > "$OUT/appcast.xml"

(cd "$OUT" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > SHA256SUMS.txt)
echo "Built $OUT/$NAME.dmg, $OUT/$NAME.zip and $OUT/appcast.xml (build $BUILD_NUMBER)"
cat "$OUT/SHA256SUMS.txt"
