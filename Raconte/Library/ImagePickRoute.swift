/// How a "pick an image" button presents: through a sheet of choices, or straight to
/// the system picker when the sheet would hold one row (#210).
enum ImagePickRoute: Equatable {
    case sheet
    case direct

    /// Entry "Capture Image…": the Mac has one source (files), iOS has several.
    static func captureImage(isMac: Bool) -> ImagePickRoute {
        isMac ? .direct : .sheet
    }

    /// Journal cover: on the Mac the sheet only earns its place when there is a cover
    /// to preview or remove.
    static func journalCover(isMac: Bool, hasCover: Bool) -> ImagePickRoute {
        isMac && !hasCover ? .direct : .sheet
    }

    /// True when built for macOS; the views pass this as `isMac`.
    static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }
}
