import XCTest
@testable import Raconte

/// #234: the New Journal alert shared by the entry screen and the transcript editor.
@MainActor
final class EntryMetadataPresenterTests: XCTestCase {
    private var containerRoot: URL!

    override func setUpWithError() throws {
        containerRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("EntryMetadataPresenter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: containerRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let containerRoot { try? FileManager.default.removeItem(at: containerRoot) }
    }

    func testCreateReturnsTheJournalAndFlagsNothing() async throws {
        let presenter = EntryMetadataPresenter()
        presenter.draftJournalName = "  Letters  "

        let created = await presenter.createDraftJournal(in: JournalStore(containerRoot: containerRoot))

        XCTAssertEqual(created?.name, "Letters")
        XCTAssertFalse(presenter.createFailed)
    }

    /// An undecodable registry makes `create` throw at its load: a real failed write.
    func testCreateThatThrowsIsFlagged() async throws {
        try Data("not json".utf8).write(to: AppContainer.journalsURL(containerRoot: containerRoot))
        let presenter = EntryMetadataPresenter()
        presenter.draftJournalName = "Letters"

        let created = await presenter.createDraftJournal(in: JournalStore(containerRoot: containerRoot))

        XCTAssertNil(created)
        XCTAssertTrue(presenter.createFailed)
    }

    func testABlankNameMakesNothingAndIsNotFlagged() async throws {
        let store = JournalStore(containerRoot: containerRoot)
        let presenter = EntryMetadataPresenter()

        for blank in ["", "   ", "\n\t"] {
            presenter.draftJournalName = blank
            let created = await presenter.createDraftJournal(in: store)
            XCTAssertNil(created, "blank name \(blank.debugDescription) made a journal")
        }
        XCTAssertFalse(presenter.createFailed)
        let journals = try await store.list()
        XCTAssertTrue(journals.isEmpty)
    }

    func testBlankNameCheckMatchesWhatTheRegistryRefuses() {
        for blank in ["", "   ", "\n\t"] {
            XCTAssertTrue(JournalRegistry.isBlankName(blank), blank.debugDescription)
        }
        for name in ["a", "  Trip to France  "] {
            XCTAssertFalse(JournalRegistry.isBlankName(name), name)
        }
    }
}
