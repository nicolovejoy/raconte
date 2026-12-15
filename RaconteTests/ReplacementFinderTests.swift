import XCTest
@testable import Raconte

final class ReplacementFinderTests: XCTestCase {
    func testWholeWordCaseInsensitive() {
        let hits = ReplacementFinder.hits(in: "Elen came. elen left. Helena stayed. Elen's hat.", find: "Elen", replacement: "Ellen")
        XCTAssertEqual(hits.map(\.match), ["Elen", "elen", "Elen"])
        XCTAssertEqual(hits.map(\.id), [0, 1, 2])
    }

    func testFindInsideLongerWordIsNotAHit() {
        XCTAssertEqual(ReplacementFinder.hits(in: "Helena Elena Elenor", find: "Elen", replacement: "Ellen"), [])
    }

    func testDiacriticSensitive() {
        XCTAssertEqual(ReplacementFinder.hits(in: "José and Jose", find: "Jose", replacement: "José").map(\.match), ["Jose"])
    }

    func testCaseOnlyCorrectionSkipsTextAlreadyRight() {
        XCTAssertEqual(ReplacementFinder.hits(in: "Ellen and ellen", find: "ellen", replacement: "Ellen").map(\.match), ["ellen"])
    }

    func testReplacementContainingFindIsStableOnSecondRun() {
        let once = ReplacementFinder.apply(to: "Mary sang. Mary Ann sang.",
            hits: ReplacementFinder.hits(in: "Mary sang. Mary Ann sang.", find: "Mary", replacement: "Mary Ann"), replacement: "Mary Ann")
        XCTAssertEqual(once, "Mary Ann sang. Mary Ann sang.")
        XCTAssertEqual(ReplacementFinder.hits(in: once, find: "Mary", replacement: "Mary Ann"), [])
    }

    func testMultiWordFind() {
        XCTAssertEqual(ReplacementFinder.hits(in: "saw el len today", find: "el len", replacement: "Ellen").count, 1)
    }

    func testApplyOnlyTouchesChosenHits() {
        let text = "LN: Elen.\n\nBN: elen, Elen?"
        let hits = ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen")
        XCTAssertEqual(ReplacementFinder.apply(to: text, hits: [hits[0], hits[2]], replacement: "Ellen"), "LN: Ellen.\n\nBN: elen, Ellen?")
    }

    func testEmptyAndWhitespaceFind() {
        XCTAssertEqual(ReplacementFinder.hits(in: "anything", find: "  \n", replacement: "x"), [])
        // Text that actually holds the whitespace, so an untrimmed find would match it.
        XCTAssertEqual(ReplacementFinder.hits(in: "-  \n-", find: "  \n", replacement: "x"), [])
        // Padding around a real find is trimmed away.
        XCTAssertEqual(ReplacementFinder.hits(in: "saw Elen today", find: " Elen\n", replacement: "Ellen").map(\.match), ["Elen"])
    }

    func testContextIsBoundedAndSingleLine() {
        let text = String(repeating: "a ", count: 60) + "Elen\nnext line " + String(repeating: "b ", count: 60)
        let hit = ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen")[0]
        XCTAssertLessThanOrEqual(hit.before.count, 40); XCTAssertLessThanOrEqual(hit.after.count, 40)
        XCTAssertFalse(hit.after.contains("\n")); XCTAssertTrue(hit.after.hasPrefix(" next line"))
    }

    func testEmojiAndCombiningTextKeepOffsetsValid() {
        let text = "👩‍👩‍👧 Elen 🇰🇪 Elen"
        let hits = ReplacementFinder.hits(in: text, find: "Elen", replacement: "Ellen")
        XCTAssertEqual(ReplacementFinder.apply(to: text, hits: hits, replacement: "Ellen"), "👩‍👩‍👧 Ellen 🇰🇪 Ellen")
    }
}
