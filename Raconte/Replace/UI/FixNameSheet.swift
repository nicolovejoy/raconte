import SwiftUI

/// Fix a Name (#219), a sheet over Search: a misspelling, the right spelling, a read-only
/// preview of every place it stands as a whole word, and one Replace. Covers the whole
/// library whatever the search filters say. A place that should not change is a reason to
/// cancel and edit that entry by hand; there is nothing to tick.
struct FixNameSheet: View {
    @Bindable var model: FixNameModel

    @Environment(\.dismiss) private var dismiss
    private enum Field { case wrong, right }
    @FocusState private var focus: Field?

    private var isDone: Bool {
        if case .done = model.phase { true } else { false }
    }

    var body: some View {
        NavigationStack {
            Form {
                fieldsSection
                switch model.phase {
                case .idle:
                    EmptyView()
                case .scanning:
                    Section {
                        Text("Looking through your entries…")
                            .font(TypeRole.body.font)
                            .foregroundStyle(InkTone.inkSecondary.color)
                    }
                    .listRowBackground(InkTone.paperInset.color)
                case .previewing, .applying:
                    previewSections
                case .done(let summary):
                    summarySection(summary)
                }
            }
            // Stated, because the macOS default is columns: centred, and it never scrolls, so
            // a long preview runs off both ends. Grouped is already the iOS default.
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(InkTone.paper.color)
            .navigationTitle("Fix a Name")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isDone ? "Close" : "Cancel") { dismiss() }
                        .disabled(model.phase == .applying)
                        .accessibilityIdentifier("fixName.close")
                }
                ToolbarItem(placement: .confirmationAction) { actionButton }
            }
        }
        .interactiveDismissDisabled(model.phase == .applying)
        .onAppear { focus = model.wrong.isEmpty ? .wrong : .right }
        #if os(macOS)
        // An unsized macOS sheet collapses to its intrinsic height (JournalPickerSheet).
        .frame(minWidth: 480, idealWidth: 560, minHeight: 420, idealHeight: 560)
        #endif
    }

    /// Preview until there is a preview, then Replace with its count: always on screen,
    /// however long the list is.
    @ViewBuilder
    private var actionButton: some View {
        if model.canReplace || model.phase == .applying {
            Button(model.phase == .applying ? "Replacing…" : "Replace \(model.hitCount)") {
                Task { await model.replace() }
            }
            .disabled(!model.canReplace)
            .accessibilityIdentifier("fixName.replace")
        } else {
            Button("Preview", action: runPreview)
                .disabled(!model.canPreview || isDone)
                .accessibilityIdentifier("fixName.preview")
        }
    }

    private func runPreview() {
        focus = nil
        Task { await model.preview() }
    }

    // MARK: Fields

    private var fieldsSection: some View {
        Section {
            field("Wrong", text: $model.wrong, focus: .wrong, identifier: "fixName.wrong")
            field("Right", text: $model.right, focus: .right, identifier: "fixName.right")
        } footer: {
            Text("Looks through every entry, in all journals. Whole words only.")
                .font(TypeRole.footnote.font)
                .foregroundStyle(InkTone.inkSecondary.color)
        }
        .listRowBackground(InkTone.paperInset.color)
    }

    private func field(_ title: String, text: Binding<String>, focus field: Field,
                       identifier: String) -> some View {
        LabeledContent {
            TextField(title, text: text)
                .font(TypeRole.body.font)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #else
                // A macOS form draws the field's title beside it, doubling the label, and a
                // grouped one draws no border.
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                #endif
                .focused($focus, equals: field)
                .onSubmit(runPreview)
                .disabled(model.busy)
                .accessibilityIdentifier(identifier)
        } label: {
            Text(title)
                .font(TypeRole.body.font)
                .foregroundStyle(InkTone.ink.color)
        }
    }

    // MARK: Preview

    @ViewBuilder
    private var previewSections: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.previews.isEmpty ? "Nothing to change"
                     : "\(Self.count(model.hitCount, "place", "places")) in \(Self.entries(model.previews.count))")
                    .font(TypeRole.headline.font.weight(.semibold))
                    .foregroundStyle(InkTone.ink.color)
                    .accessibilityIdentifier("fixName.headline")
                if model.blockedEntries > 0 {
                    Text("Left alone: \(Self.entries(model.blockedEntries)), read-only or being edited.")
                        .font(TypeRole.footnote.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("fixName.blocked")
                }
            }
        }
        .listRowBackground(InkTone.paperInset.color)

        ForEach(model.previews) { preview in
            Section {
                ForEach(preview.hits) { hit in
                    Text(hitText(hit))
                        .font(TypeRole.reading.font)
                        .foregroundStyle(InkTone.ink.color)
                        .accessibilityLabel("\(hit.before)\(hit.match), becomes \(model.trimmedRight), \(hit.after)")
                        .accessibilityIdentifier("fixName.hit.\(preview.id).\(hit.id)")
                }
            } header: {
                Text("\(preview.item.formattedLibraryRowDate(now: Date())) · \(preview.item.journal?.name ?? "Unfiled")")
                    .font(TypeRole.label.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            .listRowBackground(InkTone.paperInset.color)
        }
    }

    /// The context, the match struck through, the replacement in the accent ink, the context.
    private func hitText(_ hit: ReplacementHit) -> AttributedString {
        var match = AttributedString(hit.match)
        match.strikethroughStyle = .single
        match.foregroundColor = InkTone.inkSecondary.color
        var replacement = AttributedString(" " + model.trimmedRight)
        replacement.foregroundColor = InkTone.accent.color
        return AttributedString(hit.before) + match + replacement + AttributedString(hit.after)
    }

    // MARK: Summary

    private func summarySection(_ summary: FixNameModel.Summary) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Replaced \(summary.replacedHits) in \(Self.entries(summary.replacedEntries)).")
                    .font(TypeRole.body.font.weight(.semibold))
                    .foregroundStyle(InkTone.ink.color)
                if summary.skippedEntries > 0 {
                    Text("Not changed: \(Self.entries(summary.skippedEntries)), edited since the preview or not saved.")
                        .font(TypeRole.footnote.font)
                        .foregroundStyle(InkTone.warning.color)
                }
                Text("To undo, fix the name the other way round.")
                    .font(TypeRole.footnote.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("fixName.summary")
        }
        .listRowBackground(InkTone.paperInset.color)
    }

    private static func entries(_ count: Int) -> String { Self.count(count, "entry", "entries") }

    private static func count(_ count: Int, _ one: String, _ many: String) -> String {
        "\(count) \(count == 1 ? one : many)"
    }
}
