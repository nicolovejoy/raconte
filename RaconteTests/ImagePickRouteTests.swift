import XCTest
@testable import Raconte

/// #210: on the Mac, a picker sheet that would hold one row is skipped and the system
/// picker opens directly.
final class ImagePickRouteTests: XCTestCase {

    func testCaptureImageIsDirectOnTheMacAndASheetOnIOS() {
        XCTAssertEqual(ImagePickRoute.captureImage(isMac: true), .direct)
        XCTAssertEqual(ImagePickRoute.captureImage(isMac: false), .sheet)
    }

    func testJournalCoverSkipsTheSheetOnlyOnTheMacWithNoCover() {
        XCTAssertEqual(ImagePickRoute.journalCover(isMac: true, hasCover: false), .direct)
        XCTAssertEqual(ImagePickRoute.journalCover(isMac: true, hasCover: true), .sheet)
        XCTAssertEqual(ImagePickRoute.journalCover(isMac: false, hasCover: false), .sheet)
        XCTAssertEqual(ImagePickRoute.journalCover(isMac: false, hasCover: true), .sheet)
    }
}
