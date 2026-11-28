# Releasing LocalFlow

Releases are published to GitHub Releases. Installed copies (1.1.0+) find new versions through Sparkle: the feed URL baked into the app is `https://github.com/GaneshPatil22/LocalFlow/releases/latest/download/appcast.xml`, which always resolves to the newest release's `appcast.xml`.

## One-time setup (already done on the maintainer's Mac)

- `brew install xcodegen`, and log in to `gh` as the repo owner.
- A personal Apple Development team in `Config/Signing.local.xcconfig` (gitignored). **Always release with the same certificate team**: Sparkle refuses updates signed by a different team, and macOS keeps users' permissions only if the signature stays the same.
- **Sparkle update-signing key** in the login Keychain (account `LocalFlow`), created with:
  ```bash
  build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account LocalFlow
  ```
  The public half is `SUPublicEDKey` in `project.yml`.

### ⚠️ Back up the private key

If the private key is lost, you can't publish updates that existing installs will accept. Users would have to reinstall manually.

```bash
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account LocalFlow -x ~/Desktop/localflow-sparkle-key.txt
# Store the file's contents in a password manager, then delete the file.
# Restore on a new Mac with: generate_keys --account LocalFlow -f <file>
```

Never commit the private key.

## Every release

1. Bump **both** versions in `project.yml`:
   - `CFBundleShortVersionString`: the user-facing version (`1.2.0`)
   - `CFBundleVersion`: an integer that **must increase** every release (Sparkle compares this)
2. Write `release-notes/<version>.md`. It's shown in the in-app update window and on GitHub. It supports `##` headings, `-` bullets, paragraphs, `**bold**` and `` `code` ``.
3. Commit, then run:
   ```bash
   make release
   ```
   This runs the tests, builds and signs the Release app, creates the DMG, ZIP, `appcast.xml` and checksums, tags `v<version>`, pushes, and publishes the GitHub release marked **Latest**.

Installed copies check about once a day, or immediately via **Check for Updates…**.

## What's in a release

| Asset | Purpose |
|---|---|
| `LocalFlow-x.y.z.dmg` | First-time install (drag to Applications) |
| `LocalFlow-x.y.z.zip` | Same payload, and the archive Sparkle downloads for updates |
| `appcast.xml` | Update feed: version, notes, download URL, EdDSA signature |
| `SHA256SUMS.txt` | Checksums for manual verification |

## Testing an update locally

```bash
# 1. Build a fake newer version whose appcast points at localhost
sed -i '' 's/CFBundleShortVersionString: "X"/…/' project.yml   # e.g. 9.9.9 / 999
OUT=/tmp/updtest DOWNLOAD_URL_PREFIX=http://127.0.0.1:8765 ./scripts/make-dist.sh
git checkout project.yml && make install     # install the real (older) version

# 2. Serve it and point the installed app at it
(cd /tmp/updtest && python3 -m http.server 8765 --bind 127.0.0.1) &
defaults write com.ganeshpatil.LocalFlow LocalFlowUpdateFeedURL http://127.0.0.1:8765/appcast.xml
open /Applications/LocalFlow.app     # then use "Check for Updates…"

# 3. Clean up
defaults delete com.ganeshpatil.LocalFlow LocalFlowUpdateFeedURL
```

The 1.1.0 updater was verified this way, including the case where a tampered archive with the original signature is rejected.
