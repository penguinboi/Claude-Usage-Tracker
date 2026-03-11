//
//  ProfileStore.swift
//  Claude Usage
//
//  Created by Claude Code on 2026-01-07.
//

import Foundation

/// Manages storage and retrieval of profiles and profile-related data
class ProfileStore {
    static let shared = ProfileStore()

    private let defaults: UserDefaults
    private let keychainService = KeychainService.shared

    private enum Keys {
        static let profiles = "profiles_v3"
        static let activeProfileId = "activeProfileId"
        static let displayMode = "profileDisplayMode"
        static let multiProfileConfig = "multiProfileDisplayConfig"
    }

    init() {
        // Use standard UserDefaults (app container)
        self.defaults = UserDefaults.standard
        LoggingService.shared.log("ProfileStore: Using standard app container storage")
    }

    // MARK: - Profile Management

    func saveProfiles(_ profiles: [Profile]) {
        // Save credentials to Keychain per-profile (before encoding strips them)
        for profile in profiles {
            saveCredentialsToKeychain(profile)
        }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(profiles)
            defaults.set(data, forKey: Keys.profiles)

            // Verify save
            if let savedData = defaults.data(forKey: Keys.profiles) {
                LoggingService.shared.log("ProfileStore: Saved \(profiles.count) profiles (\(savedData.count) bytes)")
            } else {
                LoggingService.shared.logError("ProfileStore: Failed to verify save!")
            }
        } catch {
            LoggingService.shared.logStorageError("saveProfiles", error: error)
        }
    }

    func loadProfiles() -> [Profile] {
        guard let data = defaults.data(forKey: Keys.profiles) else {
            LoggingService.shared.log("ProfileStore: No profiles found in storage")
            return []
        }

        do {
            var profiles = try JSONDecoder().decode([Profile].self, from: data)
            LoggingService.shared.log("ProfileStore: Loaded \(profiles.count) profiles from storage")

            // Check if any profiles have credentials in JSON (old format — needs migration)
            var needsMigration = false
            for profile in profiles {
                if profile.claudeSessionKey != nil || profile.apiSessionKey != nil || profile.cliCredentialsJSON != nil {
                    saveCredentialsToKeychain(profile)
                    needsMigration = true
                }
            }

            if needsMigration {
                // Re-save to strip credentials from UserDefaults plist
                let encoder = JSONEncoder()
                encoder.outputFormatting = .prettyPrinted
                let cleanData = try encoder.encode(profiles)
                defaults.set(cleanData, forKey: Keys.profiles)
                LoggingService.shared.log("ProfileStore: Migrated credentials from UserDefaults to Keychain")
            }

            // Load credentials from Keychain into each profile
            for i in profiles.indices {
                loadCredentialsFromKeychain(&profiles[i])
            }

            return profiles
        } catch {
            LoggingService.shared.logStorageError("loadProfiles", error: error)
            LoggingService.shared.logError("ProfileStore: Failed to decode profiles, returning empty array")
            return []
        }
    }

    func saveActiveProfileId(_ id: UUID) {
        defaults.set(id.uuidString, forKey: Keys.activeProfileId)
    }

    func loadActiveProfileId() -> UUID? {
        guard let uuidString = defaults.string(forKey: Keys.activeProfileId) else {
            return nil
        }
        return UUID(uuidString: uuidString)
    }

    func saveDisplayMode(_ mode: ProfileDisplayMode) {
        defaults.set(mode.rawValue, forKey: Keys.displayMode)
    }

    func loadDisplayMode() -> ProfileDisplayMode {
        guard let rawValue = defaults.string(forKey: Keys.displayMode),
              let mode = ProfileDisplayMode(rawValue: rawValue) else {
            return .single
        }
        return mode
    }

    // MARK: - Multi-Profile Display Config

    func saveMultiProfileConfig(_ config: MultiProfileDisplayConfig) {
        do {
            let data = try JSONEncoder().encode(config)
            defaults.set(data, forKey: Keys.multiProfileConfig)
        } catch {
            LoggingService.shared.logStorageError("saveMultiProfileConfig", error: error)
        }
    }

    func loadMultiProfileConfig() -> MultiProfileDisplayConfig {
        guard let data = defaults.data(forKey: Keys.multiProfileConfig) else {
            return .default
        }
        do {
            return try JSONDecoder().decode(MultiProfileDisplayConfig.self, from: data)
        } catch {
            LoggingService.shared.logStorageError("loadMultiProfileConfig", error: error)
            return .default
        }
    }

    // MARK: - Credential Helpers

    func saveProfileCredentials(_ profileId: UUID, credentials: ProfileCredentials) throws {
        var profiles = loadProfiles()
        guard let index = profiles.firstIndex(where: { $0.id == profileId }) else {
            throw NSError(domain: "ProfileStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Profile not found"])
        }

        // Update credentials directly in profile
        profiles[index].claudeSessionKey = credentials.claudeSessionKey
        profiles[index].organizationId = credentials.organizationId
        profiles[index].apiSessionKey = credentials.apiSessionKey
        profiles[index].apiOrganizationId = credentials.apiOrganizationId
        profiles[index].cliCredentialsJSON = credentials.cliCredentialsJSON

        saveProfiles(profiles)
    }

    func loadProfileCredentials(_ profileId: UUID) throws -> ProfileCredentials {
        let profiles = loadProfiles()
        guard let profile = profiles.first(where: { $0.id == profileId }) else {
            throw NSError(domain: "ProfileStore", code: 404, userInfo: [NSLocalizedDescriptionKey: "Profile not found"])
        }

        return ProfileCredentials(
            claudeSessionKey: profile.claudeSessionKey,
            organizationId: profile.organizationId,
            apiSessionKey: profile.apiSessionKey,
            apiOrganizationId: profile.apiOrganizationId,
            cliCredentialsJSON: profile.cliCredentialsJSON
        )
    }

    // MARK: - Keychain Helpers

    private func saveCredentialsToKeychain(_ profile: Profile) {
        do {
            // Save or delete each credential type based on whether it's nil
            let sessionKey = ProfileCredentialKey(profileId: profile.id, credentialType: .claudeSessionKey)
            if let value = profile.claudeSessionKey {
                try keychainService.save(value, for: sessionKey)
            } else {
                try keychainService.delete(for: sessionKey)
            }

            let apiKey = ProfileCredentialKey(profileId: profile.id, credentialType: .apiSessionKey)
            if let value = profile.apiSessionKey {
                try keychainService.save(value, for: apiKey)
            } else {
                try keychainService.delete(for: apiKey)
            }

            let cliKey = ProfileCredentialKey(profileId: profile.id, credentialType: .cliCredentials)
            if let value = profile.cliCredentialsJSON {
                try keychainService.save(value, for: cliKey)
            } else {
                try keychainService.delete(for: cliKey)
            }
        } catch {
            LoggingService.shared.logError("ProfileStore: Failed to save credentials to Keychain", error: error)
        }
    }

    private func loadCredentialsFromKeychain(_ profile: inout Profile) {
        do {
            profile.claudeSessionKey = try keychainService.load(
                for: ProfileCredentialKey(profileId: profile.id, credentialType: .claudeSessionKey))
            profile.apiSessionKey = try keychainService.load(
                for: ProfileCredentialKey(profileId: profile.id, credentialType: .apiSessionKey))
            profile.cliCredentialsJSON = try keychainService.load(
                for: ProfileCredentialKey(profileId: profile.id, credentialType: .cliCredentials))
        } catch {
            LoggingService.shared.logError("ProfileStore: Failed to load credentials from Keychain", error: error)
        }
    }

    func deleteProfileCredentials(_ profileId: UUID) {
        do {
            try keychainService.deleteAllCredentials(for: profileId)
            LoggingService.shared.log("ProfileStore: Deleted Keychain credentials for profile \(profileId)")
        } catch {
            LoggingService.shared.logError("ProfileStore: Failed to delete Keychain credentials", error: error)
        }
    }
}
