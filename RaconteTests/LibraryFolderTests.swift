import XCTest
@testable import Raconte

/// #249: which library folder a build opens, and when the folder under the production
/// name is moved out of the way first. Every cell is pinned: this table decides which
/// library a build can push to CloudKit.
final class LibraryFolderTests: XCTestCase {

    // MARK: Which folder

    func testAProductionBuildThatCanSyncOpensRaconte() {
        XCTAssertEqual(LibraryFolder.kind(environment: .production, canSync: true), .production)
        XCTAssertEqual(LibraryFolder.production.rawValue, "Raconte",
                       "the phone's library keeps its name, so it needs no migration")
    }

    func testADevelopmentBuildThatCanSyncOpensItsOwnFolder() {
        XCTAssertEqual(LibraryFolder.kind(environment: .development, canSync: true), .development)
        XCTAssertEqual(LibraryFolder.development.rawValue, "Raconte-development")
    }

    func testABuildThatCannotSyncOpensTheLocalFolderWhateverItDetects() {
        XCTAssertEqual(LibraryFolder.kind(environment: .production, canSync: false), .local)
        XCTAssertEqual(LibraryFolder.kind(environment: .development, canSync: false), .local)
        XCTAssertEqual(LibraryFolder.local.rawValue, "Raconte-local")
    }

    func testTheThreeFoldersHaveThreeNames() {
        XCTAssertEqual(Set(LibraryFolder.allCases.map(\.rawValue)).count, 3)
    }

    // MARK: The marker

    func testAProductionBuildCarriesNoMarker() {
        XCTAssertNil(LibraryFolder.production.marker,
                     "the owner's real journal shows nothing extra")
    }

    func testADevelopmentBuildIsMarked() {
        XCTAssertEqual(LibraryFolder.development.marker,
                       LibraryFolder.Marker(banner: "DEVELOPMENT · test library", dock: "DEV"))
    }

    func testABuildThatCannotSyncIsMarked() {
        XCTAssertEqual(LibraryFolder.local.marker,
                       LibraryFolder.Marker(banner: "LOCAL · test library, no sync", dock: "LOCAL"))
    }

    func testEveryFolderButProductionIsMarked() {
        for kind in LibraryFolder.allCases where kind != .production {
            XCTAssertNotNil(kind.marker, "\(kind) opens a test library and must say so")
        }
    }

    // MARK: The plan

    private let aside = "Raconte-development-set-aside-X"

    private func plan(_ kind: LibraryFolder, tag: CloudKitEnvironment?, developmentExists: Bool)
        -> LibraryFolder.Plan {
        LibraryFolder.plan(kind: kind, productionFolderTag: tag,
                           developmentFolderExists: developmentExists, setAsideName: aside)
    }

    func testALocalBuildNeverMovesAnything() {
        for tag in [CloudKitEnvironment?.none, .production, .development] {
            for exists in [false, true] {
                XCTAssertEqual(plan(.local, tag: tag, developmentExists: exists), .open)
            }
        }
    }

    func testADevelopmentBuildAdoptsADevelopmentLibraryLeftUnderTheProductionName() {
        XCTAssertEqual(plan(.development, tag: .development, developmentExists: false),
                       .moveProductionFolder(to: "Raconte-development"))
    }

    func testADevelopmentBuildLeavesTheProductionFolderAloneOnceItHasItsOwn() {
        for tag in [CloudKitEnvironment?.none, .production, .development] {
            XCTAssertEqual(plan(.development, tag: tag, developmentExists: true), .open)
        }
    }

    func testADevelopmentBuildNeverAdoptsAFolderNotTaggedDevelopment() {
        XCTAssertEqual(plan(.development, tag: .production, developmentExists: false), .open)
        XCTAssertEqual(plan(.development, tag: nil, developmentExists: false), .open)
    }

    func testAProductionBuildOpensAFolderNotTaggedDevelopment() {
        for exists in [false, true] {
            XCTAssertEqual(plan(.production, tag: .production, developmentExists: exists), .open)
            XCTAssertEqual(plan(.production, tag: nil, developmentExists: exists), .open)
        }
    }

    func testAProductionBuildMovesADevelopmentLibraryOutOfItsFolder() {
        XCTAssertEqual(plan(.production, tag: .development, developmentExists: false),
                       .moveProductionFolder(to: "Raconte-development"))
    }

    func testAProductionBuildSetsASecondDevelopmentLibraryAside() {
        XCTAssertEqual(plan(.production, tag: .development, developmentExists: true),
                       .moveProductionFolder(to: aside))
    }

    // MARK: Resolving on disk

    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("LibraryFolderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    /// A library folder holding one marker file, tagged as `tag` when given.
    private func makeFolder(_ name: String, tag: String? = nil, marker: String = "marker") throws {
        let folder = base.appendingPathComponent(name, isDirectory: true)
        let sync = folder.appendingPathComponent("sync", isDirectory: true)
        try FileManager.default.createDirectory(at: sync, withIntermediateDirectories: true)
        try Data(marker.utf8).write(to: folder.appendingPathComponent("journals.json"))
        if let tag { try Data(tag.utf8).write(to: sync.appendingPathComponent("environment")) }
    }

    private func marker(_ name: String) -> String? {
        let url = base.appendingPathComponent(name).appendingPathComponent("journals.json")
        return (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: base.appendingPathComponent(name).path)
    }

    func testTheTagIsReadFromTheBookkeepingStoresOwnFile() throws {
        try makeFolder("Raconte", tag: "development\n")
        let root = base.appendingPathComponent("Raconte")
        XCTAssertEqual(LibraryFolder.environmentTag(libraryRoot: root), .development)
        XCTAssertEqual(SyncBookkeepingStore.environmentTagURL(root: AppContainer.syncRoot(containerRoot: root)).path,
                       root.appendingPathComponent("sync/environment").path,
                       "the fixture writes the tag where the bookkeeping store keeps it")
        XCTAssertNil(LibraryFolder.environmentTag(libraryRoot: base.appendingPathComponent("absent")))
    }

    func testADevelopmentLaunchRenamesTheTaggedFolderAndKeepsItsContents() throws {
        try makeFolder("Raconte", tag: "development", marker: "dev library")

        let resolution = LibraryFolder.resolve(base: base, kind: .development, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte-development", syncAllowed: true))
        XCTAssertFalse(exists("Raconte"))
        XCTAssertEqual(marker("Raconte-development"), "dev library")
    }

    func testAProductionLaunchMovesTheDevelopmentLibraryAwayAndOpensAFreshRaconte() throws {
        try makeFolder("Raconte", tag: "development", marker: "dev library")

        let resolution = LibraryFolder.resolve(base: base, kind: .production, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte", syncAllowed: true))
        XCTAssertFalse(exists("Raconte"), "resolve creates nothing; the fresh folder is the caller's to make")
        XCTAssertEqual(marker("Raconte-development"), "dev library")
    }

    func testAProductionLaunchSetsASecondDevelopmentLibraryAsideAndKeepsBoth() throws {
        try makeFolder("Raconte", tag: "development", marker: "second")
        try makeFolder("Raconte-development", tag: "development", marker: "first")

        let resolution = LibraryFolder.resolve(base: base, kind: .production, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte", syncAllowed: true))
        XCTAssertEqual(marker("Raconte-development"), "first")
        XCTAssertEqual(marker(aside), "second")
        XCTAssertFalse(exists("Raconte"))
    }

    func testAProductionLaunchLeavesAProductionLibraryWhereItIs() throws {
        try makeFolder("Raconte", tag: "production", marker: "real journal")

        let resolution = LibraryFolder.resolve(base: base, kind: .production, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte", syncAllowed: true))
        XCTAssertEqual(marker("Raconte"), "real journal")
        XCTAssertFalse(exists("Raconte-development"))
    }

    func testADevelopmentLaunchNeverTouchesAProductionLibrary() throws {
        try makeFolder("Raconte", tag: "production", marker: "real journal")

        let resolution = LibraryFolder.resolve(base: base, kind: .development, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte-development", syncAllowed: true))
        XCTAssertEqual(marker("Raconte"), "real journal")
        XCTAssertFalse(exists("Raconte-development"), "resolve creates nothing")
    }

    func testALocalLaunchMovesNothing() throws {
        try makeFolder("Raconte", tag: "development", marker: "dev library")

        let resolution = LibraryFolder.resolve(base: base, kind: .local, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte-local", syncAllowed: true))
        XCTAssertEqual(marker("Raconte"), "dev library")
        XCTAssertFalse(exists("Raconte-development"))
    }

    /// The move fails when its destination is already there. A file stands in for that:
    /// `developmentFolderExists` asks for a directory, so the plan still says move.
    private func blockTheMove() throws {
        try Data().write(to: base.appendingPathComponent("Raconte-development"))
    }

    func testAProductionLaunchWhoseMoveFailsOpensTheFolderWithSyncOff() throws {
        try makeFolder("Raconte", tag: "development", marker: "dev library")
        try blockTheMove()

        let resolution = LibraryFolder.resolve(base: base, kind: .production, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte", syncAllowed: false),
                       "a Development library still under the production name must not sync to Production")
        XCTAssertEqual(marker("Raconte"), "dev library")
    }

    func testADevelopmentLaunchWhoseMoveFailsOpensTheFolderWhereItIs() throws {
        try makeFolder("Raconte", tag: "development", marker: "dev library")
        try blockTheMove()

        let resolution = LibraryFolder.resolve(base: base, kind: .development, setAsideName: aside)

        XCTAssertEqual(resolution, .init(folderName: "Raconte", syncAllowed: true),
                       "the folder is tagged Development, so a Development build may keep using it")
        XCTAssertEqual(marker("Raconte"), "dev library")
    }

    func testTheSetAsideNameCarriesTheDateAndTimeInUTC() {
        let date = Date(timeIntervalSince1970: 1_798_675_200) // 2026-12-31 00:00:00 UTC
        XCTAssertEqual(LibraryFolder.setAsideName(now: date),
                       "Raconte-development-set-aside-20261231T000000Z")
    }
}
