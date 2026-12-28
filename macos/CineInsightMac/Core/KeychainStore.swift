import Foundation
import Security

/// Lightweight macOS Keychain store for remote server pairing tokens, access tokens, and session tokens.
/// Falls back to an in-memory dictionary if Keychain access is unavailable in restricted unsigned runs.
final class KeychainStore: @unchecked Sendable {
    static let shared = KeychainStore()

    private let service = "com.cineinsight.macos.credentials"
    private let lock = NSLock()
    private var memoryFallback: [String: String] = [:]

    private init() {}

    func save(secret: String, account: String) {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        memoryFallback[account] = trimmed
        lock.unlock()

        guard let data = trimmed.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess,
           let data = item as? Data,
           let value = String(data: data, encoding: .utf8),
           !value.isEmpty {
            return value
        }
        lock.lock()
        let fallback = memoryFallback[account]
        lock.unlock()
        return fallback
    }

    func delete(account: String) {
        lock.lock()
        memoryFallback.removeValue(forKey: account)
        lock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    func tokenAccount(profileID: String) -> String { "token.\(profileID)" }
    func sessionAccount(profileID: String) -> String { "session.\(profileID)" }
}
