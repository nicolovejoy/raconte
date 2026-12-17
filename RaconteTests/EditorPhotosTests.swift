import CoreGraphics
import XCTest
@testable import Raconte

final class EditorPhotosTests: XCTestCase {

    // MARK: Rule

    func testPhotosNeedEightHundredAndFiftyPoints() {
        XCTAssertFalse(EditorPhotoRule.showsPhotos(editorWidth: 849, photoCount: 2, isPhone: false))
        XCTAssertTrue(EditorPhotoRule.showsPhotos(editorWidth: 850, photoCount: 2, isPhone: false))
    }

    func testNoPhotosMeansNoColumn() {
        XCTAssertFalse(EditorPhotoRule.showsPhotos(editorWidth: 1400, photoCount: 0, isPhone: false))
        XCTAssertTrue(EditorPhotoRule.showsPhotos(editorWidth: 1400, photoCount: 1, isPhone: false))
    }

    func testAPhoneNeverShowsPhotos() {
        XCTAssertFalse(EditorPhotoRule.showsPhotos(editorWidth: 956, photoCount: 2, isPhone: true))
    }

    // MARK: Decoding

    func testPortraitPageIsDecodedToTheWantedWidthNotTheWantedLongEdge() throws {
        let data = ImageThumbnailerTests.makeJPEG(width: 600, height: 1200, color: (200, 10, 10))
        let image = try XCTUnwrap(EditorPhotoDecoder.decode(data, pixelWidth: 300))
        XCTAssertEqual(image.width, 300)
        XCTAssertEqual(image.height, 600)
    }

    func testLandscapePageIsDecodedToTheWantedWidth() throws {
        let data = ImageThumbnailerTests.makeJPEG(width: 1200, height: 600, color: (10, 200, 10))
        let image = try XCTUnwrap(EditorPhotoDecoder.decode(data, pixelWidth: 300))
        XCTAssertEqual(image.width, 300)
        XCTAssertEqual(image.height, 150)
    }

    /// The ordinary iPhone portrait photo: stored sideways, orientation 6.
    func testASidewaysPhotoIsMeasuredAndDecodedUpright() throws {
        let data = ImageThumbnailerTests.makeJPEG(width: 1200, height: 600, color: (10, 10, 200),
                                                  orientation: 6)
        XCTAssertEqual(EditorPhotoDecoder.displayedSize(of: data), CGSize(width: 600, height: 1200))
        let image = try XCTUnwrap(EditorPhotoDecoder.decode(data, pixelWidth: 300))
        XCTAssertEqual(image.width, 300)
        XCTAssertEqual(image.height, 600)
    }

    func testASmallPhotoIsNeverEnlarged() throws {
        let data = ImageThumbnailerTests.makeJPEG(width: 100, height: 200, color: (9, 9, 9))
        let image = try XCTUnwrap(EditorPhotoDecoder.decode(data, pixelWidth: 1024))
        XCTAssertEqual(image.width, 100)
        XCTAssertEqual(image.height, 200)
    }

    func testBadDataDecodesToNothing() {
        XCTAssertNil(EditorPhotoDecoder.decode(Data("not an image".utf8), pixelWidth: 300))
        XCTAssertNil(EditorPhotoDecoder.displayedSize(of: Data("not an image".utf8)))
    }

    func testWidthStepsCoverTheColumnAndDoNotChangeAtEveryPoint() {
        XCTAssertEqual(EditorPhotoDecoder.steppedPixelWidth(columnWidth: 400, displayScale: 2), 1024)
        XCTAssertEqual(EditorPhotoDecoder.steppedPixelWidth(columnWidth: 512, displayScale: 2), 1024)
        XCTAssertEqual(EditorPhotoDecoder.steppedPixelWidth(columnWidth: 513, displayScale: 2), 1280)
        XCTAssertEqual(EditorPhotoDecoder.steppedPixelWidth(columnWidth: 0, displayScale: 2), 0)
    }
}
