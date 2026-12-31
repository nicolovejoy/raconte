import Foundation
import os

/// #249: the library folder a build opens, by the CloudKit environment it talks to.
///
/// One folder for every build let a locally signed build's test entries reach the
/// Production database (and so the phone) the next time a TestFlight build ran on the
/// same Mac: the environment gate wipes the sync bookkeeping on a switch, never the
/// entries, and the resync that follows pushes them.
///
///     <Application Support>/Raconte/               Production (TestFlight, App Store)
///     <Application Support>/Raconte-development/   Development (locally signed)
///     <Application Support>/Raconte-local/         builds that cannot sync (nocloud, the test host)
///
/// Production keeps the name the folder always had, so a phone needs no migration.
enum LibraryFolder: String, CaseIterable, Sendable {
    case production = "Raconte"
    case development = "Raconte-development"
    case local = "Raconte-local"

    /// A build that cannot sync gets a folder of its own whatever it detects: it launches
    /// the same scans and sweeps as a real build, and a test host must not run them over
    /// either synced library. iOS cannot read its own signature, so `canSync` is always
    /// true there and a simulator build opens `Raconte` in the simulator's own container.
    static func kind(environment: CloudKitEnvironment, canSync: Bool) -> LibraryFolder {
        guard canSync else { return .local }
        switch environment {
        case .production: return .production
        case .development: return .development
        }
    }

    /// What a build that is not Production shows so it cannot be mistaken for the
    /// owner's journal: a strip across the window, and on the Mac a stamp on the Dock icon.
    struct Marker: Equatable, Sendable {
        let banner: String
        let dock: String
    }

    /// Nil for Production: the real journal shows nothing extra.
    var marker: Marker? {
        switch self {
        case .production: nil
        case .development: Marker(banner: "DEVELOPMENT · test library", dock: "DEV")
        case .local: Marker(banner: "LOCAL · test library, no sync", dock: "LOCAL")
        }
    }

    enum Plan: Equatable, Sendable {
        /// Open this build's folder as it is.
        case open
        /// Rename the folder under the production name to `to` first, then open this
        /// build's folder.
        case moveProductionFolder(to: String)
    }

    /// Pure: what to do before opening, from what is on disk.
    ///
    /// Only a `Raconte` folder tagged Development ever moves. That tag is written by a
    /// build that detected Development, and detection has been right since 2026-12-27,
    /// so the tag is proof the folder holds a Development library. A Production tag
    /// proves nothing on a Mac (every build wrote it before that date), so a folder
    /// carrying one, or none, is left where it is.
    static func plan(kind: LibraryFolder, productionFolderTag: CloudKitEnvironment?,
                     developmentFolderExists: Bool, setAsideName: String) -> Plan {
        guard kind != .local, productionFolderTag == .development else { return .open }
        if !developmentFolderExists { return .moveProductionFolder(to: LibraryFolder.development.rawValue) }
        // Two Development libraries. A Development build already has its own and leaves
        // the other alone; a Production build must not open it, and nothing is deleted.
        return kind == .production ? .moveProductionFolder(to: setAsideName) : .open
    }

    struct Resolution: Equatable, Sendable {
        let folderName: String
        /// False only when a Production build could not move a Development library out
        /// of `Raconte`: the launch then opens it without sync, so nothing in it is pushed.
        let syncAllowed: Bool
    }

    /// Reads the folders under `base`, carries out the plan and names the folder to open.
    /// Creates nothing and deletes nothing; its one write is a rename within `base`.
    static func resolve(base: URL, kind: LibraryFolder, setAsideName: String,
                        fileManager: FileManager = .default) -> Resolution {
        let productionRoot = base.appendingPathComponent(LibraryFolder.production.rawValue, isDirectory: true)
        let developmentRoot = base.appendingPathComponent(LibraryFolder.development.rawValue, isDirectory: true)
        var isDirectory: ObjCBool = false
        let developmentExists = fileManager.fileExists(atPath: developmentRoot.path, isDirectory: &isDirectory)
            && isDirectory.boolValue

        switch plan(kind: kind, productionFolderTag: environmentTag(libraryRoot: productionRoot),
                    developmentFolderExists: developmentExists, setAsideName: setAsideName) {
        case .open:
            return Resolution(folderName: kind.rawValue, syncAllowed: true)
        case .moveProductionFolder(let name):
            do {
                try fileManager.moveItem(at: productionRoot,
                                         to: base.appendingPathComponent(name, isDirectory: true))
                log.notice("library: moved the Development library from Raconte to \(name, privacy: .public)")
                return Resolution(folderName: kind.rawValue, syncAllowed: true)
            } catch {
                log.error("""
                    library: could not move the Development library out of Raconte, opening it in place: \
                    \(String(describing: error), privacy: .public)
                    """)
                return Resolution(folderName: LibraryFolder.production.rawValue,
                                  syncAllowed: kind == .development)
            }
        }
    }

    /// The environment tag in a library folder's sync bookkeeping, read without the
    /// store: this runs before anything has opened the folder.
    static func environmentTag(libraryRoot: URL) -> CloudKitEnvironment? {
        let url = SyncBookkeepingStore.environmentTagURL(root: AppContainer.syncRoot(containerRoot: libraryRoot))
        guard let data = try? Data(contentsOf: url),
              let raw = String(data: data, encoding: .utf8) else { return nil }
        return CloudKitEnvironment(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func setAsideName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return "\(LibraryFolder.development.rawValue)-set-aside-\(formatter.string(from: now))"
    }

    private static let log = Logger(subsystem: "org.pianohouseproject.raconte", category: "library")
}
