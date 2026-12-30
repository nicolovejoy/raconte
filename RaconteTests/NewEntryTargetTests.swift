import XCTest
@testable import Raconte

final class NewEntryTargetTests: XCTestCase {
    private func journal(_ name: String) -> Journal {
        Journal(id: ULID.make(), name: name, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testInsideAJournalThatJournalWins() {
        let paris = journal("Paris")
        let garden = journal("Garden")

        let target = NewEntryTarget.resolve(scopeJournal: garden, lastUsedJournalID: paris.id,
                                            journals: [paris, garden])

        XCTAssertEqual(target.journalID, garden.id)
        XCTAssertEqual(target.header, "New entry in Garden")
    }

    func testOutsideAJournalTheLastUsedJournalIsNamed() {
        let paris = journal("Paris")
        let garden = journal("Garden")

        let target = NewEntryTarget.resolve(scopeJournal: nil, lastUsedJournalID: garden.id,
                                            journals: [paris, garden])

        XCTAssertEqual(target.journalID, garden.id)
        XCTAssertEqual(target.journalName, "Garden")
        XCTAssertEqual(target.header, "New entry in Garden")
    }

    func testAStoredJournalThatIsGoneNamesNothing() {
        let target = NewEntryTarget.resolve(scopeJournal: nil, lastUsedJournalID: ULID.make(),
                                            journals: [journal("Paris"), journal("Garden")])

        XCTAssertNil(target.journalID)
        XCTAssertNil(target.journalName)
        XCTAssertEqual(target.header, "New entry")
    }

    func testNoLastUsedJournalNamesNothing() {
        let target = NewEntryTarget.resolve(scopeJournal: nil, lastUsedJournalID: nil,
                                            journals: [journal("Paris")])

        XCTAssertNil(target.journalID)
        XCTAssertEqual(target.header, "New entry")
    }

    func testAScopeJournalIsUsedEvenWhenTheListHasNotCaughtUp() {
        let garden = journal("Garden")

        let target = NewEntryTarget.resolve(scopeJournal: garden, lastUsedJournalID: nil, journals: [])

        XCTAssertEqual(target.journalID, garden.id)
        XCTAssertEqual(target.header, "New entry in Garden")
    }

    // MARK: - Filing early in a launch

    /// Runs `settled` outside a journal over `before`, which bootstrap turns into `after`.
    @MainActor
    private func settle(_ before: NewEntryTarget.Journals, after: NewEntryTarget.Journals? = nil)
        async -> (target: NewEntryTarget, bootstraps: Int) {
        var current = before
        var bootstraps = 0
        let target = await NewEntryTarget.settled(scopeJournal: nil, journals: { current }, bootstrap: {
            bootstraps += 1
            if let after { current = after }
        })
        return (target, bootstraps)
    }

    private let nothingLoaded = NewEntryTarget.Journals(
        lastUsedJournalID: nil, library: [], libraryUnreadable: false, capture: [])

    @MainActor
    func testATargetThatNamesAJournalIsUsedWithoutWaiting() async {
        let garden = journal("Garden")

        let result = await settle(.init(lastUsedJournalID: garden.id, library: [garden],
                                        libraryUnreadable: false, capture: [garden]))

        XCTAssertEqual(result.target.journalID, garden.id)
        XCTAssertEqual(result.bootstraps, 0, "waited although a journal was already named")
    }

    @MainActor
    func testATargetThatNamesNothingWaitsForTheJournalsAndIsReadAgain() async {
        let garden = journal("Garden")

        let result = await settle(nothingLoaded, after: .init(
            lastUsedJournalID: garden.id, library: [garden], libraryUnreadable: false, capture: []))

        XCTAssertEqual(result.target.journalID, garden.id)
        XCTAssertEqual(result.bootstraps, 1)
    }

    @MainActor
    func testATargetThatStillNamesNothingAfterTheWaitIsUnfiled() async {
        let result = await settle(nothingLoaded)

        XCTAssertNil(result.target.journalID)
        XCTAssertEqual(result.bootstraps, 1, "gave up without waiting")
    }

    /// Bootstrap's rescan was overtaken by another, so the library's list is still empty.
    @MainActor
    func testAfterTheWaitAnEmptyLibraryListGivesWayToTheCaptureList() async {
        let garden = journal("Garden")

        let result = await settle(nothingLoaded, after: .init(
            lastUsedJournalID: garden.id, library: [], libraryUnreadable: false, capture: [garden]))

        XCTAssertEqual(result.target.journalID, garden.id)
    }

    /// The capture list is ready first, while launch recovery is still running.
    @MainActor
    func testTheCaptureListDoesNotCutTheWaitShort() async {
        let garden = journal("Garden")

        let result = await settle(.init(lastUsedJournalID: garden.id, library: [],
                                        libraryUnreadable: false, capture: [garden]))

        XCTAssertEqual(result.bootstraps, 1, "filed before bootstrap had finished")
    }

    @MainActor
    func testAnUnreadableRegistryIsUnfiledWhateverTheCaptureListHolds() async {
        let garden = journal("Garden")

        let result = await settle(nothingLoaded, after: .init(
            lastUsedJournalID: garden.id, library: [], libraryUnreadable: true, capture: [garden]))

        XCTAssertNil(result.target.journalID)
    }

    @MainActor
    func testALoadedLibraryListIsUsedOverTheCaptureList() async {
        let garden = journal("Garden")
        let deleted = journal("Deleted")

        let result = await settle(nothingLoaded, after: .init(
            lastUsedJournalID: deleted.id, library: [garden], libraryUnreadable: false,
            capture: [garden, deleted]))

        XCTAssertNil(result.target.journalID)
    }
}
