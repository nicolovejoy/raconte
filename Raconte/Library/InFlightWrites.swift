/// Counts photo writes that have started and not finished, so a new photo entry's discard
/// can wait for them: the picker can close while a write is still going, and a discard that
/// ran alongside it could delete the photo with the entry.
@MainActor
final class InFlightWrites {
    private(set) var count = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func begin() { count += 1 }

    func end() {
        count = max(0, count - 1)
        guard count == 0 else { return }
        let ready = waiters
        waiters = []
        for waiter in ready { waiter.resume() }
    }

    /// Returns once no write is in flight.
    func idle() async {
        guard count > 0 else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}
