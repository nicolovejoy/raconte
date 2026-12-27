import SwiftUI

/// Top-level navigation (nav T4/T5): a `NavigationSplitView` with the sidebar selection
/// bound to `AppRouter`, Home pre-selected (#108). On iPhone the collapsed split view
/// lands directly on the detail column (Home) at launch — verified by
/// `NavigationUITests.testLaunchLandsDirectlyOnHomeWithNoTaps`, the load-bearing platform
/// claim the whole redesign rests on.
///
/// The detail `NavigationStack` is bound to `router.detailPath: [LibraryDestination]`
/// (T4 shipped it unbound — see the T4 review comment this replaced — because a typed
/// path has no slot for the now-deleted `RootDestination`; with that type gone the stack
/// is homogeneous and the bind is safe). Binding is what lets `AppRouter.select`'s
/// clear/keep rule drive real pops when the sidebar switches places.
struct ContentView: View {
    let services: AppServices
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    /// Draft text for the root-level New Journal alert below (nav T8, ⌘N) — separate
    /// from `JournalHeaderView`'s own `draftName`, which is that view's private `@State`
    /// and unreachable from a Mac menu command.
    @State private var newJournalName = ""

    var body: some View {
        @Bindable var router = services.router
        @Bindable var capture = services.capture
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(services: services)
        } detail: {
            NavigationStack(path: $router.detailPath) {
                detailRoot
                    .navigationDestination(for: LibraryDestination.self) { destination in
                        switch destination {
                        case .entry(let captureID, let highlight, let start):
                            // The `else` is not decoration (issue #32): a destination
                            // builder that returns nothing still pushes, so an unresolvable
                            // id used to land the owner on a blank page with no way to tell
                            // what went wrong. `item` is scope-independent now, which leaves
                            // only the honest cases — a capture that is genuinely gone.
                            if let item = services.library.item(captureID) {
                                EntryDetailView(model: services.library,
                                                item: item,
                                                pagingEnabled: PlaceRouting.journalScope(
                                                    for: services.router.place) != nil,
                                                onPage: { services.router.replaceTopEntry(with: $0) },
                                                onOpenJournal: { services.router.select(.journal($0)) },
                                                highlight: highlight,
                                                start: start)
                                    // #101, load-bearing: a page turn REPLACES this path
                                    // element in place, and a same-depth value change does
                                    // not reliably re-identify the destination view — the
                                    // init-once sub-models would stay on the OLD entry.
                                    // `.id` pins identity to the entry.
                                    .id(captureID)
                            } else {
                                ContentUnavailableView(
                                    "Entry Unavailable",
                                    systemImage: "questionmark.folder",
                                    description: Text("This entry is no longer in the library. "
                                                      + "It may have been permanently deleted."))
                                .accessibilityIdentifier("entry.unavailable")
                                .onEscape { services.router.escape() }
                            }
                        case .journalEditor(let journalID):
                            JournalEditorView(model: services.library, journalID: journalID)
                        }
                    }
            }
        }
        // Sync boots once, alongside the UI, and is never awaited by anything the owner
        // is waiting on. A `.task` on the root rather than `CaptureScreenModel.bootstrap`
        // on purpose: bootstrap is the recovery path a capture depends on, and sync must
        // not be able to delay it.
        .task { await services.sync?.launch() }
        // #108: capture's bootstrap (the crash-recovery scan) used to ride CaptureView's
        // own `.task`, which was fine while capture was the launch root. Home is now the
        // root, and recovery must not depend on the owner ever visiting capture — kick it
        // here too. `bootstrap()` is await-once, so the CaptureView copy (kept, as a belt
        // for previews/tests that mount CaptureView directly) never double-runs.
        .task { await services.capture.bootstrap() }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 560)
        #endif
        .onChange(of: services.router.place) { _, place in
            if let scope = PlaceRouting.journalScope(for: place) {
                Task { await services.library.selectJournalScope(scope) }
            }
            // Sidebar `+` (nav T9): the deferred half of `pendingEditorPush` — see its
            // doc comment on `AppRouter` for the full story. This fires once `place` has
            // already changed to the new journal, but the append STILL can't happen
            // inline here: `.onChange`'s closure runs as part of the SAME SwiftUI update
            // transaction that just swapped `detailRoot`'s content (the switch over
            // `place` below), and empirically a `NavigationStack` whose root content and
            // `path` both change within one transaction discards the path — verified with
            // `os_log` tracing showing `detailPath` correctly holding the push in memory
            // right after being set, yet the editor never rendered. An unstructured
            // `Task { @MainActor in … }` schedules the append as a genuinely separate
            // MainActor turn, after this transaction has committed and the new root has
            // actually rendered; a bare synchronous append or a same-transaction `Task`
            // step (tried: plain `.onChange` body) both reproduced the loss.
            if case .journal(let id) = place, router.pendingEditorPush == id {
                router.pendingEditorPush = nil
                let pushedRouter = services.router
                // Deliberately NOT inline (see the paragraph above): this Task defers
                // the append past the CURRENT SwiftUI update transaction — the one that
                // just swapped `detailRoot`'s content to the new root — onto the next
                // MainActor turn, which is what lets the push survive. It is a
                // deterministic one-turn defer, not a sleep-based race, but it is still
                // a race against whatever ELSE is queued on that same turn (e.g. another
                // `Task` from this same `.onChange`, or a `library.journals` mutation
                // landing at the same moment). Do not "simplify" this back into an
                // inline `pushedRouter.detailPath.append(...)` or a same-transaction
                // step — both were tried and both silently dropped the push (verified
                // with `os_log` tracing before this shape was settled on).
                Task { @MainActor in
                    pushedRouter.detailPath.append(.journalEditor(id))
                }
            }
        }
        // A deleted journal's place must not keep pointing at nothing forever — falls
        // back to `.home` rather than showing an empty list with no way out. Routed
        // through `router.apply(_:)`, not a direct `router.place =` assignment (task
        // review, minor 3): a direct assignment would let a stale `detailPath` from
        // the deleted journal's place survive the fallback and push against a place it
        // no longer belongs to.
        //
        // `apply` rather than `select` (#67 item 2): `select`'s clear-the-path
        // contract exists for a person clicking a sidebar row, but `library.journals`
        // also changes on a BACKGROUND CloudKit pull — one that can remove the very
        // journal the owner is mid-read in, with an `.entry` pushed on the path. Going
        // through `select` there would pop them straight out of the entry they were
        // reading. `PlaceRouting.reroute` carries the path decision: nothing pushed
        // stays on `resolve`'s `.home` fallback with an empty path;
        // something pushed reroutes to `.allEntries` instead, WITH the path intact —
        // the entry still exists, now unfiled, and All Entries contains it.
        //
        // Guarded to fire only when `reroute` actually disagrees with the current
        // place (nav T9): `library.journals` changes on EVERY rescan — creating a
        // journal (sidebar `+`), renaming one, setting a cover — and the old
        // `select`-based version unconditionally cleared `detailPath`
        // (`PlaceRouting.detailPath` always returns `[]`). Before this guard, the
        // sidebar `+`'s create-then-push-editor sequence lost its own push the instant
        // `createJournal`'s rescan landed here: this handler re-selected the SAME
        // place a moment later and wiped the just-appended `.journalEditor`
        // destination. Reproduced empirically (a UI test landed on the journal's
        // library screen instead of its editor) before being traced to this
        // unconditional call.
        .onChange(of: services.library.journals) { _, journals in
            let r = PlaceRouting.reroute(router.place, journals: journals, detailPath: router.detailPath)
            if r.place != router.place {
                router.apply(r)
            }
        }
        // ⌘N (nav T8, `RaconteCommands`) must work from any place — All Entries, Trash,
        // a journal, not just Capture — so this alert lives on the outermost view rather
        // than inside `JournalHeaderView`, which only mounts on the capture screen.
        // `JournalHeaderView`'s own New Journal menu item and alert stay: the capture
        // screen's journal picker is capture configuration, not navigation (design §3),
        // and removing it would take the affordance away on iPhone, where there is no
        // menu bar to reach this one.
        .alert("New Journal", isPresented: $router.showingNewJournalPrompt) {
            // `.foregroundStyle(Color.primary)` for the same reason JournalHeaderView's
            // copy has it: an alert draws on the system's own light material, but its
            // content is a builder nested inside a view tree that may set
            // `.foregroundStyle(.white)` — owner smoke 2026-08-15, "white on white,
            // can't read what I type".
            TextField("Journal name", text: $newJournalName)
                .foregroundStyle(Color.primary)
                .accessibilityIdentifier("root.newJournalNameField")
            Button("Create") {
                let name = newJournalName
                newJournalName = ""
                Task {
                    // Sidebar `+` (nav T9): push the new journal's editor once it exists.
                    // `createJournal` awaits `library.rescan()` before returning, so the
                    // journal is already in `services.library.journals` by the time this
                    // continuation resumes — `router.select` and the JournalEditorView
                    // lookup it drives cannot observe a not-yet-registered journal.
                    //
                    // The push itself is queued, not inline (`AppRouter.pendingEditorPush`
                    // doc comment has the full story): a `NavigationStack` whose ROOT
                    // content changes in the SAME synchronous update as a non-empty `path`
                    // discards the path, so `select` immediately followed by
                    // `detailPath.append` in one breath silently drops the push — confirmed
                    // empirically with `os_log` traces before this queue replaced it.
                    // `select` still runs first, since `pendingEditorPush` is consumed by
                    // `.onChange(of: place)`, which only fires once `place` has actually
                    // changed.
                    guard let created = await services.capture.createJournal(name: name) else { return }
                    services.router.pendingEditorPush = created.id
                    services.router.select(.journal(created.id))
                }
            }
            .disabled(JournalRegistry.isBlankName(newJournalName))
            Button("Cancel", role: .cancel) { newJournalName = "" }
        }
        // #234: one alert for both callers of `createJournal`, this root prompt and the
        // capture screen's own. The flag lives on the model, so it is here on the outermost
        // view whichever screen asked.
        .alert("Couldn’t create the journal", isPresented: $capture.journalCreateFailed) {
            Button("OK") { capture.journalCreateFailed = false }
        } message: {
            Text("The journal didn’t save. Try again.")
        }
    }

    @ViewBuilder private var detailRoot: some View {
        switch services.router.place {
        case .home:
            HomeView(library: services.library,
                     capture: services.capture,
                     onOpenJournal: { services.router.select(.journal($0)) },
                     onNewEntry: {
                         services.router.select(.capture)
                         Task { await services.capture.beginCapture() }
                     })
                .tint(InkTone.accent.color)
                .background(InkTone.paper.color)
        case .capture:
            CaptureView(model: services.capture)
                .escapesFromRoot(services.router)
        case .allEntries:
            // Not a journal (spec ruling 5) — the floating record button starts capture
            // into whatever journal is already current, unchanged (Task 11 drift ruling).
            LibraryView(model: services.library, title: "All Entries", journal: nil,
                        onCreateEntry: { services.router.detailPath.append(.entry($0, start: $1)) },
                        onRecord: {
                            services.router.select(.capture)
                            Task { await services.capture.beginCapture() }
                        },
                        onEscape: listEscape)
                .tint(InkTone.accent.color)
                .background(InkTone.paper.color)
        case .journal(let id):
            // Routes and starts the reading in one motion (owner ruling 2026-08-29,
            // option 1): `beginCapture(inJournal:)` selects THIS journal through the
            // same `CaptureScreenModel.selectJournal` call the capture screen's own
            // journal switcher (`JournalPickerSheet` via `CaptureView`) uses, so the
            // floating record button and the capture-screen picker never disagree
            // about how a journal gets chosen — then starts recording.
            LibraryView(model: services.library,
                        title: libraryTitle,
                        journal: services.library.journals.first { $0.id == id },
                        onEditJournal: { services.router.detailPath.append(.journalEditor($0)) },
                        onCreateEntry: { services.router.detailPath.append(.entry($0, start: $1)) },
                        onRecord: {
                            services.router.select(.capture)
                            Task { await services.capture.beginCapture(inJournal: id) }
                        },
                        onEscape: listEscape)
                .tint(InkTone.accent.color)
                .background(InkTone.paper.color)
        case .trash:
            TrashView(model: services.library, onEscape: listEscape,
                      onOpenEntry: { services.router.detailPath.append(.entry($0)) })
                .tint(InkTone.accent.color)
                .background(InkTone.paper.color)
        case .search:
            SearchView(model: services.searchScreen, library: services.library,
                       router: services.router)
                .escapesFromRoot(services.router)
                .tint(InkTone.accent.color)
                .background(InkTone.paper.color)
        case .about:
            AboutView(sync: services.sync, exportRunner: services.exportRunner)
                .escapesFromRoot(services.router)
                .tint(InkTone.accent.color)
                .background(InkTone.paper.color)
        case .debug:
            #if DEBUG
            DebugMenuView(sync: services.sync)
                .escapesFromRoot(services.router)
            #else
            CaptureView(model: services.capture)
                .escapesFromRoot(services.router)
            #endif
        }
    }

    /// Esc for a list at the root of the detail column: nil while something is pushed over it.
    private var listEscape: (() -> Void)? {
        services.router.detailPath.isEmpty ? { services.router.escape() } : nil
    }

    /// The library screen's title comes from the PLACE, not a fixed "Library" string —
    /// "All Entries" for the cross-journal scope, the journal's own name for a scoped one.
    /// No `default:`, same convention as `PlaceRouting`'s own switches: a place this
    /// property doesn't know how to title should fail to build, not silently say "Library".
    private var libraryTitle: String {
        switch services.router.place {
        case .allEntries:
            return "All Entries"
        case .journal(let id):
            return services.library.journals.first(where: { $0.id == id })?.name ?? "Library"
        case .home, .capture, .trash, .search, .about, .debug:
            return "Library"
        }
    }
}

private extension View {
    /// Esc for a screen at the root of the detail column: off while something is pushed
    /// over it. The lists take `listEscape` instead.
    func escapesFromRoot(_ router: AppRouter) -> some View {
        onEscape(enabled: router.detailPath.isEmpty) { router.escape() }
    }
}

#Preview {
    ContentView(services: AppServices())
}
