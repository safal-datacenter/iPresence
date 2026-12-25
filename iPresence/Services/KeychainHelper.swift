import Foundation
import Security

enum KeychainHelper {
    private static let service = "com.ipresence.app.credentials"
    private static let tokenAccount = "discord_token"
    static let lastFMAPIKeyAccount = "lastfm_api_key"
    static let lastFMSecretAccount = "lastfm_shared_secret"
    static let lastFMSessionKeyAccount = "lastfm_session_key"
    static let listenBrainzTokenAccount = "listenbrainz_user_token"

    static func sanitizeToken(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"") && cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        if cleaned.hasPrefix("'") && cleaned.hasSuffix("'") && cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func saveString(_ value: String, account: String) -> Bool {
        saveStringReportingStatus(value, account: account) == errSecSuccess
    }

    /// Saves (or deletes, when empty) a Keychain item and returns the raw OSStatus
    /// so callers can tell the user when the Keychain rejected the write instead of
    /// silently pretending the value was stored.
    @discardableResult
    static func saveStringReportingStatus(_ value: String, account: String) -> OSStatus {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return deleteString(account: account) ? errSecSuccess : errSecIO
        }
        guard let data = trimmed.data(using: .utf8) else { return errSecParam }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        // Update in place when the item already exists so a failed write never
        // destroys a previously saved credential.
        let updateAttributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess { return errSecSuccess }
        if updateStatus != errSecItemNotFound { return updateStatus }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil)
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

    // MARK: - Discord Token

    @discardableResult
    static func saveToken(_ token: String) -> Bool {
        saveTokenReportingStatus(token) == errSecSuccess
    }

    @discardableResult
    static func saveTokenReportingStatus(_ token: String) -> OSStatus {
        saveStringReportingStatus(sanitizeToken(token), account: tokenAccount)
    }

    static func loadToken() -> String? {
        loadString(account: tokenAccount)
    }

    @discardableResult
    static func deleteToken() -> Bool {
        deleteString(account: tokenAccount)
    }
}
