/// When a direct pick may tell its screen the presentation is over. The screen may then
/// discard a new entry and leave, which would take "Couldn't Use That Photo" with it, so
/// the finish waits for that alert: one that is up, or a failure still parked until the
/// framing cover comes down (`CameraErrorRelay`). It fires once per presentation.
///
/// Pure, so the orderings pin in `PickFinishGateTests`; the Mac file chooser cannot be
/// driven by a test.
struct PickFinishGate: Equatable {
    private var over = false
    private var alertShowing = false
    private var parked = false
    private var fired = false

    /// A picker went up: a new presentation, with nothing outstanding.
    mutating func presentationStarted() { self = PickFinishGate() }

    /// "Couldn't Use That Photo" was raised.
    mutating func alertRaised() { alertShowing = true }

    /// A failure is waiting for the framing cover to come down before it alerts.
    mutating func failureParked() { parked = true }

    /// The framing cover came down; `raised` says whether it raised the alert. True when
    /// the presentation should be reported finished now.
    mutating func parkedResolved(raised: Bool) -> Bool {
        parked = false
        if raised { alertShowing = true }
        return fireIfReady()
    }

    /// The owner dismissed the alert. True when the presentation should be reported
    /// finished now.
    mutating func alertDismissed() -> Bool {
        alertShowing = false
        return fireIfReady()
    }

    /// Nothing more will come from this presentation: cancelled, failed, nothing readable,
    /// or every pick has been through `onPick`. True when it should be reported finished now.
    mutating func presentationOver() -> Bool {
        over = true
        return fireIfReady()
    }

    private mutating func fireIfReady() -> Bool {
        guard over, !alertShowing, !parked, !fired else { return false }
        fired = true
        return true
    }
}
