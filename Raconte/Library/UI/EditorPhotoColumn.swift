import SwiftUI

/// The entry's photos, one vertical scroll, beside the text. In the transcript editor it is
/// for reading the written page while typing: no tap, zoom, crop or remove. The entry screen
/// passes `onOpen`, and a tap opens that page in the full-screen viewer.
struct EditorPhotoColumn: View {
    let library: LibraryScreenModel
    let captureID: String
    let images: [ImageSidecar]
    /// The first part of the accessibility identifiers, so each screen's column has its own.
    var scope = "editor"
    /// Called with the page's index when a page is tapped. Nil: pages are not buttons.
    var onOpen: ((Int) -> Void)?

    /// Width over height, as displayed, by image id. Read from the thumbnails before any page
    /// is drawn, so every page has its final height and the scroll does not jump.
    @State private var aspects: [String: CGFloat]?
    @State private var pageWidth: CGFloat = 0

    /// For a photo whose shape cannot be read: an ordinary portrait page.
    private static let fallbackAspect: CGFloat = 3.0 / 4.0

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 12) {
                if let aspects, pageWidth > 0 {
                    ForEach(Array(images.enumerated()), id: \.element.id) { index, sidecar in
                        EditorPhotoPage(library: library, captureID: captureID, imageID: sidecar.id,
                                        label: "Image \(index + 1) of \(images.count)",
                                        aspect: aspects[sidecar.id] ?? Self.fallbackAspect,
                                        columnWidth: pageWidth, scope: scope,
                                        onOpen: onOpen.map { open in { open(index) } })
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
            .padding(16)
        }
        .overlay { if aspects == nil { ProgressView() } }
        .accessibilityIdentifier("\(scope).photos")
        .task(id: images.map(\.id)) { await loadAspects() }
    }

    private func loadAspects() async {
        var found: [String: CGFloat] = [:]
        for sidecar in images {
            guard let data = await library.thumbnailData(captureID: captureID, imageID: sidecar.id),
                  let size = EditorPhotoDecoder.displayedSize(of: data) else { continue }
            found[sidecar.id] = size.width / size.height
        }
        guard !Task.isCancelled else { return }
        aspects = found
    }
}

private struct EditorPhotoPage: View {
    let library: LibraryScreenModel
    let captureID: String
    let imageID: String
    let label: String
    let aspect: CGFloat
    let columnWidth: CGFloat
    let scope: String
    let onOpen: (() -> Void)?

    @Environment(\.displayScale) private var displayScale
    @State private var bitmap: CGImage?
    @State private var decodedWidth = 0
    @State private var unreadable = false

    private struct Request: Equatable { let imageID: String; let pixelWidth: Int }

    private var request: Request {
        Request(imageID: imageID,
                pixelWidth: EditorPhotoDecoder.steppedPixelWidth(columnWidth: columnWidth,
                                                                 displayScale: displayScale))
    }

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let bitmap {
                    Image(decorative: bitmap, scale: displayScale)
                        .resizable()
                        .scaledToFit()
                } else if unreadable {
                    Text("This photo can’t be read.")
                        .font(TypeRole.label.font)
                        .foregroundStyle(InkTone.inkSecondary.color)
                } else {
                    ProgressView()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(unreadable ? "\(label). This photo can’t be read." : label)
            .accessibilityAddTraits(onOpen == nil ? .isImage : [.isImage, .isButton])
            .accessibilityIdentifier("\(scope).photo.\(imageID)")
            .contentShape(Rectangle())
            .onTapGesture { onOpen?() }
            .allowsHitTesting(onOpen != nil)
            .task(id: request) { await load(request) }
            // The lazy stack can keep a page's state after it scrolls away; the bitmap is the
            // part worth giving back. `.task` runs again when the page returns.
            .onDisappear {
                bitmap = nil
                decodedWidth = 0
            }
    }

    private func load(_ request: Request) async {
        // A narrower column keeps the sharper bitmap it already has.
        guard request.pixelWidth > decodedWidth else { return }
        let data = await library.originalData(captureID: captureID, imageID: request.imageID)
        guard !Task.isCancelled else { return }
        let decoded = await Task.detached(priority: .userInitiated) {
            data.flatMap { EditorPhotoDecoder.decode($0, pixelWidth: request.pixelWidth) }
        }.value
        // Scrolled away, or a newer width was asked for meanwhile.
        guard !Task.isCancelled else { return }
        if let decoded {
            bitmap = decoded
            decodedWidth = request.pixelWidth
            unreadable = false
        } else if bitmap == nil {
            unreadable = true
        }
    }
}
