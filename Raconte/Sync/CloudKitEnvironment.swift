import Foundation
#if os(macOS)
import Security
#endif

/// #90: which CloudKit environment this binary talks to, and where that answer
/// comes from. Design: docs/plans/2026-08-24-90-environment-tag-design.md.
///
/// The `com.apple.developer.icloud-container-environment` entitlement is injected
/// at signing/export time (it is absent from the source entitlements). Two sources,
/// in this order:
///
/// 1. **The running signature, on macOS only** (`SecTaskCopyValueForEntitlement` is
///    SPI on iOS; see `SyncCoordinator.hasCloudKitEntitlement`). An exported Mac build
///    names its environment. A locally signed one claims the container and names no
///    environment, and CloudKit then talks to Development.
/// 2. **The embedded provisioning profile.** Every profile issued for this app,
///    development and App Store alike, carries the key as an ARRAY of both
///    environments: it says what the profile allows, never what the build uses. So
///    an array is settled by the profile's `get-task-allow`, which is true only in a
///    development profile. The Mac profiles carry no such flag, which is why the
///    signature is read first there.
///
/// Neither source answering means production: App Store installs strip the embedded
/// profile, and App Store is production.
///
/// Before 2026-12-27 the parser read the key as a String only, so every real profile
/// parsed nil and every build detected `.production`, a locally signed Mac build
/// included.
///
/// Known imprecision, accepted: a manually-run simulator build has no embedded
/// profile and detects `.production` while actually talking to Development. Sync
/// in a simulator is already gated to rare manual runs (`shouldSync` excludes the
/// test/preview runners), and a wrong tag costs one bookkeeping wipe — a resync,
/// never data.
enum CloudKitEnvironment: String, Sendable, Equatable {
    case development
    case production

    /// Pure core: extract the environment from raw provisioning-profile bytes.
    /// The profile is a CMS blob wrapping a plaintext XML plist; the plist range
    /// is found by byte scan, then decoded. Any structural surprise is nil —
    /// callers decide the default.
    static func parse(profileData: Data) -> CloudKitEnvironment? {
        guard let start = profileData.range(of: Data("<plist".utf8)),
              let end = profileData.range(of: Data("</plist>".utf8),
                                          in: start.upperBound..<profileData.endIndex)
        else { return nil }
        let plistData = profileData.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData,
                                                                      format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let value = entitlements[environmentKey]
        else { return nil }
        if let raw = value as? String { return CloudKitEnvironment(rawValue: raw.lowercased()) }
        guard let allowed = value as? [String] else { return nil }
        let environments = Set(allowed.compactMap { CloudKitEnvironment(rawValue: $0.lowercased()) })
        if environments.count == 1 { return environments.first }
        // Both allowed: only a development profile lets a debugger attach.
        guard let debuggable = entitlements["get-task-allow"] as? Bool else { return nil }
        return debuggable ? .development : .production
    }

    static let environmentKey = "com.apple.developer.icloud-container-environment"

    /// Pure core: the environment a code signature implies, from the two entitlement
    /// values the macOS shell reads. A named environment wins. A signature that claims
    /// a container and names none is a locally signed build, which CloudKit serves from
    /// Development. No container claimed (the nocloud test host) is nil.
    static func resolve(signedEnvironment: String?, signedContainers: [String]?) -> CloudKitEnvironment? {
        if let signedEnvironment { return CloudKitEnvironment(rawValue: signedEnvironment.lowercased()) }
        guard let signedContainers, !signedContainers.isEmpty else { return nil }
        return .development
    }

    #if os(macOS)
    /// Thin shell: the running process's own signature. Nil when it has no answer.
    static func detectFromSignature() -> CloudKitEnvironment? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        let environment = SecTaskCopyValueForEntitlement(task, environmentKey as CFString, nil)
        let containers = SecTaskCopyValueForEntitlement(
            task, "com.apple.developer.icloud-container-identifiers" as CFString, nil)
        return resolve(signedEnvironment: environment as? String,
                       signedContainers: containers as? [String])
    }
    #endif

    /// Thin shell: on macOS ask the signature first (it is the process's, so only
    /// when `bundle` is the running app), then find the embedded profile in `bundle`
    /// and parse it. iOS: `embedded.mobileprovision` at the bundle root. macOS:
    /// `Contents/embedded.provisionprofile`. No answer from either ⇒ `.production`.
    static func detectFromBundle(_ bundle: Bundle = .main) -> CloudKitEnvironment {
        #if os(macOS)
        if bundle == .main, let signed = detectFromSignature() { return signed }
        let url = bundle.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        #else
        let url = bundle.bundleURL.appendingPathComponent("embedded.mobileprovision")
        #endif
        guard let data = try? Data(contentsOf: url),
              let parsed = parse(profileData: data) else { return .production }
        return parsed
    }
}
