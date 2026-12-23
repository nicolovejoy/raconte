import Foundation
import Observation

/// What Fix a Name reads and writes through. `LibraryScreenModel` conforms.
@MainActor
protocol ReplaceLibrary: BulkReplaceStore {
    /// Every entry not in the trash, in the library's order.
    var replaceableEntries: [EntryListItem] { get }
    /// Re-reads the library, which also brings the search index up to date. A replace asks
    /// for one after it changed anything, since the draft path it writes through does not.
    @discardableResult
    func rescan() async -> Bool
}

/// The model behind the Fix a Name sheet (#219): one misspelling, one right spelling, a
/// read-only preview of every whole-word hit in the library, and one replace of all of them.
/// Made fresh each time the sheet opens.
@MainActor @Observable
final class FixNameModel: Identifiable {
    struct EntryPreview: Identifiable, Equatable {
        /// The capture id.
        let id: String
        let item: EntryListItem
        let revisionID: String
        let text: String
        let hits: [ReplacementHit]
    }

    struct Summary: Equatable {
        var replacedHits = 0
        var replacedEntries = 0
        /// Previewed entries that were not replaced: edited since, being edited, or not saved.
        var skippedEntries = 0
    }

    enum Phase: Equatable {
        case idle, scanning, previewing, applying, done(Summary)
    }

    /// Any change drops the preview, so a preview never describes other strings than the
    /// ones about to be written.
    var wrong: String {
        didSet { if wrong != oldValue { invalidatePreview() } }
    }
    var right = "" {
        didSet { if right != oldValue { invalidatePreview() } }
    }
    private(set) var phase: Phase = .idle
    /// Entries that a replace would change, in library order.
    private(set) var previews: [EntryPreview] = []
    /// Entries with a hit that a replace leaves alone: read-only, or open in the editor.
    private(set) var blockedEntries = 0

    private let library: any ReplaceLibrary
    private let clock: () -> Date
    /// Bumped by every preview and every change of either field; a scan that finishes under
    /// an older value is dropped. Same pattern as `SearchScreenModel`.
    private var generation = 0

    init(library: any ReplaceLibrary, wrong: String = "", clock: @escaping () -> Date = Date.init) {
        self.library = library
        self.wrong = wrong
        self.clock = clock
    }

    /// While a scan or a replace runs, nothing that would start another can be touched.
    var busy: Bool { phase == .scanning || phase == .applying }

    var hitCount: Int { previews.reduce(0) { $0 + $1.hits.count } }

    var canPreview: Bool { !busy && !Self.trimmed(wrong).isEmpty && !trimmedRight.isEmpty }

    var canReplace: Bool { phase == .previewing && !previews.isEmpty }

    /// Whitespace around a name is never meant; the preview and the write both use this, so
    /// the hits always match what is written.
    var trimmedRight: String { Self.trimmed(right) }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One chain snapshot per entry; keeps the entries with at least one hit.
    func preview() async {
        guard canPreview else { return }
        invalidatePreview()
        let generation = self.generation
        phase = .scanning

        var found: [EntryPreview] = []
        var blocked = 0
        for item in library.replaceableEntries {
            let snapshot = await library.chainSnapshot(for: item.captureID)
            guard generation == self.generation else { return }
            guard let revisionID = snapshot.currentRevisionID else { continue }
            let hits = ReplacementFinder.hits(in: snapshot.currentText, find: wrong, replacement: trimmedRight,
                                              structured: snapshot.currentTextIsStructured)
            guard !hits.isEmpty else { continue }
            guard snapshot.editability == .editable, snapshot.openDraft == nil else {
                blocked += 1
                continue
            }
            found.append(EntryPreview(id: item.captureID, item: item, revisionID: revisionID,
                                      text: snapshot.currentText, hits: hits))
        }
        previews = found
        blockedEntries = blocked
        phase = .previewing
    }

    /// Writes every previewed hit, rescans the library when anything changed, ends in `.done`.
    func replace() async {
        guard canReplace else { return }
        let replacement = trimmedRight
        let entries = previews.map {
            EntryReplacement(captureID: $0.id, revisionID: $0.revisionID, text: $0.text, hits: $0.hits)
        }
        phase = .applying

        var summary = Summary()
        for result in await BulkReplacer.apply(entries, replacement: replacement, store: library, now: clock) {
            if case .replaced(let count) = result.outcome {
                summary.replacedHits += count
                summary.replacedEntries += 1
            } else {
                summary.skippedEntries += 1
            }
        }
        if summary.replacedEntries > 0 {
            await library.rescan()
        }
        previews = []
        blockedEntries = 0
        phase = .done(summary)
    }

    /// Drops the preview and supersedes any scan in flight. A running replace keeps its
    /// phase: it writes the strings it started with.
    private func invalidatePreview() {
        guard phase != .applying else { return }
        generation &+= 1
        previews = []
        blockedEntries = 0
        phase = .idle
    }
}
