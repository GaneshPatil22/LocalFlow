import DictationCore
import SwiftUI

/// "How to Use LocalFlow": use cases grouped by how often people reach for them, each with steps and
/// real before/after examples. Hotkey names follow the user's current settings.
struct HowToView: View {
    let model: AppModel
    @State private var tier: HowToTier = .primary

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("How to Use LocalFlow").font(.title2.bold())
                Text("Hold **\(model.settings.hotkey.shortName)**, speak, release. Everything below builds on that one move.")
                    .foregroundStyle(.secondary)
                Picker("", selection: $tier) {
                    ForEach(HowToTier.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(tier.subtitle).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(HowToGuide.cases(for: tier, settings: model.settings)) { useCase in
                        UseCaseCard(useCase: useCase, openSettings: model.showSettings)
                    }
                    if tier == .primary { TipsCard(settings: model.settings) }
                }
                .padding(20)
            }
        }
    }
}

enum HowToTier: String, CaseIterable, Identifiable {
    case primary, secondary, extras
    var id: String { rawValue }

    var title: String {
        switch self {
        case .primary: "Primary"
        case .secondary: "Secondary"
        case .extras: "Good to Have"
        }
    }

    var subtitle: String {
        switch self {
        case .primary: "What most people use every day. Start here."
        case .secondary: "Handy once the basics are a habit."
        case .extras: "Small features that make LocalFlow feel like yours."
        }
    }
}

struct HowToExample: Hashable {
    var said: String
    var result: String
    var note: String? = nil
}

struct HowToUseCase: Identifiable {
    var id: String { title }
    var icon: String
    var title: String
    var bestFor: String
    var steps: [String]
    var examples: [HowToExample]
    var tip: String? = nil
    var settingsHint: String? = nil
}

enum HowToGuide {
    static func cases(for tier: HowToTier, settings: AppSettings) -> [HowToUseCase] {
        let talk = settings.hotkey.shortName
        let edit = settings.editHotkey.shortName

        switch tier {
        case .primary:
            return [
                HowToUseCase(
                    icon: "keyboard",
                    title: "Type anywhere with your voice",
                    bestFor: "Any text box: Slack, WhatsApp, Mail, Notes, browser forms, search bars.",
                    steps: [
                        "Click where the text should go.",
                        "Hold \(talk) and speak naturally. Pauses are fine.",
                        "Release. The text is pasted at the cursor, and your clipboard is left as it was.",
                        "Changed your mind while speaking? Press Esc to cancel.",
                    ],
                    examples: [
                        HowToExample(said: "hey are you free for lunch tomorrow", result: "Hey, are you free for lunch tomorrow?"),
                        HowToExample(said: "um so I think we should uh ship it on monday",
                                     result: "So I think we should ship it on Monday.",
                                     note: "Fillers like um and uh are removed."),
                    ],
                    tip: "Speaking is about 3× faster than typing. Use it for anything longer than a few words."
                ),
                HowToUseCase(
                    icon: "envelope",
                    title: "Messages and emails that clean themselves up",
                    bestFor: "Emails, work chat and longer replies where you think out loud.",
                    steps: [
                        "First time: Settings › AI Cleanup › Set Up Automatically. It installs everything in one click.",
                        "Speak the way you think, corrections included: “no wait”, “actually”, “I mean”.",
                        "LocalFlow keeps the final version, fixes punctuation, and formats for the app you're in.",
                    ],
                    examples: [
                        HowToExample(said: "lets meet at three no wait four pm tomorrow",
                                     result: "Let's meet at 4 PM tomorrow.",
                                     note: "Self-corrections are resolved."),
                        HowToExample(said: "hey priya the build is ready for review thanks",
                                     result: "Hey Priya,\n\nThe build is ready for review.\n\nThanks",
                                     note: "In Mail, it's laid out as an email."),
                        HowToExample(said: "agenda for tomorrow review the designs and plan the sprint",
                                     result: "Agenda for tomorrow:\n- Review the designs\n- Plan the sprint",
                                     note: "In Notes, lists become bullets."),
                    ],
                    tip: "Questions are cleaned up, never answered. “Can you send the file?” stays a question.",
                    settingsHint: "Settings › AI Cleanup"
                ),
                HowToUseCase(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: "Prompting AI tools and writing about code",
                    bestFor: "Claude, ChatGPT, Cursor, Xcode comments, tickets and PR descriptions.",
                    steps: [
                        "Add your project names and jargon in Settings › Vocabulary (for example SwiftUI, Kubectl, CoreLearnly).",
                        "Hold \(talk) and explain the problem in full. Long, detailed prompts are where voice wins.",
                        "Names already on screen near the cursor are picked up automatically and spelled correctly.",
                    ],
                    examples: [
                        HowToExample(said: "refactor the login view model to use async await and add a unit test for the error case",
                                     result: "Refactor the login view model to use async/await and add a unit test for the error case."),
                        HowToExample(said: "ask shayaan to fix the kubectl config",
                                     result: "Ask Shayaan to fix the Kubectl config.",
                                     note: "Spelled from the names on your screen."),
                    ],
                    tip: "Dictations of a minute or more are fine. Long recordings are split at your pauses, so nothing gets cut off.",
                    settingsHint: "Settings › Vocabulary"
                ),
            ]

        case .secondary:
            return [
                HowToUseCase(
                    icon: "pencil.and.outline",
                    title: "Edit selected text by voice",
                    bestFor: "Fixing a draft, changing tone, shortening, or reformatting without retyping.",
                    steps: [
                        "Select the text in any app.",
                        "Hold \(edit) (the edit key, not the talk key) and say what to change.",
                        "Release. The selection is replaced with the edited text.",
                    ],
                    examples: [
                        HowToExample(said: "change friday to monday", result: "…the launch is on Monday at 3 PM."),
                        HowToExample(said: "make it more formal",
                                     result: "Could you please send me the report as soon as possible? Thank you."),
                        HowToExample(said: "make it a bullet list", result: "- First point\n- Second point"),
                        HowToExample(said: "make it shorter", result: "Could we move the meeting to next week?"),
                    ],
                    tip: "Nothing selected? Nothing is changed, so it's always safe to try. Each edit appears in History with a before/after diff.",
                    settingsHint: "Settings › General › Voice editing"
                ),
                HowToUseCase(
                    icon: "globe",
                    title: "Translate as you speak",
                    bestFor: "Writing to someone in another language, or speaking Hinglish and sending English.",
                    steps: [
                        "Menu bar › Translate To › pick a language.",
                        "Dictate normally with \(talk). The text arrives already translated.",
                        "Set Translate To back to Off when you're done.",
                    ],
                    examples: [
                        HowToExample(said: "um kal shaam ko uh meeting hai na", result: "There's a meeting tomorrow evening.",
                                     note: "Hinglish → English"),
                        HowToExample(said: "the demo is on thursday", result: "La demostración es el jueves.",
                                     note: "English → Spanish"),
                    ],
                    tip: "Translating into English is the most reliable. Hindi output can have small spelling slips."
                ),
                HowToUseCase(
                    icon: "character.bubble",
                    title: "Hindi and Hinglish dictation",
                    bestFor: "Chatting with friends and family the way you actually talk.",
                    steps: [
                        "Menu bar › Language › Hindi (Devanagari) or Hinglish (Roman letters).",
                        "Use Auto-detect if you switch between English and Hindi.",
                        "Turn on AI Cleanup for more natural Hinglish spelling.",
                    ],
                    examples: [
                        HowToExample(said: "kal milte hain theek hai", result: "Kal milte hain, theek hai?", note: "Hinglish"),
                        HowToExample(said: "kal milte hain", result: "कल मिलते हैं", note: "Hindi"),
                    ]
                ),
                HowToUseCase(
                    icon: "text.badge.plus",
                    title: "Snippets for things you type again and again",
                    bestFor: "Your email address, meeting links, addresses, standard replies.",
                    steps: [
                        "Settings › Snippets › add a trigger phrase and the text it expands to.",
                        "Say the trigger, alone or inside a sentence.",
                    ],
                    examples: [
                        HowToExample(said: "my zoom link", result: "https://zoom.us/j/1234567890",
                                     note: "Said on its own: only the expansion is pasted."),
                        HowToExample(said: "you can join here my zoom link", result: "You can join here https://zoom.us/j/1234567890"),
                    ],
                    settingsHint: "Settings › Snippets"
                ),
            ]

        case .extras:
            return [
                HowToUseCase(
                    icon: "textformat",
                    title: "A different style for each app",
                    bestFor: "Formal in email, relaxed in chat.",
                    steps: [
                        "Settings › Styles › choose Formal, Casual or Very casual for each kind of app.",
                        "Move an app to another category if it's sorted wrongly.",
                    ],
                    examples: [
                        HowToExample(said: "sounds good see you at 12", result: "Sounds good, see you at 12.", note: "Formal"),
                        HowToExample(said: "sounds good see you at 12", result: "Sounds good, see you at 12", note: "Casual: no final period"),
                        HowToExample(said: "sounds good see you at 12", result: "sounds good, see you at 12", note: "Very casual: lowercase"),
                    ],
                    settingsHint: "Settings › Styles"
                ),
                HowToUseCase(
                    icon: "brain",
                    title: "Vocabulary that learns from your fixes",
                    bestFor: "Names and terms Whisper keeps getting wrong.",
                    steps: [
                        "When a word comes out wrong, just fix it in the text as usual.",
                        "LocalFlow notices the fix and suggests it in Settings › Vocabulary. Accept it once.",
                        "Or add it directly from any History entry with Add Word…",
                    ],
                    examples: [
                        HowToExample(said: "core learnly", result: "CoreLearnly", note: "After adding it to Vocabulary."),
                    ],
                    settingsHint: "Settings › Vocabulary"
                ),
                HowToUseCase(
                    icon: "clock.arrow.circlepath",
                    title: "History, replay and re-paste",
                    bestFor: "Recovering a dictation that went to the wrong window, or checking what you actually said.",
                    steps: [
                        "Menu bar › Paste Recent Transcript re-pastes any of the last 10.",
                        "Settings › History plays back the recording and compares raw and cleaned text.",
                    ],
                    examples: [],
                    tip: "Your usage stats (words, speaking speed and time saved) are at the top of History.",
                    settingsHint: "Settings › History"
                ),
                HowToUseCase(
                    icon: "waveform.badge.minus",
                    title: "Noisy room or a different mic",
                    bestFor: "Cafés, open offices, fans, AirPods or an external mic.",
                    steps: [
                        "Settings › General › Reduce background noise.",
                        "Pick the microphone in Settings › General › Microphone.",
                    ],
                    examples: [],
                    tip: "AirPods switch to a lower-quality call mode while recording. The built-in mic often sounds better.",
                    settingsHint: "Settings › General"
                ),
            ]
        }
    }
}

private struct UseCaseCard: View {
    let useCase: HowToUseCase
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: useCase.icon)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(useCase.title).font(.headline)
                    Text(useCase.bestFor).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let hint = useCase.settingsHint {
                    Button(hint, action: openSettings)
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(useCase.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 44)

            if !useCase.examples.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(useCase.examples, id: \.self) { ExampleRow(example: $0) }
                }
                .padding(.leading, 44)
            }

            if let tip = useCase.tip {
                Label(tip, systemImage: "lightbulb")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 44)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.15)))
    }
}

private struct ExampleRow: View {
    let example: HowToExample

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("YOU SAY").font(.caption2.bold()).foregroundStyle(.secondary)
                Text("“\(example.said)”").italic().fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 230, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(.secondary).padding(.top, 14)
            VStack(alignment: .leading, spacing: 2) {
                Text("YOU GET").font(.caption2.bold()).foregroundStyle(.secondary)
                Text(example.result)
                    .font(.system(.body, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let note = example.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.07)))
    }
}

private struct TipsCard: View {
    let settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Tips for the best results", systemImage: "star").font(.headline)
            ForEach(Self.tips(settings), id: \.self) { tip in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(.secondary)
                    Text(tip).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
    }

    static func tips(_ settings: AppSettings) -> [String] {
        [
            "Start speaking right after you press \(settings.hotkey.shortName), and release just after your last word.",
            "Speak in full sentences at a normal pace. You don't need to say punctuation.",
            "Pressing another key while holding \(settings.hotkey.shortName) cancels, so normal shortcuts keep working.",
            "Esc cancels a recording at any time. Nothing is pasted.",
            "Use \(CleanupSettings.recommendedModel) for AI Cleanup. Smaller models can't handle corrections or formatting.",
        ]
    }
}
