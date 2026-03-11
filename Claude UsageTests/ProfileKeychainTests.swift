// ABOUTME: Tests for Profile credential serialization security.
// ABOUTME: Verifies credentials are excluded from JSON encoding and legacy format is decoded for migration.

import XCTest
@testable import Claude_Usage

final class ProfileCredentialSerializationTests: XCTestCase {

    // MARK: - Profile Encoding Tests

    func testProfileEncodeExcludesCredentials() throws {
        let profile = Profile(
            name: "Test",
            claudeSessionKey: "secret-session-key",
            organizationId: "org-123",
            apiSessionKey: "secret-api-key",
            apiOrganizationId: "api-org-456",
            cliCredentialsJSON: "{\"accessToken\":\"secret-token\"}",
            hasCliAccount: true
        )

        let data = try JSONEncoder().encode(profile)
        let json = String(data: data, encoding: .utf8)!

        // Credentials MUST NOT appear in encoded JSON
        XCTAssertFalse(json.contains("secret-session-key"), "claudeSessionKey leaked into JSON")
        XCTAssertFalse(json.contains("secret-api-key"), "apiSessionKey leaked into JSON")
        XCTAssertFalse(json.contains("secret-token"), "cliCredentialsJSON leaked into JSON")

        // Non-secret fields MUST still be present
        XCTAssertTrue(json.contains("org-123"), "organizationId missing from JSON")
        XCTAssertTrue(json.contains("api-org-456"), "apiOrganizationId missing from JSON")
        XCTAssertTrue(json.contains("Test"), "name missing from JSON")
    }

    func testProfileEncodePreservesAllNonSecretFields() throws {
        let profile = Profile(
            name: "Full Profile",
            organizationId: "org-abc",
            apiOrganizationId: "api-org-xyz",
            hasCliAccount: true,
            iconConfig: .default,
            refreshInterval: 60.0,
            autoStartSessionEnabled: true,
            checkOverageLimitEnabled: false,
            isSelectedForDisplay: false
        )

        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(Profile.self, from: data)

        XCTAssertEqual(decoded.id, profile.id)
        XCTAssertEqual(decoded.name, "Full Profile")
        XCTAssertEqual(decoded.organizationId, "org-abc")
        XCTAssertEqual(decoded.apiOrganizationId, "api-org-xyz")
        XCTAssertEqual(decoded.hasCliAccount, true)
        XCTAssertEqual(decoded.refreshInterval, 60.0)
        XCTAssertEqual(decoded.autoStartSessionEnabled, true)
        XCTAssertEqual(decoded.checkOverageLimitEnabled, false)
        XCTAssertEqual(decoded.isSelectedForDisplay, false)

        // Credentials should be nil after round-trip (excluded from encoding)
        XCTAssertNil(decoded.claudeSessionKey)
        XCTAssertNil(decoded.apiSessionKey)
        XCTAssertNil(decoded.cliCredentialsJSON)
    }

    func testProfileArrayRoundTripExcludesCredentials() throws {
        let profiles = [
            Profile(name: "Profile A", claudeSessionKey: "key-a", hasCliAccount: false),
            Profile(name: "Profile B", apiSessionKey: "key-b", hasCliAccount: false),
        ]

        let data = try JSONEncoder().encode(profiles)
        let json = String(data: data, encoding: .utf8)!

        XCTAssertFalse(json.contains("key-a"))
        XCTAssertFalse(json.contains("key-b"))

        let decoded = try JSONDecoder().decode([Profile].self, from: data)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertNil(decoded[0].claudeSessionKey)
        XCTAssertNil(decoded[1].apiSessionKey)
    }

    // MARK: - Legacy Format Migration Tests

    func testDecodeReadsLegacyCredentials() throws {
        let profileId = UUID()
        let json = """
        {
            "id": "\(profileId.uuidString)",
            "name": "Legacy",
            "claudeSessionKey": "old-session-key",
            "apiSessionKey": "old-api-key",
            "cliCredentialsJSON": "{\\"token\\":\\"old-token\\"}",
            "organizationId": "org-legacy",
            "hasCliAccount": true,
            "refreshInterval": 30,
            "autoStartSessionEnabled": false,
            "checkOverageLimitEnabled": true,
            "isSelectedForDisplay": true,
            "createdAt": 0,
            "lastUsedAt": 0
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(Profile.self, from: json)

        // Legacy credentials should be readable for migration
        XCTAssertEqual(decoded.claudeSessionKey, "old-session-key")
        XCTAssertEqual(decoded.apiSessionKey, "old-api-key")
        XCTAssertEqual(decoded.cliCredentialsJSON, "{\"token\":\"old-token\"}")
        XCTAssertEqual(decoded.organizationId, "org-legacy")
        XCTAssertEqual(decoded.name, "Legacy")
        XCTAssertEqual(decoded.hasCliAccount, true)
    }

    func testDecodeHandlesMissingOptionalFields() throws {
        // Minimal JSON — only required fields, simulating older profile versions
        let profileId = UUID()
        let json = """
        {
            "id": "\(profileId.uuidString)",
            "name": "Minimal",
            "createdAt": 0,
            "lastUsedAt": 0
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(Profile.self, from: json)

        XCTAssertEqual(decoded.name, "Minimal")
        // Optional fields should have safe defaults
        XCTAssertNil(decoded.claudeSessionKey)
        XCTAssertNil(decoded.apiSessionKey)
        XCTAssertNil(decoded.cliCredentialsJSON)
        XCTAssertNil(decoded.organizationId)
        XCTAssertEqual(decoded.hasCliAccount, false)
        XCTAssertEqual(decoded.refreshInterval, 30.0)
        XCTAssertEqual(decoded.autoStartSessionEnabled, false)
        XCTAssertEqual(decoded.checkOverageLimitEnabled, true)
        XCTAssertEqual(decoded.isSelectedForDisplay, true)
    }

    // MARK: - ProfileCredentialKey Tests

    func testProfileCredentialKeyServiceNameIsolation() {
        let profileA = UUID()
        let profileB = UUID()

        let keyA = ProfileCredentialKey(profileId: profileA, credentialType: .claudeSessionKey)
        let keyB = ProfileCredentialKey(profileId: profileB, credentialType: .claudeSessionKey)

        XCTAssertNotEqual(keyA.service, keyB.service, "Different profiles must have different service names")
        XCTAssertTrue(keyA.service.contains(profileA.uuidString))
        XCTAssertTrue(keyB.service.contains(profileB.uuidString))
    }

    func testProfileCredentialKeyDifferentTypes() {
        let profileId = UUID()

        let sessionKey = ProfileCredentialKey(profileId: profileId, credentialType: .claudeSessionKey)
        let apiKey = ProfileCredentialKey(profileId: profileId, credentialType: .apiSessionKey)
        let cliKey = ProfileCredentialKey(profileId: profileId, credentialType: .cliCredentials)

        XCTAssertNotEqual(sessionKey.service, apiKey.service)
        XCTAssertNotEqual(apiKey.service, cliKey.service)
        XCTAssertNotEqual(sessionKey.service, cliKey.service)
    }
}
