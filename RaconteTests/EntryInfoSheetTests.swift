import XCTest
@testable import Raconte

final class EntryInfoSheetTests: XCTestCase {
    func testHeaderSubtitleCarriesRecordedDateAndDuration() {
        let date = Date(timeIntervalSince1970: 1_756_300_000)
        let subtitle = EntryInfoSheet.headerSubtitle(capturedAt: date, durationSeconds: 161, origin: .spoken)
        XCTAssertTrue(subtitle.contains(CaptureCoordinator.formatDuration(161)))
        XCTAssertTrue(subtitle.contains(date.formatted(date: .abbreviated, time: .shortened)))
    }

    func testAReadOnlySheetOffersOnlyCopy() {
        XCTAssertEqual(EntryInfoSheet.rows(readOnly: true, canCopy: true), [.copyTranscript])
        XCTAssertEqual(EntryInfoSheet.rows(readOnly: true, canCopy: false), [])
    }

    func testAnEditableSheetKeepsEveryRowInOrder() {
        XCTAssertEqual(EntryInfoSheet.rows(readOnly: false, canCopy: true),
                       [.journal, .backdate, .addImage, .editTranscript, .copyTranscript, .revisionHistory, .trash])
        XCTAssertEqual(EntryInfoSheet.rows(readOnly: false, canCopy: false),
                       [.journal, .backdate, .addImage, .editTranscript, .revisionHistory, .trash])
    }
}
