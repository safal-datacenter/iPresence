import Foundation
import Security

enum KeychainHelper {
    private static let service = "com.ipresence.app.credentials"
    static let discordOAuthAccessTokenAccount = "discord_oauth_access_token"
    static let discordOAuthRefreshTokenAccount = "discord_oauth_refresh_token"
    static let lastFMAPIKeyAccount = "lastfm_api_key"
    static let lastFMSecretAccount = "lastfm_shared_secret"
    static let lastFMSessionKeyAccount = "lastfm_session_key"
    static let listenBrainzTokenAccount = "listenbrainz_user_token"

    @discardableResult
    static func saveString(_ value: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return deleteString(account: account)
        }
        guard let data = trimmed.data(using: .utf8) else {
            return false
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    static func loadString(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    @discardableResult
    static func deleteString(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    /// Removes legacy Gateway token & Webhook URL items from older builds.
    static func purgeLegacyDiscordCredentials() {
        deleteString(account: "discord_token")
        deleteString(account: "discord_webhook_url")
    }
}