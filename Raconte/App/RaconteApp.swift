import SwiftUI

/// Everything the app-wide navigation redesign (T1-T9) routes off: one `LibraryScreenModel`,
/// one `CaptureScreenModel` built over it, one `AppRouter`. Built here — rather than as
/// `ContentView`-private `@State` — because macOS `Commands` (Task 8) live on the `Scene`,
/// outside any view, and cannot reach a view-private property.
@MainActor @Observable
final class AppServices {
    let library: LibraryScreenModel
    let capture: CaptureScreenModel
    let router: AppRouter
    /// Nil in every build that must not talk to CloudKit — see `SyncCoordinator.live()`,
    /// which refuses under XCTest (this app is the unit suite's test host) and under the
    /// UI-test harness. Nothing on screen depends on it: sync is a background concern
    /// that never blocks or delays capture (M4 design §8).
    let sync: SyncCoordinator?
    /// T13: `AboutView`'s "Export archive…" action. Built here, once, at app-composition
    /// time — never as a view's own `@State` default, which would re-run the
    /// `ArchiveExporter` construction (and its `AppContainer.containerRoot(capturesRoot:)`
    /// path math) every time that view value gets constructed. `AppVersion`/`BuildInfo`
    /// are the same two bundle-reading types the About rows already read, so this is the
    /// only place that pairs `CFBundleShortVersionString`/`CFBundleVersion` for the
    /// export manifest.
    let exportRunner: ExportRunner
    /// #194: nil until the index has been opened off the main actor (a few milliseconds;
    /// never on the launch path), and nil for good where `SearchServices.live` builds
    /// nothing (the unit-test runner, an Xcode preview). `searchScreen` is connected to it
    /// when it lands.
    private(set) var search: SearchServices?
    /// #194: the Search place's model. Built with no index, because there is none yet at
    /// `init`; where `search` stays nil it stays unconnected and finds nothing.
    let searchScreen: SearchScreenModel
    /// The find and replace screen's model. Lives here so a pop loses nothing. Constructing
    /// it reads no file: `corrections.json` is first read when the Search place's Find and
    /// Replace row appears (`ReplaceScreenModel.arrived()`).
    let replaceScreen: ReplaceScreenModel

    init() {
        let library = LibraryScreenModel.live()
        self.library = library
        self.capture = CaptureScreenModel.liveWithTranscription(library: library)
        self.router = AppRouter()
        // Constructed and nothing else: no file is read and no query runs until the owner
        // types. The same per-device current journal the capture screen files into.
        self.searchScreen = SearchScreenModel(searching: nil, unavailableReason: nil,
                                              library: library, currentJournal: CurrentJournal())
        // Same container root as the exporter below, so the UI-test harness root is honoured.
        self.replaceScreen = ReplaceScreenModel(
            library: library,
            corrections: CorrectionsStore(fileURL: AppContainer.correctionsURL(
                containerRoot: AppContainer.containerRoot(capturesRoot: library.capturesRoot))))
        // Built from the library's own stores, never its own copies — see
        // `SyncCoordinator.live(library:)`.
        self.sync = SyncCoordinator.live(library: library)
        // #157: the exporter reads the SAME container the library scans — derived from the
        // library's captures root, never `AppContainer.root()` on its own, which ignores the
        // `RACONTE_UITEST_ID` harness redirect and would export an empty sandbox under UI
        // test while the sheet counted the seeded entries. In production the two are the
        // same directory.
        self.exportRunner = ExportRunner(exporter: ArchiveExporter(
            containerRoot: AppContainer.containerRoot(capturesRoot: library.capturesRoot),
            appVersion: AppVersion.shortVersion(),
            build: AppVersion.displayString(short: nil, build: BuildInfo.buildNumber)))
        // M4 T6: the finalize-completion choke point (`CaptureScreenModel
        // .finishCurrentCapture` → `FinalizeArtifactPush.push`) needs a `SyncHooks` of
        // its own — it fires `.audio`/`.liveLog` too, which are not
        // `EntryMetadataStore`'s concern to notify about. Wired here, after `sync`
        // exists, for the same construction-order reason `SyncCoordinator.live`
        // attaches the library's stores after building the coordinator.
        if let sync { capture.attach(syncHooks: sync) }
        // #183 rule 1: sidebar/Home → journal makes that journal the capture journal, so
        // the Capture row (and Home's "New entry", and All Entries' record button) file
        // into the journal the owner was just looking at.
        Self.wireJournalFollowing(router: router, capture: capture)
        // #194: each arrival at the Search place re-seeds its scope and focuses its field.
        Self.wireSearchArrival(router: router, searchScreen: searchScreen)
        // #82: `deleteJournal`'s on-demand resolution of a worthless zero-frame blocker
        // must never resolve out from under a capture that is actively recording — this
        // is the only way it can tell. Weak: `capture` already holds `library` strongly
        // (see that property's own doc comment), so a strong capture here would be
        // library -> closure -> capture -> library, a retain cycle.
        library.attachActiveCaptureProbe { [weak capture = self.capture] in capture?.coordinator.activeCaptureID }
        // Invariant 3 (design §8): one `LibraryScreenModel` app-wide. `CaptureScreenModel`
        // resolves its own `library` internally (accepting an already-built instance or
        // minting one), so an assert here — not a unit test, which would have to stand up
        // the live composition root to check it, worse than the bug it guards — is the
        // same style as `CaptureScreenModel.swift:173`/`:214`.
        assert(capture.library === library,
               "AppServices must thread ONE LibraryScreenModel into CaptureScreenModel")
        // #194: the search index. Same container root as the exporter above (derived from the
        // library's captures root, so the UI-test harness root is honoured). Opened off the
        // main actor; the library then hands it every scan's entries.
        // `attach` itself reconciles a scan that published before the index was ready.
        // `SearchServices.live` is the only way in, and it answers nil where no index may be
        // built (the unit-test runner, whose host is this app over the real container; an
        // Xcode preview): then nothing is constructed, opened or attached.
        let containerRoot = AppContainer.containerRoot(capturesRoot: library.capturesRoot)
        let environment = ProcessInfo.processInfo.environment
        Task { [weak self] in
            let services = await Task.detached(priority: .utility) {
                SearchServices.live(containerRoot: containerRoot, environment: environment)
            }.value
            guard let self, let services else { return }
            self.search = services
            // Ready, or unavailable with its reason: either way the screen stops waiting.
            self.searchScreen.connect(searching: services.index,
                                      unavailableReason: services.unavailableReason)
            guard let indexer = services.indexer else { return }
            self.library.attach(searchReconciler: indexer)
        }
    }
}

extension AppServices {
    /// #183 rule 1, as a function of its own so a test can pin the wiring with a
    /// fake-backed model (`init` needs the live stores). `adoptViewedJournal` is guarded
    /// to an idle capture, so browsing mid-recording never re-files the live entry.
    /// Weak: `capture` already holds `library`, and the router is owned alongside both.
    static func wireJournalFollowing(router: AppRouter, capture: CaptureScreenModel) {
        router.onJournalSelected = { [weak capture] in capture?.adoptViewedJournal($0) }
    }

    /// #194 (Ruling 34), a function of its own for the same reason: a test pins it with a
    /// model over a temporary library. Weak, as above.
    static func wireSearchArrival(router: AppRouter, searchScreen: SearchScreenModel) {
        router.onSearchArrived = { [weak searchScreen] in searchScreen?.arrived() }
    }
}

@main
struct RaconteApp: App {
    @State private var services = AppServices()
    /// M4 T12 (design §3, "fetch on launch, foreground, and silent push"): the
    /// foreground half. Launch's own fetch is `ContentView`'s `.task { sync?.launch() }`
    /// — this covers the scene coming back to `.active` afterward (backgrounded then
    /// resumed). Not unit-testable (no UI-test harness reaches `Scene` composition on
    /// this project); `SyncCoordinator.foregrounded()` itself is exercised directly.
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(services: services)
        }
        #if os(macOS)
        .commands { RaconteCommands(services: services) }
        #endif
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task { await services.sync?.foregrounded() }
        }
    }
}
