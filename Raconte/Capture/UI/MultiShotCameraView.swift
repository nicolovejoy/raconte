#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit

/// #195: a camera that stays open for several photos. Each shot lands in a strip along the
/// bottom; Done hands every full JPEG back, oldest first. Cancel (nothing taken) hands back
/// `[]`. `onFinish` is called exactly once, from the close button — the only way out.
///
/// The surface is black; every control on it pins `.environment(\.colorScheme, .dark)`.
struct MultiShotCameraView: View {
    let onFinish: ([Data]) -> Void

    @State private var controller = CameraSessionController()
    @State private var roll = CameraShotRoll()
    @State private var didFinish = false
    /// Shots taken but not yet in the roll (capture or thumbnail still running). Close
    /// waits for them, so a shot the shutter already took is never dropped from the payload.
    @State private var pendingShots = 0

    private static let thumbnailLongEdge: CGFloat = 160
    private static let thumbnailSide: CGFloat = 52
    private static let shutterDiameter: CGFloat = 68

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch controller.state {
            case .starting, .running:
                cameraLayout
            case .denied:
                messageLayout("Raconte can’t use the camera. Allow it in Settings, under Privacy & Security, Camera.")
            case .unavailable:
                messageLayout("The camera isn’t available.")
            }
        }
        .task { await controller.start() }
        .onDisappear { controller.stop() }
    }

    // MARK: Layouts

    private var cameraLayout: some View {
        VStack(spacing: 0) {
            CameraPreview(session: controller.session,
                          device: controller.device,
                          isRunning: controller.state == .running)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar
        }
    }

    private func messageLayout(_ text: String) -> some View {
        VStack(spacing: 24) {
            Spacer()
            Text(text)
                .font(TypeRole.body.font)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .accessibilityIdentifier("multiShot.message")
            Spacer()
            closeButton
                .padding(.bottom, 24)
        }
        .environment(\.colorScheme, .dark)
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            strip
            HStack {
                closeButton
                    .frame(maxWidth: .infinity, alignment: .leading)
                shutter
                Text(roll.countLabel)
                    .font(TypeRole.footnote.font)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityIdentifier("multiShot.count")
            }
            .padding(.horizontal, 24)
        }
        .padding(.top, 12)
        .padding(.bottom, 24)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(roll.shots) { shot in
                        thumbnail(for: shot)
                            .id(shot.id)
                    }
                }
                .padding(.horizontal, 24)
            }
            .frame(height: Self.thumbnailSide)
            .onChange(of: roll.count) {
                guard let newest = roll.shots.last else { return }
                withAnimation { proxy.scrollTo(newest.id, anchor: .trailing) }
            }
        }
        .accessibilityIdentifier("multiShot.strip")
    }

    @ViewBuilder
    private func thumbnail(for shot: CameraShot) -> some View {
        Group {
            if let data = shot.thumbnail, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.gray.opacity(0.4)
            }
        }
        .frame(width: Self.thumbnailSide, height: Self.thumbnailSide)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var shutter: some View {
        Button {
            Task { await takePhoto() }
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: Self.shutterDiameter, height: Self.shutterDiameter)
                Circle()
                    .fill(Color.white)
                    .frame(width: Self.shutterDiameter - 12, height: Self.shutterDiameter - 12)
            }
            .opacity(isShutterDisabled ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isShutterDisabled)
        .accessibilityLabel("Take photo")
        .accessibilityIdentifier("multiShot.shutter")
    }

    private var closeButton: some View {
        Button(roll.closeButtonTitle) { finish() }
            .font(TypeRole.body.font)
            .foregroundStyle(.white)
            .disabled(pendingShots > 0)
            .accessibilityIdentifier("multiShot.close")
    }

    // MARK: Actions

    /// `pendingShots > 0` holds the shutter until the last shot is in the roll, not just
    /// captured: otherwise a shot past the cap is taken and then silently dropped, and two
    /// concurrent thumbnails can land out of order.
    private var isShutterDisabled: Bool {
        controller.isCapturing || pendingShots > 0 || roll.isFull || controller.state != .running
    }

    private func takePhoto() async {
        guard !isShutterDisabled else { return }
        pendingShots += 1
        defer { pendingShots -= 1 }
        guard let data = await controller.capturePhoto() else { return }
        let thumbnail = await Self.makeThumbnail(from: data)
        roll.add(CameraShot(id: UUID(), data: data, thumbnail: thumbnail))
    }

    /// Synchronous CPU work, kept off the main actor.
    private static func makeThumbnail(from data: Data) async -> Data? {
        let longEdge = thumbnailLongEdge
        return await Task.detached(priority: .userInitiated) {
            ImageThumbnailer.generate(from: data, longEdge: longEdge)
        }.value
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        controller.stop()
        onFinish(roll.payload)
    }
}

/// The live preview: a view whose backing layer is an `AVCaptureVideoPreviewLayer`.
///
/// It owns its own rotation coordinator, built with the real preview layer, and keeps the
/// preview connection's `videoRotationAngle` on `videoRotationAngleForHorizonLevelPreview`
/// (KVO, delivered on the main queue) — so a landscape or upside-down iPad shows the view
/// upright. `isRunning` is passed only so SwiftUI calls `updateUIView` again once the
/// session runs, and the angle is re-applied then.
private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?
    let isRunning: Bool

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspect
        view.previewLayer.session = session
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.follow(device)
        uiView.applyPreviewAngle()
    }

    static func dismantleUIView(_ uiView: PreviewView, coordinator: ()) {
        uiView.stopFollowing()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // `layerClass` guarantees the type.
            layer as! AVCaptureVideoPreviewLayer
        }

        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObservation: NSKeyValueObservation?

        /// Builds the coordinator for `device` once, and observes its preview angle.
        func follow(_ device: AVCaptureDevice?) {
            guard let device, rotationCoordinator?.device !== device else { return }
            stopFollowing()
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            rotationCoordinator = coordinator
            rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,
                                                      options: [.initial, .new]) { [weak self] _, _ in
                // The header promises main-queue delivery; `.initial` fires here, on main.
                MainActor.assumeIsolated { self?.applyPreviewAngle() }
            }
        }

        func stopFollowing() {
            rotationObservation?.invalidate()
            rotationObservation = nil
            rotationCoordinator = nil
        }

        func applyPreviewAngle() {
            guard let rotationCoordinator, let connection = previewLayer.connection else { return }
            let angle = rotationCoordinator.videoRotationAngleForHorizonLevelPreview
            if connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle {
                connection.videoRotationAngle = angle
            }
        }
    }
}
#endif
