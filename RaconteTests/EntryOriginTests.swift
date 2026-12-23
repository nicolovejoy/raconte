import XCTest
@testable import Raconte

/// Typed entries, Task 2: what kind of entry a row is when it has no audio (ruling R3).
final class EntryOriginTests: XCTestCase {

    // MARK: derive

    /// All eight combinations, written out by hand. Audio wins over everything; text over
    /// images; images over nothing.
    func testDeriveCoversEveryCombination() {
        let table: [(hasAudio: Bool, hasText: Bool, images: Int, expected: EntryOrigin)] = [
            (false, false, 0, .empty),
            (false, false, 1, .photo),
            (false, true, 0, .typed),
            (false, true, 1, .typed),
            (true, false, 0, .spoken),
            (true, false, 1, .spoken),
            (true, true, 0, .spoken),
            (true, true, 1, .spoken),
        ]
        for row in table {
            XCTAssertEqual(
                EntryOrigin.derive(hasAudio: row.hasAudio, hasTranscriptText: row.hasText,
                                   imageCount: row.images),
                row.expected,
                "audio \(row.hasAudio), text \(row.hasText), images \(row.images)")
        }
    }

    func testDeriveCountsSeveralImagesAsPhoto() {
        XCTAssertEqual(EntryOrigin.derive(hasAudio: false, hasTranscriptText: false, imageCount: 3), .photo)
    }

    // MARK: label

    func testLabels() {
        XCTAssertNil(EntryOrigin.spoken.label)
        XCTAssertEqual(EntryOrigin.typed.label, "Typed")
        XCTAssertEqual(EntryOrigin.photo.label, "Photo")
        XCTAssertEqual(EntryOrigin.empty.label, "Empty")
    }

    // MARK: EntryListItem.origin

    private func image() -> ImageSidecar {
        ImageSidecar(id: ULID.make(), originalExtension: "jpg", mime: "image/jpeg",
                     bytes: 10, sha256: "00", width: 600, height: 800,
                     capturedAt: nil, addedAt: Date(timeIntervalSince1970: 1_000))
    }

    func testItemWithAudioIsSpoken() {
        let item = EntryListItem(captureID: ULID.make(), capturedAt: Date(timeIntervalSince1970: 1_000),
                                 durationSeconds: 12, snippet: "hello", transcript: .present,
                                 images: [image()])
        XCTAssertEqual(item.origin, .spoken)
    }

    func testItemWithSnippetAndNoAudioIsTyped() {
        let item = EntryListItem(captureID: ULID.make(), capturedAt: Date(timeIntervalSince1970: 1_000),
                                 snippet: "Typed words", transcript: .present)
        XCTAssertEqual(item.origin, .typed)
    }

    func testItemWithOnlyAnImageIsPhoto() {
        let item = EntryListItem(captureID: ULID.make(), capturedAt: Date(timeIntervalSince1970: 1_000),
                                 images: [image()])
        XCTAssertEqual(item.origin, .photo)
    }

    func testItemWithNothingIsEmpty() {
        let item = EntryListItem(captureID: ULID.make(), capturedAt: Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(item.origin, .empty)
    }

    // MARK: EntryInfoSheet subtitle

    func testInfoSheetSubtitleShowsLabelInPlaceOfDurationForTypedEntry() {
        let date = Date(timeIntervalSince1970: 1_756_300_000)
        let subtitle = EntryInfoSheet.headerSubtitle(capturedAt: date, durationSeconds: 0, origin: .typed)
        XCTAssertEqual(subtitle, "Recorded \(date.formatted(date: .abbreviated, time: .shortened)) · Typed")
    }

    func testInfoSheetSubtitleKeepsDurationForSpokenEntry() {
        let date = Date(timeIntervalSince1970: 1_756_300_000)
        let subtitle = EntryInfoSheet.headerSubtitle(capturedAt: date, durationSeconds: 161, origin: .spoken)
        XCTAssertEqual(subtitle, "Recorded \(date.formatted(date: .abbreviated, time: .shortened)) · \(CaptureCoordinator.formatDuration(161))")
    }
}
