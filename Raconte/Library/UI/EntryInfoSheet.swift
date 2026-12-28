import SwiftUI

/// Task 5 (PR 2, ink & paper redesign, issue #55): one `⋯` sheet gathering everything
/// that used to be scattered across the entry detail body — journal, backdate, add
/// image, edit transcript, revision history, trash. All of these actions are
/// closures; this view owns no state and makes no write of its own. `EntryDetailView`
/// still owns every destination (editor push, backdate sheet, image picker, trash
/// confirmation) — this sheet only dismisses itself and asks the detail screen to open
/// them, via the `pendingInfoAction` dance documented there.
///
/// Presented from the ScrollView level in `EntryDetailView` — never from inside a
/// `Form`/`List` `Section` (repo memory: a `.sheet` attached to a `Section` silently
/// never presents on iOS 26).
///
/// Task 6 removed the old in-body sections this duplicated (journal/backdate/trash rows,
/// the "Capture Image…", edit and "Revision history…" buttons) —
/// this sheet is now their only home.
struct EntryInfoSheet: View {
    let item: EntryListItem
    /// A trashed entry: the sheet offers nothing that changes it.
    var readOnly: Bool = false
    let onJournal: () -> Void
    let onBackdate: () -> Void
    let onAddImage: () -> Void
    let onEditTranscript: () -> Void
    /// #105: nil hides the row — an entry with nothing to copy (no transcript text at
    /// all) gets no "Copy transcript" row rather than one that does nothing.
    let onCopyTranscript: (() -> Void)?
    let onRevisionHistory: () -> Void
    let onTrash: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// `"Recorded \(date) · \(duration)"`, or the origin's label in place of the duration
    /// for an entry with no audio ("Typed", "Photo", "Empty"). Pure, no `@State` or
    /// `Environment` reads, so a plain unit test pins the format without a
    /// view-inspection harness (same reasoning as `EntryDetailView.transcriptDisplay`).
    static func headerSubtitle(capturedAt: Date, durationSeconds: Double, origin: EntryOrigin) -> String {
        let dateText = capturedAt.formatted(date: .abbreviated, time: .shortened)
        let durationText = origin.label ?? CaptureCoordinator.formatDuration(durationSeconds)
        return "Recorded \(dateText) · \(durationText)"
    }

    /// The sheet's actions, in the order they are drawn. `.trash` is drawn apart, at the
    /// bottom.
    enum Row: Equatable {
        case journal, backdate, addImage, editTranscript, copyTranscript, revisionHistory, trash
    }

    static func rows(readOnly: Bool, canCopy: Bool) -> [Row] {
        let all: [Row] = [.journal, .backdate, .addImage, .editTranscript, .copyTranscript,
                          .revisionHistory, .trash]
        return all.filter { row in
            if row == .copyTranscript { return canCopy }
            return !readOnly
        }
    }

    var body: some View {
        let rows = Self.rows(readOnly: readOnly, canCopy: onCopyTranscript != nil)
        let listed = rows.filter { $0 != .trash }

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                header
                Spacer(minLength: 0)
                doneButton
            }
            .padding(20)

            Divider().overlay(InkTone.hairline.color)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(listed, id: \.self) { entry in
                    if entry != listed.first { hairline }
                    listRow(entry)
                }
            }

            Spacer(minLength: 24)

            if rows.contains(.trash) {
                trashRow
                    .padding(.bottom, 20)
            }
        }
        .padding(.horizontal, 4)
        .background(InkTone.paperInset.color)
        // Repo memory (container-identifier trap): an `.accessibilityIdentifier` on a
        // plain container silently overwrites every descendant's own identifier with
        // this same string — every row button below read back as 'detail.infoSheet'
        // instead of its own id until `.accessibilityElement(children: .contain)` was
        // added here, which tells the system this view is a CONTAINER of its
        // children's own elements rather than a candidate to flatten into one.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.infoSheet")
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private var backdateTrailingValue: String {
        guard item.isBackdated else { return "Not backdated" }
        return item.formattedEffectiveDate()
    }

    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(EntryDetailView.navigationTitleText(for: item))
                .font(TypeRole.headline.font)
                .foregroundStyle(InkTone.ink.color)

            Text(Self.headerSubtitle(capturedAt: item.capturedAt, durationSeconds: item.durationSeconds, origin: item.origin))
                .font(TypeRole.secondary.font)
                .foregroundStyle(InkTone.inkSecondary.color)

            if item.backdateWasDetected {
                Text("Detected from the recording")
                    .font(TypeRole.label.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
                    .accessibilityIdentifier("detail.detectedDate")
            }
        }
    }

    /// Closes the sheet and asks for nothing else. It is not one of `rows`: a read-only
    /// sheet has it too.
    private var doneButton: some View {
        Button { dismiss() } label: {
            // Under `.plain` the tap target is the label, so without the frame and the
            // shape it is the word alone.
            Text("Done")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
            .font(TypeRole.navigation.font)
            .foregroundStyle(InkTone.accent.color)
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("detail.infoSheet.done")
    }

    @ViewBuilder
    private func listRow(_ entry: Row) -> some View {
        switch entry {
        case .journal:
            row(systemImage: EntryAction.moveToJournal.systemImage, label: EntryAction.moveToJournal.title,
                trailingValue: item.journal?.name ?? "Unfiled",
                identifier: "detail.journalPicker", action: onJournal)
        case .backdate:
            row(systemImage: "calendar", label: "Backdate",
                trailingValue: backdateTrailingValue,
                identifier: "detail.backdateButton", action: onBackdate)
        case .addImage:
            row(systemImage: "photo.badge.plus", label: "Add Image…",
                trailingValue: nil,
                identifier: "entryDetail.images.captureButton", action: onAddImage)
        case .editTranscript:
            row(systemImage: EntryAction.edit.systemImage, label: EntryAction.edit.title,
                trailingValue: nil,
                identifier: "detail.editButton", action: onEditTranscript)
        case .copyTranscript:
            if let onCopyTranscript {
                row(systemImage: "doc.on.doc", label: "Copy transcript",
                    trailingValue: nil,
                    identifier: "detail.copyTranscriptButton", action: onCopyTranscript)
            }
        case .revisionHistory:
            row(systemImage: "clock.arrow.circlepath", label: "Revision history",
                trailingValue: nil,
                identifier: "detail.revisionHistoryButton", action: onRevisionHistory)
        case .trash:
            EmptyView()
        }
    }

    private var hairline: some View {
        Divider().overlay(InkTone.hairline.color).padding(.leading, 20)
    }

    private func row(systemImage: String, label: String, trailingValue: String?,
                     identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .foregroundStyle(InkTone.accent.color)
                    .frame(width: 22)
                Text(label)
                    .foregroundStyle(InkTone.ink.color)
                Spacer()
                if let trailingValue {
                    Text(trailingValue)
                        .foregroundStyle(InkTone.inkSecondary.color)
                }
                Image(systemName: "chevron.right")
                    .font(TypeRole.label.font)
                    .foregroundStyle(InkTone.inkSecondary.color)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var trashRow: some View {
        Button(action: onTrash) {
            HStack(spacing: 12) {
                Image(systemName: EntryAction.moveToTrash.systemImage)
                    .frame(width: 22)
                Text(EntryAction.moveToTrash.title)
                Spacer()
            }
            .foregroundStyle(InkTone.record.color)
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("detail.trashButton")
    }
}
