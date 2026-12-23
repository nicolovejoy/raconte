import Foundation

/// What kind of entry a row is (typed entries, ruling R3). Derived, never stored: a
/// stored origin is only needed once a typed entry can gain audio.
///
/// Lists print `label` where a spoken entry prints its duration, so an entry with no
/// audio no longer reads `0:00`.
enum EntryOrigin: Equatable, Sendable {
    case spoken, typed, photo, empty

    /// Audio means spoken; else text means typed; else any image means photo; else empty.
    static func derive(hasAudio: Bool, hasTranscriptText: Bool, imageCount: Int) -> EntryOrigin {
        if hasAudio { return .spoken }
        if hasTranscriptText { return .typed }
        if imageCount > 0 { return .photo }
        return .empty
    }

    /// `nil` for spoken: that row shows its duration.
    var label: String? {
        switch self {
        case .spoken: nil
        case .typed: "Typed"
        case .photo: "Photo"
        case .empty: "Empty"
        }
    }
}
