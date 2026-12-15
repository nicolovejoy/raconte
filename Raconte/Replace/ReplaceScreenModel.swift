import Foundation
import Observation
import os

/// What the find and replace screen reads and writes through. `LibraryScreenModel` conforms.
@MainActor
protocol ReplaceLibrary: BulkReplaceStore {
    /// Every entry not in the trash, in the library's order.
    var replaceableEntries: [EntryListItem] { get }
    /// Re-reads the library, which also brings the search index up to date. A replace asks
    /// for one after it changed anything, since the draft path it writes through does not.
    @discardableResult
    func rescan() async -> Bool
}

/// The model behind the find and replace screen: a preview of every whole-word hit across
/// the library, per-hit ticks, the replace itself, and the remembered corrections with a
/// count of what each would still change.
@MainActor @Observable
final class ReplaceScreenModel {
    struct EntryPreview: Identifiable, Equatable {
        /// The capture id.
        let id: String
        let item: EntryListItem
        let revisionID: String
        let text: String
        let hits: [ReplacementHit]
        /// Hit ids the owner unticked.
        var unticked: Set<Int>
        /// `.skippedReadOnly` or `.skippedBeingEdited` when the entry cannot be written, else nil.
        let blocked: ReplaceOutcome?

        var tickedHits: [ReplacementHit] {
            blocked == nil ? hits.filter { !unticked.contains($0.id) } : []
        }
    }

    struct Summary: Equatable {
        var replacedHits: Int
        var replacedEntries: Int
        /// Every entry handed to the write path that was not replaced, in order.
        var skipped: [ReplaceResult]
    }

    struct Pending: Equatable {
        var hits: Int
        var entries: Int
    }

    enum Phase: Equatable {
        case idle, scanning, previewing, applying, done(Summary)
    }

    /// Any change drops the preview, so a preview never describes other strings than the
    /// ones about to be applied. While a replace runs, a change is kept but the phase stays
    /// `.applying`; the replace writes the strings it started with.
    var find = "" {
        didSet { if find != oldValue, !isApplying { invalidatePreview() } }
    }
    var replacement = "" {
        didSet { if replacement != oldValue, !isApplying { invalidatePreview() } }
    }
    var remember = true
    private(set) var phase: Phase = .idle
    private(set) var previews: [EntryPreview] = []
    /// Newest first, as the store returns them.
    private(set) var corrections: [Correction] = []
    /// By `Correction.id`. A correction with nothing left to change has no key.
    private(set) var pending: [String: Pending] = [:]

    private let library: any ReplaceLibrary
    private let store: CorrectionsStore
    private let clock: () -> Date
    /// Bumped by every preview and every change of `find` or `replacement`; a preview scan
    /// that finishes under an older value is dropped. Same pattern as `SearchScreenModel`.
    private var previewGeneration = 0
    /// The same, for the pending-count scan of `arrived()`.
    private var pendingGeneration = 0
    /// True for the whole of `replace()`. Refuses a second replace, a preview and `use`, so
    /// two replaces never race on one entry's revision check and draft write.
    private var isApplying = false

    private static let log = Logger(subsystem: "org.pianohouseproject.raconte", category: "replace")

    init(library: any ReplaceLibrary, corrections: CorrectionsStore, clock: @escaping () -> Date = Date.init) {
        self.library = library
        self.store = corrections
        self.clock = clock
    }

    var pendingTotal: Int { pending.values.reduce(0) { $0 + $1.hits } }

    /// Hits that a replace would write: ticked, in entries that are not blocked.
    var tickedHitCount: Int { previews.reduce(0) { $0 + $1.tickedHits.count } }

    var tickedEntryCount: Int { previews.filter { !$0.tickedHits.isEmpty }.count }

    var canReplace: Bool {
        !isApplying && phase == .previewing && !trimmedReplacement.isEmpty && tickedHitCount > 0
    }

    /// Whitespace around the replacement is never meant; the preview and the write both use
    /// this, so the hits always match what is written.
    private var trimmedReplacement: String {
        replacement.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Corrections

    /// Loads the corrections and recounts what each would still change, in one scan of the
    /// library. Only entries that are editable with no open draft count. With no corrections
    /// there is nothing to count, and no chain is read.
    func arrived() async {
        pendingGeneration &+= 1
        let generation = pendingGeneration
        let loaded = await store.all()
        corrections = loaded
        guard !loaded.isEmpty else {
            if generation == pendingGeneration { pending = [:] }
            return
        }

        var counts: [String: Pending] = [:]
        for item in library.replaceableEntries {
            let snapshot = await library.chainSnapshot(for: item.captureID)
            guard snapshot.editability == .editable, snapshot.openDraft == nil else { continue }
            for correction in loaded {
                let hits = ReplacementFinder.hits(in: snapshot.currentText, find: correction.find,
                                                  replacement: correction.replacement).count
                guard hits > 0 else { continue }
                var count = counts[correction.id] ?? Pending(hits: 0, entries: 0)
                count.hits += hits
                count.entries += 1
                counts[correction.id] = count
            }
        }
        guard generation == pendingGeneration else { return }
        pending = counts
    }

    /// Fills both fields and previews.
    func use(_ correction: Correction) async {
        guard !isApplying else { return }
        find = correction.find
        replacement = correction.replacement
        await preview()
    }

    func forget(_ correction: Correction) async {
        do {
            try await store.forget(id: correction.id)
        } catch {
            Self.log.notice("could not forget a correction: \(String(describing: type(of: error)), privacy: .public)")
        }
        corrections = await store.all()
        pending[correction.id] = nil
    }

    // MARK: - Preview

    /// One chain snapshot per replaceable entry; entries with at least one hit, in library
    /// order. A blocked entry is shown, never written.
    func preview() async {
        guard !isApplying else { return }
        let generation = invalidatePreview()
        let find = self.find
        let replacement = trimmedReplacement
        guard !find.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        phase = .scanning

        var found: [EntryPreview] = []
        for item in library.replaceableEntries {
            let snapshot = await library.chainSnapshot(for: item.captureID)
            guard generation == previewGeneration else { return }
            guard let revisionID = snapshot.currentRevisionID else { continue }
            let hits = ReplacementFinder.hits(in: snapshot.currentText, find: find, replacement: replacement)
            guard !hits.isEmpty else { continue }
            let blocked: ReplaceOutcome? = snapshot.editability != .editable ? .skippedReadOnly
                : snapshot.openDraft != nil ? .skippedBeingEdited : nil
            found.append(EntryPreview(id: item.captureID, item: item, revisionID: revisionID,
                                      text: snapshot.currentText, hits: hits, unticked: [],
                                      blocked: blocked))
        }
        guard generation == previewGeneration else { return }
        previews = found
        phase = .previewing
    }

    func setTicked(_ ticked: Bool, hit: Int, in captureID: String) {
        guard let index = previews.firstIndex(where: { $0.id == captureID }),
              previews[index].hits.contains(where: { $0.id == hit }) else { return }
        if ticked {
            previews[index].unticked.remove(hit)
        } else {
            previews[index].unticked.insert(hit)
        }
    }

    func setAllTicked(_ ticked: Bool, in captureID: String) {
        guard let index = previews.firstIndex(where: { $0.id == captureID }) else { return }
        previews[index].unticked = ticked ? [] : Set(previews[index].hits.map(\.id))
    }

    // MARK: - Replace

    /// Writes the ticked hits of every unblocked preview, remembers the correction when
    /// `remember` is on and anything was replaced, rescans the library when anything was
    /// replaced, recounts, and ends in `.done`.
    func replace() async {
        guard canReplace else { return }
        let find = self.find
        let replacement = trimmedReplacement
        let entries = previews.map {
            EntryReplacement(captureID: $0.id, revisionID: $0.revisionID, text: $0.text, hits: $0.tickedHits)
        }
        phase = .applying
        isApplying = true
        defer { isApplying = false }

        let results = await BulkReplacer.apply(entries, replacement: replacement, store: library, now: clock)
        var summary = Summary(replacedHits: 0, replacedEntries: 0, skipped: [])
        for result in results {
            if case .replaced(let count) = result.outcome {
                summary.replacedHits += count
                summary.replacedEntries += 1
            } else {
                summary.skipped.append(result)
            }
        }

        if remember, summary.replacedHits > 0 {
            do {
                let correction = try await store.remember(find: find, replacement: replacement, now: clock())
                try await store.markApplied(id: correction.id, now: clock())
            } catch {
                Self.log.notice("could not remember a correction: \(String(describing: type(of: error)), privacy: .public)")
            }
        }

        if summary.replacedEntries > 0 {
            await library.rescan()
        }
        await arrived()
        invalidatePreview()
        phase = .done(summary)
    }

    /// Drops the preview and supersedes any scan in flight.
    @discardableResult
    private func invalidatePreview() -> Int {
        previewGeneration &+= 1
        previews = []
        phase = .idle
        return previewGeneration
    }
}
