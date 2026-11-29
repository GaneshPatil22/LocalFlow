import DictationCore
import SwiftUI

// MARK: - Snippets

struct SnippetSettings: View {
    let model: AppModel
    @State private var sample = "you can find me at my linkedin"
    @State private var preview = ""

    var body: some View {
        Form {
            Section {
                if model.settings.snippets.isEmpty {
                    Text("No snippets yet.").foregroundStyle(.secondary)
                }
                ForEach(model.settings.snippets) { snippet in
                    SnippetRow(model: model, snippet: snippet)
                }
                Button {
                    model.update { $0.snippets.append(Snippet(trigger: "", expansion: "")) }
                } label: {
                    Label("Add Snippet", systemImage: "plus")
                }
            } header: {
                Text("Say the shortcut, get the text")
            } footer: {
                Text("Say “my linkedin” and LocalFlow pastes your profile URL. It works inside a sentence or on its own, ignoring capitalization and punctuation. Pick shortcuts you wouldn't say by accident.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Try it") {
                TextField("Sample transcript", text: $sample)
                LabeledContent("Result") { Text(preview).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        .task(id: "\(sample)|\(model.settings.snippets)") {
            preview = SnippetExpander.apply(model.settings.snippets, to: sample)
        }
    }
}

private struct SnippetRow: View {
    let model: AppModel
    let snippet: Snippet
    @State private var trigger: String
    @State private var expansion: String

    init(model: AppModel, snippet: Snippet) {
        self.model = model
        self.snippet = snippet
        _trigger = State(initialValue: snippet.trigger)
        _expansion = State(initialValue: snippet.expansion)
    }

    var body: some View {
        HStack(alignment: .top) {
            TextField("Shortcut (e.g. my linkedin)", text: $trigger)
                .frame(width: 190)
            TextField("Text to insert", text: $expansion, axis: .vertical)
                .lineLimit(1...4)
            Button(role: .destructive) {
                model.update { $0.snippets.removeAll { $0.id == snippet.id } }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
        }
        .onChange(of: trigger) { save() }
        .onChange(of: expansion) { save() }
    }

    private func save() {
        model.update { settings in
            guard let index = settings.snippets.firstIndex(where: { $0.id == snippet.id }) else { return }
            settings.snippets[index].trigger = trigger
            settings.snippets[index].expansion = expansion
        }
    }
}

// MARK: - Styles

struct StyleSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(AppCategory.allCases) { category in
                    VStack(alignment: .leading, spacing: 4) {
                        Picker(selection: styleBinding(category)) {
                            ForEach(WritingStyle.allCases) { Text($0.displayName).tag($0) }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(category.displayName)
                                Text(category.examples).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .pickerStyle(.segmented)
                        Text(model.settings.styles.style(for: category).sample)
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Writing style by app")
            } footer: {
                Text("Casual drops the final period. Very casual is also all lowercase, but keeps your vocabulary terms, acronyms and links as written. Works with or without AI Cleanup, and with AI Cleanup on, emails and notes are also formatted for the app.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                if model.recentApps.isEmpty {
                    Text("Apps you dictate into will show up here.").foregroundStyle(.secondary)
                }
                ForEach(model.recentApps, id: \.self) { bundleID in
                    Picker(selection: categoryBinding(bundleID)) {
                        ForEach(AppCategory.allCases) { Text($0.displayName).tag($0) }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.appName(for: bundleID) ?? bundleID)
                            Text(bundleID).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            } header: {
                Text("Your apps")
            } footer: {
                Text("Most apps are recognized automatically. Change one here if it's in the wrong group, for example a browser you mostly use for Gmail.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func styleBinding(_ category: AppCategory) -> Binding<WritingStyle> {
        Binding(
            get: { model.settings.styles.style(for: category) },
            set: { style in model.update { $0.styles.setStyle(style, for: category) } }
        )
    }

    private func categoryBinding(_ bundleID: String) -> Binding<AppCategory> {
        Binding(
            get: { model.settings.styles.category(for: bundleID) },
            set: { category in
                model.update { settings in
                    if category == AppCategorizer.builtInCategory(for: bundleID) {
                        settings.styles.appCategories.removeValue(forKey: bundleID)
                    } else {
                        settings.styles.appCategories[bundleID] = category
                    }
                }
            }
        )
    }
}

// MARK: - Add word from history

struct AddWordSheet: View {
    let model: AppModel
    let record: TranscriptRecord
    @Binding var isPresented: Bool
    @State private var heardAs = ""
    @State private var term = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add to Vocabulary").font(.headline)
            Text(record.text).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            TextField("What LocalFlow wrote (e.g. core learning)", text: $heardAs)
            TextField("Correct spelling (e.g. CoreLearnly)", text: $term)
            Text("From now on, “\(heardAs.isEmpty ? "…" : heardAs)” is replaced with “\(term.isEmpty ? "…" : term)”, and Whisper is hinted to spell it that way.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    model.addVocabulary(term: term, heardAs: heardAs)
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(term.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
