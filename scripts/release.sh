#!/bin/bash
# One-command release: build, sign, tag, and publish to GitHub Releases.
# Installed copies of LocalFlow find the update within a day (or via "Check for Updates…").
#
# Before running:
#   1. Bump CFBundleShortVersionString AND CFBundleVersion in project.yml
#      (Sparkle compares CFBundleVersion, so it must increase every release).
#   2. Write release-notes/<version>.md (shown in the update window and on GitHub).
#   3. Commit everything.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(grep -E 'CFBundleShortVersionString' project.yml | sed -E 's/.*"([^"]+)".*/\1/')
TAG="v$VERSION"
NOTES="release-notes/$VERSION.md"

[[ -z "$(git status --porcelain)" ]] || { echo "Working tree is not clean. Commit first." >&2; exit 1; }
[[ -f "$NOTES" ]] || { echo "Missing $NOTES" >&2; exit 1; }
if git rev-parse "$TAG" >/dev/null 2>&1; then echo "Tag $TAG already exists. Bump the version." >&2; exit 1; fi

make test
./scripts/make-dist.sh

git tag -a "$TAG" -m "LocalFlow $VERSION"
git push origin HEAD --tags

gh release create "$TAG" \
    "dist/LocalFlow-$VERSION.dmg" "dist/LocalFlow-$VERSION.zip" dist/appcast.xml dist/SHA256SUMS.txt \
    --title "LocalFlow $VERSION" --notes-file "$NOTES" --latest

echo "Published $TAG. Users on 1.1.0+ will be offered the update automatically."
