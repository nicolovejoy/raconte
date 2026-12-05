import XCTest
import SwiftUI
@testable import Raconte

/// #162: the owner's type-size rulings (2026-09-08) as build-time facts. Sizes are stated in
/// points, per platform — never as text-style names, which differ in size across platforms.
final class TypeScaleTests: XCTestCase {

    /// iOS: 14 (+30% over 11). macOS: ×1.3. The face-out and spine titles left this table in
    /// #170: they are `TypeRole.journalTitle` now.
    func testHomeSizesFollowTheRuling() {
        #if os(macOS)
        XCTAssertEqual(TypeScale.homeRelativeTime, 14)
        #else
        XCTAssertEqual(TypeScale.homeRelativeTime, 14, "+30% over 11")
        #endif
    }

    /// #170 (owner, 2026-09-08 and 2026-12-05): every journal title is one size and one face, and
    /// the sidebar's top-level places are one clear step above it. Sizes in points, not style names.
    func testJournalTitleAndNavigationRoles() {
        XCTAssertEqual(TypeRole.journalTitle.macOSPointSize, 17)
        XCTAssertEqual(TypeRole.journalTitle.macOSPointSize, TypeRole.body.macOSPointSize,
                       "a journal title is the sidebar title size, which was body")
        XCTAssertEqual(TypeRole.journalTitle.iOSStyle, .body)
        XCTAssertFalse(TypeRole.journalTitle.isSerif)
        XCTAssertEqual(TypeRole.navigation.macOSPointSize, 20)
        XCTAssertEqual(TypeRole.navigation.iOSStyle, .title3)
        XCTAssertEqual(TypeRole.navigation.iOSStyle.pointSize(on: .iOS), 20)
        XCTAssertFalse(TypeRole.navigation.isSerif)
        XCTAssertGreaterThanOrEqual(TypeRole.navigation.macOSPointSize,
                                    TypeRole.journalTitle.macOSPointSize + 3,
                                    "navigation is a clear step above the journal title")
        XCTAssertGreaterThan(TypeRole.navigation.iOSStyle.pointSize(on: .iOS),
                             TypeRole.journalTitle.iOSStyle.pointSize(on: .iOS))
    }

    /// Spec batch 1: a role's macOS size is the iOS rendered size of its style — the same rule
    /// `CaptureSurface` already states for the capture screen. Stated literally in the enum, so
    /// this test is a pin, not a tautology: it compares two independently written tables.
    func testEveryRoleRendersAtTheiOSSizeOnMacOS() {
        for role in TypeRole.allCases {
            XCTAssertEqual(role.macOSPointSize, role.iOSStyle.pointSize(on: .iOS),
                           "\(role): macOS must render at the iOS size of \(role.iOSStyle)")
        }
    }

    /// The ~30% ask (#162): every role except `meta` is at least 1.2× Apple's macOS default
    /// for its style (caption is 10→12, the smallest step; body/headline are 13→17, 1.31×).
    /// `meta` is caption2, which Apple already sizes 10 vs 11 — +10% is all there is.
    func testEveryRoleIsAtLeastAFifthLargerThanAppleMacOSDefault() {
        for role in TypeRole.allCases where role != .meta {
            let apple = role.iOSStyle.pointSize(on: .macOS)
            XCTAssertGreaterThanOrEqual(role.macOSPointSize * 5, apple * 6,
                                        "\(role): \(role.macOSPointSize) vs Apple macOS \(apple)")
        }
        XCTAssertEqual(TypeRole.meta.macOSPointSize, 11)
    }

    /// Only `reading` is serif; everything else is the system face.
    func testOnlyReadingIsSerif() {
        XCTAssertEqual(TypeRole.allCases.filter(\.isSerif), [.reading])
    }

    /// `.system(size:)` is regular weight; `.headline` must say semibold explicitly or macOS
    /// silently disagrees with iOS's `Font.headline`.
    func testHeadlineKeepsItsWeightOnMacOS() {
        XCTAssertEqual(TypeRole.headline.macOSWeight, .semibold)
        for role in TypeRole.allCases where role != .headline {
            XCTAssertEqual(role.macOSWeight, .regular, "\(role)")
        }
    }

    /// Named literal constants: macOS never smaller than iOS, and the play glyph is the one
    /// deliberate exception that does not move at all (a glyph, not text).
    func testNamedSizesNeverShrinkOnMacOS() {
        for entry in TypeScale.namedSizes {
            XCTAssertGreaterThanOrEqual(entry.size, entry.iOSSize, entry.name)
        }
        XCTAssertEqual(TypeScale.detailPlayGlyph, 36)
        #if os(macOS)
        XCTAssertEqual(TypeScale.libraryRowMeta, 15)
        XCTAssertEqual(TypeScale.homeNewEntryButton, 19)
        #else
        XCTAssertEqual(TypeScale.libraryRowMeta, 13)
        XCTAssertEqual(TypeScale.homeNewEntryButton, 17)
        #endif
    }

    func testPaperScreensCarryNoBareTextStyleOrSizeLiteral() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let bare = [".font(.caption", ".font(.footnote", ".font(.subheadline",
                    ".font(.callout",
                    ".font(.body", ".font(.headline", ".font(.system(.",
                    ".font(.title", ".font(.largeTitle", ".font(.custom("]
        let literal = try NSRegularExpression(pattern: #"system\(size:\s*[0-9]"#)
        for path in paperScreenFiles {
            let url = root.appendingPathComponent(path)
            let source = strippingComments(try String(contentsOf: url))
            for pattern in bare {
                XCTAssertFalse(source.contains(pattern), "\(path) still has \(pattern)")
            }
            let hits = literal.numberOfMatches(in: source, range: NSRange(source.startIndex..., in: source))
            XCTAssertEqual(hits, 0, "\(path) still has a system(size: <number>) literal")
        }
    }
}
