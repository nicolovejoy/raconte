import Foundation
import UniformTypeIdentifiers
import os

/// Model-to-model rescan notification (#62, nav redesign §5.1). `CaptureScreenModel`
/// conforms so `LibraryScreenModel.rescan()` can tell it directly that the world may
/// have changed — no view, no `.onChange`, in the loop. "A receipt whose entry left the
/// library is cleared" becomes a model invariant that holds regardless of what is
/// mounted, rather than a fact only true while `CaptureView` happens to be on screen.
@MainActor
protocol LibraryRescanObserver: AnyObject {
    func libraryDidRescan()
}

/// Whether a journal can be deleted, as of the last scan (#82). Replaces a plain boolean
/// for this purpose: some blockers are worthless captures `deleteJournal` can resolve on
/// its own demand, and lumping them in with genuinely hard blockers is exactly the
/// "worthless capture blocks deletion until next launch" defect this type exists to fix.
/// See `LibraryScreenModel.emptinessVerdict(forJournal:)` for the full decision.
enum JournalEmptinessVerdict: Equatable {
    /// Nothing here — deletable, no resolution needed.
    case empty
    /// Blocked, and `deleteJournal` must not attempt to clear it itself: a real entry, an
    /// unreadable sidecar somewhere in the corpus, or a skipped capture that might be the
    /// one actively recording (including "might be" because the probe is unattached).
    case blockedHard
    /// Blocked only by worthless-looking `SkippedCapture`s, each PROVABLY not the active
    /// capture (probe attached, ids differ). `deleteJournal` may resolve these through
    /// the real recovery machinery and re-check; nothing else may act on this case.
    case blockedResolvable(captureIDs: [String])
}

/// Composition + orchestration for the library and entry-detail screens (M3 T4).
///
/// Constraints this shape exists to hold:
/// - ONE `JournalStore` / `EntryMetadataStore` pair for both screens — two actors over
///   the same file do not serialize with each other (T1).
/// - Entry detail is not a separate model; it edits through this one, so a reassignment
///   made there is visible to the list without a second store racing the first.
/// - Every filter change re-scans disk instead of re-filtering a cache: at dogfood scale
///   the scan is milliseconds, and a cache is one more place for the list to disagree
///   with what an edit just wrote (M3 plan, "architecture stance").
@MainActor
@Observable
final class LibraryScreenModel {
    nonisolated let capturesRoot: URL
    private let scanner: LibraryScanner
    private let sweeper: TrashSweeper
    /// Backs both permanent-delete paths this model owns (Delete Now). The 30-day sweep
    /// has its own, built the same way, inside `TrashSweeper` (#25).
    private let remover: StagedRemover
    /// Not private (M3 T5): `CaptureScreenModel` uses **these** instances rather than
    /// building its own pair over the same files. Two `EntryMetadataStore` actors do not
    /// serialize with each other, so a backdate written from the detail screen and a
    /// journal write from the capture screen were a read-modify-write race with a lost
    /// update in it. One actor per file, app-wide, is the whole point of the type.
    let journalStore: JournalStore
    let entryMetadataStore: EntryMetadataStore
    let journalCoverStore: JournalCoverStore
    /// One `TranscriptRevisionStore` for the whole app (T6c), same reasoning as
    /// `entryMetadataStore`: `CaptureScreenModel` reads THIS instance rather than
    /// building its own over the same `capturesRoot`.
    let revisionStore: TranscriptRevisionStore
    /// Image capture plan Task 3. Same "one instance app-wide over `capturesRoot`"
    /// reasoning as `entryMetadataStore`/`revisionStore` above, though nothing else
    /// currently builds a second `ImageStore` over the same tree — kept for parity so a
    /// future caller doesn't reach for its own.
    let imageStore: ImageStore

    private(set) var items: [EntryListItem] = []
    /// Everything in the trash, across every journal and independent of `journalScope`
    /// (M3 T5). Not journal-scoped on purpose: the owner deletes an entry, then goes
    /// looking for it — making him first recall which journal it was filed in is how a
    /// recoverable entry reads as gone.
    private(set) var trashed: [EntryListItem] = []

    /// Swipe-to-trash's undo window (#83). An id here is ALREADY trashed on disk — the row
    /// stays in `items` for the window so a tap can restore it; `rescan()` is what keeps it
    /// there. The timer that closes the window is `lingerTasks`, held on this model and
    /// never on a view, per the capture-screen rule.
    private var trashLinger: TrashLinger
    private var lingerTasks: [String: Task<Void, Never>] = [:]
    /// Bumped once per window that closes with the entry still trashed — the view's haptic
    /// trigger. Never bumped by an undo.
    private(set) var trashCompletions = 0
    private let trashLingerWindow: Duration
    /// Every non-trashed entry, across every journal, independent of `journalScope` —
    /// the source `dateRange(forJournal:)` derives from, since it doesn't want the
    /// current filter's narrowing (issue #14 part 2).
    private(set) var allEntries: [EntryListItem] = []
    private(set) var journals: [Journal] = []
    /// Cover JPEG bytes by journal id (issue #14 part 3), for whichever journals have
    /// one. Reloaded on every `rescan()` alongside `journals` — the chips and the
    /// capture header both read this rather than hitting the store themselves, the same
    /// "one scan, multiple derived lists" shape `items`/`trashed` already use.
    private(set) var journalCovers: [String: Data] = [:]
    /// The one date line per journal (#67 item 3), journal id -> `dateLine(forJournal:)`'s
    /// answer — absent for a journal with nothing to say (see `JournalDateLine.text`).
    /// Recomputed once per `rescan()` from a SINGLE grouped pass over `allEntries`
    /// (`Dictionary(grouping:by:)`), not per-journal-per-sidebar-body-eval: `dateLine`
    /// used to re-filter the WHOLE of `allEntries` for every journal on every call, which
    /// `SidebarView.rows` did once per journal on every body evaluation —
    /// O(journals × allEntries) work the sidebar paid even while nothing changed.
    /// `rescan()` is the only writer of `allEntries`/`journals` on this model (checked:
    /// `private(set)`, both assigned only there), so it is the only place this needs
    /// rebuilding.
    private(set) var journalDateLines: [String: String] = [:]
    /// `journals.json` exists and did not decode. Rendered by `LibraryView`: without it
    /// every filed entry reads as having a dangling journal, with no way to tell why.
    private(set) var journalsUnreadable = false
    /// True from the first `rescan()` until the most recent one lands. Read by the view
    /// so an in-flight scan does not present itself as "no recordings yet".
    private(set) var isLoading = false
    /// Capture directories the scan produced no row for, and why.
    ///
    /// Surfaced only in DEBUG builds (`LibraryView`). The single reason recorded today —
    /// `.noDurableContent` — is a mis-tap or a mid-flight capture setup, so shipping
    /// chrome for it would be noise; but a silent skip is exactly how an entry
    /// disappears without anyone noticing, so the owner's own builds get to see the
    /// count rather than the scanner recording it for nobody.
    private(set) var skipped: [SkippedCapture] = []
    /// What the launch sweep did, once it has run (M3 T5). `nil` until then.
    ///
    /// Surfaced only in DEBUG, for `skipped`'s reason: a permanent deletion the owner
    /// asked for thirty days ago needs no announcement, but a sweep that keeps skipping
    /// the same directory — an unreadable sidecar, a removal that keeps failing — is a
    /// capture stuck in the trash forever, and nothing else would ever say so.
    private(set) var lastSweep: TrashSweepResult?

    var journalScope: JournalScope = .all

    /// WEAK. `CaptureScreenModel` holds `library` strongly; a strong back-reference here
    /// would be a retain cycle — and although both live for the app's lifetime in the
    /// running app, every test that builds a `CaptureScreenModel`/`LibraryScreenModel`
    /// pair (there are many) would leak one for the length of the test process.
    weak var rescanObserver: (any LibraryRescanObserver)?

    // MARK: Search index (#194)

    /// Nil until `attach(searchReconciler:)`; every build without an index leaves it nil.
    private var searchReconciler: (any SearchReconciling)?
    /// True from the moment a reconcile is scheduled until the last coalesced pass ends.
    private(set) var searchIndexing = false
    /// Moves after each pass that indexed or removed something, and only then: the signal
    /// "a query may now answer differently" that the search screen observes to re-run its
    /// visible query. A pass that changed nothing leaves it alone.
    private(set) var searchIndexRevision = 0
    private var reconcilePending = false
    private var reconcileRunning = false
    /// Set when a scan publishes. `attach` reconciles the published list only after this:
    /// before the first publish the entry lists are empty, and reconciling `[]` would
    /// remove every row from the index.
    private var searchScanPublished = false

    /// Attaching after a scan has published reconciles that list at once (no rescan, so
    /// nothing supersedes a scan in flight); attaching before the first publish does
    /// nothing and the launch scan reconciles.
    func attach(searchReconciler: any SearchReconciling) {
        self.searchReconciler = searchReconciler
        if searchScanPublished { scheduleSearchReconcile() }
    }

    /// One reconcile at a time; any number of requests during a run collapse into exactly
    /// one follow-up. The follow-up re-reads the entries when it starts, so it sees the
    /// latest scan.
    ///
    /// `.utility`, stated: a bare `Task` would inherit the priority of whoever published
    /// the scan (user-initiated for every UI-driven rescan), and the pass reads every entry
    /// even when nothing changed.
    private func scheduleSearchReconcile() {
        guard searchReconciler != nil else { return }
        if reconcileRunning { reconcilePending = true; return }
        reconcileRunning = true
        searchIndexing = true
        Task(priority: .utility) { [weak self] in await self?.runSearchReconcile() }
    }

    private func runSearchReconcile() async {
        defer { reconcileRunning = false; searchIndexing = false }
        repeat {
            reconcilePending = false
            // Trashed entries stay in `captures/<id>` until permanently removed, so they
            // are handed over too: restoring one must not need a reindex.
            let entries = (allEntries + trashed).map {
                SearchIndexer.Entry(
                    captureID: $0.captureID,
                    directory: SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: $0.captureID))
            }
            if let report = await searchReconciler?.reconcile(entries), report.changedTheIndex {
                searchIndexRevision += 1
            }
        } while reconcilePending
    }

    /// #82: whichever capture id `CaptureCoordinator.activeCaptureID` currently names,
    /// or `nil` when unattached. `@MainActor`, not `@Sendable` — honest about
    /// `activeCaptureID`'s real isolation rather than claiming this can be called from
    /// any thread; every caller below already runs on THIS actor, which is itself
    /// `@MainActor`, so no hop is needed. See `attachActiveCaptureProbe` for the
    /// fail-safe contract an absent probe carries.
    private var activeCaptureProbe: (@MainActor () -> String?)?

    /// Test-only injection seam (#82 task review fix). Invoked once per capture inside
    /// `resolveWorthlessBlockers`, between the active-capture recheck and that
    /// capture's fresh `DirectorySnapshot` gather. `nil` in every production path —
    /// `AppServices` never sets it, so production behavior is unchanged (the ordinary
    /// `await Task.yield()` still runs regardless of whether this is set). A test parks
    /// this on a `CheckedContinuation` (see `RaconteTests/LibraryScreenModelTests
    /// .ResolutionPark`), lands a competing disk write while parked, then releases —
    /// landing content deterministically in the window between the verdict and the
    /// per-capture read, which a same-process `Task.yield()` race could not reliably
    /// reach (see the #82 task report, "Attempts A and B", for why that was tried
    /// first and abandoned).
    var beforeResolutionHook: (@MainActor () async -> Void)?

    /// Bumped on entry to `rescan()` and checked before results are assigned. Three UI
    /// paths (`selectJournalScope`, `moveEntry`, `setBackdate`) each fire their own Task,
    /// so scans overlap and, unguarded, the *later-finishing* one wins rather than the
    /// later-started one — a filter change that resolves fast is then overwritten by the
    /// previous filter's results. Same precedent as `CaptureScreenModel.finishing`.
    private var scanGeneration = 0

    /// Guards `promoteCorpusOnce()` — the launch pass runs at most once per app launch
    /// (per model instance), never on every `rescan()`.
    private var corpusPromotionRan = false

    /// Guards `closeStaleDraftsOnce()` (T7 prereq #41), same reasoning as
    /// `corpusPromotionRan`: `closeStaleDraftIfNeeded` is individually idempotent, so
    /// this guard is a cost saver against a second `bootstrap()` re-walking the whole
    /// corpus, not a correctness one.
    private var staleDraftsClosedRan = false

    /// Guards `stampUnstampedHeadsOnce()` (T7 Task 3 fix round 2), same reasoning as
    /// `corpusPromotionRan`: `stampUnstampedHeads` is itself a no-op per-capture once
    /// a head is trustworthy, so this guard is a cost saver against a second
    /// `bootstrap()` re-walking the whole corpus, not a correctness one.
    private var headStampRan = false

    /// Nil everywhere sync is off — unit tests, the UI-test harness, and any build whose
    /// composition root refused to construct an engine. Matches `EntryMetadataStore`/
    /// `JournalStore`/`TranscriptRevisionStore`'s identical seam; this model needs its own
    /// copy because the image and delete paths it owns write outside those actors.
    private var syncHooks: (any SyncHooks)?

    /// Discards in progress, by capture id: a second `discardUntouchedEntry` for the same id
    /// waits on the first instead of racing it.
    private var discardsInFlight: [String: Task<Bool, Never>] = [:]

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    init(capturesRoot: URL, journalsContainerRoot: URL? = nil,
         trashLingerWindow: Duration = .seconds(2)) {
        self.trashLingerWindow = trashLingerWindow
        self.trashLinger = TrashLinger(window: Self.seconds(trashLingerWindow))
        self.capturesRoot = capturesRoot
        let containerRoot = journalsContainerRoot ?? AppContainer.containerRoot(capturesRoot: capturesRoot)
        self.scanner = LibraryScanner(capturesRoot: capturesRoot, containerRoot: containerRoot)
        self.sweeper = TrashSweeper(capturesRoot: capturesRoot, containerRoot: containerRoot)
        self.remover = StagedRemover(capturesRoot: capturesRoot, containerRoot: containerRoot)
        self.journalStore = JournalStore(containerRoot: containerRoot)
        self.entryMetadataStore = EntryMetadataStore(capturesRoot: capturesRoot)
        self.journalCoverStore = JournalCoverStore(containerRoot: containerRoot)
        self.revisionStore = TranscriptRevisionStore(capturesRoot: capturesRoot)
        self.imageStore = ImageStore(capturesRoot: capturesRoot)
    }

    /// Live composition root, matching `CaptureScreenModel.live()`'s captures root exactly
    /// — including its `RACONTE_UITEST_ID` harness redirect, via the same
    /// `UITestHarnessRoot` helper, so the library scans the tree the capture screen is
    /// actually writing to under UI test.
    static func live() -> LibraryScreenModel {
        #if DEBUG
        if let id = ProcessInfo.processInfo.environment["RACONTE_UITEST_ID"] {
            // Container root derived, not overridden — the harness keys the container
            // and `captures/` sits beneath it, exactly as in the shipping layout.
            let capturesRoot = UITestHarnessRoot.capturesRoot(id: id)
            // T7 Task 4.6: an entry with a real chain to edit, since nothing is ever
            // transcribed under the synthetic harness. No-op unless asked for.
            UITestEntrySeed.seedIfRequested(capturesRoot: capturesRoot)
            // Three more entries with real frame-bounded spans (two with a marker log,
            // one without), since the editor's fixture above is deliberately frameless.
            // The library tests that need several rows use them. No-op unless asked for.
            UITestMarkerEntrySeed.seedIfRequested(capturesRoot: capturesRoot)
            // Image capture plan Task 7: a blank entry with one real image already
            // attached, for the library-row-thumbnail and remove-round-trip UI tests.
            // No-op unless asked for.
            UITestImageSeed.seedIfRequested(capturesRoot: capturesRoot)
            // #81 Task 6: a complete entry whose entry.json is present but unreadable,
            // for the Trash screen's repair UI test. No-op unless asked for.
            UITestUnreadableEntrySeed.seedIfRequested(capturesRoot: capturesRoot)
            // Two entries with chosen text for the Fix a Name UI test.
            UITestReplaceSeed.seedIfRequested(capturesRoot: capturesRoot)
            // #83: the swipe-to-trash undo window is 2 s in production, which a UI test
            // cannot trust a loaded CI runner to act inside (four AX snapshots per half).
            // The test sets a longer one here; every other path keeps the default.
            if let ms = ProcessInfo.processInfo.environment["RACONTE_UITEST_TRASH_LINGER_MS"].flatMap({ Int($0) }) {
                return LibraryScreenModel(capturesRoot: capturesRoot,
                                          trashLingerWindow: .milliseconds(ms))
            }
            return LibraryScreenModel(capturesRoot: capturesRoot)
        }
        #endif
        return LibraryScreenModel(capturesRoot: CaptureScreenModel.defaultCapturesRoot())
    }

    /// Wires visibility into whichever capture is currently active, matching the
    /// `attach(syncHooks:)` idiom (`EntryMetadataStore`/`JournalStore`/`CaptureScreenModel`)
    /// — set once, after construction, from `AppServices.init`, the one place `library`
    /// and `capture.coordinator` coexist.
    ///
    /// **FAIL-SAFE DEFAULT (#82):** never calling this — a test, or a future composition
    /// root that forgets to wire it — must never make on-demand blocker resolution MORE
    /// aggressive than refusing outright. `emptinessVerdict(forJournal:)` treats an
    /// unattached probe as "the active capture is unknown" and refuses to resolve
    /// anything while a `SkippedCapture` blocks the journal — see that method.
    func attachActiveCaptureProbe(_ probe: @escaping @MainActor () -> String?) {
        activeCaptureProbe = probe
    }

    /// Wired after construction (M4), for the same reason `EntryMetadataStore.attach
    /// (syncHooks:)`/`JournalStore.attach(syncHooks:)`/`TranscriptRevisionStore.attach
    /// (syncHooks:)` are: the composition root builds this model before it can build
    /// the `SyncCoordinator` that conforms to `SyncHooks`.
    func attach(syncHooks: any SyncHooks) {
        self.syncHooks = syncHooks
    }

    var yearGroups: [EntryYearGroup] { EntryListItem.groupedByYear(items) }

    // MARK: - Scan

    /// Reloads journals and re-scans captures. **One** disk scan, unfiltered, with the
    /// three published lists derived from it in memory (M3 T5).
    ///
    /// It used to be up to two scans, and T5 would have made it three (list, recents,
    /// trash). `EntryListFilter.apply` is pure over `[EntryListItem]` and the scan itself
    /// is the expensive half — it reads and consolidates every capture's `live.jsonl` —
    /// so scanning the superset once and filtering it three ways is both cheaper and
    /// strictly more consistent: the list, the unfiltered superset and the trash count
    /// now always describe the same instant on disk.
    ///
    /// **Returns whether THIS scan published.** `false` means it was superseded — another
    /// `rescan()` started while this one was in flight, so this one assigned nothing and
    /// every published list still describes whatever the *winning* scan last left there,
    /// which may predate both. Every ordinary caller ignores the answer (hence
    /// `@discardableResult`): for a refresh, "someone else's newer scan won" is a better
    /// outcome, not a failure. A **destructive** caller must not ignore it — see
    /// `rescanUntilFresh(attempts:)`. Gate finding (Critical 1): without this, a scan whose
    /// result was discarded returned indistinguishably from one that published, so
    /// `deleteJournal`/`isJournalEmptyAfterRescan` evaluated emptiness against pre-scan
    /// state and orphaned real recordings.
    @discardableResult
    func rescan() async -> Bool {
        scanGeneration &+= 1
        let generation = scanGeneration
        isLoading = true

        // The scope is snapshotted here, before any suspension: this scan's results
        // belong to the filter that was current when it was asked for, not to whatever
        // a concurrent `selectJournalScope` has since set.
        let scope = journalScope

        // `nil` is an unreadable registry, `[]` a genuinely empty one. Collapsing them
        // with `try?` is the same mistake one level up from the store that draws the
        // line — the chips would silently show no journals over a registry that has them.
        let loadedJournals = try? await journalStore.list()
        #if DEBUG
        await UITestJournalCoverSeed.seedIfRequested(store: journalCoverStore,
                                                     journalIDs: (loadedJournals ?? []).displayOrdered.map(\.id))
        #endif
        var loadedCovers: [String: Data] = [:]
        for journal in loadedJournals ?? [] {
            if let data = await journalCoverStore.read(journalID: journal.id) {
                loadedCovers[journal.id] = data
            }
        }
        let result = await scanner.scan(filter: EntryListFilter(journal: .all, trash: .all))

        // A superseded scan publishes nothing, and leaves `isLoading` set — the scan
        // that overtook it is still running and owns clearing it.
        guard generation == scanGeneration else { return false }

        // Display order, not registry (insertion) order — issue #79.
        journals = (loadedJournals ?? []).displayOrdered
        journalCovers = loadedCovers
        journalsUnreadable = loadedJournals == nil || result.journalsUnreadable
        // A lingering swipe-to-trash row (#83) is already trashed on disk but holds its
        // place in the list for the undo window — so filter by scope with trash INCLUDED,
        // then drop the trashed rows that are not lingering. Same sort as before.
        items = EntryListFilter(journal: scope, trash: .all).apply(to: result.items)
            .filter { !$0.isTrashed || trashLinger.isLingering($0.captureID) }
        trashed = EntryListFilter(journal: .all, trash: .trashedOnly).apply(to: result.items)
        skipped = result.skipped
        allEntries = EntryListFilter(journal: .all, trash: .excludeTrashed).apply(to: result.items)

        // One grouped pass over `allEntries` for every journal's date line (#67 item 3),
        // instead of `dateLine(forJournal:)`'s old per-journal filter of the whole list.
        let entriesByJournal = Dictionary(grouping: allEntries, by: \.journalID)
        var lines: [String: String] = [:]
        for journal in journals {
            let derived = JournalDateRange.compute(from: entriesByJournal[journal.id] ?? [])
            if let line = JournalDateLine.text(span: journal.span, derived: derived) {
                lines[journal.id] = line
            }
        }
        journalDateLines = lines

        isLoading = false
        // Model-to-model, no view in the loop (#62, nav redesign §5.1). Placed after
        // every published assignment and after the superseded-scan guard above: the
        // observer's whole job is to compare a receipt against `allEntries`, so it must
        // never see a half-applied scan or one this model has already abandoned.
        rescanObserver?.libraryDidRescan()
        searchScanPublished = true
        scheduleSearchReconcile()
        return true
    }

    /// Rescan until one of OUR scans actually publishes, or give up. `true` means the
    /// published state is this call's own scan and nothing has landed on this actor since
    /// — the caller's very next statement, with no `await` between, reads state it can
    /// trust. `false` means every attempt was superseded, and the caller must **refuse**
    /// rather than read whatever is currently published: a destructive decision on
    /// unproven-fresh state is exactly how entries get orphaned.
    ///
    /// Bounded rather than unbounded: a livelock (something rescanning continuously) must
    /// end in a refusal, never in a spin. Three attempts is arbitrary but generous — each
    /// attempt loses only if another rescan *starts* inside its window, and the app's own
    /// rescans are event-driven, not periodic.
    ///
    /// `attempts` is a parameter solely so the give-up branch is directly testable
    /// (`attempts: 0` = "no fresh scan is obtainable"); production always takes the
    /// default via the two callers below.
    private func rescanUntilFresh(attempts: Int) async -> Bool {
        var remaining = attempts
        while remaining > 0 {
            remaining -= 1
            if await rescan() { return true }
        }
        return false
    }

    /// Derived, not stored — see `JournalDateRange`. `nil` for a journal with no
    /// (non-trashed) entries, including one that does not exist.
    func dateRange(forJournal journalID: String) -> JournalDateRange? {
        JournalDateRange.compute(from: allEntries.filter { $0.journalID == journalID })
    }

    /// The one date line for a journal, span-first. `SidebarView` and the journal header
    /// both read this rather than deciding for themselves. A lookup into
    /// `journalDateLines`, not a recompute — see that property's doc comment for why.
    func dateLine(forJournal journalID: String) -> String? {
        journalDateLines[journalID]
    }

    /// The one entry-count rule for a journal (#75): live entries filed under it, from
    /// `allEntries` — never `items`, which is scope-filtered and lags a scope change by
    /// one async rescan. `dateLine(forJournal:)` above is the same rule for the date.
    func entryCount(forJournal journalID: String) -> Int {
        allEntries.filter { $0.journalID == journalID }.count
    }

    func selectJournalScope(_ scope: JournalScope) async {
        journalScope = scope
        await rescan()
    }

    /// The current row for `captureID`, from the last scan — **independent of
    /// `journalScope`** (issue #32). `nil` means the capture is in none of the three
    /// lists: never scanned, or permanently deleted.
    ///
    /// Scope-independence is the whole point. This resolves a pushed navigation
    /// destination, and the ids that get pushed do not come from `items` alone: the
    /// post-stop receipt card pushes the just-captured entry's id directly, so an entry
    /// filed in another journal used to resolve nil and push a blank page, as did an
    /// entry moved out of the active filter while its detail screen was open.
    func item(_ captureID: String) -> EntryListItem? {
        items.first { $0.captureID == captureID }
            ?? allEntries.first { $0.captureID == captureID }
            ?? trashed.first { $0.captureID == captureID }
    }

    /// Live and trashed items whose `entry.json` sidecar could not be read (#81). Empty
    /// in a healthy archive. This is the same `.metadataUnreadable` degradation
    /// `emptinessVerdict(forJournal:)` already vetoes every journal's deletion over —
    /// surfaced here as its own list so a repair UI (Task 6) has something to act on.
    var unreadableEntries: [EntryListItem] {
        (allEntries + trashed).filter { $0.degradations.contains(.metadataUnreadable) }
    }

    /// Moves an unreadable-sidecar capture out of `captures/` into `quarantine/` and
    /// rescans (#81). Never deletes: the whole point is that audio is ground truth and
    /// an unreadable sidecar is not a reason to lose it. Throws whatever
    /// `StagedRemover.quarantine` throws — most usefully `.captureDirectoryMissing` if
    /// the row the caller acted from is already stale.
    func quarantineUnreadable(captureID: String) async throws {
        let remover = self.remover
        let name = try await Task.detached(priority: .userInitiated) {
            try remover.quarantine(captureID: captureID)
        }.value
        let quarantineURL = AppContainer.quarantineURL(containerRoot: remover.containerRoot, name: name)
        Logger(subsystem: "org.pianohouseproject.raconte", category: "library")
            .notice("library: quarantined \(captureID, privacy: .public) → \(quarantineURL.path, privacy: .public)")
        await rescan()
    }

    // MARK: - Entry edits (detail screen)

    /// Reassign an entry's journal. `nil` files it as unfiled. Returns `false` (and
    /// leaves the sidecar untouched) when the store throws — an unreadable/undecodable
    /// `entry.json`, or a write that fails on disk. The move never happened silently
    /// either way: the caller decides whether to tell the owner.
    @discardableResult
    func moveEntry(_ captureID: String, toJournal journalID: String?) async -> Bool {
        let succeeded = await moveEntryCore(captureID, toJournal: journalID)
        // #84 point 2: the detail screen's journal picker files an entry too — the same
        // shared chokepoint `CaptureScreenModel.enqueueEntryMetadataWrite` routes
        // through, so a still-provisional default filed into from here also promotes
        // and pushes rather than sitting invisible to CloudKit forever (review finding:
        // this call site was the gap an earlier version of the fix missed entirely).
        _ = await promoteProvisionalDefaultAfterEntrySave(
            journalStore: journalStore, journalID: journalID, entryWriteSucceeded: succeeded)
        await rescan()
        return succeeded
    }

    /// Set, change, or clear (`date == nil`) the backdate. `precision` is ignored when
    /// clearing — `EntryMetadata.effectivePrecision` is meaningless without a date, so
    /// there is nothing to reset it to. Returns `false` on a store failure OR when
    /// `EntryMetadata.setOriginalDate` refuses a future date — both are genuine "did not
    /// happen" outcomes now that `EntryMetadataStore.setOriginalDate` (T7 §7.1 nit) stops
    /// discarding that Bool and logs the rejected attempt instead. See `moveEntry` for
    /// the store-failure half.
    @discardableResult
    func setBackdate(_ captureID: String, to date: Date?, precision: DatePrecision = .day) async -> Bool {
        let calendar = Calendar.gregorianCurrent
        let partial = date.map { PartialDate(from: $0, precision: precision, calendar: calendar) }
        let succeeded: Bool
        do {
            succeeded = try await entryMetadataStore.setOriginalDate(partial, captureID: captureID)
        } catch {
            succeeded = false
        }
        await rescan()
        return succeeded
    }

    // MARK: - Images (image capture plan, Task 3)

    /// Adds one image to a capture. Returns `false` — sidecar/orig/thumbnail
    /// untouched — on any `ImageStore` failure (`.captureMissing`, `.invalidImage`, or
    /// a write error), same `Bool`-on-store-failure convention as `setBackdate`/
    /// `moveEntry`/`trashEntry`. Rescans unconditionally, matching those — a rescan is
    /// a pure re-read, never a write, so it costs nothing on the failure path and stays
    /// consistent with concurrent disk changes either way.
    ///
    /// **Fires `noteLocalChange(.image(...))` on success (final-review I2).** Without it
    /// the only producer that ever discovers a locally added image is
    /// `SyncPlanner.reconcile`, which runs once at `SyncCoordinator.live()` composition
    /// — so a photo added today would first reach the server at the NEXT APP LAUNCH.
    /// Fired unconditionally on every successful add, exactly as
    /// `TranscriptRevisionStore.append` fires `.revision`: push eligibility is not this
    /// method's business, it is `SyncRecordExchange.imageRecordToPush`'s (`isFinalized`
    /// + `entryCanBePushed`), which degrades an ineligible name to nil at exchange time.
    ///
    /// Fired HERE, from the local-add path, and never from `ImageStore.ingest` — the
    /// sync-inbound write path must never echo an arriving image back as a local change,
    /// or two devices would trade the same image's arrival forever (the property
    /// `TranscriptRevisionStore.ingestForeignRevision` and
    /// `JournalCoverStore.ingest` already state for their own writes).
    @discardableResult
    func addImage(_ captureID: String, data: Data, sourceUTType: String?) async -> Bool {
        let addedImageID: String?
        do {
            let sidecar = try await imageStore.addImage(captureID: captureID, data: data,
                                                        sourceUTType: sourceUTType)
            addedImageID = sidecar.id
        } catch {
            addedImageID = nil
        }
        if let addedImageID {
            await syncHooks?.noteLocalChange(.image(captureID: captureID, imageID: addedImageID))
        }
        await rescan()
        return addedImageID != nil
    }

    /// Removes one image. Idempotent, matching `ImageStore.removeImage` — already
    /// absent is not an error, so there is nothing to report false about.
    ///
    /// **Fires `noteLocalDelete(.image(...))` (final-review I1) AND
    /// `noteLocalDeleteFamily([.image(...)])` (residual-review fix — the entry-deletion
    /// precedent's `noteSyncDelete` pairs the two calls the same way for its own
    /// record's name).** `SyncPlanner.reconcile` deliberately never infers a delete
    /// from an artifact's absence from a scan (see its doc comment), so without the
    /// real delete the server record would survive forever — a wipe/resync or a newly
    /// paired device would refetch it and `SyncIngest.ingestImage` would write it back
    /// into `images/`, even though the confirmation dialog says "This can't be undone."
    /// The family call withdraws any save `addImage` queued moments earlier for this
    /// same image — an add-then-delete race — never left to an undocumented assumption
    /// that the engine internally dedupes a queued save against a queued delete for the
    /// same record.
    ///
    /// **Reach:** it stops the server record from being resurrected by a future
    /// refetch/wipe or a newly paired device, and it reaches a device that is already
    /// synced and stays live — the inbound consumer is
    /// `SyncRecordExchange.acceptRemoteImageDeletion` (#121), so a remote device
    /// removes its local copy when the deletion is fetched.
    /// Same placement as `trashEntry`/`purge`'s own delete hooks above.
    ///
    /// Fired unconditionally, matching the method's idempotence: `SyncCoordinator
    /// .noteLocalDelete`/`.noteLocalDeleteFamily` enqueue a CK delete, drop any pending
    /// save, and retire local bookkeeping, all of which are no-ops for a name the
    /// server never had.
    ///
    /// Like `addImage` above, this lives on the LOCAL path only — `ImageStore.ingest`
    /// and `SyncIngest`'s own removal handling never call it, so an inbound sync write
    /// can never echo back out as a local mutation.
    func removeImage(_ captureID: String, imageID: String) async {
        await imageStore.removeImage(captureID: captureID, imageID: imageID)
        let name = SyncRecordName.image(captureID: captureID, imageID: imageID)
        await syncHooks?.noteLocalDelete(name)
        await syncHooks?.noteLocalDeleteFamily([name])
        await rescan()
    }

    /// #121: the id a cropped replacement is filed under — the OLD image's ULID millisecond
    /// with fresh randomness, so once the old image is removed the replacement sorts into its
    /// slot in the ULID-ordered strip. No new sidecar field, no CloudKit schema change. An old
    /// id that does not parse mints at `now` (the image moves to the end; pinned, not expected).
    static func replacementImageID(for oldImageID: String, now: Date = Date()) -> String {
        ULID.make(now: ULID.timestamp(from: oldImageID) ?? now)
    }

    /// Replaces one image's bytes with `data` — a cropped/rotated version — by adding `data`
    /// as a NEW image at `replacementImageID(for:)` and then removing the old one through
    /// `removeImage` (which fires the real delete hooks). **Write-first:** a failed add returns
    /// false and removes nothing, so the owner's photo is never lost to a crop that could not
    /// be stored. Images are write-once in the store and immutable in sync, which is why this
    /// is add-then-remove rather than an overwrite under the same id.
    ///
    /// Hook order is add (`noteLocalChange(new)`) then delete (`noteLocalDelete(old)` +
    /// family), each fired by the method that did the write — same placement as `addImage`
    /// and `removeImage` above. One `rescan()` at the end (inside `removeImage`).
    func replaceImage(_ captureID: String, imageID oldImageID: String, data: Data) async -> Bool {
        let newImageID = Self.replacementImageID(for: oldImageID)
        do {
            _ = try await imageStore.addImage(captureID: captureID, data: data,
                                              sourceUTType: UTType.jpeg.identifier, imageID: newImageID)
        } catch {
            return false
        }
        await syncHooks?.noteLocalChange(.image(captureID: captureID, imageID: newImageID))
        await removeImage(captureID, imageID: oldImageID)
        return true
    }

    /// Thin pass-through to `ImageStore.images(captureID:)` — the async, actor-hopping
    /// counterpart to `EntryListItem.images` (which comes from the synchronous scan
    /// seam instead). Exists for a caller that wants a fresh read without waiting on a
    /// full rescan.
    func images(for captureID: String) async -> [ImageSidecar] {
        await imageStore.images(captureID: captureID)
    }

    /// Thin pass-through to `ImageStore.thumbnailData(captureID:imageID:)` — the
    /// model-mediated read path `EntryDetailView`'s images strip uses instead of
    /// reading `SegmentLayout` URLs off disk itself (Task 6 fix round 1: a view must
    /// never do that read directly, same rule `JournalCoverThumbnail` already follows
    /// for journal covers).
    ///
    /// **Self-heals a missing/corrupt thumbnail (final-review I4)**, which is the second
    /// half of the design doc's rule — "missing/corrupt thumbnail at read time degrades
    /// to a generic image placeholder AND queues a regenerate". A nil read means the
    /// thumbnail file is absent, unreadable, or not decodable as an image, all of which
    /// `ImageStore.regenerateThumbnailIfMissing` can repair from the `.orig` that is
    /// still on disk; only if THAT also fails does the caller get nil and degrade to the
    /// placeholder. One attempt per read, never a retry loop: an image whose original is
    /// itself gone returns nil every time, at the cost of one cheap stat per render.
    func thumbnailData(captureID: String, imageID: String) async -> Data? {
        if let data = await imageStore.thumbnailData(captureID: captureID, imageID: imageID) {
            return data
        }
        return await imageStore.regenerateThumbnailIfMissing(captureID: captureID, imageID: imageID)
    }

    /// Thin pass-through to `ImageStore.originalData(captureID:imageID:)` — the
    /// model-mediated read path the full-screen image viewer uses, same reasoning as
    /// `thumbnailData(captureID:imageID:)` above.
    func originalData(captureID: String, imageID: String) async -> Data? {
        await imageStore.originalData(captureID: captureID, imageID: imageID)
    }

    /// Mints a blank entry — no audio at all (design doc "Entry existence with no
    /// audio"). Delegates the actual manifest/sidecar shape and write to
    /// `BlankEntryMinter`, which is not `SegmentStore`/`CaptureCoordinator`-owned: see
    /// that type's doc comment. Returns the new captureID, or `nil` on any write
    /// failure. Rescans on success, same as every other mutator here. Notes the new entry
    /// as a local change on success, as `addImage` does its image, so the entry record
    /// does not wait for the next launch's reconcile.
    @discardableResult
    func createBlankEntry(journalID: String?) async -> String? {
        guard let captureID = BlankEntryMinter.create(capturesRoot: capturesRoot, journalID: journalID) else {
            return nil
        }
        await syncHooks?.noteLocalChange(.entry(captureID: captureID))
        // The entry is filed in `journalID` now, so a default journal nothing had used yet
        // has to be pushed with it. It stays pushed if the entry is then discarded untouched.
        _ = await promoteProvisionalDefaultAfterEntrySave(
            journalStore: journalStore, journalID: journalID, entryWriteSucceeded: true)
        await rescan()
        return captureID
    }

    // MARK: - Journal editing (journal-editing IA, Task 6)

    /// Renames a journal. Returns `false` (sidecar untouched) when the store throws — an
    /// empty/whitespace-only name or an id no longer in the registry (deleted underneath
    /// an open editor). Same shape as `moveEntry`: the caller alerts on `false`.
    @discardableResult
    func renameJournal(_ journalID: String, to name: String) async -> Bool {
        guard (try? await journalStore.rename(id: journalID, to: name)) != nil else {
            return false
        }
        await rescan()
        return true
    }

    /// Sets this journal's voice labels wholesale (empty dict clears both). Same
    /// false-on-store-failure shape as `renameJournal`.
    @discardableResult
    func setJournalVoiceLabels(_ journalID: String, labels: [String: String]) async -> Bool {
        guard (try? await journalStore.setVoiceLabels(id: journalID, labels: labels)) != nil else {
            return false
        }
        await rescan()
        return true
    }

    /// Sets (or clears, via `nil`) a journal's stored span (spec ruling 2). Same
    /// false-on-store-failure shape as `renameJournal`/`setJournalVoiceLabels`. The
    /// registry's own `setSpan` never rejects the span's shape — an inverted pair is
    /// refused earlier, by `JournalSpan.init` itself, and `JournalSpanEditor` never
    /// calls this with one — so the only failure reachable here is an id no longer in
    /// the registry.
    @discardableResult
    func setJournalSpan(_ journalID: String, span: JournalSpan?) async -> Bool {
        guard (try? await journalStore.setSpan(id: journalID, span: span)) != nil else {
            return false
        }
        await rescan()
        return true
    }

    /// The emptiness rule for journal deletion (#80, owner ruling 1): zero items AND
    /// zero trashed entries, from the last scan. A journal holding only a TRASHED entry
    /// is not empty — restoring that entry later would file it into a journal that no
    /// longer exists, so the guard must count `trashed`, not just `allEntries`.
    ///
    /// **Freshness obligation, load-bearing:** this reads `allEntries`/`trashed` AS OF
    /// THE LAST SCAN, not disk truth. That staleness is tolerable for every other
    /// `LibraryScreenModel` mutator (rename/`setSpan`/`setVoiceLabels` are non-destructive
    /// or reversible, so a stale read costs at worst a wasted write) but is NOT tolerable
    /// for a destructive caller: an entry that lands after the last scan — a background
    /// CKSyncEngine ingest arriving while a confirmation dialog sits open, for instance —
    /// would read as "empty" and get orphaned into a journal that no longer exists once
    /// deleted. **A plain `rescan()` immediately before calling this is NOT enough**
    /// (gate finding, Critical 1): a superseded scan publishes nothing, so `await
    /// rescan()` guarantees only that *a* scan ran, not that the state read afterwards is
    /// fresh. Any caller of this method for a destructive decision (`deleteJournal`
    /// below, and B2's sync-ingest delete path) MUST go through
    /// `rescanUntilFresh(attempts:)` and REFUSE when it returns `false` — see
    /// `isJournalEmptyAfterRescan` and `deleteJournal` for the shape. This method itself
    /// deliberately does not scan — it is a synchronous, cheap read of already-scanned
    /// state, kept exposed rather than buried inside `deleteJournal` so B2 can ask this
    /// exact question from the sync side without re-implementing scanning inside
    /// `SyncIngest`. The freshness obligation travels with the exposure.
    func isJournalEmpty(_ journalID: String) -> Bool {
        if case .empty = emptinessVerdict(forJournal: journalID) { return true }
        return false
    }

    /// Something on disk that this scan cannot rule out of `journalID`, so "empty" is not
    /// an answer this model is entitled to give. Gate findings (Important 2 and 3) — both
    /// are the project's recurring three-answers mistake (#11) landing on a destructive
    /// path: absent, unreadable and present are three different answers, and collapsing
    /// "I cannot tell" into "absent" orphans a real recording.
    ///
    /// **#82 revision — this is now the UI-FACING half of `emptinessVerdict(forJournal:)`,
    /// not a second computation.** `.blockedResolvable` reads as `false` here (the
    /// journal-editor row enables) because `deleteJournal` can clear a purely worthless
    /// blocker on its own, on demand — running that recovery machinery from a state READ
    /// like this one would be exactly backwards. Only `.blockedHard` reads as `true`;
    /// `isJournalEmpty` above uses the same verdict but only accepts `.empty`, so a
    /// resolvable blocker still refuses a delete that has not actually resolved it yet.
    func hasIndeterminateContent(forJournal journalID: String) -> Bool {
        if case .blockedHard = emptinessVerdict(forJournal: journalID) { return true }
        return false
    }

    /// The three-way answer to "can this journal be deleted?" (#82), replacing a plain
    /// boolean for this purpose. Gate findings (Important 2 and 3) established that
    /// absent/unreadable/present are three different answers for a `SkippedCapture`'s
    /// sidecar; this extends the same reasoning one step further — among the "present but
    /// unreadable" captures, some are genuinely worthless (a mis-tap that never got any
    /// frames) and some might still be recording, and only the active-capture probe can
    /// tell them apart.
    ///
    /// - `.empty`: zero live entries, zero trashed entries, zero skipped blockers for this
    ///   journal, and no `.metadataUnreadable` degradation anywhere (that degradation
    ///   blocks every journal, not just this one — see the two-source reasoning this
    ///   replaced, still true: an unreadable sidecar's row carries `journalID == nil`
    ///   and so protects nothing, while the capture itself may hold real audio filed
    ///   somewhere we cannot read).
    /// - `.blockedHard`: a real entry (live or trashed) in this journal, ANY
    ///   `.metadataUnreadable` degradation anywhere, a skipped blocker that IS the active
    ///   capture, or a skipped blocker while the probe is unattached (fail-safe: unknown
    ///   reads as "could be the active capture", never as "safe").
    /// - `.blockedResolvable(captureIDs:)`: every blocker for this journal is a
    ///   `SkippedCapture`, and the probe (attached) provably reports none of them as the
    ///   active capture. `deleteJournal` is the only caller entitled to act on this —
    ///   it resolves each id through the real recovery machinery, never a plain read.
    func emptinessVerdict(forJournal journalID: String) -> JournalEmptinessVerdict {
        if allEntries.contains(where: { $0.journalID == journalID }) { return .blockedHard }
        if trashed.contains(where: { $0.journalID == journalID }) { return .blockedHard }
        if allEntries.contains(where: { $0.degradations.contains(.metadataUnreadable) }) { return .blockedHard }
        if trashed.contains(where: { $0.degradations.contains(.metadataUnreadable) }) { return .blockedHard }

        let blockers = skipped.filter { $0.journalID == journalID }
        guard !blockers.isEmpty else { return .empty }

        // Fail-safe default (#82): an unattached probe means "unknown", never "safe".
        guard let probe = activeCaptureProbe else { return .blockedHard }
        if let activeID = probe(), blockers.contains(where: { $0.captureID == activeID }) {
            return .blockedHard
        }
        return .blockedResolvable(captureIDs: blockers.map(\.captureID))
    }

    /// Rescan-then-check as ONE `LibraryScreenModel`-isolated call (#80, B2) — the ONE
    /// legitimate way to ask `isJournalEmpty` from OFF-MainActor code (the sync ingest
    /// path, `SyncRecordExchange.acceptRemoteJournalDeletion`) while keeping its
    /// freshness obligation intact.
    ///
    /// Splitting rescan and the read across two separate `await`s from an off-actor
    /// caller would not give the same guarantee `deleteJournal` gets above: this actor is
    /// a serial executor, so once `await rescan()` resumes, THIS task runs exclusively —
    /// with nothing else able to land on `LibraryScreenModel` — until it either awaits
    /// again or returns. Calling `isJournalEmpty` as the very next statement, inside the
    /// same method body, is what makes that true; a caller that instead did
    /// `await library.rescan()` followed by a SEPARATE `await library.isJournalEmpty(id)`
    /// would release isolation between the two hops (each is its own actor-hop
    /// suspension), reopening exactly the staleness window `deleteJournal`'s doc comment
    /// warns about.
    ///
    /// **The rescan must be one WE won** (gate finding, Critical 1). A superseded scan
    /// publishes nothing, so `await rescan()` alone guarantees only that *a* scan ran, not
    /// that the state read afterwards is fresh — one level below the hazard the reasoning
    /// above addresses. `rescanUntilFresh` closes it, and its `false` is
    /// answered with `false` here: "I could not prove this journal is empty" must read as
    /// "not empty" on a path whose only consumer deletes.
    func isJournalEmptyAfterRescan(_ journalID: String, freshScanAttempts: Int = 3) async -> Bool {
        guard await rescanUntilFresh(attempts: freshScanAttempts) else { return false }
        return isJournalEmpty(journalID)
    }

    /// Deletes an EMPTY journal (#80, v1: non-empty journal deletion is a separate,
    /// later design — see `isJournalEmpty`). Same false-on-failure shape as
    /// `renameJournal`/`trashEntry`: the caller alerts on `false`, and nothing partially
    /// happens either way — the emptiness guard runs before the store is ever touched,
    /// and the store's own guards (unknown id, last remaining journal) are honoured too.
    ///
    /// Rescans FIRST, before evaluating `isJournalEmpty` — see that method's freshness
    /// obligation. Without this, an entry that arrived after the last scan (a background
    /// sync ingest landing while a confirmation dialog is open, most concretely) would
    /// read as belonging to an empty journal and be orphaned by the delete that follows.
    /// And not merely "rescan": a rescan **we won** (gate finding, Critical 1) — a
    /// superseded scan publishes nothing, so a plain `await rescan()` would leave this
    /// reading pre-scan state whenever anything else (a capture finalizing, an ingest, a
    /// trash write) started its own scan inside ours. Refuses when it cannot get one:
    /// a delete that cannot prove freshness must not proceed.
    ///
    /// This narrows, rather than closes, the race: there is still a synchronous
    /// check-then-await gap between the fresh scan and the store write below, the same gap
    /// every other mutator in this file already accepts.
    ///
    /// **#82 addition:** a `.blockedResolvable` verdict is not an immediate refusal. It is
    /// the ONE place in this model allowed to run real recovery machinery on a "worthless"
    /// blocker, because it is the only place that can also re-check freshness and re-check
    /// the verdict afterward, on this same actor, before the destructive registry write.
    /// A UI-state read (`hasIndeterminateContent`) must never do this — see that method.
    @discardableResult
    func deleteJournal(_ journalID: String, freshScanAttempts: Int = 3) async -> Bool {
        guard await rescanUntilFresh(attempts: freshScanAttempts) else { return false }

        switch emptinessVerdict(forJournal: journalID) {
        case .empty:
            break
        case .blockedHard:
            return false
        case .blockedResolvable(let captureIDs):
            guard await resolveWorthlessBlockers(captureIDs) else { return false }
            guard await rescanUntilFresh(attempts: freshScanAttempts) else { return false }
            guard case .empty = emptinessVerdict(forJournal: journalID) else { return false }
        }

        guard (try? await journalStore.deleteJournal(id: journalID)) != nil else { return false }
        await rescan()
        return true
    }

    /// On-demand resolution for #82: runs HALF of the recovery machinery
    /// `recoverAtLaunch()` runs at every launch — `DirectorySnapshot` gather →
    /// `RecoveryPlanner.plan(for:)`, always; `RecoveryExecutor.apply`, only for the two
    /// decisions this method is entitled to own outright (below) — scoped to exactly the
    /// capture directories a `.blockedResolvable` verdict named, never the whole corpus,
    /// and never a hand-rolled `removeItem`.
    ///
    /// **Not full parity with `recoverAtLaunch()`, deliberately (task review fix,
    /// Important 2).** `recoverAtLaunch()` also consumes `RecoveryOutcome.finalizeQueue`/
    /// `.verifyQueue` and hands them to `CaptureCoordinator`'s finalize pipeline — this
    /// model has no such queue and no session-lifetime place to put that work. So the
    /// planner's decision is applied ONLY when it is `.deleteCaptureDirectory` or
    /// `.quarantineCaptureDirectory` — both complete, no-follow-up-required operations
    /// entirely within `RecoveryExecutor.apply`'s own disk effects. Every other decision
    /// (`.normalizeToCaptured`, `.enqueueFinalize`, `.discardFinalPartRequeue`,
    /// `.verifyFinal`, `.finishRawDelete`) means real content showed up since the scan
    /// that judged this capture worthless — the directory is left BYTE-UNTOUCHED, this
    /// method refuses, and the capture waits for the next launch's `recoverAtLaunch()` to
    /// finish the job it actually owns. A silent partial mutation with no finalize
    /// follow-up (e.g. `.normalizeToCaptured` renaming `.pcm.part` and writing a
    /// `captured` manifest, then nobody ever enqueueing it) would leave the capture in
    /// limbo indefinitely — worse than doing nothing.
    ///
    /// Re-checks each id against the active-capture probe before touching its directory:
    /// `emptinessVerdict` computed "provably not active" against the last scan, and time
    /// has passed since. **This recheck is BEFORE the `await Task.yield()` below, not
    /// "immediately before" the disk read** — there is a real suspension point between
    /// the two, so in principle a capture could start recording in that gap. Left
    /// unclosed on purpose: capture ids are ULIDs, never reused, and nothing in this app
    /// re-arms `activeCaptureID` to a PAST id — so the only way this recheck could go
    /// stale is a capture id being reused, which does not happen. Returns `false` without
    /// touching anything the moment the recheck fails, or when the probe has gone missing
    /// since the caller's own check (defensive; `deleteJournal` already verified it was
    /// attached).
    ///
    /// The `Task.yield()` before each gather, and `beforeResolutionHook` right after it,
    /// are deliberate, not decorative: without a suspension point here, nothing can land
    /// between the verdict this method was handed and the disk read it is about to act
    /// on, so a competing MainActor-hopping writer (a background finalize completion,
    /// most concretely) has no chance to run in between — the same synchronous
    /// check-then-act gap `deleteJournal`'s own doc comment already accepts as inherent
    /// for its registry write, closed here as tightly as cooperative scheduling allows.
    /// `beforeResolutionHook` is the test-controllable version of that same suspension
    /// point — see its own doc comment.
    private func resolveWorthlessBlockers(_ captureIDs: [String]) async -> Bool {
        guard let probe = activeCaptureProbe else { return false }
        let executor = RecoveryExecutor(capturesRoot: capturesRoot)
        for captureID in captureIDs {
            guard probe() != captureID else { return false }
            await Task.yield()
            await beforeResolutionHook?()
            let snapshot = DirectorySnapshot.gather(capturesRoot: capturesRoot, captureID: captureID)
            let action = RecoveryPlanner.plan(for: snapshot)
            switch action {
            case .deleteCaptureDirectory, .quarantineCaptureDirectory:
                executor.apply([action])
            case .normalizeToCaptured, .enqueueFinalize, .discardFinalPartRequeue,
                 .verifyFinal, .finishRawDelete:
                // Not ours to own — see the doc comment above. Leave the directory
                // exactly as it is; the next launch's `recoverAtLaunch()` will finish it.
                return false
            }
        }
        return true
    }

    // MARK: - Journal cover (issue #14 part 3)

    /// Sets or replaces a journal's cover image. `imageData` is any ImageIO-decodable
    /// format (JPEG/PNG/HEIC) straight from the camera or `PhotosPicker` — the store
    /// re-encodes and downscales it. Rethrows `JournalCoverError.invalidImage` so the
    /// picker sheet can tell the owner the pick didn't take; every other read of a cover
    /// degrades silently instead.
    func setJournalCover(_ journalID: String, imageData: Data) async throws {
        try await journalCoverStore.write(imageData: imageData, journalID: journalID)
        await rescan()
    }

    func removeJournalCover(_ journalID: String) async {
        await journalCoverStore.delete(journalID: journalID)
        await rescan()
    }

    // MARK: - Trash (M3 T5)

    /// Soft-delete: stamp `trashedAt`. The entry leaves the library list (the filter
    /// already excluded trashed items) and appears in the Trash view with its countdown
    /// running. Nothing is removed from disk.
    ///
    /// Through `update`, so an `entry.json` we cannot parse is never overwritten with a
    /// tombstone-plus-defaults — the read throws first and the entry stays exactly as it
    /// is, visible and undeleted. That is the same rule the sweep holds one layer down.
    ///
    /// Returns `false` (never resurrecting/backdating anything, just reporting the
    /// truth) when the store throws — the device failure this guards against: an
    /// `update` that silently no-ops while the caller believes the entry is trashed.
    @discardableResult
    func trashEntry(_ captureID: String, now: Date = Date()) async -> Bool {
        let succeeded = await trashEntryCore(captureID, now: now)
        await rescan()
        return succeeded
    }

    /// Undo. Clearing the tombstone is the whole restore — nothing ever moved. Returns
    /// `false` on a store failure — see `trashEntry`.
    @discardableResult
    func restoreEntry(_ captureID: String) async -> Bool {
        // A restore made elsewhere (Trash view, sync) during a swipe's window ends that
        // window: the row stops reading "Deleting..." and no completion is counted.
        if trashLinger.undo(captureID) {
            lingerTasks[captureID]?.cancel()
            lingerTasks[captureID] = nil
        }
        let succeeded = await restoreEntryCore(captureID)
        await rescan()
        return succeeded
    }

    // MARK: - Swipe-to-trash linger (#83)

    func isLingering(_ captureID: String) -> Bool { trashLinger.isLingering(captureID) }

    /// Write first: the tombstone lands now, then the row lingers for the window with a
    /// tap-to-undo. A crash mid-window leaves the entry in Trash, recoverable — never a
    /// silent loss, which a deferred write would risk. Returns `false` only when the write
    /// did not land (same contract as `trashEntry`); then nothing is armed. A swipe on a
    /// row that is already lingering is a no-op and returns `true`.
    @discardableResult
    func swipeTrash(_ captureID: String, now: Date = Date()) async -> Bool {
        guard !trashLinger.isLingering(captureID) else { return true }
        guard await trashEntryCore(captureID, now: now) else { return false }
        _ = trashLinger.arm(captureID, now: now)
        await rescan()
        lingerTasks[captureID]?.cancel()
        lingerTasks[captureID] = Task { [weak self, window = trashLingerWindow] in
            try? await Task.sleep(for: window)
            guard !Task.isCancelled else { return }
            await self?.closeLingerWindows()
        }
        return true
    }

    /// The tap during the window. Clears the tombstone (the whole restore — nothing ever
    /// moved) and the linger. `false` when the window has already closed, or the write
    /// failed; the Trash view is the route back then.
    @discardableResult
    func undoTrash(_ captureID: String) async -> Bool {
        guard trashLinger.undo(captureID) else { return false }
        lingerTasks[captureID]?.cancel()
        lingerTasks[captureID] = nil
        let restored = await restoreEntryCore(captureID)
        await rescan()
        return restored
    }

    /// Timer callback: every window that has passed closes, its row leaves the list on
    /// the rescan, and each one counts as a completion for the haptic.
    private func closeLingerWindows(now: Date = Date()) async {
        let done = trashLinger.expire(now: now)
        guard !done.isEmpty else { return }
        for id in done { lingerTasks[id] = nil }
        // Drop the expired rows BEFORE the rescan suspends: until then `items` still holds
        // them while `isLingering` is already false, so the view would draw each one as an
        // ordinary entry for the length of the scan. No suspension between here and there.
        let gone = Set(done)
        items.removeAll { gone.contains($0.captureID) }
        trashCompletions += done.count
        await rescan()
    }

    // MARK: - Non-rescanning cores (#128 Task 2)

    /// The sidecar write behind `trashEntry`, with no rescan — so a bulk loop over N
    /// entries can rescan exactly once at the end instead of N times (`emptyTrash`'s
    /// structure). Same store-failure contract as `trashEntry`: `false` means the write
    /// did not land and the sidecar is untouched.
    private func trashEntryCore(_ captureID: String, now: Date) async -> Bool {
        do {
            _ = try await entryMetadataStore.update(captureID: captureID) { $0.trashedAt = now }
            return true
        } catch {
            return false
        }
    }

    /// See `trashEntryCore` — the non-rescanning half of `restoreEntry`.
    private func restoreEntryCore(_ captureID: String) async -> Bool {
        do {
            _ = try await entryMetadataStore.update(captureID: captureID) { $0.trashedAt = nil }
            return true
        } catch {
            return false
        }
    }

    /// See `trashEntryCore` — the non-rescanning half of `moveEntry`. The
    /// `promoteProvisionalDefaultAfterEntrySave` call deliberately stays OUT of the
    /// core: `moveEntry` promotes per call as it always has, while a bulk move targets
    /// one journal and promotes once after its loop (the call is idempotent; once is a
    /// cost decision, not a correctness one).
    private func moveEntryCore(_ captureID: String, toJournal journalID: String?) async -> Bool {
        do {
            _ = try await entryMetadataStore.update(captureID: captureID) { $0.journalID = journalID }
            return true
        } catch {
            return false
        }
    }

    /// The per-entry stage behind `deleteEntryPermanently`/`emptyTrash`/
    /// `bulkDeletePermanently`, with no purge and no rescan. Keeps every guard those
    /// paths share: re-reads the sidecar and refuses unless the disk still says trashed
    /// (the row the caller acted from is a snapshot); gathers the sync-record family
    /// BEFORE the rename (the only point the directory is still enumerable); fires the
    /// sync delete only for a stage that actually landed. The rename is the deletion —
    /// `true` here means the entry is gone from every scanned tree, and the purge that
    /// follows (caller's job, once per batch) only reclaims bytes.
    private func stagePermanentDelete(_ captureID: String) async -> Bool {
        guard let metadata = try? await entryMetadataStore.read(captureID: captureID),
              metadata.isTrashed else { return false }
        let remover = self.remover
        let directory = SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
        let family = SyncRecordFamily.names(captureID: captureID, captureDirectory: directory)
        let staged = await Task.detached(priority: .userInitiated) { () -> Bool in
            do { _ = try remover.stage(captureID: captureID) } catch { return false }
            return true
        }.value
        if staged {
            await noteSyncDelete(captureID: captureID, family: family)
        }
        return staged
    }

    /// What one bulk operation did (#128): how many landed, and WHICH ids did not —
    /// the ids, not just a count, so the view can keep exactly the failed ones selected
    /// for a retry. Same never-report-plain-success discipline as `EmptyTrashResult`.
    struct BulkResult: Equatable {
        var succeeded: Int
        var failed: [String]
    }

    /// Bulk soft-delete (#128). One `rescan()` after the loop — never per entry; see
    /// `trashEntryCore`. One `now` for the whole batch, so the entries expire from the
    /// trash together, exactly as they were trashed together.
    @discardableResult
    func bulkTrash(_ ids: [String], now: Date = Date()) async -> BulkResult {
        var succeeded = 0
        var failed: [String] = []
        for id in ids {
            if await trashEntryCore(id, now: now) { succeeded += 1 } else { failed.append(id) }
        }
        await rescan()
        return BulkResult(succeeded: succeeded, failed: failed)
    }

    /// Bulk undo (#128). Same shape as `bulkTrash`.
    @discardableResult
    func bulkRestore(_ ids: [String]) async -> BulkResult {
        var succeeded = 0
        var failed: [String] = []
        for id in ids {
            if await restoreEntryCore(id) { succeeded += 1 } else { failed.append(id) }
        }
        await rescan()
        return BulkResult(succeeded: succeeded, failed: failed)
    }

    /// Bulk reassignment to ONE journal (#128; `nil` files the batch as unfiled).
    /// `promoteProvisionalDefaultAfterEntrySave` runs once after the loop, not N times —
    /// idempotent per its own doc, and the batch targets a single journal. Gated on ANY
    /// write landing, per that function's contract: one filed entry is enough to make a
    /// provisional default real.
    @discardableResult
    func bulkMove(_ ids: [String], toJournal journalID: String?) async -> BulkResult {
        var succeeded = 0
        var failed: [String] = []
        for id in ids {
            if await moveEntryCore(id, toJournal: journalID) { succeeded += 1 } else { failed.append(id) }
        }
        _ = await promoteProvisionalDefaultAfterEntrySave(
            journalStore: journalStore, journalID: journalID, entryWriteSucceeded: succeeded > 0)
        await rescan()
        return BulkResult(succeeded: succeeded, failed: failed)
    }

    /// Bulk "Delete Now" (#128) — the selected subset of the trash, where `emptyTrash`
    /// is the whole trash. Every per-entry guard lives in `stagePermanentDelete`,
    /// including the re-read-and-refuse rule: each sidecar is re-read and the entry
    /// refused unless the disk still says trashed, never trusting the rows the selection
    /// was drawn from. One `purge()` and one `rescan()` after the loop. An empty batch
    /// does not even create the staging root (matching `emptyTrash`'s no-op).
    @discardableResult
    func bulkDeletePermanently(_ ids: [String]) async -> BulkResult {
        guard !ids.isEmpty else { return BulkResult(succeeded: 0, failed: []) }
        var succeeded = 0
        var failed: [String] = []
        for id in ids {
            if await stagePermanentDelete(id) { succeeded += 1 } else { failed.append(id) }
        }
        let remover = self.remover
        _ = await Task.detached(priority: .userInitiated) { remover.purge() }.value
        await rescan()
        return BulkResult(succeeded: succeeded, failed: failed)
    }

    /// "Delete Now" from the Trash view: skip the remaining grace period.
    ///
    /// Re-reads the sidecar and refuses unless it says the entry is trashed, rather than
    /// trusting the row the button was drawn from. The row is a snapshot of a scan that
    /// may be seconds old and, on a synced device later, may describe a restore that has
    /// since landed. The only thing that may cost a recording is what is on disk now.
    ///
    /// **The rename is the deletion.** `stage` moves the directory out of every scanned
    /// tree in one atomic step (#25); the purge that follows only reclaims bytes. So this
    /// returns `true` once the rename lands even if the purge fails — the entry is gone
    /// from the library and cannot come back, and a purge failure retries at the next
    /// launch. The alert on `false` now means exactly one thing: the entry is still there.
    @discardableResult
    func deleteEntryPermanently(_ captureID: String) async -> Bool {
        // Guards (re-read-and-refuse, family-before-rename, sync delete only after a
        // landed stage) live in `stagePermanentDelete`, shared with `emptyTrash` and
        // `bulkDeletePermanently` (#128 Task 2).
        let staged = await stagePermanentDelete(captureID)
        if staged {
            let remover = self.remover
            _ = await Task.detached(priority: .userInitiated) { remover.purge() }.value
        }
        await rescan()
        return staged
    }

    /// Throws away an entry nothing was ever put in: no audio, no revision, no draft, no
    /// photo, not already trashed. A New Entry screen calls it when the owner leaves the
    /// editor without typing or the first picker without a photo. Returns `true` when,
    /// after the call, the entry does not exist (it was discarded now, or its directory was
    /// already gone), and `false`, having changed nothing, when it exists and is not
    /// provably untouched.
    ///
    /// Every fact is read from disk inside the call, never taken from the list or from
    /// the caller. Anything that cannot be read is a refusal: an undecodable sidecar, an
    /// unreadable chain, an unreadable photo sidecar, a draft file that does not decode,
    /// a manifest that is absent or not finalized (a recording may be starting).
    ///
    /// When untouched it runs the same sequence as a trash followed by `deleteEntryPermanently`:
    /// stamp trashed, check everything again (a photo can be added to a trashed entry; if
    /// anything has appeared the entry is restored and kept), `stagePermanentDelete` (which
    /// re-reads the sidecar and notes the sync delete only for a stage that landed), purge,
    /// rescan. If the stage fails the entry is restored, so a failed discard leaves nothing
    /// in the Trash.
    ///
    /// One discard per entry runs at a time: a second call for an id already being
    /// discarded waits for that one and returns its answer, so two screens asking at once
    /// both hear "gone".
    @discardableResult
    func discardUntouchedEntry(_ captureID: String) async -> Bool {
        if let running = discardsInFlight[captureID] { return await running.value }
        let task = Task { @MainActor [self] () -> Bool in
            var result = await discardUntouchedEntryOnce(captureID)
            // Whatever refused, an entry whose directory is gone is gone.
            if !result {
                let exists = await captureDirectoryExists(captureID)
                if !exists {
                    await rescan()
                    result = true
                }
            }
            discardsInFlight[captureID] = nil
            return result
        }
        discardsInFlight[captureID] = task
        return await task.value
    }

    private func captureDirectoryExists(_ captureID: String) async -> Bool {
        let capturesRoot = self.capturesRoot
        return await Task.detached(priority: .userInitiated) {
            Self.discardDiskFacts(capturesRoot: capturesRoot, captureID: captureID).exists
        }.value
    }

    private func discardUntouchedEntryOnce(_ captureID: String) async -> Bool {
        switch await discardVerdict(captureID, trashedIsExpected: false) {
        case .gone:
            await rescan()
            return true
        case .keep:
            return false
        case .untouched:
            break
        }

        guard await trashEntryCore(captureID, now: Date()) else { return false }
        await afterDiscardStampForTesting?()

        switch await discardVerdict(captureID, trashedIsExpected: true) {
        case .gone:
            await rescan()
            return true
        case .keep:
            _ = await restoreEntryCore(captureID)
            await rescan()
            return false
        case .untouched:
            break
        }

        guard await stagePermanentDelete(captureID) else {
            _ = await restoreEntryCore(captureID)
            await rescan()
            return false
        }
        let remover = self.remover
        _ = await Task.detached(priority: .userInitiated) { remover.purge() }.value
        await rescan()
        return true
    }

    private enum DiscardVerdict { case gone, untouched, keep }

    /// Every fact `discardUntouchedEntry` decides on, read fresh, run before the trash stamp
    /// and again after it. `trashedIsExpected` is the only difference between the two: the
    /// second run expects the stamp it just wrote. The disk facts are read last, so the
    /// stalest read is the cheapest to lose.
    private func discardVerdict(_ captureID: String, trashedIsExpected: Bool) async -> DiscardVerdict {
        // Not trashed (unless the stamp was just written), and a sidecar that reads. An
        // absent sidecar reads as defaults; a present one that does not decode throws and
        // is never taken for "not trashed".
        guard let metadata = try? await entryMetadataStore.read(captureID: captureID) else { return .keep }
        guard trashedIsExpected || !metadata.isTrashed else { return .keep }

        let chain = await chainSnapshot(for: captureID)
        switch chain.editability {
        case .readOnlyMetadataUnreadable, .readOnlyListingUnreadable, .readOnlyUnreadableRevision:
            return .keep
        case .editable, .readOnlyTrashed, .readOnlyNoTranscript:
            break
        }
        guard chain.currentRevisionID == nil, chain.revisionCount == 0 else { return .keep }
        let images = await images(for: captureID)

        let capturesRoot = self.capturesRoot
        let facts = await Task.detached(priority: .userInitiated) {
            Self.discardDiskFacts(capturesRoot: capturesRoot, captureID: captureID)
        }.value
        // Gone is decided from the directory, not from a list that may be stale.
        guard facts.exists else { return .gone }
        guard facts.isDirectory else { return .keep }
        // A minted entry is finalized from the start; one that is not may be recording.
        guard facts.manifestFinalized else { return .keep }
        // Audio: playable frames or a final recording, a recording in the middle of being
        // finalized, or a live transcript log (a recording happened).
        guard !facts.hasRecording else { return .keep }
        // `readDraft` reads a draft that does not decode as no draft, and `images(for:)`
        // skips a sidecar that does not decode; the files themselves are checked too.
        guard chain.openDraft == nil, !facts.draftFileExists else { return .keep }
        guard images.isEmpty, facts.imageSidecarFileCount == 0 else { return .keep }
        return .untouched
    }

    /// Test seam: awaited once `discardUntouchedEntry` has stamped the entry trashed and
    /// before it checks the entry again. Nil in the app.
    var afterDiscardStampForTesting: (@MainActor () async -> Void)?

    /// What `discardUntouchedEntry` reads straight off the capture directory.
    private struct DiscardDiskFacts: Sendable {
        var exists: Bool
        var isDirectory: Bool
        var manifestFinalized: Bool
        var hasRecording: Bool
        var draftFileExists: Bool
        var imageSidecarFileCount: Int
    }

    private nonisolated static func discardDiskFacts(capturesRoot: URL, captureID: String) -> DiscardDiskFacts {
        let directory = SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory) else {
            return DiscardDiskFacts(exists: false, isDirectory: false, manifestFinalized: false,
                                    hasRecording: false, draftFileExists: false, imageSidecarFileCount: 0)
        }
        let capture = DirectorySnapshot.gather(capturesRoot: capturesRoot, captureID: captureID)
        // The row's own `hasAudio`, built from this fresh snapshot rather than read off a listed row.
        let row = LibraryScanner.item(for: capture, metadata: .defaults, metadataDegradation: [],
                                      registry: JournalRegistry())
        return DiscardDiskFacts(
            exists: true,
            isDirectory: isDirectory.boolValue,
            manifestFinalized: capture.manifest?.final.verifiedAt != nil,
            hasRecording: row.hasAudio || capture.finalM4APartPresent || capture.liveTranscriptByteSize != nil,
            draftFileExists: fileManager.fileExists(
                atPath: SegmentLayout.transcriptDraftURL(captureDirectory: directory).path),
            imageSidecarFileCount: ImageStore.sidecarURLs(captureDirectory: directory).count)
    }

    /// M4 T11: after a successful stage — never before `deleteEntryPermanently`/
    /// `emptyTrash`/`sweepTrash` actually renamed the directory away, since a failed
    /// stage means the entry is still there. Tells the sync layer the Entry is gone (a
    /// real CK delete; children cascade server-side via `.deleteSelf`) and withdraws/
    /// retires its child family (design §5, "the delete wins") — `family` must already
    /// have been gathered before the stage ran.
    ///
    /// **Fix round (review Important): the Entry's own name rides along in the family
    /// drop too**, not just the real CK delete. `enqueueDeletes` alone leaves an
    /// undocumented, untested assumption that the engine internally dedupes a queued
    /// save against a queued delete for the same record — a local edit that queued a
    /// save moments before this permanent deletion must be withdrawn explicitly at
    /// this layer, never left to engine internals.
    private func noteSyncDelete(captureID: String, family: [SyncRecordName]) async {
        let entryName = SyncRecordName.entry(captureID: captureID)
        await syncHooks?.noteLocalDelete(entryName)
        await syncHooks?.noteLocalDeleteFamily(family + [entryName])
    }

    /// The result of `emptyTrash()`: how many trashed entries were actually removed vs.
    /// skipped because the disk no longer agreed they were trashed or a stage failed.
    struct EmptyTrashResult: Equatable {
        var deleted: Int
        var failed: Int
    }

    /// Owner-initiated bulk permanent delete (2026-08-22): everything in the trash, gone
    /// in one action, independent of the 30-day retention sweep (`sweepTrash`/`sweeper`
    /// are never touched here — that is a different tool for a different trigger).
    ///
    /// Re-reads each candidate's sidecar and skips it (counted as `failed`) unless the
    /// disk still says it is trashed — the identical per-item guard `deleteEntryPermanently`
    /// uses, never trusting the `trashed` row snapshot the button was drawn from. That is
    /// also why this needs no `rescanUntilFresh`: a stale list can only over-include (the
    /// guard refuses) or under-include (harmless — the button deletes what it knows).
    ///
    /// One bad entry — an unreadable sidecar, a staging failure — must not abort the rest
    /// of the batch. `purge()` runs once after the loop, not per item, matching
    /// `deleteEntryPermanently`'s one-way-door semantics: the rename is the deletion, so an
    /// item whose stage succeeded counts as `deleted` even if the purge that follows fails
    /// (it retries at the next launch).
    @discardableResult
    func emptyTrash() async -> EmptyTrashResult {
        let candidates = trashed
        guard !candidates.isEmpty else { return EmptyTrashResult(deleted: 0, failed: 0) }

        var deleted = 0
        var failed = 0
        for item in candidates {
            // Per-item guards (re-read-and-refuse, family-before-rename, sync delete
            // only after a landed stage) live in `stagePermanentDelete`, shared with
            // `deleteEntryPermanently` and `bulkDeletePermanently` (#128 Task 2).
            if await stagePermanentDelete(item.captureID) {
                deleted += 1
            } else {
                failed += 1
            }
        }
        let remover = self.remover
        _ = await Task.detached(priority: .userInitiated) { remover.purge() }.value
        await rescan()
        return EmptyTrashResult(deleted: deleted, failed: failed)
    }

    /// The 30-day sweep. Called once per launch, after the first scan has published, so
    /// it never sits between the owner and his library.
    func sweepTrash() async {
        // Captured before the `Task.detached` inside `sweeper.run` — `syncHooks` is a
        // `Sendable` existential, so handing it to the `@Sendable` closure below is
        // safe; reading `self.syncHooks` itself must happen here, on this actor.
        let syncHooks = self.syncHooks
        let result = await sweeper.run(onDeleted: { captureID, family in
            // Fix round: the Entry's own name rides along in the family drop too —
            // see `noteSyncDelete`'s doc comment.
            let entryName = SyncRecordName.entry(captureID: captureID)
            await syncHooks?.noteLocalDelete(entryName)
            await syncHooks?.noteLocalDeleteFamily(family + [entryName])
        })
        lastSweep = result
        // Only rescan when the disk actually changed — a launch with nothing expired is
        // the normal case and must not pay for a second scan.
        if !result.deleted.isEmpty { await rescan() }
    }

    // MARK: - Revision promotion (T6c)

    /// The launch pass: promote every capture's `live.jsonl` into revision zero, once.
    /// Called fire-and-forget from `CaptureScreenModel.bootstrap()`, in the same spot
    /// `sweepTrash()` is — after the first scan has published, and BEFORE the sweep, so
    /// a corpus pass never contends with a purge over the same directories. Guarded so
    /// a second `bootstrap()` (interruption resume, a second window) never re-walks the
    /// whole corpus; `promoteIfNeeded` is also individually idempotent
    /// (`.skippedAlreadyPromoted`), so this guard is a cost saver, not a correctness one.
    func promoteCorpusOnce() async {
        guard !corpusPromotionRan else { return }
        corpusPromotionRan = true
        _ = await revisionStore.promoteCorpus()
    }

    /// Thin passthrough for the entry-open call site (`EntryDetailView.refresh()`):
    /// promote before reading, so a capture opened for the first time since finalize
    /// shows canonical text rather than waiting for the next corpus pass.
    @discardableResult
    func promoteIfNeeded(_ captureID: String) async -> TranscriptRevisionStore.PromotionOutcome {
        await revisionStore.promoteIfNeeded(captureID: captureID)
    }

    /// The launch pass (T7 Task 3 fix round 2, owner ruling): stamp every promoted
    /// capture's `head.json` with the size fingerprint fix round 1's trust condition
    /// requires — without this, Task 3's whole win reaches no entry that existed
    /// before this fix shipped, since `persistHead`'s only other caller (`append`)
    /// never runs again once a chain exists. Called fire-and-forget from
    /// `CaptureScreenModel.bootstrap()`, same shape as `promoteCorpusOnce()`, placed
    /// right after it and BEFORE `closeStaleDraftsOnce()` — a capture must be promoted
    /// before its head is worth stamping (an unpromoted capture has no chain, so
    /// `stampUnstampedHeads` skips it outright regardless of ordering here, but
    /// stamping before promotion would just mean re-walking it a second time this
    /// same launch once promotion lands). `stampUnstampedHeads` is itself per-capture
    /// idempotent (a no-op once trustworthy), so this guard is a cost saver, not a
    /// correctness one.
    func stampUnstampedHeadsOnce() async {
        guard !headStampRan else { return }
        headStampRan = true
        await revisionStore.stampUnstampedHeads()
    }

    /// The launch pass (T7 prereq #41): close every capture's stale draft (rule 9,
    /// §4.6), so an edit abandoned mid-sitting on a prior session is recovered into a
    /// real revision rather than left dangling in `draft.json` forever. Called
    /// fire-and-forget from `CaptureScreenModel.bootstrap()`, same shape as
    /// `promoteCorpusOnce()` and placed right after it in source order — after
    /// promotion, before the sweep.
    func closeStaleDraftsOnce() async {
        guard !staleDraftsClosedRan else { return }
        staleDraftsClosedRan = true
        await revisionStore.closeStaleDrafts(now: Date())
    }

    /// Thin passthrough for the entry-open call site (`EntryDetailView.refresh()`, T7
    /// prereq #41): close THIS capture's stale draft, if any, before the transcript read
    /// that follows it — a recovered edit must be visible in the text the screen shows
    /// immediately, not only after the next launch's corpus-wide pass.
    @discardableResult
    func closeStaleDraftIfNeeded(_ captureID: String) async -> String? {
        await revisionStore.closeStaleDraftIfNeeded(captureID: captureID, now: Date())
    }

    /// Cheap, `nonisolated` existence check for this capture's `draft.json` — no actor
    /// hop (T7 prereq #41, fix round 1, Important 2). `capturesRoot` is itself
    /// `nonisolated let`, so this reads straight off disk without touching
    /// `revisionStore`'s actor at all.
    nonisolated func hasDraft(_ captureID: String) -> Bool {
        TranscriptRevisionStore.draftExists(capturesRoot: capturesRoot, captureID: captureID)
    }

    /// The entry-open pre-read sequence (`EntryDetailView.refresh()`, T7 prereq #41,
    /// fix round 1: Important 1 + Important 2 share one fix, per review ruling).
    ///
    /// A draft-free capture — the overwhelmingly common case — takes the `hasDraft`
    /// fast path and returns `false` immediately with NO actor hop, preserving the
    /// exact non-blocking property the T6c comment on the promote-after-read call in
    /// `EntryDetailView.refresh()` already defends: an entry opened during the launch
    /// corpus walk must never queue behind it.
    ///
    /// Only when a draft exists do we pay the actor cost, and then order matters:
    /// `promoteIfNeeded` MUST run before `closeStaleDraftIfNeeded`. Closing a stale
    /// draft mints a `.userEdit` revision, and `promoteIfNeeded` unconditionally skips
    /// (`.skippedAlreadyPromoted`) the moment ANY canonical file exists — so closing
    /// first would make that `.userEdit` permanently block the `.machineLive` baseline
    /// from ever entering the chain (Important 1, probe-confirmed). Promoting first
    /// matches launch's own order (`promoteCorpusOnce()` then `closeStaleDraftsOnce()`).
    ///
    /// Returns whether the actor was hopped — purely so this ordering is directly
    /// observable by a test without relying on timing.
    @discardableResult
    func recoverStaleDraftBeforeRead(_ captureID: String) async -> Bool {
        guard hasDraft(captureID) else { return false }
        await promoteIfNeeded(captureID)
        await closeStaleDraftIfNeeded(captureID)
        return true
    }

    // MARK: - Transcript (detail screen)

    /// The detail screen's view of one capture's transcript: full text plus the same
    /// degradations the row carries, from `EntryTranscriptLoader` — the one
    /// implementation, shared with the scanner.
    ///
    /// `nonisolated async`, like `LibraryScanner.scan`, so the read + consolidate runs
    /// on the cooperative pool. It was `@MainActor` and synchronous, which put an
    /// O(records) file parse on the main thread every time an entry was opened.
    ///
    /// `expectedRecords` is read from the manifest here rather than taken from the row:
    /// the detail screen can outlive the row (a reassignment can move it out of scope).
    ///
    /// Always asks for attribution (`AttributionMode.compute`) — this is the detail
    /// screen's one path, the only consumer that renders paragraphs, unlike
    /// `LibraryScanner.transcriptSummary`'s `.skip` default (hazard 1).
    nonisolated func transcript(for captureID: String) async -> EntryTranscript {
        let capturesRoot = self.capturesRoot
        return await Task.detached(priority: .userInitiated) {
            let directory = SegmentLayout.captureDirectory(capturesRoot: capturesRoot,
                                                           captureID: captureID)
            let facts = Self.manifestFacts(captureDirectory: directory)
            return EntryTranscriptLoader.load(
                captureDirectory: directory,
                expectedRecords: facts.committedRecords,
                attribution: .compute(sampleRate: facts.sampleRate))
        }.value
    }

    /// The two manifest facts the transcript read needs, off one decode.
    private struct ManifestFacts {
        /// `TranscriptRef.committedRecords`, or nil when there is no manifest, no ref,
        /// or the manifest did not decode — all three mean "we cannot say whether the
        /// tail is short", which is exactly `Completeness.unknown`.
        var committedRecords: Int?
        /// `Manifest.format.sampleRate`, or a 48kHz fallback when the manifest is
        /// missing or undecodable. The rate only scales the marker snap window, and a
        /// missing manifest already means a capture that never closed cleanly — the
        /// fallback costs nothing this path wasn't already degrading past.
        var sampleRate: Double
    }

    private nonisolated static func manifestFacts(captureDirectory: URL) -> ManifestFacts {
        let url = SegmentLayout.manifestURL(captureDirectory: captureDirectory)
        guard let data = try? Data(contentsOf: url),
              let manifest = try? CaptureCoding.decoder().decode(Manifest.self, from: data)
        else { return ManifestFacts(committedRecords: nil, sampleRate: 48_000) }
        return ManifestFacts(committedRecords: manifest.transcript?.committedRecords,
                             sampleRate: Double(manifest.format.sampleRate))
    }

    // MARK: - Chain snapshot (T7 Task 2)

    /// The editor's read model — also the revision-history panel's and the storage
    /// stat's (T7 Task 2, #39). One new disk read, deliberately kept separate from
    /// `transcript(for:)`/`EntryTranscript`: the row/scan path must never pay for it
    /// (#40.1, Task 3), so this is called only from a user action (editor open, history
    /// panel, diagnostics) — never from `LibraryScanner` or row construction.
    ///
    /// `nonisolated async`, the same shape as `transcript(for:)`: the read itself
    /// (`EntryChainSnapshot.build`) is synchronous and needs no actor of its own — every
    /// primitive it touches (`TranscriptRevisionStore.listing`, `EntryMetadataStore
    /// .read(url:)`, `TranscriptChain.*`) is `nonisolated static`/pure — so this
    /// deliberately does NOT hop onto `revisionStore`'s actor. `Task.detached` only
    /// keeps the handful of small file reads off whatever actor/thread the caller is on.
    nonisolated func chainSnapshot(for captureID: String) async -> EntryChainSnapshot {
        let capturesRoot = self.capturesRoot
        return await Task.detached(priority: .userInitiated) {
            let directory = SegmentLayout.captureDirectory(capturesRoot: capturesRoot,
                                                           captureID: captureID)
            return EntryChainSnapshot.build(captureDirectory: directory)
        }.value
    }

    // MARK: - Editor draft passthroughs (T7 Task 4)

    /// The un-edited machine transcript, for the editor's degraded-chain refusal (T7 plan
    /// ruling Q5): a chain we cannot read still gets its `live.jsonl` text offered
    /// read-only, labeled as the machine transcript rather than as "the transcript".
    ///
    /// Reads `live.jsonl` and NOTHING else (`EntryTranscriptLoader.machineLiveText`). It used
    /// to ride `transcript(for:)`, which was wrong in a way only a two-revision fixture could
    /// show (Gate A finding I3): that path prefers the canonical chain's `current` and falls
    /// back to the log only when no revision is readable, so a chain with one damaged file and
    /// one readable `.userEdit` returned the owner's OWN EDIT under this heading.
    ///
    /// `nil` for an absent or unreadable log, and for a readable log with nothing in it:
    /// the editor has nothing to offer in any of those cases, and an empty box under a
    /// "here is the machine transcript" heading would claim otherwise.
    nonisolated func machineTranscript(for captureID: String) async -> String? {
        let capturesRoot = self.capturesRoot
        return await Task.detached(priority: .userInitiated) {
            EntryTranscriptLoader.machineLiveText(
                captureDirectory: SegmentLayout.captureDirectory(capturesRoot: capturesRoot,
                                                                 captureID: captureID))
        }.value
    }

    /// `transcript/draft.json` as it is on disk right now — the editor's only way to notice
    /// that a `refresh()`-driven `closeStaleDraftIfNeeded` closed the draft beneath an open
    /// editing session. Calls the store's own shared `readDraft` primitive rather than a
    /// second copy of the absent/undecodable-collapse rule.
    nonisolated func openDraft(for captureID: String) async -> TranscriptDraft? {
        let capturesRoot = self.capturesRoot
        return await Task.detached(priority: .userInitiated) {
            let directory = SegmentLayout.captureDirectory(capturesRoot: capturesRoot,
                                                           captureID: captureID)
            return TranscriptRevisionStore.readDraft(captureDirectory: directory)
        }.value
    }

    /// Thin passthrough. Deliberately does NOT `rescan()`: this runs on every debounce fire
    /// (every 2 s of typing), and a whole-corpus scan per keystroke-burst is exactly the
    /// cost `chainSnapshot` was kept off the scan path to avoid. The library rows are
    /// refreshed once, by the detail screen, after the editor closes.
    ///
    /// `structured` goes straight to the store: the editor's session decides it, never this.
    func writeDraft(captureID: String, text: String, now: Date, structured: Bool) async throws {
        try await revisionStore.writeDraft(captureID: captureID, text: text, now: now,
                                           structured: structured)
    }

    /// The text the editor opens on when there is no draft. Three cases, in order: a flagged
    /// current revision already carries its paragraphs and voices in its text, so that text
    /// byte for byte; otherwise the reading view's paragraphs (`transcript(for:)`'s, from the
    /// marker log) written out by `TextStructure.editorText`; otherwise, with no paragraphs,
    /// the current text.
    ///
    /// `nil` when the chain cannot be read or has no current revision, and, for an unflagged
    /// current, when its `markers.jsonl` is unreadable. Not `""`: this is a
    /// second read after `chainSnapshot`, and it can fail where the first did not (an
    /// unreadable listing, a race with trash or recovery). An empty seed would open an empty,
    /// editable box over an entry with a transcript, and the first keystroke would replace
    /// it. On `nil` the editor keeps the snapshot's current text.
    ///
    /// `nonisolated async` with a `Task.detached` read, the same shape as `chainSnapshot`.
    nonisolated func editorSeedText(for captureID: String) async -> String? {
        let capturesRoot = self.capturesRoot
        return await Task.detached(priority: .userInitiated) { () -> String? in
            let directory = SegmentLayout.captureDirectory(capturesRoot: capturesRoot,
                                                           captureID: captureID)
            guard let load = TranscriptRevisionStore.loadChain(captureDirectory: directory),
                  let current = TranscriptChain.current(TranscriptChain.ordered(load.revisions))
            else { return nil }
            let currentText = TranscriptChain.plainText(current)
            if current.textStructure != nil { return currentText }
            // Marks that cannot be read are not "no marks": seeding the flat text would let
            // the structured session flag it and detach the entry from its marks for good.
            // The same own-log readability rule the loader applies (`snappedMarkers`).
            if MarkerLogReader.load(captureDirectory: directory).isUnreadable { return nil }
            let facts = Self.manifestFacts(captureDirectory: directory)
            let paragraphs = EntryTranscriptLoader.load(
                captureDirectory: directory,
                expectedRecords: facts.committedRecords,
                attribution: .compute(sampleRate: facts.sampleRate)).paragraphs ?? []
            let structured = TextStructure.editorText(from: paragraphs)
            return structured.isEmpty ? currentText : structured
        }.value
    }

    /// Fix a Name's guarded write: refuses when a draft exists or the current revision
    /// is no longer `expectedParentID`. Does not rescan, for the same reason as above; the
    /// replace rescans once when it is done.
    func writeDraft(captureID: String, text: String, now: Date, expectedParentID: String) async throws {
        try await revisionStore.writeDraft(captureID: captureID, text: text, now: now,
                                           expectedParentID: expectedParentID)
    }

    /// Thin passthrough. Returns the minted revision id, or `nil` when the draft matched
    /// `current` and was simply deleted (design §2.5) — the editor treats both as success;
    /// only a THROW means nothing was saved.
    @discardableResult
    func closeDraft(captureID: String, reason: DraftCloseReason, now: Date) async throws -> String? {
        try await revisionStore.closeDraft(captureID: captureID, reason: reason, now: now)
    }

    // MARK: - Revision history passthrough (T7 Task 8)

    /// Thin passthrough — the revision-history panel's revert action. Every guard
    /// (missing/trashed capture, §15b.15 degraded-chain refusal, `.notMachineLineage`)
    /// lives once, inside `TranscriptRevisionStore.revert`, never duplicated here.
    /// Returns the minted revision's id.
    @discardableResult
    func revert(captureID: String, toRevisionID: String, now: Date) async throws -> String {
        try await revisionStore.revert(captureID: captureID, toRevisionID: toRevisionID, now: now)
    }
}

/// The editor writes through this model, never straight to `TranscriptRevisionStore` — one
/// store instance per file, app-wide (see `entryMetadataStore`'s own note).
extension LibraryScreenModel: TranscriptEditorStore {}

/// Fix a Name reads and writes through this model too. `allEntries` already leaves
/// out trashed entries.
extension LibraryScreenModel: ReplaceLibrary {
    var replaceableEntries: [EntryListItem] { allEntries }
}
