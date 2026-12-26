import XCTest
@testable import Raconte

/// A new photo entry's discard waits for every photo write that has started.
@MainActor
final class InFlightWritesTests: XCTestCase {

    func testIdleReturnsAtOnceWithNothingInFlight() async {
        let writes = InFlightWrites()
        await writes.idle()
    }

    func testIdleWaitsForTheLastWriteToEnd() async {
        let writes = InFlightWrites()
        writes.begin()
        writes.begin()
        var released = false
        let waiter = Task { @MainActor in
            await writes.idle()
            released = true
        }
        await Task.yield()
        await Task.yield()
        XCTAssertFalse(released)
        writes.end()
        await Task.yield()
        await Task.yield()
        XCTAssertFalse(released, "released with one write still in flight")
        writes.end()
        await waiter.value
        XCTAssertTrue(released)
        XCTAssertEqual(writes.count, 0)
    }

    func testAnExtraEndNeverGoesBelowZero() async {
        let writes = InFlightWrites()
        writes.end()
        XCTAssertEqual(writes.count, 0)
        writes.begin()
        XCTAssertEqual(writes.count, 1)
    }
}
