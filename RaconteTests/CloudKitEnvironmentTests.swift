import XCTest
@testable import Raconte

/// #90: the pure parser over embedded-provisioning-profile bytes. The profile is a
/// CMS blob wrapping a plaintext XML plist; fixtures reproduce that shape as
/// junk + plist + junk, because the parser must find the plist range itself.
final class CloudKitEnvironmentTests: XCTestCase {

    private func profileFixture(entitlements: String) -> Data {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0">
        <dict>
            <key>Name</key><string>raconte appstore</string>
            <key>Entitlements</key>
            <dict>
        \(entitlements)
                <key>com.apple.developer.icloud-container-identifiers</key>
                <array><string>iCloud.org.pianohouseproject.raconte</string></array>
            </dict>
        </dict>
        </plist>
        """
        var data = Data([0x30, 0x82, 0x1a, 0x2b, 0x06, 0x09])  // CMS-ish leading junk
        data.append(Data(plist.utf8))
        data.append(Data([0x00, 0xff, 0x30, 0x82]))            // trailing signature junk
        return data
    }

    func testParsesDevelopmentTag() {
        let data = profileFixture(entitlements: """
                <key>com.apple.developer.icloud-container-environment</key>
                <string>Development</string>
        """)
        XCTAssertEqual(CloudKitEnvironment.parse(profileData: data), .development)
    }

    func testParsesProductionTag() {
        let data = profileFixture(entitlements: """
                <key>com.apple.developer.icloud-container-environment</key>
                <string>Production</string>
        """)
        XCTAssertEqual(CloudKitEnvironment.parse(profileData: data), .production)
    }

    // MARK: The real shape: an array naming both environments

    /// Every profile Apple issues for this app, development and App Store alike,
    /// carries the key as an ARRAY of both environments (read off the on-disk
    /// profiles, 2026-12-27). The array says what the profile ALLOWS, so the
    /// answer comes from the profile's debug flag instead.
    private static let bothEnvironments = """
                <key>com.apple.developer.icloud-container-environment</key>
                <array><string>Production</string><string>Development</string></array>
        """

    func testArrayOfBothWithGetTaskAllowTrueIsDevelopment() {
        let data = profileFixture(entitlements: Self.bothEnvironments + """

                <key>get-task-allow</key><true/>
        """)
        XCTAssertEqual(CloudKitEnvironment.parse(profileData: data), .development)
    }

    func testArrayOfBothWithGetTaskAllowFalseIsProduction() {
        let data = profileFixture(entitlements: Self.bothEnvironments + """

                <key>get-task-allow</key><false/>
        """)
        XCTAssertEqual(CloudKitEnvironment.parse(profileData: data), .production)
    }

    /// The Mac profiles carry no debug flag at all: the profile cannot answer.
    func testArrayOfBothWithoutGetTaskAllowParsesNil() {
        XCTAssertNil(CloudKitEnvironment.parse(profileData: profileFixture(entitlements: Self.bothEnvironments)))
    }

    func testArrayOfOneIsThatEnvironment() {
        let data = profileFixture(entitlements: """
                <key>com.apple.developer.icloud-container-environment</key>
                <array><string>Development</string></array>
        """)
        XCTAssertEqual(CloudKitEnvironment.parse(profileData: data), .development)
    }

    // MARK: The signature (macOS)

    private static let containers = ["iCloud.org.pianohouseproject.raconte"]

    func testSignedEnvironmentStringWins() {
        XCTAssertEqual(CloudKitEnvironment.resolve(signedEnvironment: "Production",
                                                   signedContainers: Self.containers), .production)
        XCTAssertEqual(CloudKitEnvironment.resolve(signedEnvironment: "Development",
                                                   signedContainers: Self.containers), .development)
    }

    /// A locally signed Mac build: the signature claims the container and names no
    /// environment (read off build 49's signature, 2026-12-27). CloudKit then
    /// talks to Development.
    func testSignedContainerWithoutEnvironmentIsDevelopment() {
        XCTAssertEqual(CloudKitEnvironment.resolve(signedEnvironment: nil,
                                                   signedContainers: Self.containers), .development)
    }

    /// The nocloud test host: no container claimed, so the signature has no answer.
    func testNoSignedContainerResolvesNil() {
        XCTAssertNil(CloudKitEnvironment.resolve(signedEnvironment: nil, signedContainers: nil))
        XCTAssertNil(CloudKitEnvironment.resolve(signedEnvironment: nil, signedContainers: []))
    }

    func testUnknownSignedEnvironmentResolvesNil() {
        XCTAssertNil(CloudKitEnvironment.resolve(signedEnvironment: "Staging",
                                                 signedContainers: Self.containers))
    }

    func testMissingKeyParsesNil() {
        XCTAssertNil(CloudKitEnvironment.parse(profileData: profileFixture(entitlements: "")))
    }

    func testGarbageParsesNil() {
        XCTAssertNil(CloudKitEnvironment.parse(profileData: Data([0x00, 0x01, 0x02])))
        XCTAssertNil(CloudKitEnvironment.parse(profileData: Data("<plist".utf8)))  // start, no end
    }

    /// The App Store case: no embedded profile in the bundle at all ⇒ production.
    /// The unit-test bundle has no embedded.provisionprofile, so it IS that case.
    func testDetectWithoutProfileDefaultsToProduction() {
        XCTAssertEqual(CloudKitEnvironment.detectFromBundle(Bundle(for: Self.self)), .production)
    }
}
