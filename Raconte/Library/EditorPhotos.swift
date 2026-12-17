import CoreGraphics
import Foundation
import ImageIO
#if os(iOS)
import UIKit
#endif

/// When the transcript editor shows the entry's photos beside the text
/// (docs/plans/2026-12-16-side-by-side-editor-plan.md, part 1).
enum EditorPhotoRule {
    static let minimumEditorWidth: CGFloat = 850

    /// `isPhone` is the device, not the size class: a large iPhone in landscape is regular
    /// width, and the owner ruled photos out there too.
    static func showsPhotos(editorWidth: CGFloat, photoCount: Int, isPhone: Bool) -> Bool {
        !isPhone && photoCount > 0 && editorWidth >= minimumEditorWidth
    }

    @MainActor static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
}

/// Decodes one photo at about the size it is drawn, so a long entry does not hold
/// full-resolution bitmaps.
enum EditorPhotoDecoder {
    /// Widths are decoded in steps of this many pixels, so dragging a window edge does not
    /// decode again at every point.
    static let widthStep = 256

    static func steppedPixelWidth(columnWidth: CGFloat, displayScale: CGFloat) -> Int {
        let pixels = columnWidth * displayScale
        guard pixels > 0 else { return 0 }
        return Int((pixels / CGFloat(widthStep)).rounded(.up)) * widthStep
    }

    /// The size as displayed. `ImageSidecar.width`/`height` are the raw stored ones, which
    /// are sideways for an ordinary portrait iPhone photo, so they cannot be used for layout.
    static func displayedSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return displayedSize(of: source)
    }

    /// `pixelWidth` is the wanted WIDTH; ImageIO limits the LONG edge, so a portrait page
    /// asks for more. Never larger than the original.
    static func decode(_ data: Data, pixelWidth: Int) -> CGImage? {
        guard pixelWidth > 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let size = displayedSize(of: source) else { return nil }
        let scale = min(1, CGFloat(pixelWidth) / size.width)
        let longEdge = max(1, (max(size.width, size.height) * scale).rounded(.up))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func displayedSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // EXIF orientations 5-8 are the quarter turns.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? CGSize(width: height, height: width)
                                             : CGSize(width: width, height: height)
    }
}
