import XCTest
@testable import Raconte

/// #195: the roll behind the multi-shot camera. Pure, so the copy and cap rules are pinned
/// here — the simulator has no camera to drive.
final class CameraShotRollTests: XCTestCase {
    private func shot(_ byte: UInt8) -> CameraShot {
        CameraShot(id: UUID(), data: Data([byte]), thumbnail: nil)
    }

    func testAnEmptyRollOffersCancelAndNoCount() {
        let roll = CameraShotRoll()
        XCTAssertEqual(roll.closeButtonTitle, "Cancel")
        XCTAssertEqual(roll.countLabel, "")
        XCTAssertTrue(roll.payload.isEmpty)
    }

    func testShotsKeepTheirOrderAndTheCloseButtonTurnsToDone() {
        var roll = CameraShotRoll()
        roll.add(shot(1))
        roll.add(shot(2))
        roll.add(shot(3))
        XCTAssertEqual(roll.payload, [Data([1]), Data([2]), Data([3])])
        XCTAssertEqual(roll.closeButtonTitle, "Done")
    }

    func testCountLabelIsSingularThenPlural() {
        var roll = CameraShotRoll()
        roll.add(shot(1))
        XCTAssertEqual(roll.countLabel, "1 photo")
        roll.add(shot(2))
        XCTAssertEqual(roll.countLabel, "2 photos")
    }

    func testTheRollStopsAtTheLimit() {
        var roll = CameraShotRoll()
        let extra = shot(99)
        for i in 0..<CameraShotRoll.limit { roll.add(shot(UInt8(i))) }
        XCTAssertTrue(roll.isFull)
        roll.add(extra)
        XCTAssertEqual(roll.count, 20)
        XCTAssertTrue(roll.isFull)
        XCTAssertFalse(roll.shots.contains { $0.id == extra.id })
    }
}
