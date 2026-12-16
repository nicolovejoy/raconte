import SwiftUI

/// Find and Replace, pushed from the Search place: two fields, a preview of every
/// whole-word hit grouped by entry with a tick per hit, one Replace action, and the
/// remembered corrections.
///
/// Holds nothing a pop could lose: everything is `ReplaceScreenModel`'s, which lives on
/// `AppServices`, and Replace is one explicit action.
struct FindReplaceView: View {
    @Bindable var model: ReplaceScreenModel
    let router: AppRouter

    @FocusState private var fieldFocused: Bool

    /// While a scan or a replace runs, nothing that would start another can be touched.
    private var busy: Bool { model.phase == .scanning || model.phase == .applying }

    private var trimmedReplacement: String {
        model.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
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
            if !model.corrections.isEmpty {
                correctionsSection
            }
        }
        // Stated, because the macOS default is columns: centred, and it never scrolls, so a
        // long preview runs off both ends of the window. Grouped is already the iOS default.
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(InkTone.paper.color)
        .navigationTitle("Find and Replace")
    }

    // MARK: Fields

    private var fieldsSection: some View {
        Section {
            field("Find", text: $model.find, identifier: "replace.find")
            field("Replace with", text: $model.replacement, identifier: "replace.with")
            Toggle(isOn: $model.remember) {
                Text("Remember this correction")
                    .font(TypeRole.body.font)
                    .foregroundStyle(InkTone.ink.color)
            }
            .accessibilityIdentifier("replace.remember")
            .disabled(busy)
            Button(action: runPreview) {
                Text("Preview")
                    .font(TypeRole.body.font)
            }
            .disabled(busy || model.find.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("replace.previewButton")
        }
        .listRowBackground(InkTone.paperInset.color)
    }

    private func field(_ title: String, text: Binding<String>, identifier: String) -> some View {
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
                .focused($fieldFocused)
                .onSubmit(runPreview)
                .disabled(busy)
                .accessibilityIdentifier(identifier)
        } label: {
            Text(title)
                .font(TypeRole.body.font)
                .foregroundStyle(InkTone.ink.color)
        }
    }

    private func runPreview() {
        fieldFocused = false
        Task { await model.preview() }
    }

    // MARK: Preview

    @ViewBuilder
    private var previewSections: some View {
        let changeable = model.previews.filter { $0.blocked == nil }
        let blocked = model.previews.filter { $0.blocked != nil }
        Section {
            Text(headline(changeable: changeable))
                .font(TypeRole.headline.font.weight(.semibold))
                .foregroundStyle(InkTone.ink.color)
                .accessibilityIdentifier("replace.preview")
        }
        .listRowBackground(InkTone.paperInset.color)

        ForEach(changeable) { preview in
            Section {
                entryHeader(preview)
                ForEach(preview.hits) { hit in
                    hitToggle(hit, in: preview)
                }
            }
            .listRowBackground(InkTone.paperInset.color)
        }

        if !blocked.isEmpty {
            Section {
                blockedLines(blocked)
            }
            .listRowBackground(InkTone.paperInset.color)
        }

        if !changeable.isEmpty {
            Section {
                Button {
                    Task { await model.replace() }
                } label: {
                    Text(model.phase == .applying ? "Replacing…"
                         : "Replace \(model.tickedHitCount) in \(Self.entries(model.tickedEntryCount))")
                        .font(TypeRole.body.font.weight(.semibold))
                }
                .disabled(!model.canReplace)
                .accessibilityIdentifier("replace.apply")
            }
            .listRowBackground(InkTone.paperInset.color)
        }
    }

    private func headline(changeable: [ReplaceScreenModel.EntryPreview]) -> String {
        if model.previews.isEmpty { return "No matches" }
        let total = changeable.reduce(0) { $0 + $1.hits.count }
        if total == 0 { return "No match can be changed" }
        let places = total == 1 ? "place" : "places"
        return "\(model.tickedHitCount) of \(total) \(places) in \(Self.entries(model.tickedEntryCount))"
    }

    /// The date and journal open the entry on its hits; the switch ticks or unticks them all.
    private func entryHeader(_ preview: ReplaceScreenModel.EntryPreview) -> some View {
        HStack {
            Button {
                router.detailPath.append(.entry(preview.id, highlight: SearchHighlight(terms: findTerms)))
            } label: {
                Text("\(preview.item.formattedLibraryRowDate(now: Date())) · \(preview.item.journal?.name ?? "Unfiled")")
                    .font(TypeRole.secondary.font.weight(.semibold))
                    .foregroundStyle(InkTone.ink.color)
            }
            // Borderless, so a tap on the switch beside it does not also open the entry.
            .buttonStyle(.borderless)
            // No opening an entry, and its editor, while a scan or a replace is running.
            .disabled(busy)
            .accessibilityIdentifier("replace.entry.\(preview.id)")
            Spacer()
            Toggle(isOn: Binding(get: { preview.unticked.isEmpty },
                                 set: { model.setAllTicked($0, in: preview.id) })) {
                Text("Replace every place in this entry")
                    .font(TypeRole.label.font)
            }
            .labelsHidden()
            .disabled(busy)
            .accessibilityIdentifier("replace.all.\(preview.id)")
        }
    }

    private var findTerms: [String] {
        model.find.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    private func hitToggle(_ hit: ReplacementHit, in preview: ReplaceScreenModel.EntryPreview) -> some View {
        Toggle(isOn: Binding(get: { !preview.unticked.contains(hit.id) },
                             set: { model.setTicked($0, hit: hit.id, in: preview.id) })) {
            Text(hitText(hit))
                .font(TypeRole.reading.font)
                .foregroundStyle(InkTone.ink.color)
        }
        .disabled(busy)
        .accessibilityLabel("Replace \(hit.match) with \(trimmedReplacement): \(hit.before)\(hit.match)\(hit.after)")
        .accessibilityIdentifier("replace.hit.\(preview.id).\(hit.id)")
    }

    /// The context, the match struck through, the replacement in the accent ink, the context.
    private func hitText(_ hit: ReplacementHit) -> AttributedString {
        var match = AttributedString(hit.match)
        match.strikethroughStyle = .single
        match.foregroundColor = InkTone.inkSecondary.color
        var replacement = AttributedString(" " + trimmedReplacement)
        replacement.foregroundColor = InkTone.accent.color
        return AttributedString(hit.before) + match + replacement + AttributedString(hit.after)
    }

    @ViewBuilder
    private func blockedLines(_ blocked: [ReplaceScreenModel.EntryPreview]) -> some View {
        let readOnly = blocked.filter { $0.blocked == .skippedReadOnly }.count
        let editing = blocked.filter { $0.blocked == .skippedBeingEdited }.count
        VStack(alignment: .leading, spacing: 4) {
            if readOnly > 0 {
                Text("Cannot be changed: \(Self.entries(readOnly)) (read-only).")
            }
            if editing > 0 {
                Text("Being edited: \(Self.entries(editing)). Finish the edit, then preview again.")
            }
        }
        .font(TypeRole.footnote.font)
        .foregroundStyle(InkTone.inkSecondary.color)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("replace.blocked")
    }

    // MARK: Summary

    private func summarySection(_ summary: ReplaceScreenModel.Summary) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Replaced \(summary.replacedHits) in \(Self.entries(summary.replacedEntries)).")
                    .font(TypeRole.body.font.weight(.semibold))
                    .foregroundStyle(InkTone.ink.color)
                ForEach(Self.skipReasons(summary.skipped), id: \.reason) { line in
                    Text("\(line.reason): \(line.count)")
                        .font(TypeRole.footnote.font)
                        .foregroundStyle(InkTone.warning.color)
                }
                Text("Each entry keeps its earlier text in its revision history. To undo, replace the other way round.")
                    .font(TypeRole.footnote.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("replace.summary")
        }
        .listRowBackground(InkTone.paperInset.color)
    }

    /// One line per reason that occurred, in a fixed order.
    private static func skipReasons(_ skipped: [ReplaceResult]) -> [(reason: String, count: Int)] {
        func count(_ matches: (ReplaceOutcome) -> Bool) -> Int { skipped.filter { matches($0.outcome) }.count }
        let lines: [(String, Int)] = [
            ("Changed since the preview", count { $0 == .skippedChanged }),
            ("Being edited", count { $0 == .skippedBeingEdited }),
            ("Cannot be changed", count { $0 == .skippedReadOnly }),
            ("Could not be saved", count { if case .failed = $0 { true } else { false } }),
        ]
        return lines.filter { $0.1 > 0 }.map { (reason: $0.0, count: $0.1) }
    }

    // MARK: Corrections

    private var correctionsSection: some View {
        Section {
            ForEach(model.corrections) { correction in
                correctionRow(correction)
            }
            .onDelete { offsets in
                let doomed = offsets.map { model.corrections[$0] }
                Task { for correction in doomed { await model.forget(correction) } }
            }
        } header: {
            Text("Remembered corrections")
                .font(TypeRole.label.font)
                .foregroundStyle(InkTone.inkSecondary.color)
        }
        .listRowBackground(InkTone.paperInset.color)
    }

    /// A tap fills both fields and previews.
    private func correctionRow(_ correction: Correction) -> some View {
        Button {
            Task { await model.use(correction) }
        } label: {
            HStack {
                Text("\(correction.find) → \(correction.replacement)")
                    .font(TypeRole.body.font)
                    .foregroundStyle(InkTone.ink.color)
                Spacer()
                if let pending = model.pending[correction.id] {
                    Text("\(pending.hits) to review")
                        .font(TypeRole.secondary.font)
                        .foregroundStyle(InkTone.accent.color)
                }
            }
        }
        .disabled(busy)
        .accessibilityIdentifier("replace.correction.\(correction.id)")
        #if os(macOS)
        .contextMenu {
            Button("Delete", role: .destructive) {
                Task { await model.forget(correction) }
            }
        }
        #endif
    }

    static func entries(_ count: Int) -> String {
        count == 1 ? "1 entry" : "\(count) entries"
    }
}
