# LocalFlow architecture

This document explains how LocalFlow is put together and why. For usage, see the [README](../README.md).

## Module boundaries

```mermaid
flowchart TB
    subgraph App["App target (AppKit / SwiftUI / AVFoundation / CoreGraphics)"]
        AM[AppModel<br/>composition root]
        HK[HotkeyMonitor<br/>CGEventTap]
        AR[AudioRecorder<br/>AVAudioEngine]
        PI[SystemPasteboard +<br/>KeyboardPaster]
        WK[WhisperKitTranscriber<br/>actor]
        MM[ModelManager]
        UI[MenuView · SettingsView ·<br/>OnboardingView · Indicator]
    end
    subgraph Core["DictationCore package (pure Swift, unit-tested)"]
        DC[DictationController]
        SM[HotkeyStateMachine +<br/>HotkeyDecoder]
        TR[TranscriptRefiner]
        VO[CustomVocabulary]
        OC[OllamaCleaner]
        CI[ClipboardInserter]
        HI[TranscriptHistory +<br/>HistoryStore]
        ST[AppSettings +<br/>SettingsStore]
    end
    AM --> DC
    HK -- HotkeyEvent --> DC
    DC --> SM
    DC -- AudioRecording --> AR
    DC -- Transcribing --> WK
    DC --> TR
    TR --> VO
    TR -- TranscriptCleaning --> OC
    DC -- TextInserting --> CI
    CI -- PasteboardProtocol --> PI
    MM --> WK
    AM --> HI
    AM --> ST
    UI --> AM
```

**Rule:** `DictationCore` never imports AppKit, AVFoundation, CoreGraphics or WhisperKit. Everything that touches the OS sits behind a protocol, and `App/` provides thin adapters. That keeps nearly all the logic testable in milliseconds with `swift test`, without building the app or granting permissions.

## A dictation, step by step

```mermaid
sequenceDiagram
    participant Tap as HotkeyMonitor (main run loop)
    participant DC as DictationController (@MainActor)
    participant Rec as AudioRecorder
    participant Audio as Audio thread
    participant W as WhisperKitTranscriber (actor)
    participant R as TranscriptRefiner
    participant O as Ollama (localhost)
    participant Ins as ClipboardInserter

    Tap->>DC: triggerDown
    DC->>Rec: start()
    loop while held
        Audio->>Audio: convert → 16 kHz mono, append to SampleBuffer, update level meter
    end
    Tap->>DC: triggerUp (≥ 250 ms later)
    DC->>Rec: stop() → [Float]
    DC->>DC: RMS / length gate
    DC->>W: transcribe(samples)
    W-->>DC: raw text
    DC->>R: refine(raw)
    R->>O: /api/chat (optional, timeout)
    O-->>R: cleaned text or failure → fallback
    R-->>DC: RefinedTranscript
    DC->>DC: onTranscript → history
    DC->>Ins: insert(text)
    Ins->>Ins: snapshot clipboard → write → ⌘V → wait 250 ms → restore if unchanged
```

## Concurrency model (Swift 6, complete checking)

| Context | What runs there |
|---|---|
| **Main actor** | `AppModel`, `DictationController`, UI, `HotkeyMonitor` (the tap's run-loop source is on the main run loop), `AudioRecorder` control, `ClipboardInserter` |
| **Realtime audio thread** | `TapProcessor` only: resample, append to `SampleBuffer` (a `Mutex`), update `AudioLevelMeter` (a `Mutex`). No allocation-heavy work, no actor hops. |
| **`WhisperKitTranscriber` actor** | Owns the non-Sendable `WhisperKit` instance; serializes loads and inference |
| **Cooperative pool** | Ollama HTTP calls (`URLSession`), the timeout race in `withTimeout` |

A gotcha worth knowing: a closure *created* in a `@MainActor` context inherits main-actor isolation, and Swift 6 inserts a runtime check that crashes when the audio thread calls it. The tap block is therefore built inside the nonisolated `TapProcessor` type.

Cancellation: Esc while transcribing bumps a `generation` counter and cancels the task. A stale task can finish (WhisperKit may not stop instantly), but it checks its generation before touching state, so it never pastes and never clobbers a newer dictation.

## Key decisions and trade-offs

### WhisperKit over whisper.cpp
WhisperKit is Swift-native (SPM), async, and runs Core ML on the Neural Engine, so there is no C bridging or manual threading. whisper.cpp with Metal is comparably fast and has a wider model zoo, but the integration cost isn't worth it here. The cost of WhisperKit: the **first load of a model is slow** (Core ML specializes it for the chip, which takes minutes). Later loads take seconds, and the model stays resident after loading.

### Listen-only CGEventTap for a modifier-only hotkey
Carbon `RegisterEventHotKey` can't register a bare modifier like Right Option. An event tap watching `flagsChanged` can. Listen-only means LocalFlow never delays or swallows keystrokes. The trade-off is that it can't suppress the Fn key's system action, hence the "Press 🌐 key to: Do Nothing" tip. Right Option is detected via the device-dependent flag bit (`NX_DEVICERALTKEYMASK`), so Left Option keeps working normally. Any other key pressed while the trigger is held cancels dictation, so ⌥-shortcuts still work.

On current macOS, **Accessibility** also permits a listen-only keyboard tap, so the app often never appears under Input Monitoring. LocalFlow treats "the tap was created" as the ground truth, not `CGPreflightListenEventAccess()`.

### Paste via clipboard + ⌘V (not Accessibility text insertion)
Setting `AXValue` or `AXSelectedText` works in some apps and silently fails in Electron, browsers and terminals. Clipboard plus ⌘V works nearly everywhere. Its costs are mitigated as follows:
- **Clipboard clobbering:** a full multi-item, multi-type snapshot is restored after 250 ms, *only* if `changeCount` is still LocalFlow's (so text you copied in the meantime is never overwritten).
- **Clipboard managers:** the temporary item is marked `org.nspasteboard.TransientType` / `AutoGeneratedType`.
- **Failed paste:** the transcript stays on the clipboard and in history.

### Long dictations: split at pauses

Whisper decodes 30-second windows. WhisperKit's default cuts the audio blindly every 30 s, so a word straddling the boundary can be lost. LocalFlow sets `chunkingStrategy: .vad`: recordings over 30 s are split at quiet points (energy VAD), and the chunks are decoded in parallel (`concurrentWorkerCount: 4`), which is also faster. The audio of recent dictations is saved (`RecordingStore`, pruned to history), and `LocalFlow --transcribe-file <wav>` runs the exact dictation path on a file, so a bad transcript can be reproduced.

### App-aware text: context, styles, snippets
When the hotkey is released, `DictationController.contextProvider` captures the frontmost app. `StyleSettings` maps it to an `AppCategory` (a built-in table of bundle IDs plus user overrides) and a `WritingStyle`. The LLM gets a per-category formatting rule and examples (emails: greeting line and paragraphs; notes: bullet lists; chat: compact), and `StyleTransformer` then applies the style deterministically (Casual drops the final period; Very casual lowercases everything except vocabulary terms, acronyms and links). `SnippetExpander` runs last. `RepetitionFilter` collapses stutters before the LLM, with an allowlist for deliberate repeats ("had had").

### Voice editing, translation and screen context
- **Voice editing:** a second modifier key puts `DictationController` in `.edit` mode. The speech becomes an instruction (`refineInstruction`: filters and vocabulary only). `SelectionReading` gets the selection: AX `kAXSelectedTextAttribute`, or ⌘C with the clipboard restored, but never when AX reports an empty selection, because editors copy the whole line on ⌘C. `TextEditing` (`OllamaCleaner.edit`) applies it, and the result is pasted over the selection.
- **Translation:** one `edit` call ("translate to X and drop filler words") replaces the cleanup call, so translating doesn't double the latency.
- **Screen context:** `ScreenContext.terms` keeps only unusual-looking words near the cursor. A broad context prompt makes Whisper insert words that weren't said; short, specific terms don't (verified with `--hints`).

### Learning vocabulary from corrections
`CorrectionWatcher` snapshots the focused element's `AXValue` 0.5 s after pasting and again 20 s later. `CorrectionLearner` only considers edits confined to the pasted text, diffs it case-sensitively, and keeps 1–3-word replacements that look like spelling, casing or spacing fixes of a name or term (close edit distance plus a capital or digit). Results are suggestions the user accepts; dismissals are remembered.

### Secure input detection
`IsSecureEventInputEnabled()` is system-wide, and `loginwindow` often leaves it stuck on after unlock, which blocked pasting everywhere in early testing. LocalFlow instead asks Accessibility whether the **focused element** is an `AXSecureTextField`.

### Two-layer vocabulary
1. **Glossary prompt** (`promptTokens`) nudges Whisper toward your spellings. It is kept under about 300 characters, because long prompts can derail decoding, and it can be toggled off.
2. **Deterministic replacement** handles what Whisper still gets wrong. Each term is split into parts (spaces, hyphens, camelCase and acronym boundaries), and a case-insensitive, word-boundary regex lets any separator match. `CoreLearnly` therefore matches "core learnly", "Core-Learnly" and "corelearnly". Aliases cover mis-hearings that aren't spacing variants. It runs again after the LLM, because small models sometimes "correct" CamelCase.

### LLM cleanup that can't hurt you
Small local models are fast (`qwen2.5:3b` takes about 150–300 ms warm) but eager to *answer*. Defences:
- The prompt frames the model as a transcript cleaner, wraps input in `<transcript>` tags, and includes few-shot examples (including a question and a Hinglish line) that show the expected behaviour.
- `temperature: 0`, `num_predict` bounded by the input length, and `keep_alive` from settings (5 min by default). `OllamaModelLoader` handles the model's memory:
  - It preloads the model when the hotkey goes down (a cold 7B load takes about 5 s, which overlaps with speech).
  - `OllamaCleaner.chat` waits for that load (up to 30 s) before its own timeout starts.
  - LocalFlow unloads the model with `keep_alive: 0` on sleep and quit.
  - There's no warm-up at launch, so nothing is loaded until you first dictate.
- A **hard timeout** via a task-group race.
- A **plausibility guard**: output whose length is under 0.4× or over 1.6× the input is rejected (catches "Paris" for "what is the capital of France").
- Sanitizing strips `<think>` blocks, echoed tags, quotes and "Here is the cleaned text:" preambles.
- Any failure falls back to the raw (vocabulary-fixed) transcript.

### Measuring what happened
Every dictation produces a `TranscriptRecord` after the paste attempt. It holds:
- three text versions: raw Whisper, pre-cleanup (after filters and vocabulary) and final
- `DictationTiming`, measured from key release with the controller's injected clock: Whisper, filters, LLM cleanup, paste, total
- context added by the app: target app bundle ID, model, language, cleanup model

`ClipboardInserter.insert` returns as soon as ⌘V is posted and restores the clipboard in a background task, so the 250 ms restore wait isn't counted as lag or blocking the next dictation. Back-to-back dictations reuse the pending snapshot so the user's real clipboard is what gets restored. Records go to the 20-item history and to an append-only JSONL log (capped at 5,000 entries) that feeds `LatencyStats` and the JSON export.

### Hallucination filtering
Whisper invents text on silence ("Thanks for watching!", "[BLANK_AUDIO]", "you"). Layers of defence:
1. An RMS energy gate means silent clips are never sent.
2. Clips shorter than 0.25 s and holds shorter than 0.25 s are discarded.
3. A small blocklist of exact-match phrases. "Thank you." is intentionally *not* blocked.

### Hinglish
Whisper with `language: "hi"` writes Devanagari. Hinglish mode transliterates with ICU (`StringTransform.toLatin`, then `.stripDiacritics`). That is deterministic and offline, but academic-style, and the optional LLM pass smooths it.

### Windows in a menu-bar-only app
SwiftUI `Window` and `Settings` scenes are unreliable to open and focus from an `LSUIElement` app, so `WindowManager` owns plain `NSWindow`s. They are **fixed-size**: letting `NSHostingController` size the window from content with wrapping text caused an AppKit "Update Constraints in Window pass" crash loop.

### Updates via Sparkle and GitHub Releases
Sparkle is the standard updater for Mac apps outside the App Store. The feed URL points at GitHub's `releases/latest/download/appcast.xml` redirect, so the newest release *is* the feed, with no server or Pages site to maintain. Each update ZIP is EdDSA-signed (private key in the maintainer's Keychain), and Sparkle verifies the signature **before extracting** (`SUVerifyUpdateBeforeExtraction`). It also requires the new app to be code-signed by the same team. Sparkle clears the quarantine flag on verified updates, so only the first install needs Gatekeeper's "Open Anyway". Because LocalFlow is a menu-bar app, scheduled updates use gentle reminders (a notification plus an "Update Available" menu item) instead of a window popping up mid-work. See [RELEASING.md](RELEASING.md).

### Signing and permissions
TCC grants are keyed to the code signature. `Config/Signing.xcconfig` defaults to ad-hoc signing so anyone can build. A gitignored `Signing.local.xcconfig` supplies a personal Apple Development team, which keeps grants stable across rebuilds. No provisioning profile is needed, because the app uses only `com.apple.security.device.audio-input` and is not sandboxed. Event taps and synthetic key events are incompatible with the App Sandbox.

## Testing strategy

- **`make test`** runs the `DictationCore` unit tests (Swift Testing) with fakes for every protocol:
  - the state machine and key decoding
  - the full controller flow (happy path, silence, errors, cancellation, readiness)
  - clipboard save and restore
  - vocabulary rewriting and camelCase splitting
  - the Ollama client (request shape, timeout, bad status, answer rejection, sanitizing)
  - the refiner's fallbacks, transliteration, history persistence, settings decoding and the level meter
- **`make test-live`** adds an opt-in integration test against a real local Ollama.
- The app layer is intentionally thin. Verify it manually with the Setup Guide's *Try it* box, Settings › Vocabulary › *Try it*, and Settings › AI Cleanup › *Run Cleanup*.

## File map

| File | Responsibility |
|---|---|
| `App/AppModel.swift` | Composition root; applies settings to services; history; windows; menu presentation |
| `App/System/HotkeyMonitor.swift` | Listen-only CGEventTap → `HotkeyDecoder` → `HotkeyEvent` |
| `App/System/AudioRecorder.swift` | AVAudioEngine capture, device selection, 16 kHz conversion, level metering |
| `App/System/AudioDevices.swift` | Core Audio input device listing; set the engine's input device |
| `App/System/PasteInserter.swift` | NSPasteboard adapter; ⌘V via CGEvent; secure-field check |
| `App/System/Permissions.swift` | Mic, Accessibility and Input Monitoring status, requests, polling |
| `App/System/LaunchAtLogin.swift` | `SMAppService.mainApp` wrapper |
| `App/System/Uninstaller.swift`, `App/UI/UninstallView.swift` | Executes an `UninstallPlan`: deletes files, optional Ollama model, login item, TCC reset, app to Trash |
| `DictationCore/UninstallPlan.swift` | Pure, tested list of what an uninstall removes for the chosen options (never outside LocalFlow's folders) |
| `App/System/UpdateController.swift` | Sparkle updater, gentle reminders (notification + menu item), feed override for testing |
| `scripts/make-dist.sh`, `make-appcast.py`, `release.sh` | Packaging, signed appcast generation, one-command GitHub release |
| `App/Transcription/WhisperKitTranscriber.swift` | WhisperKit actor: load, warm-up, decode options, glossary prompt tokens |
| `App/Transcription/ModelManager.swift` | Model catalog, download with progress, load queue, delete |
| `App/UI/*` | Menu, Settings tabs, Setup Guide, floating indicator, window hosting |
| `DictationCore/DictationController.swift` | Pipeline orchestration, phases, cancellation, history callback |
| `DictationCore/HotkeyStateMachine.swift` | Hold-to-talk state machine; raw key/flag decoding |
| `DictationCore/TranscriptRefiner.swift` | Post-process → transliterate → vocabulary → cleanup → vocabulary |
| `DictationCore/TranscriptPostProcessor.swift` | Token/annotation stripping, hallucination filter |
| `DictationCore/Vocabulary.swift` | Glossary prompt; deterministic term rewriting |
| `DictationCore/OllamaCleaner.swift` | Ollama chat client, prompt, timeout, guard, sanitizing |
| `DictationCore/ClipboardInserter.swift` | Snapshot → write → paste → conditional restore |
| `DictationCore/TranscriptHistory.swift` | `TranscriptRecord` (text versions, timing, context), last-20 history and JSON store |
| `DictationCore/DictationLog.swift` | JSONL dictation log (capped), export, `LatencyStats` (median/p90) |
| `DictationCore/TextDiff.swift` | Word-level LCS diff for the Compare view |
| `DictationCore/SampleBuffer.swift` | Thread-safe sample accumulator, RMS, level meter |
| `DictationCore/Settings.swift` | Settings model with tolerant decoding; `UserDefaults` store |
