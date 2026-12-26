import XCTest
@testable import Raconte

/// A direct pick tells its screen the presentation is over exactly once, and never while
/// "Couldn't Use That Photo" is up or still waiting for the framing cover to come down: the
/// screen may discard the entry and leave, which would take the alert with it.
final class PickFinishGateTests: XCTestCase {

    func testACancelFinishesAtOnce() {
        var gate = PickFinishGate()
        XCTAssertTrue(gate.presentationOver())
    }

    func testItFinishesOnlyOnce() {
        var gate = PickFinishGate()
        XCTAssertTrue(gate.presentationOver())
        XCTAssertFalse(gate.presentationOver())
        XCTAssertFalse(gate.alertDismissed())
        XCTAssertFalse(gate.parkedResolved(raised: false))
    }

    func testARaisedAlertHoldsTheFinishUntilItIsDismissed() {
        var gate = PickFinishGate()
        gate.alertRaised()
        XCTAssertFalse(gate.presentationOver(), "finished while the alert is up")
        XCTAssertTrue(gate.alertDismissed())
        XCTAssertFalse(gate.alertDismissed())
    }

    func testAParkedFailureHoldsTheFinishThroughItsAlert() {
        var gate = PickFinishGate()
        gate.failureParked()
        XCTAssertFalse(gate.presentationOver(), "finished while a failure waits for the cover")
        XCTAssertFalse(gate.parkedResolved(raised: true), "finished as the alert went up")
        XCTAssertTrue(gate.alertDismissed())
    }

    func testAParkedFailureThatRaisesNothingReleasesTheFinish() {
        var gate = PickFinishGate()
        gate.failureParked()
        XCTAssertFalse(gate.presentationOver())
        XCTAssertTrue(gate.parkedResolved(raised: false))
    }

    func testACoverComingDownBeforeTheBatchIsOverDoesNotFinish() {
        var gate = PickFinishGate()
        XCTAssertFalse(gate.parkedResolved(raised: false))
        XCTAssertTrue(gate.presentationOver())
    }

    func testANewPresentationCanFinishAgain() {
        var gate = PickFinishGate()
        XCTAssertTrue(gate.presentationOver())
        gate.presentationStarted()
        XCTAssertTrue(gate.presentationOver())
    }
}
