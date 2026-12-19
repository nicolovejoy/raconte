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

/// Where a photo column is scrolled to: the photo at the column's top edge, and how far
/// down that photo the edge is, as a share of the photo's height. A share and not points,
/// so it means the same thing in a column of another width. The entry screen holds one for
/// the visit and hands it to its own column and the transcript editor's, so the pencil and
/// Done leave the photos where they were.
struct PhotoColumnPlace: Equatable {
    var imageID: String
    /// Below 0 above the first photo; above 1 in the gap under a photo.
    var share: CGFloat
}

/// The column's layout as arithmetic. Offsets are from the top of the scrolled content.
enum PhotoColumnGeometry {
    static let spacing: CGFloat = 12
    static let padding: CGFloat = 16

    /// The top of each page. `heights` are the pages' heights in order.
    static func tops(heights: [CGFloat]) -> [CGFloat] {
        var top = padding
        return heights.map { height in
            defer { top += height + spacing }
            return top
        }
    }

    /// The place for a scroll offset: the last page that starts at or above it.
    static func place(at offset: CGFloat, ids: [String], heights: [CGFloat]) -> PhotoColumnPlace? {
        guard !ids.isEmpty, ids.count == heights.count else { return nil }
        let tops = tops(heights: heights)
        let index = tops.lastIndex { $0 <= offset } ?? 0
        guard heights[index] > 0 else { return nil }
        return PhotoColumnPlace(imageID: ids[index], share: (offset - tops[index]) / heights[index])
    }

    /// The scroll offset for a place. Nil when the photo is not in this column.
    static func offset(of place: PhotoColumnPlace, ids: [String], heights: [CGFloat]) -> CGFloat? {
        guard ids.count == heights.count, let index = ids.firstIndex(of: place.imageID) else { return nil }
        return tops(heights: heights)[index] + place.share * heights[index]
    }
}
