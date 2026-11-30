# LocalFlow

**Hold a key, speak, release: your words appear wherever the cursor is.**
LocalFlow is a free, fully local dictation app for macOS, in the spirit of Wispr Flow. Speech recognition runs on your Mac with [WhisperKit](https://github.com/argmaxinc/WhisperKit) (OpenAI Whisper on Apple's Neural Engine). An optional cleanup pass runs through a local [Ollama](https://ollama.com) model. There is no account, no subscription and no cloud.

> Native Swift 6 / SwiftUI menu-bar app · Apple Silicon · macOS 15+

---

## What you get

| | |
|---|---|
| 🎙️ **Hold-to-talk anywhere** | Hold **Right Option** (or **Fn/🌐**), speak, release. The text is pasted into whatever app has focus: Slack, Notes, Xcode, a browser, the terminal… |
| 🔒 **100% on-device** | Audio never leaves your Mac. The only network access is the one-time model download (plus your local Ollama, if you enable it). |
| ⚡ **Fast** | The model stays loaded in memory, and a short sentence is typically ready in well under a second on M-series chips. |
| 📋 **Clipboard-safe** | Your clipboard is saved before pasting and restored right after. Clipboard managers ignore the temporary entry. |
| 📖 **Custom vocabulary** | Teach it your words (SwiftUI, Xcode, CoreLearnly, Swift Pune, Kubernetes…). It fixes spacing and casing automatically: "core learnly" → **CoreLearnly**. |
| ✨ **AI cleanup (optional)** | A local LLM removes "um/uh/you know", applies your spoken corrections ("Friday, no wait, Monday" → "Monday"), fixes punctuation, and formats for the app: emails get a greeting line and paragraphs, notes get bullet lists. If Ollama isn't running, the uncleaned text is pasted instead. |
| ✏️ **Edit by voice** | Select text in any app, hold **Right ⌘** and say what to change: "make it shorter", "change Friday to Monday", "more formal", "bullet points", "translate to Hindi". The selection is replaced. |
| 🌐 **Translate as you speak** | Speak Hindi, Hinglish or any language and paste English, or the other way round. Pick a language in the menu. |
| 👀 **Reads the screen for names** | Names and terms near your cursor (Shayaan, Kubectl, Zeplin…) are hinted to Whisper, so they're spelled the way they already appear. |
| 🎨 **Styles per app** | Formal, Casual (no final period) or Very casual (all lowercase), chosen per kind of app: email, work chat, personal messages, notes, code. Apps are recognized automatically, and you can reassign any of them. |
| ⚡ **Snippets** | Say a shortcut ("my linkedin") and LocalFlow pastes the saved text, inside a sentence or on its own. |
| 🧠 **Learns your words** | Fix a name after it's pasted and LocalFlow suggests adding it to your vocabulary. You can also add words straight from History. Stutters like "the the" are removed without any AI. |
| 🔇 **Noise reduction** | Optional Apple voice processing (the same as FaceTime) for noisy rooms and quiet speakers. |
| 🌏 **English, Hindi, Hinglish** | English by default. Hindi in Devanagari, or Hinglish in Roman script (experimental). |
| 🕘 **History and dictation log** | Original (Whisper) vs final text with removed and added words highlighted, playback of what you actually said, and how long each dictation took. Latency stats and a JSON export for tuning. Stored only on your Mac. |
| 🔄 **In-app updates** | New versions are announced with a notification, and one click installs them. Updates are verified with LocalFlow's signing key. |
| 🧭 **Guided setup** | A first-run guide checks Microphone, Accessibility and hotkey access, and tells you exactly what to fix. |
| 📊 **Usage stats** | Words today, this week and all time, your speaking speed, and the time saved compared with typing. |
| 🚀 **Launch at login**, sound cues, live mic level meter, Esc to cancel, microphone picker, multiple model sizes | |

---

## Requirements

- A Mac with **Apple Silicon** (M1 or later) running **macOS 15 Sequoia or later**
- *To build from source only:* **Xcode 16+** (built with Xcode 27) and **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`). Not needed if you download the app.
- About **1 GB of disk** for the default speech model
- *Optional:* **[Ollama](https://ollama.com)** for AI cleanup (`brew install ollama`), plus about 2 GB for the `qwen2.5:3b` model

---

## Install

### Option A: download the app (no Xcode needed)

1. Download **LocalFlow-x.y.z.dmg** from the [latest release](https://github.com/GaneshPatil22/LocalFlow/releases/latest).
2. Open the DMG and drag **LocalFlow** into **Applications**.
3. **First launch only:** LocalFlow is signed but not notarized by Apple (that requires a paid Apple Developer account), so macOS blocks it the first time. Either:
   - double-click LocalFlow, click **Done** on the warning, then go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**; or
   - run this once in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/LocalFlow.app
     ```
4. Continue with **First-run setup** below.

> Requires Apple Silicon (M1 or later) and macOS 15+. You can check the download against `SHA256SUMS.txt` in the release: `shasum -a 256 LocalFlow-*.dmg`.

### Option B: build from source

```bash
git clone https://github.com/GaneshPatil22/LocalFlow.git
cd LocalFlow
```

**Code signing (recommended).** macOS ties Accessibility permission to the app's code signature. With ad-hoc signing (the default), you'd have to re-grant permissions after **every** rebuild. Use your free or paid Apple Development certificate instead:

```bash
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
security find-identity -v -p codesigning     # find your team ID (the 10-character code)
# then edit Config/Signing.local.xcconfig and set DEVELOPMENT_TEAM = <your team ID>
```

`Signing.local.xcconfig` is gitignored, so your team ID never gets committed. No provisioning profile is needed.

**Build and install:**

```bash
make install     # Release build → /Applications/LocalFlow.app, then launches it
```

A waveform icon appears in the menu bar, and the **Setup Guide** opens.

### First-run setup (about 2 minutes)

The Setup Guide walks you through each step, with a ✅ when it's done:

1. **Microphone:** click *Allow*.
2. **Accessibility:** click *Open Settings* and switch **LocalFlow** on. This lets it paste with ⌘V, and on current macOS it also covers the global hotkey.
3. **Hotkey listening:** turns ✅ automatically. If it says it needs a relaunch, click *Relaunch*.
4. **Speech model:** downloads once (~626 MB). The **first load compiles the model for your chip and can take a few minutes.** After that, launches take seconds and work offline.
5. **Try it:** click in the box, hold **Right Option**, say something, release.

Then turn on **Settings › General › Launch LocalFlow at login** so it's always there. To do it from the terminal instead, run `open /Applications/LocalFlow.app --args --enable-launch-at-login`.

---

## Using it

| Action | How |
|---|---|
| Dictate | **Hold** the hotkey → speak → **release**. The text is pasted at the cursor. |
| Cancel while recording | Press **Esc**, or any other key while holding the hotkey |
| Cancel while transcribing | Press **Esc** |
| Use ⌥ shortcuts normally | Right Option + another key cancels dictation and behaves as a normal shortcut |
| Edit selected text by voice | Select text, **hold Right ⌘**, say the change ("make it shorter"), release |
| Translate while dictating | Menu bar › **Translate To** |
| Re-paste a recent transcript | Menu bar › **Paste Recent Transcript** |
| Switch language / AI cleanup quickly | Menu bar › **Language** / **AI Cleanup** |
| Learn the use cases | Menu bar › **How to Use LocalFlow…**: primary, secondary and good-to-have use cases, each with steps and before/after examples |
| Settings | Menu bar › **Settings…** (⌘,) |
| Update | Menu bar › **Check for Updates…** (also checked automatically once a day if you allow it) |
| Uninstall | **Settings › General › Uninstall LocalFlow…** (see below) |

**The floating pill** at the bottom of the screen shows **Listening** with a live level meter while you hold the key, then **Transcribing**. If something goes wrong (for example a missing permission), the reason is shown there.

**Password fields:** LocalFlow refuses to paste into secure text fields. The transcript stays on your clipboard instead.

---

## Settings

**General.** Hotkey (Right Option, Fn/🌐, Right ⌘ or Right ⌃), language, microphone, noise reduction, voice editing (on/off and its key), translation, screen context, sound cues, trailing space, launch at login, permission status, automatic update checks and the current version.

**Model.** Choose and download Whisper models:

| Model | Size | Languages | Notes |
|---|---|---|---|
| **Large v3 Turbo** *(default)* | 626 MB | Multilingual | Best accuracy; needed for Hindi/Hinglish |
| Distil Large v3 | 594 MB | English | Faster, close to Large accuracy |
| Small | ≈480 MB | Multilingual | Faster, less accurate |
| Small (English) | ≈480 MB | English | Faster, less accurate |
| Base (English) | ≈150 MB | English | Fastest, least accurate |

**Vocabulary.** Add your terms. Spacing and casing variants are fixed automatically (`swift ui`, `Swift-UI`, `swiftui` → `SwiftUI`). Add **aliases** for other mis-hearings (for example `core learning app` → `CoreLearnly`). Terms can also be hinted to Whisper as a glossary prompt. The *Try it* box shows the result live.

**Voice editing.** Select text anywhere, hold the edit key (Right ⌘ by default), say what to change, and release. LocalFlow reads the selection through Accessibility (or with a quick ⌘C for apps that don't expose it, restoring your clipboard after), asks your Ollama model to apply the instruction, and pastes the result over the selection. It handles shortening, tone ("more formal", "friendlier"), changing a detail ("the room is 14, not 12"), reformatting ("bullet list") and translating. It uses the model from AI Cleanup (`qwen2.5:7b` recommended) and works even with AI Cleanup off. If nothing is selected, nothing is changed. Every edit appears in History with the instruction and a diff.

**Translation.** *Translate dictation to* (General, or the menu bar) turns every dictation into the chosen language in one AI pass that also removes fillers. Set *Language* to the language you speak, or Auto-detect. It adds about 0.3–2 s.

**Screen context.** When you start dictating, LocalFlow reads the text around your cursor (about 1,500 characters before and 400 after) and picks out names and terms: CamelCase, ACRONYMS, capitalized words mid-sentence, and words with digits. Up to 12 are hinted to Whisper and the AI for that one dictation. In testing, "Please ask Shayaan to fix the Kubectl config" went from "Cheyan… kubektool" to correct, and unrelated hints changed nothing. The text is read locally and never stored.

**Vocabulary suggestions.** With **Learn from my corrections** on, LocalFlow reads the text field you dictated into once more, 20 seconds after pasting. If you fixed the spelling of a name or term there (for example "core learning" → "CoreLearnly"), it appears under *Suggested from your corrections* with **Add** and **Dismiss** buttons. Ordinary edits ("Monday" → "Tuesday", "their" → "there") are ignored. Only that one field is read, it never leaves your Mac, and only the suggested word is kept. Apps that don't expose their text to Accessibility (some Electron apps) are skipped.

**Snippets.** Spoken shortcut → saved text (URLs, addresses, email signatures, bios). Matching ignores capitalization and punctuation, so "My LinkedIn." pastes just the URL.

**Styles.** A style for each kind of app (email, work chat, personal messages, notes and documents, code and terminal, everything else), plus a list of the apps you've dictated into so you can move one to another group (for example a browser you mainly use for Gmail).

**AI Cleanup.** "Remove repeated words" (no AI needed), the cleanup toggle, model (with a picker of installed models), endpoint, timeout, a connection check, and a *Run Cleanup* box that can pretend the text is going into an email, chat, notes and so on.

**History.**
- Latency stats across your dictation log: median, p90 and slowest time from key release to paste, plus per-stage medians for Whisper, AI cleanup and paste, and the cleanup failure rate.
- Each recent dictation shows the target app, the total time (orange if over 1.5 s) and a **Compare** view: the original Whisper text, the text before AI cleanup, and a word diff (removed in red strikethrough, added in green) with a timing breakdown.
- Usage stats: words today, over the last 7 days and all time, speaking speed, and time saved compared with typing at 40 wpm.
- **Add Word…** on any dictation teaches LocalFlow the right spelling of a word in it.
- **Export Log…** saves everything as JSON, which is useful for spotting where cleanup removes too much or where the lag comes from. **Keep log** turns logging off.

---

## Uninstalling

Use **Settings › General › Uninstall LocalFlow…**. Dragging the app to the Trash alone leaves the speech models (hundreds of MB) and other data behind.

| | |
|---|---|
| **Always removed** | LocalFlow.app (moved to the Trash), the launch-at-login item, LocalFlow's Microphone/Accessibility permissions, caches and temporary files |
| **Speech models** | Removed by default, which frees the most space |
| **Transcript history** | Kept by default |
| **Settings and vocabulary** | Kept by default, so a reinstall picks up where you left off |
| **Ollama cleanup model** | Optional (e.g. `qwen2.5:7b`, ~4.7 GB). Only offered if Ollama has it. |

Use **Keep My Data** or **Remove Everything** to set all the checkboxes at once. Ollama itself is never removed, because other apps may use it. To remove it, drag Ollama to the Trash or run `brew uninstall ollama`.

## AI cleanup with Ollama (optional)

**Easiest:** Settings › AI Cleanup › **Set Up Automatically…** (also in the menu bar when Ollama isn't running). One click:
1. Downloads and installs the Ollama app (about 230 MB) if it isn't installed.
2. Starts it. Ollama then starts with your Mac.
3. Downloads the model with a progress bar:
   - `qwen2.5:7b` on Macs with 16 GB of memory or more.
   - `qwen2.5:3b` on smaller Macs.
4. Turns AI Cleanup on.

Steps that are already done are skipped, and an interrupted model download resumes.

To do it by hand instead:

```bash
brew install ollama          # or download the app from ollama.com
ollama serve                 # skip if the Ollama app is running
ollama pull qwen2.5:7b       # recommended (~4.7 GB): corrections + formatting
# or: ollama pull qwen2.5:3b # faster and lighter (~2 GB), but only removes fillers reliably
```

Then turn on **Settings › AI Cleanup** (or the menu toggle) and click **Check Connection**.

- **Latency (M2 Max, model warm):** `qwen2.5:7b` takes about 0.2–0.5 s for a sentence and 1–2 s for a long paragraph; `qwen2.5:3b` is roughly twice as fast. - **Memory:** the model uses about 5 GB for 7B and 2 GB for 3B, but only while you're using it.
  - It starts loading when you press the hotkey, so the roughly 5 s cold load happens while you speak. Cleanup waits for that load instead of timing out.
  - It's freed after **5 minutes** without use. You can change this in Settings › AI Cleanup › Keep model in memory, from "Unload right after each use" up to 30 minutes.
  - It's also freed immediately when your Mac sleeps or LocalFlow quits.
  - The Ollama app itself keeps running and uses about 30 MB while idle.
- **What it changes:** it removes fillers (um, uh, "you know"…) and stutters, applies spoken self-corrections ("send it to John, no sorry, to Sarah" → "Send it to Sarah."), fixes punctuation, casing and sentence breaks, and keeps your vocabulary spelled right.
- **Formatting by app:** in email apps, a greeting goes on its own line, the body is split into paragraphs, and the sign-off gets its own line. In notes and documents, spoken lists ("first…, second…") become bullet lists. Chat stays compact. Code editors and terminals get no extra formatting.
- **What it won't do:** rephrase, summarize, translate, or *answer* what you dictated. Dictating "what is the capital of France" pastes the question, not "Paris". The prompt is tuned against `qwen2.5:7b` with examples, and a guard rejects output that changes the length too much.
- **Fallback:** if Ollama is off, slow (past the timeout, 3 s by default, plus extra time for long dictations), returns an error or misbehaves, the **uncleaned text is pasted**. Dictation never breaks because of cleanup.

Any Ollama chat model works. 3B models only handle fillers and punctuation reliably; corrections and formatting need about 7B or larger.

---

## Hindi and Hinglish

- **Hindi (देवनागरी):** Whisper transcribes Hindi in Devanagari script.
- **Hinglish (Roman script, experimental):** Whisper transcribes in Hindi, and LocalFlow transliterates to Latin script ("कल मीटिंग है" → "kal meeting hai"-style text). The raw transliteration is academic-style. **Turn on AI Cleanup** for more natural Hinglish spelling.
- **Auto-detect:** Whisper picks the language per utterance.

These modes need a **multilingual** model (the default Large v3 Turbo is). English-only models show a warning.

---

## How it works

```mermaid
flowchart LR
    K["Hotkey held<br/>(CGEventTap, listen-only)"] --> R["Record<br/>AVAudioEngine → 16 kHz mono"]
    R -->|release| G{"Silence /<br/>too short?"}
    G -->|yes| X["Discard"]
    G -->|no| W["Whisper on-device<br/>WhisperKit + Core ML"]
    W --> P["Filter hallucinations<br/>(“Thanks for watching”, [BLANK_AUDIO])"]
    P --> H["Hinglish?<br/>Devanagari → Latin"]
    H --> V["Vocabulary fixes<br/>core learnly → CoreLearnly"]
    V --> C{"AI cleanup on?"}
    C -->|yes| O["Ollama (localhost)<br/>timeout + guard"]
    O -->|ok| V2["Vocabulary again"]
    O -->|fail| I
    C -->|no| I
    V2 --> I["Paste<br/>save clipboard → ⌘V → restore"]
    I --> Hist["History (last 20)"]
```

1. **Hotkey.** A listen-only `CGEventTap` watches modifier changes for Right Option or Fn. It never blocks or delays your typing.
2. **Recording.** `AVAudioEngine` captures from your mic, and an `AVAudioConverter` resamples to 16 kHz mono (what Whisper expects). The mic only runs while you hold the key, so the orange mic indicator only appears while dictating.
3. **Transcription.** WhisperKit runs Whisper Large v3 Turbo through Core ML on the Neural Engine and GPU. The model is loaded and warmed up at launch and stays in memory.
4. **Refinement.** Whisper's known hallucinations are filtered out, Hindi is optionally transliterated, your vocabulary is applied, and an optional Ollama cleanup runs with a hard timeout and fallback.
5. **Insertion.** The clipboard is snapshotted (every item and type), the text is written and marked transient, ⌘V is simulated via `CGEvent`, and after 250 ms the original clipboard is restored, unless you copied something in the meantime.

For module boundaries, the threading model and design decisions, see **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**.

---

## Privacy

- **Audio** is processed on your Mac and never sent anywhere. The audio of your last 20 dictations is saved for playback (see `Recordings/` below, and **Keep audio** to turn it off).
- **Voice editing** reads the selected text when you use the edit key. **Screen context** reads the text around the cursor when you start dictating, keeps only the extracted names for that dictation, and stores nothing. Both can be turned off in Settings › General.
- **Learning from corrections** reads only the text field you just dictated into, once, 20 seconds after pasting, and keeps only the suggested word. Turn it off in Settings › Vocabulary.
- **Network access:**
  1. A one-time model download from Hugging Face (`argmaxinc/whisperkit-coreml`) when you first use a model.
  2. Your **local** Ollama at `127.0.0.1:11434`, only if AI cleanup is enabled. If you click **Set Up Automatically**, the Ollama app is downloaded from ollama.com (GitHub) and the model from Ollama's registry, once.
  3. **Update checks** against this repo's GitHub Releases (`appcast.xml`), about once a day, **only if you allow it** when asked, or when you click *Check for Updates…*. Sparkle's anonymous system-profile reporting is not enabled, so nothing about you or your usage is sent.

  Nothing else: no analytics, no telemetry.
- **Stored on your Mac** in `~/Library/Application Support/LocalFlow/`:
  - `Models/`: the speech models.
  - `history.json`: your last 20 transcripts (clear it any time in Settings › History).
  - `Recordings/`: the audio of the dictations still in recent history (last 20, about 2 MB per minute), so you can replay what you actually said. Turn off **Keep audio** in Settings › History to stop saving them and delete the existing ones.
  - `dictation-log.jsonl`: up to 5,000 past dictations with the original, pre-cleanup and final text, timings and target app, for tuning. Turn it off or clear it in Settings › History.
- **Settings** live in `UserDefaults` (`com.ganeshpatil.LocalFlow`).

---

## Troubleshooting

| Problem | Fix |
|---|---|
| **Nothing happens when I hold the key** | Open the **Setup Guide** (menu bar). Accessibility must be ✅. If it says *relaunch*, click **Relaunch**. |
| **LocalFlow isn't listed under Input Monitoring** | Expected. With Accessibility granted, macOS allows the listen-only hotkey without Input Monitoring. If a list is missing LocalFlow, click **+** and choose `/Applications/LocalFlow.app`. |
| **Permissions say granted but nothing works** (common after rebuilding) | `make reset-permissions`, then grant again in the Setup Guide. Configure signing (Install › step 1) to stop it happening. |
| **Hotkey stops working after unlocking the Mac** | macOS sometimes leaves *Secure Keyboard Entry* stuck on in `loginwindow`. Lock and unlock once (⌃⌘Q). |
| **"Password field" error in a normal text field** | Click into the field again and retry. LocalFlow only refuses when the focused element reports itself as a secure text field. |
| **Fn/🌐 opens the emoji picker** | System Settings › Keyboard › "Press 🌐 key to" › **Do Nothing**. |
| **Model stuck on "loading"** | The first load compiles the model for your chip, which takes a few minutes. Later launches are quick. If it fails, use **Retry** in the menu or Settings › Model. |
| **AI cleanup does nothing / voice edit says Ollama isn't running** | Settings › AI Cleanup › **Set Up Automatically…**. It installs or starts Ollama and downloads the model as needed. |
| **Corrections or formatting aren't applied** | You're probably on `qwen2.5:3b`. Switch to `qwen2.5:7b` in Settings › AI Cleanup. |
| **Wrong words for names and jargon** | Add them in **Settings › Vocabulary**, with aliases for the specific mis-hearings. |
| **Pasted with wrong characters on a non-QWERTY layout** | ⌘V is sent as the ANSI "V" key code; layouts like Dvorak may need a code change (see `PasteInserter.swift`). |

Live logs: `make logs`

---

## Development

```text
LocalFlow/
├── project.yml                  # XcodeGen spec: the source of truth (the .xcodeproj is generated and gitignored)
├── Config/Signing.xcconfig      # ad-hoc by default; your team goes in Signing.local.xcconfig
├── App/                         # macOS app: system adapters + SwiftUI
│   ├── AppModel.swift           # composition root, settings → services
│   ├── System/                  # hotkey tap, audio, paste, permissions, devices, login item
│   ├── Transcription/           # WhisperKit actor, model download/load
│   └── UI/                      # menu, settings, onboarding, floating indicator
└── Packages/DictationCore/      # pure Swift logic, no AppKit/AVFoundation/WhisperKit
    ├── Sources/DictationCore/   # state machine, pipeline, vocabulary, Ollama client, history…
    └── Tests/                   # Swift Testing
```

| Command | What it does |
|---|---|
| `make test` | Unit tests for `DictationCore` (fast, no Xcode project needed) |
| `make test-live` | Also runs the live Ollama integration test |
| `make build` | Generate the project + Debug build into `build/` |
| `make run` | Debug build and launch |
| `make install` | Release build → `/Applications` and launch |
| `make dist` | Release DMG + ZIP + `appcast.xml` + checksums in `dist/` |
| `make release` | Build, sign, tag and publish a GitHub release; installed apps pick it up as an update ([docs/RELEASING.md](docs/RELEASING.md)) |
| `make reset-permissions` | Reset LocalFlow's TCC grants |
| `make logs` | Stream the app's logs |
| `make uninstall` | Developer shortcut: remove the app only (use the in-app Uninstall for a full cleanup) |

Open in Xcode with `xcodegen generate && open LocalFlow.xcodeproj`.

All business logic lives in `DictationCore` behind protocols (`AudioRecording`, `Transcribing`, `TextInserting`, `PasteboardProtocol`, `TranscriptCleaning`, `HTTPDataLoading`), so it is covered by fast unit tests with fakes. Conventions for contributors and AI agents are in [CLAUDE.md](CLAUDE.md).

---

## Ideas for later

- Streaming transcription while you speak (lower latency for long dictation)
- Per-app behaviour (e.g. no AI cleanup in the terminal)
- Voice commands ("new line", "delete that")
- Layout-aware ⌘V for non-QWERTY keyboards

## License

[MIT](LICENSE) © 2026 Ganesh Patil. Free to use, modify and share.

Third-party components keep their own licenses: WhisperKit (MIT), Sparkle (MIT), OpenAI Whisper model weights (MIT), and any Ollama model you choose (for example Qwen2.5), which you download separately under its own license.

## Acknowledgements

[WhisperKit](https://github.com/argmaxinc/WhisperKit) by Argmax · [Sparkle](https://sparkle-project.org) · [OpenAI Whisper](https://github.com/openai/whisper) · [Ollama](https://ollama.com) · [Qwen2.5](https://github.com/QwenLM/Qwen2.5) · Inspired by [Wispr Flow](https://wisprflow.ai). LocalFlow is an independent project and is not affiliated with Wispr.
