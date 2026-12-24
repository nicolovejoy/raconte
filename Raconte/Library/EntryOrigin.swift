import Foundation

/// What kind of entry a row is (typed entries, ruling R3). Derived, never stored: a
/// stored origin is only needed once a typed entry can gain audio.
///
/// Lists print `label` where a spoken entry prints its duration, so an entry with no
/// audio no longer reads `0:00`.
enum EntryOrigin: Equatable, Sendable {
    case spoken, typed, photo, empty
    /// No audio, no text read, and the transcript log could not be read: it may still hold
    /// words, so the entry is not called photo or empty. No label, like spoken.
    case unknown

    /// Audio means spoken; else text means typed; else an unreadable transcript means
    /// unknown; else any image means photo; else empty.
    static func derive(hasAudio: Bool, hasTranscriptText: Bool, transcriptUnreadable: Bool,
                       imageCount: Int) -> EntryOrigin {
        if hasAudio { return .spoken }
        if hasTranscriptText { return .typed }
        if transcriptUnreadable { return .unknown }
        if imageCount > 0 { return .photo }
        return .empty
    }

    /// `nil` for spoken and unknown: that row shows its duration.
    var label: String? {
        switch self {
        case .spoken: nil
        case .typed: "Typed"
        case .photo: "Photo"
        case .empty: "Empty"
        case .unknown: nil
        }
    }
}
