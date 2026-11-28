# LocalFlow

A personal, fully local, Wispr Flow–style dictation app for macOS (Apple Silicon). The user holds a hotkey, speaks and releases. WhisperKit transcribes on-device and the text is pasted at the cursor.

## Commands
- `make test`: unit tests for DictationCore (`swift test --package-path Packages/DictationCore`). Run after any Core change.
- `make build`: `xcodegen generate` plus a Debug build into `build/`.
- `make run`: build, kill the running instance and open `build/Build/Products/Debug/LocalFlow.app`.
- `make reset-permissions`: resets the TCC grants for `com.ganeshpatil.LocalFlow`. Use it when permissions show as granted but the hotkey or paste doesn't work.
- `make logs`: streams the app's unified logs.

## Project layout
- `project.yml` is the source of truth for the Xcode project. **Never edit `LocalFlow.xcodeproj`.** It is generated and gitignored. New files under `App/` are picked up on the next `xcodegen generate`.
- `Packages/DictationCore/` holds pure logic: the hotkey state machine and decoder, `DictationController` (the pipeline), the post-processor, clipboard save/restore, `SampleBuffer` and settings.
  - **No AppKit, AVFoundation, CoreGraphics or WhisperKit imports here.** Foundation, Observation, Synchronization and Accelerate are fine.
  - Anything that touches the system goes behind a protocol in `Protocols.swift` or `ClipboardInserter.swift`.
- `App/` contains the thin system adapters and UI:
  - `System/`: CGEventTap hotkey, AVAudioEngine recorder, pasteboard and ⌘V, TCC permissions.
  - `Transcription/`: the WhisperKit actor and model download/load.
  - `UI/`: the menu and the floating indicator.
  - `AppModel` is the composition root.

## Conventions
- Swift 6 language mode with complete strict concurrency. UI and system adapters are `@MainActor`. WhisperKit lives in its own `actor`.
- Audio tap callbacks run on a realtime thread. **Never create a tap closure inside a `@MainActor` context**, because Swift 6 inserts a runtime isolation check that crashes. Build it in a nonisolated type, the way `TapProcessor` does.
- Imported C globals such as `kAXTrustedCheckOptionPrompt` are rejected by Swift 6. Use the string value instead.
- Use `@preconcurrency import` only for modules that aren't concurrency-annotated (WhisperKit, AVFoundation).
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`). Inject fakes through the protocols and inject time through `now:`. Test new Core logic before wiring it into `App/`.
- User-facing error strings come from `LocalizedError.errorDescription` and should say what to do next.
- Privacy: there are no network calls except the one-time WhisperKit model download from Hugging Face, plus localhost Ollama in M4. Don't add analytics or telemetry.

## Gotchas
- **TCC is keyed to the code signature.** Signing comes from `Config/Signing.xcconfig`, which defaults to ad-hoc, plus the gitignored `Config/Signing.local.xcconfig` holding the personal Apple Development team. Never commit a team ID. With ad-hoc signing, every rebuild requires re-granting Accessibility.
- With Accessibility granted, macOS lets a listen-only keyboard CGEventTap run **without** Input Monitoring, so LocalFlow may never appear in the Input Monitoring list. That's expected. `isHotkeyActive` (whether the tap was created) is the ground truth, not `CGPreflightListenEventAccess()`. The app always attempts the tap, retries when TCC status changes, and the menu offers "Relaunch" as a fallback.
- Fn/Globe as the hotkey requires System Settings › Keyboard › "Press 🌐 key to" › Do Nothing.
- On first load, CoreML specializes the model for this Mac, which takes minutes. Later launches take seconds. Models are stored under `~/Library/Application Support/LocalFlow/Models`, and the resolved folder path is cached in UserDefaults (`modelFolder.<variant>`).
- ⌘V uses the ANSI `V` key code, so non-QWERTY layouts would need a layout-aware lookup.

## Roadmap
- M1 (done): hotkey → record → transcribe → paste.
- M2: onboarding and settings window, launch at login.
- M3: custom dictionary and history.
- M4: Ollama cleanup with fallback.
- M5: Hindi/Hinglish and polish.
- The full plan is in `~/.claude/plans/hidden-gliding-sunset.md`.
