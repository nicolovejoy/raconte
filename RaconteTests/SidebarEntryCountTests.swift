import XCTest
@testable import Raconte

/// #255: the number a sidebar journal row shows. The count itself is
/// `LibraryScreenModel.entryCount(forJournal:)`; this pins what the row does with it.
@MainActor
final class SidebarEntryCountTests: XCTestCase {

    private func journal(_ id: String, _ name: String, createdAt: TimeInterval) -> Journal {
        Journal(id: id, name: name, createdAt: Date(timeIntervalSince1970: createdAt))
    }

    private func makeRows(counts: [String: Int]) -> [PlaceRow] {
        SidebarModel.rows(journals: [journal("j0", "Empty", createdAt: 100),
                                     journal("j1", "One", createdAt: 200),
                                     journal("j2", "Many", createdAt: 300),
                                     journal("j3", "Unlisted", createdAt: 400)],
                          dateRanges: [:],
                          entryCounts: counts,
                          includesDebug: true)
    }

    /// Four journals with four different answers, so a row given its neighbour's count,
    /// or every row given the same one, fails.
    func testEachJournalRowCarriesItsOwnCountAndAnEmptyOneCarriesNone() {
        let rows = makeRows(counts: ["j0": 0, "j1": 1, "j2": 41])
        func row(_ id: String) -> PlaceRow? { rows.first { $0.place == .journal(id) } }

        XCTAssertNil(row("j0")?.entryCount, "a journal with no entries shows no number, not 0")
        XCTAssertEqual(row("j0")?.badgeCount, 0)
        XCTAssertNil(row("j0")?.entryCountText)

        XCTAssertEqual(row("j1")?.entryCount, 1)
        XCTAssertEqual(row("j1")?.badgeCount, 1)
        XCTAssertEqual(row("j1")?.entryCountText, "1 entry")

        XCTAssertEqual(row("j2")?.entryCount, 41)
        XCTAssertEqual(row("j2")?.badgeCount, 41)
        XCTAssertEqual(row("j2")?.entryCountText, "41 entries")

        XCTAssertNil(row("j3")?.entryCount, "a journal the caller gave no count for shows none")
        XCTAssertEqual(row("j3")?.badgeCount, 0)
    }

    func testNoFixedRowCarriesACount() {
        let fixed = makeRows(counts: ["j0": 0, "j1": 1, "j2": 41]).filter { $0.journalID == nil }
        XCTAssertEqual(fixed.map(\.place), [.home, .capture, .allEntries, .trash, .search, .about, .debug])
        for row in fixed {
            XCTAssertNil(row.entryCount, "\(row.title) shows a count")
            XCTAssertEqual(row.badgeCount, 0, "\(row.title) draws a badge")
            XCTAssertNil(row.entryCountText, "\(row.title) speaks a count")
        }
    }

    /// The rows are otherwise what they were: a count changes nothing else about a row.
    func testACountChangesNothingElseAboutARow() {
        let with = makeRows(counts: ["j1": 1, "j2": 41])
        let without = makeRows(counts: [:])
        XCTAssertEqual(with.map(\.accessibilityIdentifier), without.map(\.accessibilityIdentifier))
        XCTAssertEqual(with.map(\.title), without.map(\.title))
        XCTAssertEqual(with.map(\.subtitle), without.map(\.subtitle))
        XCTAssertNotEqual(with, without, "the count is part of the row's value, so the list redraws")
    }
}
