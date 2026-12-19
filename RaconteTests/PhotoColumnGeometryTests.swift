import XCTest
@testable import Raconte

final class PhotoColumnGeometryTests: XCTestCase {

    private let ids = ["a", "b", "c"]
    private let heights: [CGFloat] = [800, 400, 600]

    func testPagesStartAfterThePaddingAndTheGaps() {
        XCTAssertEqual(PhotoColumnGeometry.tops(heights: heights), [16, 828, 1240])
    }

    func testAnOffsetInsideAPageIsThatPageAndItsShare() {
        XCTAssertEqual(PhotoColumnGeometry.place(at: 928, ids: ids, heights: heights),
                       PhotoColumnPlace(imageID: "b", share: 0.25))
    }

    func testTheRestingTopIsJustAboveTheFirstPage() {
        XCTAssertEqual(PhotoColumnGeometry.place(at: 0, ids: ids, heights: heights),
                       PhotoColumnPlace(imageID: "a", share: -0.02))
    }

    func testAnOffsetInTheGapBelongsToThePageAboveIt() {
        let place = PhotoColumnGeometry.place(at: 822, ids: ids, heights: heights)
        XCTAssertEqual(place?.imageID, "a")
        XCTAssertEqual(place?.share ?? 0, 806.0 / 800.0, accuracy: 0.0001)
    }

    func testEveryOffsetComesBackToItself() throws {
        for offset in stride(from: CGFloat(0), through: 1900, by: 37) {
            let place = try XCTUnwrap(PhotoColumnGeometry.place(at: offset, ids: ids, heights: heights))
            let back = try XCTUnwrap(PhotoColumnGeometry.offset(of: place, ids: ids, heights: heights))
            XCTAssertEqual(back, offset, accuracy: 0.001)
        }
    }

    func testANarrowerColumnKeepsTheSamePhotoAndShareAtTheTop() {
        let place = PhotoColumnPlace(imageID: "c", share: 0.5)
        let half = heights.map { $0 / 2 }
        // 16 + 400 + 12 + 200 + 12, then half of 300.
        XCTAssertEqual(PhotoColumnGeometry.offset(of: place, ids: ids, heights: half), 790)
    }

    func testAPhotoThatIsNotInTheColumnHasNoOffset() {
        XCTAssertNil(PhotoColumnGeometry.offset(of: PhotoColumnPlace(imageID: "z", share: 0),
                                                ids: ids, heights: heights))
    }

    func testAnEmptyColumnHasNoPlace() {
        XCTAssertNil(PhotoColumnGeometry.place(at: 100, ids: [], heights: []))
    }
}
