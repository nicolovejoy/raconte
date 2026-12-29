import XCTest
@testable import Raconte

final class LibraryMoveRequestTests: XCTestCase {

    private func item(_ captureID: String = ULID.make(), journalID: String? = nil) -> EntryListItem {
        EntryListItem(captureID: captureID,
                      capturedAt: Date(timeIntervalSince1970: 1_000),
                      metadata: EntryMetadata(journalID: journalID))
    }

    func testOneFiledEntryNamesItsJournal() throws {
        let journalID = ULID.make()
        let entry = item(journalID: journalID)
        let other = item(journalID: ULID.make())

        let request = try XCTUnwrap(LibraryMoveRequest(captureIDs: [entry.captureID], items: [other, entry]))

        XCTAssertEqual(request.captureIDs, [entry.captureID])
        XCTAssertEqual(request.currentJournalID, journalID)
        XCTAssertFalse(request.isBulk)
    }

    func testASelectionInOneJournalNamesIt() throws {
        let journalID = ULID.make()
        let items = [item(journalID: journalID), item(journalID: journalID), item(journalID: ULID.make())]

        let request = try XCTUnwrap(LibraryMoveRequest(captureIDs: [items[0].captureID, items[1].captureID],
                                                       items: items))

        XCTAssertEqual(request.currentJournalID, journalID)
        XCTAssertTrue(request.isBulk)
    }

    func testAMixedSelectionNamesNoJournal() throws {
        let first = item(journalID: ULID.make())
        let second = item(journalID: ULID.make())
        let unfiled = item()

        let twoJournals = try XCTUnwrap(LibraryMoveRequest(
            captureIDs: [first.captureID, second.captureID], items: [first, second, unfiled]))
        XCTAssertNil(twoJournals.currentJournalID)

        let filedAndUnfiled = try XCTUnwrap(LibraryMoveRequest(
            captureIDs: [first.captureID, unfiled.captureID], items: [first, second, unfiled]))
        XCTAssertNil(filedAndUnfiled.currentJournalID)
    }

    func testUnfiledEntriesNameNoJournal() throws {
        let items = [item(), item()]
        let request = try XCTUnwrap(LibraryMoveRequest(captureIDs: items.map(\.captureID), items: items))
        XCTAssertNil(request.currentJournalID)
        XCTAssertTrue(request.isBulk)
    }

    func testARequestKeepsItsIDsWhenTheListChanges() throws {
        let a = item()
        let b = item()
        let both = [a.captureID, b.captureID].sorted()
        var list = [a, b]

        let request = try XCTUnwrap(LibraryMoveRequest(captureIDs: both, items: list))
        list.removeFirst()

        XCTAssertEqual(request.captureIDs, both, "the request must not follow the list")
        XCTAssertEqual(LibraryMoveRequest(captureIDs: both, items: list)?.captureIDs, [b.captureID],
                       "a request made now drops the entry that left")
        XCTAssertNil(LibraryMoveRequest(captureIDs: [a.captureID], items: list),
                     "nothing to move is not a request")
    }

    func testIDsAreSorted() throws {
        let sorted = [ULID.make(), ULID.make(), ULID.make()].sorted()
        // Newest first, as the library lists them, so list order is never already sorted.
        let items = sorted.reversed().map { item($0) }

        let request = try XCTUnwrap(LibraryMoveRequest(captureIDs: items.map(\.captureID), items: items))

        XCTAssertEqual(request.captureIDs, sorted)
    }

    func testABulkMoveStatesItsCountAndASingleMoveDoesNot() throws {
        let items = [item(), item(), item(), item()]

        let one = try XCTUnwrap(LibraryMoveRequest(captureIDs: [items[0].captureID], items: items))
        XCTAssertEqual(one.pickerTitle, "Choose Journal")

        let three = try XCTUnwrap(LibraryMoveRequest(captureIDs: items.prefix(3).map(\.captureID), items: items))
        XCTAssertEqual(three.pickerTitle, "Move 3 entries")

        // An id that is not in the list is not counted.
        let two = try XCTUnwrap(LibraryMoveRequest(
            captureIDs: [items[0].captureID, items[1].captureID, ULID.make()], items: items))
        XCTAssertEqual(two.pickerTitle, "Move 2 entries")
    }
}
