import Foundation

/// A named collection of entries ("1987 Journal", "Trip to France"). M3 plan: every
/// entry belongs to a journal, and capture happens in the context of the current one.
///
/// Journals live in one registry file rather than one directory each: they are a handful
/// of tiny records, they have no per-journal artifacts (entries are keyed by ULID and
/// filed by reference, not by location), and a directory-per-journal would tempt someone
/// into moving capture directories when a journal is renamed.
struct Journal: Codable, Sendable, Equatable, Identifiable, Hashable {
    /// ULID. Immutable — renaming a journal keeps its id, so entries stay filed.
    var id: String
    var name: String
    var createdAt: Date
    /// Voice id -> display label ("bn" -> "Grandpa"). Additive (T7 Mark Voices, issue
    /// #56, owner ruling): the default render has NO label at all — voices are told
    /// apart by `VoiceDisplay.isItalic` (main voice) vs regular. A label is opt-in per
    /// journal, empty by default. See the house decoder rule below: this field decodes
    /// leniently, unlike `id`/`name`/`createdAt`.
    var voiceLabels: [String: String]
    /// The span the PAPER journal covers (spec ruling 2). Additive and lenient, exactly
    /// like `voiceLabels` above: every registry on disk predates this field, and a
    /// damaged value must cost only the span, never the journal's id/name/createdAt.
    var span: JournalSpan?

    /// M4 T1: per-field last-writer-wins substrate for CloudKit sync, the same
    /// convention as `EntryMetadata.modified`. Keys are `"name"`, `"voiceLabels"`,
    /// `"cover"`, `"span"` — the four journal attributes an owner can actually edit after
    /// creation (`id`/`createdAt` are immutable, so they need no stamp). `"cover"` is
    /// declared here ahead of any writer stamping it (the cover image itself lives
    /// outside this registry, at `journals/<id>/cover.jpg` via `JournalCoverStore`) —
    /// same "the field lands now so the format doesn't churn later" precedent as
    /// `EntryMetadata.trashedAt` before M3 T5 shipped trash. `"span"` is stamped by
    /// `JournalRegistry.setSpan` (#70).
    var modified: [String: Date]?

    /// #84: true only for an auto-minted default journal that has never been pushed
    /// (design point 1 — "mint locally silent"). Set once, at mint, and cleared the
    /// moment the journal is actually used — renamed, given a cover/span, or an entry
    /// saved into it (design point 2) — every one of which already fires the ordinary
    /// sync push hook, so clearing this flag there is exactly "loses provisional status
    /// and pushes". Never set true anywhere else: a journal ingested or merged from
    /// CloudKit is, by construction, not this device's local mint. Additive and lenient,
    /// same reasoning as `voiceLabels`/`span`/`modified` above — every registry on disk
    /// predates this field, and a damaged value must cost only the flag (defaulting to
    /// "not provisional", the overwhelmingly common case), never the journal's identity.
    /// Deliberately NOT synced (no CloudKit field, no `SyncJournalField` case) — it
    /// describes only this device's local push state, and a provisional default is by
    /// definition never pushed for a remote peer to ever see.
    var provisionalDefault: Bool

    /// #70: keys this build's `CodingKeys` does not name — from a newer build's registry,
    /// or a future field. Decoded once at read time and re-emitted with its value
    /// preserved (numbers are re-serialized in canonical form, e.g. `1e3` becomes `1000`)
    /// on every encode, so an older build re-saving the registry for an unrelated reason (a
    /// rename, a sync merge) does not silently drop a field it cannot understand. Not
    /// synced as its own `SyncJournalField` — it travels as part of whichever write
    /// carries the journal, same as every other field on this type.
    var unknownFields: [String: JSONValue]

    init(id: String, name: String, createdAt: Date, voiceLabels: [String: String] = [:],
         span: JournalSpan? = nil, modified: [String: Date]? = nil,
         provisionalDefault: Bool = false, unknownFields: [String: JSONValue] = [:]) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.voiceLabels = voiceLabels
        self.span = span
        self.modified = modified
        self.provisionalDefault = provisionalDefault
        self.unknownFields = unknownFields
    }

    /// Hand-written per the house decoder rule (§11 of the M2 design): Swift's
    /// synthesized decoder **ignores property defaults**, so a defaulted property still
    /// throws `keyNotFound`. All three fields here are identity fields written at
    /// creation and never absent, so all three stay strict — a record missing one is not
    /// an older journal, it is a damaged registry, and silently substituting a default
    /// would file entries under a journal that isn't the one the user named. Fields
    /// *added later* decode with `decodeIfPresent`. Unknown keys are preserved in
    /// `unknownFields` and written back (#70), so a newer build's registry still opens
    /// here and round-trips without losing the fields this build cannot read.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        // Additive and lenient, unlike the three identity fields above: every registry
        // on disk predates this field, and a damaged/garbage voiceLabels value must not
        // take the journal's id/name/createdAt down with it. Absent or garbage -> no
        // labels, which is also what every pre-feature journal actually has.
        voiceLabels = ((try? container.decodeIfPresent([String: String].self, forKey: .voiceLabels)) ?? nil) ?? [:]
        // Additive and lenient, same reasoning as voiceLabels above. `JournalSpan.init(
        // from:)` also re-validates its inverted-bounds invariant on every decode (Task
        // 2) — a structurally valid span whose end < start throws from inside this same
        // `decodeIfPresent`, and `try?` treats that identically to malformed JSON: both
        // are "a damaged span", and a damaged span must cost only the span, never the
        // journal's identity.
        span = (try? container.decodeIfPresent(JournalSpan.self, forKey: .span)) ?? nil
        // Additive and lenient, same reasoning as `voiceLabels` immediately above: a
        // damaged sync-stamp map must cost only the stamps, never the journal's identity.
        modified = (try? container.decodeIfPresent([String: Date].self, forKey: .modified)) ?? nil
        // Additive and lenient, same reasoning: absent (every pre-#84 registry) or
        // garbage decodes to `false`, which is also what every journal that was never a
        // provisional default actually is.
        provisionalDefault = ((try? container.decodeIfPresent(Bool.self, forKey: .provisionalDefault)) ?? nil) ?? false
        // #70: everything not named by `CodingKeys`, kept so `encode(to:)` can re-emit it
        // with its value preserved (numbers are re-serialized in canonical form, e.g.
        // `1e3` becomes `1000`).
        unknownFields = try decoder.container(keyedBy: AnyCodingKey.self)
            .unknownFields(except: CodingKeys.self)
    }

    /// Hand-written per the same rule: the synthesized encoder does not know
    /// `voiceLabels`'s default is `[:]`, and would write `"voiceLabels":{}` into every
    /// journal — a byte-shape change for the common case that has no labels at all.
    /// `id`/`name`/`createdAt` are always written (identity fields, never optional
    /// omission); `voiceLabels` only when non-empty, so a journal nobody has labelled
    /// yet keeps producing exactly today's bytes.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(createdAt, forKey: .createdAt)
        if !voiceLabels.isEmpty {
            try container.encode(voiceLabels, forKey: .voiceLabels)
        }
        // Only when set, same "an untouched record's bytes don't change" rule the field
        // above follows.
        if let span {
            try container.encode(span, forKey: .span)
        }
        // Only when non-nil AND non-empty, same "an untouched record's bytes don't
        // change" rule `voiceLabels` follows above.
        if let modified, !modified.isEmpty {
            try container.encode(modified, forKey: .modified)
        }
        // Only when true, same "an untouched record's bytes don't change" rule the
        // fields above follow — every real journal keeps producing exactly today's bytes.
        if provisionalDefault {
            try container.encode(provisionalDefault, forKey: .provisionalDefault)
        }
        // #70: write back whatever this build could not read, with its value preserved
        // (numbers are re-serialized in canonical form, e.g. `1e3` becomes `1000`).
        var extra = encoder.container(keyedBy: AnyCodingKey.self)
        try extra.encodeUnknownFields(unknownFields, except: CodingKeys.self)
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, createdAt, voiceLabels, span, modified, provisionalDefault
    }
}

/// The ONE place journal display order is decided (issue #79: no surface ever sorted,
/// so the list read a different order on every device — local creates append locally,
/// CloudKit-adopted journals append in arrival order, and those two histories diverge
/// per device). `JournalRegistry.journals` itself stays insertion-ordered on purpose
/// (see its own doc comment) — this is presentation-only, applied by every surface that
/// lists journals: `SidebarModel.rows`, `CaptureScreenModel.journals`,
/// `LibraryScreenModel.journals`.
///
/// Sorted by `createdAt` ascending, ties broken by `id` ascending. `createdAt` alone
/// converges two devices with interleaved local-create/sync-adopt histories onto the
/// same order (the underlying record — id and createdAt — is the same regardless of
/// which device minted it locally and which received it over sync); the id tie-break
/// exists for the case two journals share a `createdAt` exactly (e.g. adopted from the
/// same sync batch) and gives a deterministic order that does not depend on incoming
/// array order. A ULID's own prefix is creation-time-ordered, so tie-breaking by id is
/// consistent with breaking by finer-grained creation time, not an arbitrary fallback.
extension Array where Element == Journal {
    var displayOrdered: [Journal] {
        sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id < rhs.id
        }
    }
}

enum JournalError: Error, Equatable {
    /// A name that is empty or only whitespace. Rejected at the model layer so the
    /// registry can never hold an unnameable journal.
    case emptyName
    case unknownJournal(String)
    case duplicateID(String)
    /// #80: refused because it is the ONLY journal in the registry. Every device always
    /// needs somewhere for capture to point, and "zero journals" has no UI story
    /// anywhere in the app — so unlike every other guard in this file, this one is not
    /// about the argument being malformed, it is about what would be left afterward.
    case lastRemainingJournal(String)
    // No `invalidSpan` case: `JournalRegistry.setSpan`/`JournalStore.setSpan` both take
    // an ALREADY-CONSTRUCTED `JournalSpan?`, so an inverted pair is refused earlier, by
    // `JournalSpan.init` throwing `JournalSpanError.inverted` — a different type, thrown
    // before a `JournalError` could ever apply. Task 3 added a case here to satisfy the
    // plan's interface list; Task 7 (the only plausible caller) traced it and found no
    // path that could ever throw it, so it was deleted rather than left unreachable and
    // untested.
}

/// The registry file's body, and the pure operations over it. Every rule about journals
/// lives here, in a value type, so the store is nothing but load/encode/replace.
struct JournalRegistry: Codable, Sendable, Equatable {
    /// Insertion order. Sorting is a presentation decision and is made in the UI.
    var journals: [Journal] = []

    init(journals: [Journal] = []) {
        self.journals = journals
    }

    /// `journals` is strict, deliberately.
    ///
    /// The tempting lenient reading — missing key ⇒ `[]` — is exactly issue #11's
    /// mistake in a new place: it turns "this file is not a registry" into "you have no
    /// journals", and the next `create` writes that emptiness back over the real one. An
    /// *absent* file is the only thing that legitimately means "no journals yet", and
    /// that is decided by the store, before any decoding happens.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        journals = try container.decode([Journal].self, forKey: .journals)
    }

    func journal(id: String) -> Journal? {
        journals.first { $0.id == id }
    }

    func contains(id: String) -> Bool { journal(id: id) != nil }

    /// Appends a journal and returns what was actually stored — the name is normalized,
    /// so the argument is not it. Returning it saves the caller reaching back into
    /// `journals[count - 1]`, which is only correct while insert appends.
    ///
    /// Names are *not* required to be unique — two "1987 Journal"s are the user's
    /// business, and an id collision is the only thing that would corrupt filing.
    ///
    /// M4 T1: stamps `modified["name"]` — creation is the name's first write, same as
    /// every later `rename`. `now` defaults to `Date()` (the pure-function convention
    /// this file's other mutators don't currently need a clock for) so existing callers
    /// that construct a `Journal` directly and insert it — this type's own tests —
    /// keep compiling unchanged; `JournalStore.create` passes its injected clock.
    @discardableResult
    mutating func insert(_ journal: Journal, now: Date = Date()) throws -> Journal {
        guard !Self.normalized(journal.name).isEmpty else { throw JournalError.emptyName }
        guard !contains(id: journal.id) else { throw JournalError.duplicateID(journal.id) }
        var stored = journal
        stored.name = Self.normalized(journal.name)
        var modified = stored.modified ?? [:]
        modified["name"] = now
        stored.modified = modified
        journals.append(stored)
        return stored
    }

    /// M4 T1: stamps `modified["name"]` only — `voiceLabels`' own stamp (`setVoiceLabels`
    /// below) is untouched, the same per-field cardinality `EntryMetadataStore.update`
    /// pins for the sidecar.
    @discardableResult
    mutating func rename(id: String, to name: String, now: Date = Date()) throws -> Journal {
        let trimmed = Self.normalized(name)
        guard !trimmed.isEmpty else { throw JournalError.emptyName }
        guard let index = journals.firstIndex(where: { $0.id == id }) else {
            throw JournalError.unknownJournal(id)
        }
        journals[index].name = trimmed
        var modified = journals[index].modified ?? [:]
        modified["name"] = now
        journals[index].modified = modified
        // #84 point 2: renaming is "using" the journal — clears provisional status
        // (a no-op assignment for every journal that was never provisional).
        journals[index].provisionalDefault = false
        return journals[index]
    }

    static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A name `insert` and `rename` refuse with `emptyName`. The New Journal alerts
    /// disable Create on it (#234), so the refusal is never reached by a press.
    static func isBlankName(_ name: String) -> Bool {
        normalized(name).isEmpty
    }

    /// M4 T5: stamps `modified["cover"]` and nothing else.
    ///
    /// The cover image itself lives outside this registry (`journals/<id>/cover.jpg`, via
    /// `JournalCoverStore`), but its LWW stamp has to live *in* it — that is the only
    /// place a per-field stamp map exists, and the stamp is what a receiving device reads
    /// to decide whether the fetched cover is newer than its own. Routing the stamp
    /// through this type rather than letting `JournalCoverStore` touch `journals.json`
    /// keeps the registry single-writer.
    ///
    /// Unknown journal throws, like every other mutator here: stamping a cover on a
    /// journal that does not exist would leave a stamp nothing can ever explain.
    @discardableResult
    mutating func stampCover(id: String, now: Date = Date()) throws -> Journal {
        guard let index = journals.firstIndex(where: { $0.id == id }) else {
            throw JournalError.unknownJournal(id)
        }
        var modified = journals[index].modified ?? [:]
        modified["cover"] = now
        journals[index].modified = modified
        // #84 point 2: same "using it clears provisional status" rule as `rename`.
        journals[index].provisionalDefault = false
        return journals[index]
    }

    /// M4 T5: writes a merged journal back **verbatim** — same values, same `modified`
    /// stamps, no clock read anywhere.
    ///
    /// Deliberately not `insert`/`rename`, and that is the whole reason this method
    /// exists: both of those stamp `modified` with the local clock. A journal arriving
    /// from another device already carries the stamps that say who wrote what and when,
    /// and restamping them with "now" would make this device look like the most recent
    /// writer of a name it merely received — after which a genuinely newer edit on a
    /// third device could never win. A sync-caused write is not an edit.
    ///
    /// Replaces by id when the journal is known, appends when it is not (design §6,
    /// "journals merged by id"). Insertion order is presentation-only, so appending an
    /// ingested journal at the end is the same non-decision `insert` already makes.
    mutating func applySyncMerge(_ journal: Journal) {
        if let index = journals.firstIndex(where: { $0.id == journal.id }) {
            journals[index] = journal
        } else {
            journals.append(journal)
        }
    }

    /// Replaces a journal's voice labels wholesale (T7 Mark Voices, issue #56). Mirrors
    /// `rename`'s shape exactly: find-by-id-or-throw, mutate in place, hand back the
    /// stored result. Values are trimmed, and a value that is empty after trimming is
    /// dropped rather than stored as a blank label — the same "no label configured"
    /// state as never having set one.
    /// M4 T1: stamps `modified["voiceLabels"]` only — `name`'s own stamp is untouched.
    @discardableResult
    mutating func setVoiceLabels(id: String, labels: [String: String], now: Date = Date()) throws -> Journal {
        guard let index = journals.firstIndex(where: { $0.id == id }) else {
            throw JournalError.unknownJournal(id)
        }
        var trimmed: [String: String] = [:]
        for (voice, label) in labels {
            let value = Self.normalized(label)
            guard !value.isEmpty else { continue }
            trimmed[voice] = value
        }
        journals[index].voiceLabels = trimmed
        var modified = journals[index].modified ?? [:]
        modified["voiceLabels"] = now
        journals[index].modified = modified
        // #84: labelling voices is also "using" the journal, not merely #84's own listed
        // trio (renamed/cover/span) — every mutator that already fires the local-change
        // sync hook unconditionally MUST also clear this flag, or the invariant this
        // field exists to hold (`provisionalDefault == true` iff never pushed) breaks:
        // a still-flagged-provisional journal that has, in fact, already been pushed by
        // this call would then be wrongly eligible for `pruneUnusedProvisionalDefault`'s
        // silent local removal, orphaning a record CloudKit still has (reported as a
        // brief deviation in the fix-84 report — the brief's list names rename/cover/
        // span/entry-save as examples of "used", not an exhaustive set).
        journals[index].provisionalDefault = false
        return journals[index]
    }

    /// Sets (or clears, via `nil`) a journal's stored span (spec ruling 2). Mirrors
    /// `setVoiceLabels`'s exact shape: find-by-id-or-throw, mutate in place, hand back
    /// the stored result. `JournalSpan`'s own initializer already refuses an inverted
    /// range, so there is nothing further to validate here.
    ///
    /// M4 sync (#70): stamps `modified["span"]` only — `name`'s and `voiceLabels`' own
    /// stamps are untouched, the same per-field cardinality every other mutator here
    /// keeps. Stamped on BOTH a set and a clear: a clear that did not stamp could never
    /// win a later LWW comparison against a peer that has not yet heard the field was
    /// deleted (the same bug class cover deletion hit on this branch).
    @discardableResult
    mutating func setSpan(id: String, span: JournalSpan?, now: Date = Date()) throws -> Journal {
        guard let index = journals.firstIndex(where: { $0.id == id }) else {
            throw JournalError.unknownJournal(id)
        }
        journals[index].span = span
        var modified = journals[index].modified ?? [:]
        modified["span"] = now
        journals[index].modified = modified
        // #84 point 2: same "using it clears provisional status" rule as `rename`.
        journals[index].provisionalDefault = false
        return journals[index]
    }

    /// #84 point 2, the entry-save path: promotes a still-provisional default the moment
    /// an entry is actually filed into it. Unlike `rename`/`setSpan`/`stampCover`, which
    /// already fire the ordinary local-change hook unconditionally and merely need the
    /// flag cleared alongside, entry-save has no reason to route through one of those —
    /// `JournalStore.promoteProvisionalDefault` is the dedicated chokepoint, and this is
    /// its pure half. A no-op (returns `false`) for an unknown id or a journal that is
    /// not (or no longer) provisional — the caller decides, from the return value,
    /// whether the hook needs to fire.
    @discardableResult
    mutating func promoteProvisionalDefault(id: String) -> Bool {
        guard let index = journals.firstIndex(where: { $0.id == id }),
              journals[index].provisionalDefault else { return false }
        journals[index].provisionalDefault = false
        return true
    }

    /// Removes a journal from the registry (#80, v1: caller guarantees it holds no
    /// entries — this type has no way to see one, since entries are filed by reference
    /// against `captures/`, not stored here). Refuses when the id is unknown, or when
    /// removing it would leave the registry with zero journals — see
    /// `JournalError.lastRemainingJournal`'s doc comment for why that case exists at all.
    @discardableResult
    mutating func remove(id: String) throws -> Journal {
        guard let index = journals.firstIndex(where: { $0.id == id }) else {
            throw JournalError.unknownJournal(id)
        }
        guard journals.count > 1 else {
            throw JournalError.lastRemainingJournal(id)
        }
        return journals.remove(at: index)
    }
}
