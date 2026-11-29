import Foundation

/// What kind of app the text is going into. Drives the writing style and the AI formatting hints.
public enum AppCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case email
    case workChat
    case personalChat
    case document
    case code
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .email: "Email"
        case .workChat: "Work chat"
        case .personalChat: "Personal messages"
        case .document: "Notes & documents"
        case .code: "Code & terminal"
        case .other: "Everything else"
        }
    }

    public var examples: String {
        switch self {
        case .email: "Mail, Outlook, Spark, Superhuman"
        case .workChat: "Slack, Teams, Discord"
        case .personalChat: "Messages, WhatsApp, Telegram"
        case .document: "Notes, Notion, Obsidian, Pages, Word"
        case .code: "Xcode, VS Code, Cursor, Terminal"
        case .other: "Browsers and any other app"
        }
    }
}

/// How punctuation and capitalization are written.
public enum WritingStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Proper capitalization and punctuation.
    case formal
    /// Capitalized, but no period at the end ("Let's do 12 if that works for you").
    case casual
    /// All lowercase, no period at the end ("let's do 12 if that works for you").
    case veryCasual

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .formal: "Formal"
        case .casual: "Casual"
        case .veryCasual: "Very casual"
        }
    }

    public var sample: String {
        switch self {
        case .formal: "Hey, are you free for lunch tomorrow? Let's do 12 if that works for you."
        case .casual: "Hey, are you free for lunch tomorrow? Let's do 12 if that works for you"
        case .veryCasual: "hey, are you free for lunch tomorrow? let's do 12 if that works for you"
        }
    }
}

/// Where a dictation is going, resolved when the hotkey is released.
public struct DictationContext: Sendable, Equatable {
    public var bundleID: String?
    public var appName: String?
    public var category: AppCategory
    public var style: WritingStyle
    /// Names and terms found in the text around the cursor (see `ScreenContext`).
    public var screenTerms: [String]

    public init(
        bundleID: String? = nil,
        appName: String? = nil,
        category: AppCategory = .other,
        style: WritingStyle = .formal,
        screenTerms: [String] = []
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.category = category
        self.style = style
        self.screenTerms = screenTerms
    }
}

/// Per-category styles plus per-app category overrides.
public struct StyleSettings: Codable, Equatable, Sendable {
    public var styles: [String: WritingStyle] = StyleSettings.defaultStyles
    /// Bundle ID → category, overriding the built-in mapping.
    public var appCategories: [String: AppCategory] = [:]

    public static let defaultStyles: [String: WritingStyle] = [
        AppCategory.email.rawValue: .formal,
        AppCategory.workChat.rawValue: .casual,
        AppCategory.personalChat.rawValue: .casual,
        AppCategory.document.rawValue: .formal,
        AppCategory.code.rawValue: .formal,
        AppCategory.other.rawValue: .formal,
    ]

    public init() {}

    public func style(for category: AppCategory) -> WritingStyle {
        styles[category.rawValue] ?? StyleSettings.defaultStyles[category.rawValue] ?? .formal
    }

    public mutating func setStyle(_ style: WritingStyle, for category: AppCategory) {
        styles[category.rawValue] = style
    }

    public func category(for bundleID: String?) -> AppCategory {
        guard let bundleID else { return .other }
        return appCategories[bundleID] ?? AppCategorizer.builtInCategory(for: bundleID)
    }

    public func context(bundleID: String?, appName: String?) -> DictationContext {
        let category = category(for: bundleID)
        return DictationContext(bundleID: bundleID, appName: appName, category: category, style: style(for: category))
    }

    private enum CodingKeys: String, CodingKey { case styles, appCategories }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StyleSettings()
        styles = c.value(.styles, default: d.styles)
        appCategories = c.value(.appCategories, default: d.appCategories)
    }
}

public enum AppCategorizer {
    static let exact: [String: AppCategory] = [
        // Email
        "com.apple.mail": .email,
        "com.microsoft.Outlook": .email,
        "com.readdle.smartemail-Mac": .email,
        "com.readdle.SparkDesktop": .email,
        "com.superhuman.electron": .email,
        "com.mimestream.Mimestream": .email,
        "it.bloop.airmail2": .email,
        "com.freron.MailMate": .email,
        "com.canarymail.mac": .email,
        // Work chat
        "com.tinyspeck.slackmacgap": .workChat,
        "com.microsoft.teams": .workChat,
        "com.microsoft.teams2": .workChat,
        "com.hnc.Discord": .workChat,
        "us.zoom.xos": .workChat,
        "com.google.Chat": .workChat,
        "com.linear": .workChat,
        // Personal chat
        "com.apple.MobileSMS": .personalChat,
        "net.whatsapp.WhatsApp": .personalChat,
        "desktop.WhatsApp": .personalChat,
        "ru.keepcoder.Telegram": .personalChat,
        "com.tdesktop.Telegram": .personalChat,
        "org.whispersystems.signal-desktop": .personalChat,
        "com.facebook.archon": .personalChat,
        "com.facebook.archon.developerID": .personalChat,
        // Notes & documents
        "com.apple.Notes": .document,
        "com.apple.TextEdit": .document,
        "com.apple.iWork.Pages": .document,
        "com.apple.iWork.Keynote": .document,
        "com.microsoft.Word": .document,
        "com.microsoft.Powerpoint": .document,
        "notion.id": .document,
        "md.obsidian": .document,
        "com.lukilabs.lukiapp": .document,
        "net.shinyfrog.bear": .document,
        "com.ulyssesapp.mac": .document,
        "com.apple.reminders": .document,
        "com.culturedcode.ThingsMac": .document,
        "com.agiletortoise.Drafts-OSX": .document,
        // Code & terminal
        "com.apple.dt.Xcode": .code,
        "com.microsoft.VSCode": .code,
        "com.microsoft.VSCodeInsiders": .code,
        "com.todesktop.230313mzl4w4u92": .code, // Cursor
        "com.exafunction.windsurf": .code,
        "dev.zed.Zed": .code,
        "com.sublimetext.4": .code,
        "com.apple.Terminal": .code,
        "com.googlecode.iterm2": .code,
        "com.mitchellh.ghostty": .code,
        "dev.warp.Warp-Stable": .code,
        "net.kovidgoyal.kitty": .code,
        "io.alacritty": .code,
        "com.github.wez.wezterm": .code,
        "com.anthropic.claudefordesktop": .other,
    ]

    public static func builtInCategory(for bundleID: String) -> AppCategory {
        if let category = exact[bundleID] { return category }
        if bundleID.hasPrefix("com.jetbrains.") || bundleID.hasPrefix("com.google.android.studio") { return .code }
        return .other
    }
}

/// Deterministic punctuation/casing styles, applied after cleanup so they work with or without the LLM.
public enum StyleTransformer {
    public static func apply(_ style: WritingStyle, to text: String, protectedTerms: [String] = []) -> String {
        switch style {
        case .formal:
            return text
        case .casual:
            return dropFinalPeriod(text)
        case .veryCasual:
            return dropFinalPeriod(lowercased(text, protecting: protectedTerms))
        }
    }

    static func dropFinalPeriod(_ text: String) -> String {
        var result = text
        let trailing = result.reversed().prefix { $0.isWhitespace }.count
        let body = result.dropLast(trailing)
        // Only a single sentence-final period: keep "...", "e.g." style abbreviations are rare at the end.
        guard body.hasSuffix("."), !body.hasSuffix("..") else { return text }
        result = String(body.dropLast()) + String(result.suffix(trailing))
        return result
    }

    /// Lowercases everything except vocabulary terms, acronyms (QA, API) and URLs/emails.
    static func lowercased(_ text: String, protecting terms: [String]) -> String {
        let protected = Set(terms.map { $0.lowercased() })
        var output = ""
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            let core = word.trimmingCharacters(in: .punctuationCharacters)
            let letters = core.filter(\.isLetter)
            let isAcronym = letters.count >= 2 && letters.allSatisfy(\.isUppercase)
            let isLinky = core.contains("://") || core.contains("@") || core.contains("www.")
            let mixedCase = letters.dropFirst().contains(where: \.isUppercase) // camelCase like SwiftUI, iOS
            if protected.contains(core.lowercased()) || isAcronym || isLinky || mixedCase {
                output += word
            } else {
                output += word.lowercased()
            }
            word = ""
        }
        for character in text {
            if character.isWhitespace {
                flush()
                output.append(character)
            } else {
                word.append(character)
            }
        }
        flush()
        // Multi-word vocabulary terms ("Swift Pune") get restored after per-word lowercasing.
        for term in terms where term.contains(" ") {
            output = output.replacingOccurrences(of: term, with: term, options: .caseInsensitive)
        }
        return output
    }
}
