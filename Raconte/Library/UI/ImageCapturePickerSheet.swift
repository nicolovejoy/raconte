#if os(iOS)
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

/// The "Capture Image…" affordance on the entry detail screen (image capture plan
/// Task 6). Directly modeled on `JournalCoverPickerSheet` — same sheet shape, same
/// `PhotosPicker` machinery, with a camera that stays open (`MultiShotCameraView`) — but
/// unlike that single-cover sheet this one only ever ADDS: an entry's images are managed
/// individually afterward (tap a thumbnail in the strip, remove from the full-screen
/// viewer), so there is no "current image"/"remove" affordance in here to mirror the cover
/// sheet's.
///
/// `onPick` carries a `UTType` alongside the bytes (design doc, "Per-platform capture
/// sources") — one extra parameter versus `JournalCoverPickerSheet.onPick: (Data) async
/// -> Bool` — so `ImageStore.addImage`'s `sourceUTType` gets the real declared type
/// instead of relying on `ImageIO` to sniff it from the bytes alone.
///
/// iOS only (#210): on the Mac the one source is files, so "Capture Image…" opens the file
/// chooser directly through `directImagePick` instead of this sheet.
///
/// Multi-select (`PhotosPicker`) makes one `onPick` call per
/// item (each is framed in turn, so adds may overlap), with no batch-progress UI (design doc, decision — v1
/// scope). A partial failure mid-batch still adds everything that succeeded; the sheet
/// surfaces one alert and stays up rather than losing track of which items landed.
///
/// A camera shot that lands does NOT dismiss (#134, #195): the camera stays open for as many
/// photos as the owner takes (`MultiShotCameraView`), and Done hands them all back. The sheet
/// then returns, once the shots have been cropped, with a tally ("2 photos added"), the
/// camera row re-titled "Take Another…" and the toolbar button turned into "Done", so a run
/// of page photos is one trip. `ImageCaptureBatch` holds the rules; `ImageCaptureBatchTests`
/// pins them, since the simulator has no camera.
///
/// #121: every shot or picked item runs through `ImageFramingView` first
/// (`framingQueue`, head-first); Use hands the framed JPEG to `onPick`, Cancel hands the
/// original. A library batch dismisses when its LAST item resolves, as before; each camera
/// shot still feeds the #134 tally. Library picks, like the camera shots, are enqueued only
/// once their picker reports dismissed (`loadedPicks`, flushed from `showingPhotosPicker`
/// going false — whether PhotosUI writes `isPresented` false at the end of
/// its dismissal is unverified; the owner smoke gates it, and the fallback is an inline
/// PhotosPicker in a `.sheet(onDismiss:)`): a framing cover requested while the picker is still
/// animating out can be dropped (#182), stranding the head with no cover up.
struct ImageCapturePickerSheet: View {
    /// Returns false when a given item's bytes didn't take (`ImageStoreError
    /// .invalidImage`, or the write failed) — every other item in a multi-select batch
    /// is still attempted.
    let onPick: (Data, UTType) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var photosPickerItems: [PhotosPickerItem] = []
    @State private var pickError = false
    /// #134: how many camera shots have landed this presentation. The library picker adds
    /// whole batches in one trip and dismisses afterwards as before; only the camera loops
    /// through here.
    @State private var batch = ImageCaptureBatch()
    /// #121: items waiting for the framing step. The head is what `ImageFramingView` shows;
    /// Use/Cancel pops it, resolves it through `onPick`, and the next head (if any) presents.
    @State private var framingQueue = PendingFramingQueue()
    /// Raises `pickError` for a failed verdict once the FRAMING cover is down (#182): every
    /// failure now surfaces after a framing cover, and an alert set while it dismisses drops.
    @State private var framingError = CameraErrorRelay()
    /// Loaded library picks held until the picker is down; see `flushLoadedPicks`.
    @State private var loadedPicks: [PendingFramingItem] = []
    @State private var showingPhotosPicker = false
    @State private var showingCamera = false
    /// #121, #195: the camera's shots wait here, oldest first, until the camera cover is
    /// fully down, then join the framing queue from `onDismiss` — never two covers in one
    /// transaction.
    @State private var pendingShots: [Data] = []

    var body: some View {
        NavigationStack {
            List {
                // Guarded: `.camera` on a device without one (any simulator) is an
                // exception at presentation time, not a graceful empty picker.
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button(batch.cameraButtonTitle) { showingCamera = true }
                        .accessibilityIdentifier("imageCapture.takePhoto")
                }
                if batch.hasLanded {
                    Text(batch.summary)
                        .font(TypeRole.footnote.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                        .accessibilityIdentifier("imageCapture.summary")
                }
                Button("Choose from Library…") { showingPhotosPicker = true }
                    .accessibilityIdentifier("imageCapture.choosePhoto")
            }
            .navigationTitle("Capture Image")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Held while a pick is between its framing cover and the end of its
                    // write: closing now could let the screen discard a new entry under it.
                    Button(batch.dismissButtonTitle) { dismiss() }
                        .disabled(framingQueue.inFlight > 0)
                        .accessibilityIdentifier("imageCapture.dismiss")
                }
            }
            .alert("Couldn’t Use That Photo", isPresented: $pickError) {
                Button("OK", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(framingQueue.inFlight > 0)
        .framingPresentation(item: $framingQueue.headBinding) { item, framing in
            Task { await resolveHead(item, framing: framing) }
        } onCancel: { item in
            Task { await resolveHead(item, framing: .identity) }
        } onDismiss: {
            // An A->B item swap may fire onDismiss on iOS; only the final dismissal counts.
            guard framingQueue.head == nil else { return }
            if framingError.coverDismissed() { pickError = true }
        }
        .onChange(of: framingQueue.head?.id) { old, new in
            if old == nil, new != nil { framingError.cameraPresented() }
        }
        .onChange(of: showingPhotosPicker) { _, shown in
            if !shown { flushLoadedPicks() }
        }
        .photosPicker(isPresented: $showingPhotosPicker, selection: $photosPickerItems, matching: .images)
        .onChange(of: photosPickerItems) { _, newValue in
            guard !newValue.isEmpty else { return }
            let items = newValue
            // Reset immediately, not after the batch finishes: a re-presented picker
            // (a later pick after this one already started) must not inherit a stale
            // selection, same reasoning as `JournalCoverPickerSheet.photosPickerItem`.
            photosPickerItems = []
            Task { await enqueuePhotosPickerItems(items) }
        }
        .fullScreenCover(isPresented: $showingCamera, onDismiss: {
            let shots = pendingShots
            pendingShots = []
            framingQueue.enqueue(contentsOf: shots.map {
                PendingFramingItem(id: UUID(), data: $0, type: .jpeg, origin: .camera)
            })
        }) {
            MultiShotCameraView { shots in
                pendingShots = shots
                showingCamera = false
            }
            .ignoresSafeArea()
        }
    }

    /// Moves loaded picks into the framing queue. Whichever of "picker down" and "loads
    /// finished" comes last calls this; it is a no-op while the picker is still up.
    private func flushLoadedPicks() {
        guard !showingPhotosPicker, !loadedPicks.isEmpty else { return }
        let items = loadedPicks
        loadedPicks = []
        framingQueue.enqueue(contentsOf: items)
    }

    /// Takes `item` off the queue, hands it to `onPick` under `framing`, then does the
    /// bookkeeping. Camera: landed stays up for the next shot (#134); failed alerts once the
    /// framing cover is down. Library: the batch dismisses on an all-clear or alerts once,
    /// but only when nothing is queued or in flight (`libraryBatchIsOver`).
    private func resolveHead(_ item: PendingFramingItem, framing: ImageFraming) async {
        // A second tap on the same cover must not resolve (and pop) twice.
        guard framingQueue.head?.id == item.id, let item = framingQueue.beginResolving() else { return }
        let (data, type) = await Task.detached { PendingFramingQueue.resolve(item, framing: framing) }.value
        let landed = await onPick(data, type)
        framingQueue.finishResolving(item, landed: landed)
        if item.origin == .camera {
            if landed {
                batch.recordLanded()
            } else if framingError.addFailed() {
                pickError = true
            }
        }
        if framingQueue.libraryBatchIsOver {
            if framingQueue.closeLibraryBatch() {
                if framingError.addFailed() { pickError = true }
            } else {
                dismiss()
            }
        }
    }

    private func enqueuePhotosPickerItems(_ items: [PhotosPickerItem]) async {
        var loaded: [PendingFramingItem] = []
        var anyFailed = false
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                anyFailed = true
                continue
            }
            let type = item.supportedContentTypes.first ?? .image
            loaded.append(PendingFramingItem(id: UUID(), data: data, type: type, origin: .library))
        }
        if loaded.isEmpty {
            if anyFailed, framingError.addFailed() { pickError = true }
            return
        }
        if anyFailed { framingQueue.recordLibraryLoadFailure() }
        loadedPicks.append(contentsOf: loaded)
        flushLoadedPicks()
    }
}
#endif
