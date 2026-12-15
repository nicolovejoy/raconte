#if os(iOS)
import AVFoundation
import Observation
import Synchronization

/// #195: the capture session behind `MultiShotCameraView` — the back wide camera feeding a
/// photo output, kept open for several shots. iOS only; the simulator has no camera, so
/// nothing here is unit-tested.
///
/// The camera must never touch the audio session (audio is ground truth, and capture
/// records through AVAudioEngine elsewhere): no audio input is added, and the session is
/// told not to configure the app's audio session.
@MainActor @Observable final class CameraSessionController {
    enum State: Equatable { case starting, running, denied, unavailable }

    private(set) var state: State = .starting
    private(set) var isCapturing = false

    /// `nonisolated(unsafe)`, not plain `nonisolated`: `AVCaptureSession` is not `Sendable`,
    /// and Swift 6 refuses `nonisolated` on it. AVFoundation documents the session as safe to
    /// start and stop from a background queue, which is the only off-main use here (on
    /// `sessionQueue`); the preview layer reads it on the main thread.
    nonisolated(unsafe) let session = AVCaptureSession()

    @ObservationIgnored private let photoOutput = AVCapturePhotoOutput()
    @ObservationIgnored private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    /// Retains the one-shot delegate until its callback: `AVCapturePhotoOutput` holds its
    /// delegate weakly.
    @ObservationIgnored private var inFlightDelegate: PhotoCaptureDelegate?
    /// Set by `stop()`, so a `start()` still awaiting camera access never starts the
    /// session after the screen has gone.
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var isConfigured = false

    /// `startRunning`/`stopRunning` block; both run here, in order, never on the main thread.
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "org.pianohouseproject.raconte.camera-session")

    init() {}

    /// Requests camera access, configures the back wide camera and photo output, then starts
    /// the session off the main thread.
    func start() async {
        isStopped = false
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                state = .denied
                return
            }
        default:
            state = .denied
            return
        }
        guard !isStopped, !Task.isCancelled else { return }

        if !isConfigured {
            guard configure() else {
                state = .unavailable
                return
            }
            isConfigured = true
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                self.session.startRunning()
                continuation.resume()
            }
        }
        // `stop()` may have run while the session was starting; its stopRunning is queued
        // behind the start, so the session ends stopped either way.
        guard !isStopped else { return }
        state = .running
    }

    /// Stops the session off the main thread.
    func stop() {
        isStopped = true
        if state == .running { state = .starting }
        sessionQueue.async {
            self.session.stopRunning()
        }
    }

    /// Takes one JPEG and returns it exactly as `fileDataRepresentation()` gives it, EXIF
    /// intact. Nil on failure, or when a capture is already in flight or the session is not
    /// running.
    func capturePhoto() async -> Data? {
        guard state == .running, !isCapturing else { return nil }
        // `capturePhoto(with:delegate:)` raises an Objective-C exception without an active,
        // enabled video connection (an interrupted session, say), so check first.
        guard let connection = photoOutput.connection(with: .video),
              connection.isActive, connection.isEnabled else { return nil }
        isCapturing = true
        defer {
            isCapturing = false
            inFlightDelegate = nil
        }

        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        // Read the angle at this moment, not at configuration: the phone turns between shots.
        if let rotationCoordinator {
            let angle = rotationCoordinator.videoRotationAngleForHorizonLevelCapture
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }

        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let delegate = PhotoCaptureDelegate(continuation: continuation)
            inFlightDelegate = delegate
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    /// Adds the back wide camera and the photo output. False when there is no back camera
    /// or either cannot be added.
    private func configure() -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.automaticallyConfiguresApplicationAudioSession = false
        if session.canSetSessionPreset(.photo) {
            session.sessionPreset = .photo
        }
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        guard session.canAddOutput(photoOutput) else { return false }
        session.addOutput(photoOutput)

        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        return true
    }
}

/// One capture's delegate, bridged to `async`. `didFinishCaptureFor` always comes last,
/// error or not, so the continuation is resumed there and only there, exactly once; the
/// photo's data, if any, was stored by `didFinishProcessingPhoto` before it.
private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, Sendable {
    private struct Pending {
        var continuation: CheckedContinuation<Data?, Never>?
        var data: Data?
    }

    private let pending: Mutex<Pending>

    init(continuation: CheckedContinuation<Data?, Never>) {
        pending = Mutex(Pending(continuation: continuation, data: nil))
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        pending.withLock { $0.data = data }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let (continuation, data) = pending.withLock { state in
            let taken = (state.continuation, state.data)
            state.continuation = nil
            return taken
        }
        continuation?.resume(returning: data)
    }
}
#endif
