import Foundation

/// One entry's part of a find and replace, as previewed.
struct EntryReplacement: Sendable, Equatable {
    let captureID: String
    /// `currentRevisionID` when previewed. A different one at apply time skips the entry.
    let revisionID: String
    /// `currentText` when previewed; the text `hits` were computed from.
    let text: String
    /// Only the ticked hits.
    let hits: [ReplacementHit]
}

enum ReplaceOutcome: Sendable, Equatable {
    case replaced(count: Int)
    /// The current revision is no longer the previewed one.
    case skippedChanged
    /// An open draft exists.
    case skippedBeingEdited
    case skippedReadOnly
    case failed(String)
}

struct ReplaceResult: Sendable, Equatable {
    let captureID: String
    let outcome: ReplaceOutcome
}

/// The editor's store plus the guarded draft write find and replace needs. The editor
/// keeps calling the unguarded `writeDraft(captureID:text:now:)`.
protocol BulkReplaceStore: TranscriptEditorStore {
    /// Writes the draft only if no draft exists and the chain's current revision is
    /// `expectedParentID`, checked and written in one step. Throws
    /// `TranscriptRevisionStoreError.draftInProgress` or `.currentRevisionChanged` otherwise.
    func writeDraft(captureID: String, text: String, now: Date, expectedParentID: String) async throws
}

/// The write path of find and replace: one ordinary edit revision per entry, through the
/// same draft path the transcript editor uses, closed with `.bulkReplace`.
@MainActor
enum BulkReplacer {
    /// Sequential, in order. An entry with no ticked hits is left out of the result. One
    /// entry's failure never stops the rest.
    static func apply(_ entries: [EntryReplacement], replacement: String,
                      store: any BulkReplaceStore, now: () -> Date) async -> [ReplaceResult] {
        var results: [ReplaceResult] = []
        for entry in entries where !entry.hits.isEmpty {
            let outcome = await apply(entry, replacement: replacement, store: store, now: now)
            results.append(ReplaceResult(captureID: entry.captureID, outcome: outcome))
        }
        return results
    }

    private static func apply(_ entry: EntryReplacement, replacement: String,
                              store: any BulkReplaceStore, now: () -> Date) async -> ReplaceOutcome {
        // The cheap early skips. The guarded write below repeats the draft and revision
        // checks atomically, for anything that lands after this snapshot.
        let snapshot = await store.chainSnapshot(for: entry.captureID)
        guard snapshot.editability == .editable else { return .skippedReadOnly }
        if snapshot.openDraft != nil { return .skippedBeingEdited }
        if await store.openDraft(for: entry.captureID) != nil { return .skippedBeingEdited }
        guard snapshot.currentRevisionID == entry.revisionID else { return .skippedChanged }

        let newText = ReplacementFinder.apply(to: entry.text, hits: entry.hits, replacement: replacement)
        do {
            try await store.writeDraft(captureID: entry.captureID, text: newText, now: now(),
                                       expectedParentID: entry.revisionID)
            try await store.closeDraft(captureID: entry.captureID, reason: .bulkReplace, now: now())
        } catch TranscriptRevisionStoreError.draftInProgress {
            return .skippedBeingEdited
        } catch TranscriptRevisionStoreError.currentRevisionChanged {
            return .skippedChanged
        } catch {
            return .failed(error.localizedDescription)
        }
        return .replaced(count: entry.hits.count)
    }
}
