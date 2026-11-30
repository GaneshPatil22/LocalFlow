# LocalFlow

A fully local, Wispr Flow–style dictation app for macOS (Apple Silicon). The user holds a hotkey, speaks and releases. WhisperKit transcribes on-device, an optional local Ollama pass cleans the text up, and the result is pasted at the cursor. User docs are in `README.md`, and design rationale is in `docs/ARCHITECTURE.md`.

## Commands
- `make test`: unit tests for DictationCore (`swift test --package-path Packages/DictationCore`). Run after any Core change.
- `make test-live`: also runs the live Ollama integration test (needs `ollama serve` and `qwen2.5:3b`).
- `make build`: `xcodegen generate` plus a Debug build into `build/`.
- `make run`: Debug build, kill the running instance, launch.
- `make install`: Release build into `/Applications/LocalFlow.app`, then launch. This is the build the user runs day to day.
- `make reset-permissions`: resets LocalFlow's TCC grants. Use it when permissions show as granted but the hotkey or paste doesn't work.
- `make logs`: streams the app's unified logs.
- `make release`: publishes a GitHub release that installed apps receive as an update. Follow `docs/RELEASING.md`: bump **both** `CFBundleShortVersionString` and `CFBundleVersion` (an integer that must increase), and write `release-notes/<version>.md`.
- `/Applications/LocalFlow.app/Contents/MacOS/LocalFlow --transcribe-file <audio>`: runs the exact dictation transcription path (model, options, refiner) on a file, prints raw and final text, and quits. To debug a bad transcript, use its saved recording in `~/Library/Application Support/LocalFlow/Recordings/<record id>.wav`.
- `open /Applications/LocalFlow.app --args --show-settings` opens the Settings window on launch, which is handy for checking UI changes. `--show-how-to` opens the How to Use window (`App/UI/HowToView.swift`); update its use cases and examples when a feature changes.

## Project layout
- `project.yml` is the source of truth for the Xcode project. **Never edit `LocalFlow.xcodeproj`.** It is generated and gitignored. New files under `App/` are picked up on the next `xcodegen generate`.
- `Packages/DictationCore/` holds the pure logic:
  - `DictationController` (the pipeline), plus the hotkey state machine and decoder
  - `TranscriptRefiner` (post-process → transliterate → vocabulary → LLM → vocabulary)
  - `CustomVocabulary`, `OllamaCleaner`, `ClipboardInserter`, `TranscriptHistory`, `SampleBuffer`/`AudioLevelMeter`, `AppSettings`
  - **No AppKit, AVFoundation, CoreGraphics or WhisperKit imports.** Foundation, Observation, Synchronization and Accelerate are fine.
  - OS access goes behind protocols: `AudioRecording`, `Transcribing`, `TextInserting`, `PasteboardProtocol`, `TranscriptCleaning`, `HTTPDataLoading`.
- `App/` contains the thin adapters and UI. `AppModel` is the composition root: every settings change goes through `update(_:)` and then `apply(previous:)`.
  - `System/`: hotkey tap, recorder, devices, paste, permissions, login item.
  - `Transcription/`: the WhisperKit actor, and `ModelManager` (catalog, download, load queue).
  - `UI/`: menu, Settings tabs, Setup Guide, floating indicator, `WindowManager`.

## Conventions
- Swift 6 language mode with complete strict concurrency. UI and system adapters are `@MainActor`. WhisperKit lives in its own `actor`.
- Audio tap callbacks run on a realtime thread. **Never create a tap closure inside a `@MainActor` context**, because Swift 6 inserts a runtime isolation check that crashes. Build it in a nonisolated type, the way `TapProcessor` does.
- Windows are hosted by `WindowManager` at a **fixed size** (`NSHostingView.sizingOptions = []`). Don't let the hosting view size the window: wrapping text caused an AppKit constraint-loop crash.
- Imported C globals such as `kAXTrustedCheckOptionPrompt` are rejected by Swift 6. Use the string value instead.
- Use `@preconcurrency import` only for modules that aren't concurrency-annotated (WhisperKit, AVFoundation).
- Settings structs decode tolerantly (`KeyedDecodingContainer.value(_:default:)`). Adding a field must never wipe the user's settings.
- Tests use Swift Testing (`@Test`, `#expect`). Inject fakes through the protocols and time through `now:`. Test new Core logic before wiring it into `App/`.
- User-facing error strings come from `LocalizedError.errorDescription` and should say what to do next.
- Privacy: the only network access is the one-time WhisperKit model download (Hugging Face), the user's localhost Ollama, and, only when the user clicks Set Up Automatically, the Ollama app download (`OllamaSetup.downloadURL`) plus `/api/pull`. Don't add analytics, telemetry or update checks.
- Ollama memory: never warm the model at launch. `OllamaModelLoader.preload()` runs on the `.recording` phase. Cleanup and edit requests wait for it via `modelLoader`, outside the timeout. `keep_alive` comes from `CleanupSettings.keepLoadedMinutes` (default 5). The app unloads on sleep and `applicationWillTerminate`. Every `OllamaCleaner` used for dictation must come from `AppModel.makeOllama()`, so that it shares the loader.
- One-click Ollama setup: `OllamaInstaller` (App) handles download → `ditto` unzip → /Applications (falls back to ~/Applications) → launch → wait for `/api/version` → `/api/pull` with up to 5 resumable retries (the registry sometimes 503s). Pull parsing and model choice by memory are in Core (`OllamaSetup.swift`). `LocalFlow --setup-ollama <model>` runs it headlessly. Every step is skipped when already done.
- Changes to the Ollama prompt (`OllamaCleaner.systemPrompt`, `formattingHint`, `examples`, `categoryExamples`) must be re-checked with `make test-live` (defaults to `qwen2.5:7b`; `LOCALFLOW_OLLAMA_MODEL=qwen2.5:3b make test-live` for others) and a few real samples, including a question and a Hinglish line. The model must clean questions, never answer them. 3B can't do self-corrections or formatting; don't tune for it.
- The refiner order matters: filters → transliterate → vocabulary → repeats → LLM (with the app's `DictationContext`) → vocabulary → style → snippets. Styles come after the LLM so they work without it; snippets come last so styles never lowercase an expansion.
- Voice editing has its own prompt (`OllamaCleaner.editSystemPrompt` and `editExamples` in `VoiceEditing.swift`). Unlike cleanup, it must *follow* the instruction. Translation of dictations reuses it (`TranslationLanguage.dictationInstruction`). Keep instructions short and phrased like the examples: long instructions made 7B ignore "translate". Re-check with `make test-live`.
- Two hotkeys: `HotkeyMonitor` runs a second `HotkeyDecoder` for `effectiveEditHotkey` and tags events with `DictationMode`; `DictationController` ignores the other key while recording or busy. Esc is reported once (dictate mode) and cancels either.
- Screen context (`ScreenContextReader`) is captured off the main thread when recording starts, with a 0.25 s AX timeout, so a slow app never delays the key press. Hints go into Whisper's prompt first (300-character cap). `--transcribe-file <wav> --hints "A,B"` reproduces it.
- Voice processing (`noiseSuppression`) takes ~1.2 s to enable, so `AudioRecorder` enables it when the engine is built, never on key press. It reports 9 identical channels; the converter takes channel 0.

## Gotchas
- **TCC is keyed to the code signature.** Signing comes from `Config/Signing.xcconfig`, which defaults to ad-hoc, plus the gitignored `Config/Signing.local.xcconfig` holding the personal Apple Development team. **Never commit a team ID.** Changing the signing identity invalidates the grants; recover with `make reset-permissions` and re-grant.
- With Accessibility granted, macOS lets a listen-only keyboard CGEventTap run without Input Monitoring, so LocalFlow may never appear in that list. `isHotkeyActive` (whether the tap was created) is the ground truth.
- `IsSecureEventInputEnabled()` is system-wide and often stuck on via `loginwindow`. Paste refuses only when the focused AX element is `AXSecureTextField`.
- Fn/Globe as the hotkey requires System Settings › Keyboard › "Press 🌐 key to" › Do Nothing.
- On first load, CoreML specializes the model for the chip, which takes minutes. Models and the tokenizer live under `~/Library/Application Support/LocalFlow/Models`. The resolved folder per variant is cached in UserDefaults (`modelFolder.<variant>`).
- ⌘V uses the ANSI `V` key code, so non-QWERTY layouts would need a layout-aware lookup.

- **Updates (Sparkle).** The feed is `releases/latest/download/appcast.xml`. Updates must be EdDSA-signed with the private key in the maintainer's Keychain (account `LocalFlow`, never committed) **and** code-signed by the same team, or Sparkle rejects them. Never change `SUPublicEDKey` or the signing team casually: doing so cuts existing installs off from updates.
- `UpdateController` uses Sparkle's gentle reminders (notification plus a menu item) because LocalFlow is a menu-bar app. `LocalFlowUpdateFeedURL` in UserDefaults overrides the feed for local testing only.

## Git
- This repo uses the personal GitHub identity (local `user.name`/`user.email`), with the remote `git@github.com-personal:GaneshPatil22/LocalFlow.git`, which uses an SSH host alias. Don't change these.
