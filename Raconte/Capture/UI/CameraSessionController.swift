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
    /// The configured back camera, once there is one. `MultiShotCameraView`'s preview builds
    /// its own rotation coordinator from it, so the preview layer stays in the view.
    private(set) var device: AVCaptureDevice?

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

        // A capture that never reports back (a call or an app switch landing mid-capture)
        // would hold the shutter and Close disabled on a full-screen cover with no way out.
        // The watchdog resumes with nil after `captureTimeout`; the delegate's lock makes
        // whichever of the two comes first the only resume, and a late callback a no-op.
        var watchdog: Task<Void, Never>?
        let data = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let delegate = PhotoCaptureDelegate(continuation: continuation)
            inFlightDelegate = delegate
            watchdog = Task {
                do {
                    try await Task.sleep(for: Self.captureTimeout)
                } catch {
                    return
                }
                delegate.finish(returning: nil)
            }
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
        watchdog?.cancel()
        return data
    }

    private static let captureTimeout: Duration = .seconds(10)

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

        // Capture angle only, which follows gravity and needs no layer; the preview's own
        // coordinator (in `MultiShotCameraView`) is the one built with the preview layer.
        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        self.device = device
        return true
    }
}

/// One capture's delegate, bridged to `async`. `didFinishCaptureFor` always comes last,
/// error or not, so the continuation is resumed there with the photo's data, if any, that
/// `didFinishProcessingPhoto` stored before it — unless the controller's watchdog resumed it
/// first with nil. Either way it is resumed exactly once.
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
        let data = pending.withLock { $0.data }
        finish(returning: data)
    }

    /// Resumes the continuation if nothing has yet: called by `didFinishCaptureFor` with the
    /// photo, or by the controller's watchdog with nil. The second caller finds it gone.
    func finish(returning data: Data?) {
        let continuation = pending.withLock { state in
            let taken = state.continuation
            state.continuation = nil
            return taken
        }
        continuation?.resume(returning: data)
    }
}
#endif
