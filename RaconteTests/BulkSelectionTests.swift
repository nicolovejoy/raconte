import XCTest
@testable import Raconte

/// #128 Task 1: the pure selection value type behind select mode in the library and
/// Trash screens. Every fixture here carries at least two ids — a one-element fixture
/// cannot catch an operation that ignores its argument (repo memory: vacuous fixtures
/// need an adversary, cardinality >= 2).
final class BulkSelectionTests: XCTestCase {

    private let idA = "01AAAAAAAAAAAAAAAAAAAAAAAA"
    private let idB = "01BBBBBBBBBBBBBBBBBBBBBBBB"
    private let idC = "01CCCCCCCCCCCCCCCCCCCCCCCC"

    func testStartsEmptyAndInactive() {
        let selection = BulkSelection()
        XCTAssertTrue(selection.isEmpty)
        XCTAssertEqual(selection.count, 0)
        XCTAssertFalse(selection.isActive)
        XCTAssertFalse(selection.isSelected(idA))
    }

    func testToggleSelectsExactlyTheGivenId() {
        var selection = BulkSelection()
        selection.toggle(idA)
        XCTAssertTrue(selection.isSelected(idA))
        XCTAssertFalse(selection.isSelected(idB), "toggling A must not select B")
        XCTAssertEqual(selection.count, 1)

        selection.toggle(idB)
        XCTAssertTrue(selection.isSelected(idA))
        XCTAssertTrue(selection.isSelected(idB))
        XCTAssertEqual(selection.count, 2)
    }

    func testTogglingTheSameIdTwiceDeselectsIt() {
        var selection = BulkSelection()
        selection.toggle(idA)
        selection.toggle(idB)
        selection.toggle(idA)
        XCTAssertFalse(selection.isSelected(idA))
        XCTAssertTrue(selection.isSelected(idB), "the second toggle of A must not touch B")
        XCTAssertEqual(selection.count, 1)
    }

    /// Select-all over a list that partially overlaps an existing selection: the result
    /// is the union — already-selected ids stay selected, nothing is double-counted.
    func testSelectAllUnionsWithAnExistingPartialSelection() {
        var selection = BulkSelection()
        selection.toggle(idA)
        selection.selectAll([idA, idB, idC])
        XCTAssertTrue(selection.isSelected(idA))
        XCTAssertTrue(selection.isSelected(idB))
        XCTAssertTrue(selection.isSelected(idC))
        XCTAssertEqual(selection.count, 3, "the overlap (idA) must not be counted twice")
    }

    /// "Select All" applies to what is on screen; an id selected earlier that has since
    /// left the screen (a filter change) survives — selectAll only ever adds.
    func testSelectAllDoesNotDropAnIdOutsideTheGivenList() {
        var selection = BulkSelection()
        selection.toggle(idC)
        selection.selectAll([idA, idB])
        XCTAssertTrue(selection.isSelected(idC))
        XCTAssertEqual(selection.count, 3)
    }

    func testClearEmptiesTheSelection() {
        var selection = BulkSelection()
        selection.selectAll([idA, idB])
        selection.clear()
        XCTAssertTrue(selection.isEmpty)
        XCTAssertEqual(selection.count, 0)
        XCTAssertFalse(selection.isSelected(idA))
        XCTAssertFalse(selection.isSelected(idB))
    }

    /// `clear()` clears the ids only — leaving or entering select MODE is the view's
    /// decision, made separately through `isActive`.
    func testClearLeavesTheModeFlagAlone() {
        var selection = BulkSelection()
        selection.isActive = true
        selection.toggle(idA)
        selection.toggle(idB)
        selection.clear()
        XCTAssertTrue(selection.isActive)
    }

    // MARK: - keep(only:) (#260)

    /// A rescan can take a listed row away (an inbound sync change). What stays selected
    /// is the intersection: the listed id that was selected, not the unlisted one, and
    /// not a listed id nobody selected.
    func testKeepOnlyKeepsTheIntersectionWithTheListedIds() {
        var selection = BulkSelection()
        selection.selectAll([idA, idB])
        selection.keep(only: [idB, idC])
        XCTAssertFalse(selection.isSelected(idA), "A is no longer listed")
        XCTAssertTrue(selection.isSelected(idB))
        XCTAssertFalse(selection.isSelected(idC), "keep(only:) must never add")
        XCTAssertEqual(selection.count, 1)
    }

    func testKeepOnlyIsANoOpWhenEverySelectedIdIsListed() {
        var selection = BulkSelection()
        selection.selectAll([idA, idB])
        let before = selection
        selection.keep(only: [idA, idB, idC])
        XCTAssertEqual(selection, before)
        XCTAssertEqual(selection.sortedIDs, [idA, idB])
    }

    func testKeepOnlyEmptiesTheSelectionWhenNoSelectedIdIsListed() {
        var selection = BulkSelection()
        selection.selectAll([idA, idB])
        selection.keep(only: [idC])
        XCTAssertTrue(selection.isEmpty)
        XCTAssertEqual(selection.count, 0)

        selection.selectAll([idA, idB])
        selection.keep(only: [String]())
        XCTAssertTrue(selection.isEmpty, "an empty list keeps nothing")
    }

    /// Like `clear()`: pruning what is selected never enters or leaves select mode,
    /// whether or not anything was dropped.
    func testKeepOnlyLeavesTheModeFlagAlone() {
        var active = BulkSelection()
        active.isActive = true
        active.selectAll([idA, idB])
        active.keep(only: [idA, idB])
        XCTAssertTrue(active.isActive, "nothing dropped")
        active.keep(only: [idA])
        XCTAssertTrue(active.isActive, "one dropped")
        active.keep(only: [idC])
        XCTAssertTrue(active.isActive, "all dropped")

        var inactive = BulkSelection()
        inactive.selectAll([idA, idB])
        inactive.keep(only: [idA])
        XCTAssertFalse(inactive.isActive, "pruning must not turn the mode on")
        XCTAssertEqual(inactive.sortedIDs, [idA])
    }

    func testCountLabelNamesTheCount() {
        var selection = BulkSelection()
        XCTAssertEqual(selection.countLabel, "0 selected")
        selection.toggle("a")
        selection.toggle("b")
        XCTAssertEqual(selection.countLabel, "2 selected")
        selection.toggle("a")
        XCTAssertEqual(selection.countLabel, "1 selected")
    }

    func testSortedIdsExposesTheSelectionDeterministically() {
        var selection = BulkSelection()
        selection.toggle(idB)
        selection.toggle(idA)
        XCTAssertEqual(selection.sortedIDs, [idA, idB])
    }
}
