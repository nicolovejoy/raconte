import Foundation
import Observation

/// Every screen the app can be showing, as one value. The navigation redesign (T1-T9)
/// routes the whole window off this instead of the ad-hoc tab/sheet/push state the
/// pre-redesign screens each grew independently.
///
/// `.debug` is always a member of the type — only its *listing* in the sidebar is
/// gated `#if DEBUG` (`SidebarModel.rows`'s `includesDebug` flag). Keeping the case
/// itself unconditional means `PlaceRouting`'s switches stay exhaustive on every
/// build configuration; a `#if DEBUG` case would force `default:` in release builds,
/// which is exactly the silent-fallback hazard the no-`default` convention exists to
/// prevent.
enum Place: Hashable, Sendable {
    case home
    case capture
    case journal(String)      // journal id
    case allEntries
    case trash
    case search
    case about
    case debug
}

/// One sidebar row. Pure data — `SidebarView` (a later task) only lays it out.
struct PlaceRow: Identifiable, Equatable, Sendable {
    var place: Place
    var title: String
    var subtitle: String?          // a journal's derived date range, nil otherwise
    var systemImage: String?       // nil for journal rows (they draw a cover thumbnail)
    var journalID: String?         // non-nil ⇒ draw JournalCoverThumbnail
    var accessibilityIdentifier: String
    /// #255: the live entries filed under a journal, `nil` when the row shows no count
    /// (every fixed row, and a journal with none). Set only by `SidebarModel.rows`.
    var entryCount: Int? = nil
    var id: Place { place }

    /// What `.badge` takes: SwiftUI draws no badge for 0.
    var badgeCount: Int { entryCount ?? 0 }

    /// The count as the row's accessibility value, in the journal picker's words
    /// ("1 entry", "3 entries"). `nil` when the row shows no count.
    var entryCountText: String? {
        entryCount.map { $0 == 1 ? "1 entry" : "\($0) entries" }
    }
}

enum SidebarModel {
    /// Row order and titles (locked): Home, Capture, then one row per journal in
    /// DISPLAY order (`Array<Journal>.displayOrdered` — createdAt ascending, id
    /// tie-break), then All Entries, then Trash, then Search (#194), then About, then Debug
    /// when `includesDebug`. Superseded 2026-08-21 (owner report, issue #79): this used to
    /// say "registry order", but registry order is per-device insertion history and
    /// differs between devices — the sidebar showed a different journal order on every
    /// device and surface as a result. Home prepended 2026-08-29 (#108): the bookshelf
    /// landing, sidebar-reachable ahead of the launch-place flip in Task 3.
    ///
    /// `dateRanges` is journalID → formatted range (or absent). Caller supplies it from
    /// `LibraryScreenModel.dateRange(forJournal:)` so this stays pure.
    ///
    /// `entryCounts` (#255) is journalID → `LibraryScreenModel.entryCount(forJournal:)`,
    /// supplied the same way. A journal absent from it, or at 0, shows no count; no
    /// other row shows one.
    static func rows(journals: [Journal],
                     dateRanges: [String: String],
                     entryCounts: [String: Int] = [:],
                     includesDebug: Bool) -> [PlaceRow] {
        var rows: [PlaceRow] = [
            // "house", not "books.vertical.fill" (controller ruling, #108 task 2):
            // the filled-books variant read as too confusable with All Entries'
            // "books.vertical" at sidebar size.
            PlaceRow(place: .home,
                     title: "Home",
                     subtitle: nil,
                     systemImage: "house",
                     journalID: nil,
                     accessibilityIdentifier: "sidebar.home"),
            PlaceRow(place: .capture,
                     title: "Capture",
                     subtitle: nil,
                     systemImage: "mic.circle",
                     journalID: nil,
                     accessibilityIdentifier: "sidebar.capture")
        ]

        for journal in journals.displayOrdered {
            rows.append(PlaceRow(place: .journal(journal.id),
                                 title: journal.name,
                                 subtitle: dateRanges[journal.id],
                                 systemImage: nil,
                                 journalID: journal.id,
                                 accessibilityIdentifier: "sidebar.journal.\(journal.id)",
                                 entryCount: entryCounts[journal.id].flatMap { $0 > 0 ? $0 : nil }))
        }

        rows.append(PlaceRow(place: .allEntries,
                             title: "All Entries",
                             subtitle: nil,
                             systemImage: "books.vertical",
                             journalID: nil,
                             accessibilityIdentifier: "sidebar.allEntries"))
        rows.append(PlaceRow(place: .trash,
                             title: "Trash",
                             subtitle: nil,
                             systemImage: "trash",
                             journalID: nil,
                             accessibilityIdentifier: "sidebar.trash"))
        // #194: between Trash and About, the place the search plan gives it. It searches
        // every journal and All Entries, never the trash.
        rows.append(PlaceRow(place: .search,
                             title: "Search",
                             subtitle: nil,
                             systemImage: "magnifyingglass",
                             journalID: nil,
                             accessibilityIdentifier: "sidebar.search"))

        // #89: Release-visible diagnostics (version, environment, sync status). Listed
        // in EVERY build — bottom-of-list utility, but Debug stays last where the
        // owner's muscle memory expects it.
        rows.append(PlaceRow(place: .about,
                             title: "About",
                             subtitle: nil,
                             systemImage: "info.circle",
                             journalID: nil,
                             accessibilityIdentifier: "sidebar.about"))

        if includesDebug {
            rows.append(PlaceRow(place: .debug,
                                 title: "Debug",
                                 subtitle: nil,
                                 systemImage: "ladybug",
                                 journalID: nil,
                                 accessibilityIdentifier: "sidebar.debug"))
        }

        return rows
    }
}

/// The sidebar's Capture row visibility guarantee (design §5): whether a capture is
/// live from ANY other place, and how long it's been running. Pure — `SidebarView`/
/// `SidebarRowView` (nav T6) only render it; `NavigationUITests
/// .testARecordingSurvivesNavigatingAwayAndComingBack` pins the SwiftUI half this type
/// cannot express.
struct CaptureSidebarRow: Equatable, Sendable {
    var isLive: Bool
    var elapsedText: String?     // nil when not live

    /// `isLive` is true for exactly `.preparing, .recording, .interrupted, .resuming,
    /// .stopping` — the same set `CaptureLayoutModel.make` treats as `.capturing`
    /// (`CaptureLayoutModel.swift:116`). Exhaustive switch over `CaptureState`, no
    /// `default` — same rule as `CaptureLayoutModel.make` and `MarkerControlsModel.make`:
    /// a new phase must be classified here explicitly, not fall through silently.
    static func make(phase: CaptureState, elapsed: TimeInterval) -> CaptureSidebarRow {
        switch phase {
        case .preparing, .recording, .interrupted, .resuming, .stopping:
            return CaptureSidebarRow(isLive: true,
                                     elapsedText: CaptureCoordinator.formatDuration(elapsed))
        case .idle, .captured, .finalizing, .complete:
            return CaptureSidebarRow(isLive: false, elapsedText: nil)
        }
    }
}

enum PlaceRouting {
    static let launchPlace: Place = .home

    /// Selecting any place — including the one you're already in — resets the detail
    /// path to root. Different place: obviously clears it. Same place: pops to root
    /// too, the universal sidebar idiom (Mail, Notes, Files) — re-clicking a row you're
    /// already on returns to that place's landing screen rather than being a dead click.
    /// Superseded 2026-08-17 (Gate B I1): the old rule ("re-selecting keeps the path")
    /// was written for iPhone, where the sidebar is reachable only at depth 0 so the
    /// path is always empty when a re-select can even happen. On Mac/iPad the Capture
    /// place can carry a pushed entry (the post-stop receipt's entry card pushes onto
    /// this same path), and re-selecting Capture via its sidebar row or ⌘1 did nothing —
    /// a dead click on the exact gesture meant to return there.
    static func detailPath(afterSelecting new: Place,
                           from old: Place,
                           path: [LibraryDestination]) -> [LibraryDestination] {
        []
    }

    /// A `.journal(id)` for a journal that is not in the registry falls back to
    /// `.home`. Every other place resolves to itself. No `default:` — a new `Place`
    /// case must be handled here explicitly, per the repo convention
    /// (`CaptureLayoutModel.make`, `MarkerControlsModel.make`).
    static func resolve(_ place: Place, journals: [Journal]) -> Place {
        switch place {
        case .journal(let id):
            return journals.contains { $0.id == id } ? place : .home
        case .home, .capture, .allEntries, .trash, .search, .about, .debug:
            return place
        }
    }

    /// The pair `resolve` alone cannot express (#67 item 2): what happens to the
    /// pushed detail path when a background journals pull (CloudKit) removes the
    /// journal you're currently in. `resolve` always lands `.home` for a vanished
    /// journal, which is the right answer only when nothing is pushed — routing a
    /// vanished journal through `AppRouter.select` unconditionally clears the path
    /// (`detailPath(afterSelecting:from:path:)` always returns `[]`), which pops the
    /// owner straight out of the entry they were reading. `reroute` carries the path
    /// decision `resolve` cannot: same place → unchanged; otherwise the path is
    /// preserved ONLY when its LAST element is `.entry(...)` — that entry still exists
    /// (now unfiled) and All Entries contains it, so the destination becomes
    /// `.allEntries` with the path kept. Every other case (an empty path, or a path
    /// whose last element is `.journalEditor(...)`) clears the path and lands wherever
    /// `resolve` says: a `.journalEditor(J)` for the very journal that vanished is a
    /// dead screen, not a survivor — preserving it would push the owner onto an editor
    /// for a journal that no longer exists.
    struct Reroute: Equatable {
        var place: Place
        var detailPath: [LibraryDestination]
    }

    static func reroute(_ place: Place, journals: [Journal], detailPath: [LibraryDestination]) -> Reroute {
        let resolved = resolve(place, journals: journals)
        guard resolved != place else {
            return Reroute(place: place, detailPath: detailPath)
        }
        if let last = detailPath.last, case .entry = last {
            return Reroute(place: .allEntries, detailPath: detailPath)
        }
        return Reroute(place: resolved, detailPath: [])
    }

    /// The scope the entry list must run under. `nil` for places that are not entry
    /// lists. No `default:`, same reasoning as `resolve`.
    static func journalScope(for place: Place) -> JournalScope? {
        switch place {
        case .allEntries:
            return .all
        case .journal(let id):
            return .journal(id)
        case .home, .capture, .trash, .search, .about, .debug:
            return nil
        }
    }
}

@MainActor @Observable
final class AppRouter {
    /// Moving INTO `.search` from another place is an arrival at Search (#194): the one
    /// moment the Search screen re-seeds its journal scope and focuses its field. Re-selecting
    /// Search while already there, and Back from an opened result, are not arrivals — the
    /// place never left `.search`.
    var place: Place = PlaceRouting.launchPlace {
        didSet {
            if place == .search, oldValue != .search { onSearchArrived?() }
        }
    }
    /// Bound to the detail `NavigationStack` (`ContentView.swift`, nav T5) — nav T4 shipped
    /// this unbound, since a typed path had no slot for the `RootDestination` pushes still
    /// in use then; T5 retired `RootDestination`, so the stack is homogeneous and the bind
    /// is safe.
    var detailPath: [LibraryDestination] = []
    /// Consumed by T8's ⌘N and T8's root alert.
    var showingNewJournalPrompt = false
    /// A journal editor to push once its journal's place has actually become root
    /// (nav T9, sidebar `+`). NOT pushed inline with `select`: a `NavigationStack`
    /// whose ROOT content identity changes (via `ContentView.detailRoot`'s switch,
    /// following `place`) in the SAME synchronous update as a non-empty `path` discards
    /// the path — the stack resets to show just the new root. Confirmed empirically
    /// (os_log traces showed `detailPath` correctly holding `[.journalEditor]`
    /// immediately after `select` + `.append`, yet the rendered screen was the journal's
    /// plain library, never the editor) before this queue replaced the inline append.
    /// `ContentView`'s `.onChange(of: place)` consumes this once the new root has
    /// actually rendered, in a later, separate update pass.
    var pendingEditorPush: String?
    /// #183 rule 1: fired with the journal id every time a journal place is selected, so the
    /// capture screen can follow the journal the owner last looked at. Wired by
    /// `AppServices` to `CaptureScreenModel.adoptViewedJournal`; the router itself knows
    /// nothing about capture. Not fired by `apply(_:)` — a background reroute after a
    /// journals pull is not the owner choosing a journal.
    @ObservationIgnored var onJournalSelected: ((String) -> Void)?
    /// #194: fired on each arrival at the Search place (see `place`). Wired by `AppServices`
    /// to `SearchScreenModel.arrived`; synchronous, so the screen is seeded before it first
    /// renders for that visit.
    @ObservationIgnored var onSearchArrived: (() -> Void)?

    func select(_ place: Place) {
        detailPath = PlaceRouting.detailPath(afterSelecting: place, from: self.place, path: detailPath)
        self.place = place
        if case .journal(let id) = place { onJournalSelected?(id) }
    }

    /// Applies a `PlaceRouting.Reroute` directly — sets `place` and `detailPath`
    /// verbatim, unlike `select`, which always clears the path. `ContentView`'s
    /// `.onChange(of: services.library.journals)` uses this (#67 item 2): a
    /// background journals pull that removes the current journal must not pop the
    /// entry the owner is reading, which `select`'s unconditional clear would do.
    func apply(_ reroute: PlaceRouting.Reroute) {
        place = reroute.place
        detailPath = reroute.detailPath
    }

    /// Pops `detailPath` if non-empty; no-op otherwise.
    func goBack() {
        guard !detailPath.isEmpty else { return }
        detailPath.removeLast()
    }

    var canGoBack: Bool { !detailPath.isEmpty }

    /// Esc: up one level. A pushed screen pops; a top-level place other than Home goes
    /// Home; Home itself has nowhere to go. No `default:`, same reasoning as `resolve`.
    func escape() {
        guard detailPath.isEmpty else {
            goBack()
            return
        }
        switch place {
        case .home:
            return
        case .capture, .journal, .allEntries, .trash, .search, .about, .debug:
            select(.home)
        }
    }

    /// A click on the sidebar row that is already selected: pops to that place's root.
    /// Sets only the path, so `onJournalSelected` does not fire for a journal the owner
    /// never left. Any other row is ignored; selecting it is `select`'s job.
    func returnToRoot(ifSelected selected: Place) {
        guard selected == place, !detailPath.isEmpty else { return }
        detailPath = []
    }

    /// #101: a page turn — the top `.entry` element of the path is REPLACED, never
    /// popped-and-pushed, and never swapped in-place inside the detail view (its
    /// sub-models are init-once, keyed to captureID). Navigation-expressed paging is
    /// what makes the departing screen's onDisappear commit contracts fire for free.
    /// Guarded: a non-entry top (journal editor) or an empty path is a no-op.
    func replaceTopEntry(with captureID: String) {
        guard case .entry = detailPath.last else { return }
        detailPath[detailPath.count - 1] = .entry(captureID)
    }

    /// ⌘N (nav T8): must work from any place, not just the capture screen, so the flag
    /// lives here rather than in `CaptureView`'s private `@State`. The root
    /// alert on `ContentView` observes `showingNewJournalPrompt` directly.
    func requestNewJournal() {
        showingNewJournalPrompt = true
    }

    /// #194, ⌘F: bumped once per request; `SearchView` focuses its field when it moves. A
    /// count rather than a flag, so a second press with the field already focused is still
    /// a change the view sees.
    private(set) var searchFieldFocusRequest = 0

    /// True while the Search screen itself is on top: the Search place with nothing pushed
    /// over it. An entry opened from a result keeps `place == .search`, but its field is not
    /// on screen, and ⌘F there belongs to the entry (`TranscriptEditorView`'s Find).
    var claimsSearchFind: Bool {
        place == .search && detailPath.isEmpty
    }

    /// ⌘F on the Search screen. Anywhere else a no-op: the command exists only there
    /// (`RaconteCommands`), and this guard keeps the router honest if it is ever called
    /// from somewhere else.
    func requestSearchFieldFocus() {
        guard claimsSearchFind else { return }
        searchFieldFocusRequest &+= 1
    }
}
