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

    @MainActor
    func testATargetThatNamesAJournalIsUsedWithoutWaiting() async {
        let garden = NewEntryTarget(journalID: ULID.make(), journalName: "Garden")
        var bootstraps = 0

        let target = await NewEntryTarget.settled(current: { garden }, bootstrap: { bootstraps += 1 })

        XCTAssertEqual(target, garden)
        XCTAssertEqual(bootstraps, 0, "waited although a journal was already named")
    }

    @MainActor
    func testATargetThatNamesNothingWaitsForTheJournalsAndIsReadAgain() async {
        let garden = NewEntryTarget(journalID: ULID.make(), journalName: "Garden")
        var current = NewEntryTarget(journalID: nil, journalName: nil)
        var bootstraps = 0

        let target = await NewEntryTarget.settled(current: { current }, bootstrap: {
            bootstraps += 1
            current = garden
        })

        XCTAssertEqual(target, garden)
        XCTAssertEqual(bootstraps, 1)
    }

    @MainActor
    func testATargetThatStillNamesNothingAfterTheWaitIsUnfiled() async {
        var bootstraps = 0

        let target = await NewEntryTarget.settled(
            current: { NewEntryTarget(journalID: nil, journalName: nil) }, bootstrap: { bootstraps += 1 })

        XCTAssertNil(target.journalID)
        XCTAssertEqual(bootstraps, 1, "gave up without waiting")
    }
}
