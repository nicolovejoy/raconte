import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Which system picker `directImagePick` presents.
enum DirectImagePickSource: Equatable {
    case files          // system file chooser, images only, multiple selection
    case photoLibrary   // PhotosPicker, images only, one item
}

extension View {
    /// Presents the system picker for `source` directly, runs every pick through the
    /// framing step, and hands each result to `onPick`. `onPick` returns false when the
    /// bytes did not take.
    ///
    /// `onFinish` runs once a presentation is over: the chooser was cancelled or failed,
    /// nothing it returned could be read, or every pick has been through `onPick`. It never
    /// runs while a pick is still on its way, which `isPresented` going false cannot say:
    /// the chooser closes before its files are read and framed. Nor while "Couldn't Use That
    /// Photo" is up or waiting to go up: it runs after the owner dismisses it
    /// (`PickFinishGate`). Once per presentation. Only `.files` reports a cancel;
    /// `.photoLibrary` calls `onFinish` only after a pick.
    ///
    /// `onCoveringChange` reports whether the framing cover or that alert is over the
    /// screen. Both outlast `isPresented`, so a screen that must know what is over it
    /// needs both.
    func directImagePick(isPresented: Binding<Bool>,
                         source: DirectImagePickSource,
                         onPick: @escaping (Data, UTType) async -> Bool,
                         onFinish: (() -> Void)? = nil,
                         onCoveringChange: ((Bool) -> Void)? = nil) -> some View {
        modifier(DirectImagePickModifier(isPresented: isPresented, source: source, onPick: onPick,
                                         onFinish: onFinish, onCoveringChange: onCoveringChange))
    }
}

/// #210: the library half of the picker sheets without the sheet, for the Mac,
/// where that sheet would hold one row. Attach it to the screen's outer view (or its
/// `Form`), never a `Section`.
///
/// Same ordering rules as the sheets (#182): loaded picks wait in `loadedPicks` until the
/// picker reports dismissed, then join `PendingFramingQueue`; a failed add raises the
/// alert through `CameraErrorRelay`, so it waits for the framing cover to come down. When a
/// batch ends there is nothing to dismiss: the screen it hangs off stays.
private struct DirectImagePickModifier: ViewModifier {
    @Binding var isPresented: Bool
    let source: DirectImagePickSource
    let onPick: (Data, UTType) async -> Bool
    let onFinish: (() -> Void)?
    let onCoveringChange: ((Bool) -> Void)?

    @State private var photosPickerItem: PhotosPickerItem?
    @State private var pickError = false
    @State private var framingQueue = PendingFramingQueue()
    @State private var framingError = CameraErrorRelay()
    @State private var loadedPicks: [PendingFramingItem] = []
    @State private var finishGate = PickFinishGate()

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: presented(for: .files), allowedContentTypes: [.image],
                          allowsMultipleSelection: true, onCompletion: { result in
                switch result {
                case .failure:
                    raisePickError()
                    presentationOver()
                case .success(let urls):
                    Task { await enqueueFileURLs(urls) }
                }
            }, onCancellation: { presentationOver() })
            .photosPicker(isPresented: presented(for: .photoLibrary), selection: $photosPickerItem,
                          matching: .images)
            .onChange(of: photosPickerItem) { _, newValue in
                guard let newValue else { return }
                // Reset at once: a later pick of the same photo must still fire `onChange`.
                photosPickerItem = nil
                Task { await enqueuePhotosPickerItem(newValue) }
            }
            .onChange(of: isPresented) { _, shown in
                if shown { finishGate.presentationStarted() } else { flushLoadedPicks() }
            }
            .framingPresentation(item: $framingQueue.headBinding) { item, framing in
                Task { await resolveHead(item, framing: framing) }
            } onCancel: { item in
                Task { await resolveHead(item, framing: .identity) }
            } onDismiss: {
                // An A->B item swap may fire onDismiss on iOS; only the final dismissal counts.
                guard framingQueue.head == nil else { return }
                let raised = framingError.coverDismissed()
                if raised { pickError = true }
                if finishGate.parkedResolved(raised: raised) { onFinish?() }
            }
            .onChange(of: framingQueue.head?.id) { old, new in
                if old == nil, new != nil { framingError.cameraPresented() }
            }
            .onChange(of: framingQueue.head != nil || pickError) { _, covering in
                onCoveringChange?(covering)
            }
            .alert("Couldn’t Use That Photo", isPresented: $pickError) {
                Button("OK", role: .cancel) {}
            }
            .onChange(of: pickError) { _, shown in
                if !shown, finishGate.alertDismissed() { onFinish?() }
            }
    }

    /// Raises "Couldn't Use That Photo" and holds `onFinish` until it is dismissed.
    private func raisePickError() {
        finishGate.alertRaised()
        pickError = true
    }

    /// Raises the alert for a failed add now if the framing cover is down, or parks it for
    /// the cover's dismissal; either way `onFinish` waits for it.
    private func addFailed() {
        if framingError.addFailed() { raisePickError() } else { finishGate.failureParked() }
    }

    /// Nothing more will come from this presentation.
    private func presentationOver() {
        if finishGate.presentationOver() { onFinish?() }
    }

    /// `isPresented` for the picker matching `source`; the other picker never presents.
    private func presented(for pickerSource: DirectImagePickSource) -> Binding<Bool> {
        Binding(get: { source == pickerSource && isPresented },
                set: { isPresented = $0 })
    }

    /// Moves loaded picks into the framing queue. Whichever of "picker down" and "loads
    /// finished" comes last calls this; it is a no-op while the picker is still up.
    private func flushLoadedPicks() {
        guard !isPresented, !loadedPicks.isEmpty else { return }
        let items = loadedPicks
        loadedPicks = []
        framingQueue.enqueue(contentsOf: items)
    }

    /// Takes `item` off the queue and hands it to `onPick` under `framing`. When the batch
    /// is over, one alert if anything in it failed.
    private func resolveHead(_ item: PendingFramingItem, framing: ImageFraming) async {
        // A second tap on the same cover must not resolve (and pop) twice.
        guard framingQueue.head?.id == item.id, let item = framingQueue.beginResolving() else { return }
        let (data, type) = await Task.detached { PendingFramingQueue.resolve(item, framing: framing) }.value
        let landed = await onPick(data, type)
        framingQueue.finishResolving(item, landed: landed)
        if framingQueue.libraryBatchIsOver {
            if framingQueue.closeLibraryBatch() { addFailed() }
            presentationOver()
        }
    }

    private func enqueuePhotosPickerItem(_ item: PhotosPickerItem) async {
        let data = try? await item.loadTransferable(type: Data.self)
        let loaded = data.map {
            PendingFramingItem(id: UUID(), data: $0, type: item.supportedContentTypes.first ?? .image,
                               origin: .library)
        }
        enqueue(loaded.map { [$0] } ?? [], anyFailed: loaded == nil)
    }

    private func enqueueFileURLs(_ urls: [URL]) async {
        var loaded: [PendingFramingItem] = []
        var anyFailed = false
        for url in urls {
            // `fileImporter` results are security-scoped in a sandboxed app: access must be
            // bracketed around the read.
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                anyFailed = true
                continue
            }
            loaded.append(PendingFramingItem(id: UUID(), data: data, type: Self.contentType(of: url),
                                             origin: .library))
        }
        enqueue(loaded, anyFailed: anyFailed)
    }

    /// Holds loaded picks for `flushLoadedPicks`. Nothing loaded is one alert now; a partial
    /// load is remembered for the batch's close.
    private func enqueue(_ loaded: [PendingFramingItem], anyFailed: Bool) {
        if loaded.isEmpty {
            if anyFailed { addFailed() }
            presentationOver()
            return
        }
        if anyFailed { framingQueue.recordLibraryLoadFailure() }
        loadedPicks.append(contentsOf: loaded)
        flushLoadedPicks()
    }

    private static func contentType(of url: URL) -> UTType {
        if let values = try? url.resourceValues(forKeys: [.contentTypeKey]), let type = values.contentType {
            return type
        }
        return UTType(filenameExtension: url.pathExtension) ?? .image
    }
}
