import SwiftUI

/// The launch landing (#108): journals as a bookshelf — face-out covers ranked by
/// capture activity, the rest as quiet spines — with the shared + in the toolbar.
/// Design doc: docs/plans/2026-08-29-home-bookshelf-design.md.
struct HomeView: View {
    let library: LibraryScreenModel
    let capture: CaptureScreenModel
    let onOpenJournal: (String) -> Void
    /// Opens the entry the +'s Write or Photo just made, with how its screen begins.
    let onCreateEntry: (String, EntryStart) -> Void
    /// The +'s Speak: shows Capture and starts recording.
    let onSpeak: () -> Void

    /// The blank entry could not be written, so there is nothing to open.
    @State private var createEntryFailed = false

    /// The face-out cover's width; its caption is capped to it (#170).
    private static let faceOutCoverWidth: CGFloat = 104

    private var shelf: HomeShelf {
        HomeShelf.make(journals: library.journals,
                       entries: library.allEntries,
                       faceOutLimit: 3)
    }

    var body: some View {
        VStack(spacing: 0) {
            if library.journals.isEmpty {
                recoveryBanners
                emptyInvitation
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        recoveryBanners
                        faceOutRow
                        spineList
                    }
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(InkTone.paper.color)
        .navigationTitle("Raconte")
        .toolbar {
            ToolbarItem {
                NewEntryMenu(target: newEntryTarget,
                             idPrefix: "home",
                             onWrite: { createEntry(.writing) },
                             onPhoto: { createEntry(.addingPhoto) },
                             onSpeak: onSpeak)
            }
        }
        .alert("Couldn’t create a new entry", isPresented: $createEntryFailed) {
            Button("OK") { createEntryFailed = false }
        } message: {
            Text("The change didn’t save. Try again.")
        }
    }

    /// Home is not a journal, so a new entry goes into the last-used one. Computed on every
    /// read, never stored, so a renamed or deleted journal is seen at once.
    private var newEntryTarget: NewEntryTarget {
        NewEntryTarget.resolve(scopeJournal: nil, lastUsedJournalID: capture.selectedJournalID,
                               journals: library.journals)
    }

    /// Makes a blank entry in the journal the menu names and opens it with `start`.
    private func createEntry(_ start: EntryStart) {
        let journalID = newEntryTarget.journalID
        Task {
            if let captureID = await library.createBlankEntry(journalID: journalID) {
                onCreateEntry(captureID, start)
            } else {
                createEntryFailed = true
            }
        }
    }

    /// #108: crash-recovery banners, shown here since Home is now the launch root and
    /// recovery must not depend on ever visiting capture. Since #118 §3 this is the
    /// ONLY place they render — `CaptureView` no longer has a recovery-banner region at
    /// all. Reads `capture.visibleRecovered`/`capturesRoot`/`keep`/`delete` straight off
    /// the same `CaptureScreenModel` instance capture uses, so there is one recovery
    /// list, not two. `RecoveryBanner` is styled for the near-black studio (white text,
    /// `.orange` tint) — illegible on paper — so it is wrapped in a dark card here
    /// rather than restyled at the shared-view level (spec ruling). No auto-jump to
    /// capture: the banner is the whole treatment.
    @ViewBuilder
    private var recoveryBanners: some View {
        ForEach(capture.visibleRecovered) { rec in
            RecoveryBanner(recording: rec,
                           capturesRoot: capture.capturesRoot,
                           onKeep: { capture.keep(rec.captureID) },
                           onDelete: { capture.delete(rec.captureID) })
                .padding(12)
                .background(InkTone.studio.color,
                           in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .environment(\.colorScheme, .dark)
                .padding(.horizontal, 24)
        }
    }

    private var faceOutRow: some View {
        HStack(spacing: 14) {
            ForEach(shelf.faceOut) { journal in
                Button {
                    onOpenJournal(journal.id)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        faceOutCover(for: journal)
                        Text(journal.name)
                            .font(TypeRole.journalTitle.font)
                            .foregroundStyle(InkTone.ink.color)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: Self.faceOutCoverWidth, alignment: .leading)
                        if let last = shelf.lastActivity[journal.id] {
                            Text(last, format: .relative(presentation: .named))
                                .font(.system(size: TypeScale.homeRelativeTime))
                                .foregroundStyle(InkTone.inkSecondary.color)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.cover.\(journal.id)")
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func faceOutCover(for journal: Journal) -> some View {
        // Cover art or the placeholder treatment — lifted from `JournalCoverThumbnail`
        // (`Raconte/Library/UI/JournalCoverImage.swift`), which renders nothing when
        // there's no cover data or it fails to decode, rather than a broken silhouette.
        if let data = library.journalCovers[journal.id], let image = JournalCoverThumbnail.decode(data) {
            image
                .resizable()
                .scaledToFill()
                .frame(width: Self.faceOutCoverWidth, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(InkTone.paperInset.color)
                .frame(width: Self.faceOutCoverWidth, height: 132)
        }
    }

    @ViewBuilder
    private var spineList: some View {
        if !shelf.spines.isEmpty {
            VStack(spacing: 0) {
                ForEach(shelf.spines) { journal in
                    Button {
                        onOpenJournal(journal.id)
                    } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(InkTone.accent.color.opacity(0.55))
                                .frame(width: 3, height: 20)
                            Text(journal.name)
                                .font(TypeRole.journalTitle.font)
                                .foregroundStyle(InkTone.ink.color)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: TypeScale.homeChevron))
                                .foregroundStyle(InkTone.inkSecondary.color)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.spine.\(journal.id)")
                    .overlay(alignment: .bottom) {
                        Divider().overlay(InkTone.hairline.color)
                    }
                }
            }
        }
    }

    private var emptyInvitation: some View {
        VStack(spacing: 14) {
            Text("Begin your first entry.")
                .font(.system(size: TypeScale.homeEmptyTitle, design: .serif))
                .foregroundStyle(InkTone.ink.color)
            Text("Your journals will appear here.")
                .font(.system(size: TypeScale.homeEmptyBody))
                .foregroundStyle(InkTone.inkSecondary.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
