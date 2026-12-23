import XCTest
import CloudKit
@testable import Raconte

/// A foreign device's marker stream, materialized by ingest, must never fire the local
/// `SyncHooks.noteLocalChange` hook: that hook announces THIS device's own writes, and an
/// ingested peer stream is not one. The after-the-fact marker writes that once fired it
/// for this device's own stream are gone; only this ingest pin remains.
///
/// `RecordingSyncHooks` is `SyncJournalIngestTests`'s shared fixture — same module test
/// target, reused rather than redefined.
@MainActor
final class MarkerStreamSyncHookTests: XCTestCase {

    private var containerRoot: URL!
    private var capturesRoot: URL { AppContainer.capturesRoot(containerRoot: containerRoot) }
    private let captureID = ULID.make()

    override func setUpWithError() throws {
        containerRoot = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("MarkerStreamSyncHook-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: capturesRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let containerRoot { try? FileManager.default.removeItem(at: containerRoot) }
    }

    private func model() -> LibraryScreenModel {
        LibraryScreenModel(capturesRoot: capturesRoot, journalsContainerRoot: containerRoot)
    }

    private var captureDirectory: URL {
        SegmentLayout.captureDirectory(capturesRoot: capturesRoot, captureID: captureID)
    }

    // MARK: Foreign-stream ingest must never fire this hook

    /// Structural confirmation: ingest materializes a foreign device's
    /// stream through `SyncRecordExchange`/`materializeMarkerStream`, writing to
    /// `foreignMarkerLogURL` — a different file, through a completely different type,
    /// with no reference to this model's `syncHooks` at all. Wires `RecordingSyncHooks`
    /// into the SAME `LibraryScreenModel` over the SAME `capturesRoot` the exchange
    /// writes into, then runs the real `acceptRemote` ingest path, and confirms nothing
    /// fired — demonstrating ingest cannot echo even when the hook is reachable in the same
    /// process.
    func testForeignMarkerStreamIngestNeverFiresTheHookEvenWhenTheSameLibraryHasOneAttached() async throws {
        let zoneID = CKRecordZoneTestID.raconteZone
        let ownDeviceID = ULID.make()
        let peerDeviceID = ULID.make()

        // Finalized manifest — the eligibility gate `materializeMarkerStream`'s caller
        // (`ingestMarkerStream`) shares with every other push/ingest path.
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.createDirectory(at: captureDirectory, withIntermediateDirectories: true)
        let manifest = Manifest(captureID: captureID, createdAt: when, state: .complete, stateSeq: 1,
                                stateUpdatedAt: when,
                                format: AudioFormatDescriptor(sampleRate: 48_000, channels: 1,
                                                              commonFormat: .pcmFormatFloat32,
                                                              interleaved: false, bytesPerFrame: 4),
                                final: FinalRef(verifiedAt: when, durationFrames: 480_000))
        try CaptureCoding.encoder().encode(manifest)
            .write(to: SegmentLayout.manifestURL(captureDirectory: captureDirectory))

        let hooks = RecordingSyncHooks()
        let library = model()
        library.attach(syncHooks: hooks)

        let journalStore = JournalStore(containerRoot: containerRoot)
        let covers = JournalCoverStore(containerRoot: containerRoot, journalStore: journalStore)
        let exchange = SyncRecordExchange(
            journalStore: journalStore, coverStore: covers,
            bookkeeping: SyncBookkeepingStore(root: AppContainer.syncRoot(containerRoot: containerRoot)),
            deviceID: ownDeviceID, containerRoot: containerRoot)

        let entryID = SyncCloudIdentifiers.recordID(.entry(captureID: captureID), zoneID: zoneID)
        let record = SyncRecordBuilders.markerStreamRecord(
            captureID: captureID, deviceID: peerDeviceID, content: "{\"seq\":0,\"frame\":0,\"kind\":\"paragraph\"}\n",
            entryID: entryID, zoneID: zoneID)
        await exchange.acceptRemote(record)

        XCTAssertTrue(FileManager.default.fileExists(
            atPath: SegmentLayout.foreignMarkerLogURL(captureDirectory: captureDirectory, deviceID: peerDeviceID).path),
            "sanity: the ingest actually materialized the foreign stream")

        let names = await hooks.names
        XCTAssertEqual(names, [], "ingest must never notify sync of a foreign device's own write")
    }
}

/// A real zone id, matching every sibling sync test's fixture — see `SyncMarkerStreamTests`.
private enum CKRecordZoneTestID {
    static let raconteZone = CKRecordZone.ID(zoneName: "RaconteZoneTest", ownerName: CKCurrentUserDefaultName)
}
