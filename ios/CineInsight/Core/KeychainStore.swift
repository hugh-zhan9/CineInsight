import Foundation
import Security

public enum KeychainError: LocalizedError, Sendable {
    case encodingFailed
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "无法编码钥匙串数据"
        case .osStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "钥匙串操作失败（\(status)）：\(message)"
            }
            return "钥匙串操作失败（\(status)）"
        }
    }
}

/// Single-app Keychain wrapper compatible with Free Apple ID sideloading (no App Group entitlement).
public final class KeychainStore: Sendable {
    public static let shared = KeychainStore()

    private let service: String
    private static let pairingAccount = "pairing_config"
    private static let sessionTokenAccount = "session_token"

    public init(service: String = "com.cineinsight.ios.keychain") {
        self.service = service
    }

    // MARK: - PairingConfig

    public func savePairing(_ config: PairingConfig) throws {
        guard let data = try? JSONEncoder().encode(config) else {
            throw KeychainError.encodingFailed
        }
        try saveData(data, account: Self.pairingAccount)
    }

    public func loadPairing() -> PairingConfig? {
        guard let data = loadData(account: Self.pairingAccount) else { return nil }
        return try? JSONDecoder().decode(PairingConfig.self, from: data)
    }

    public func clearPairing() {
        deleteItem(account: Self.pairingAccount)
    }

    // MARK: - Session Token

    public func saveSessionToken(_ token: String) throws {
        guard let data = token.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }
        try saveData(data, account: Self.sessionTokenAccount)
    }

    public func loadSessionToken() -> String? {
        guard let data = loadData(account: Self.sessionTokenAccount),
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty
        else {
            return nil
        }
        return token
    }

    public func clearSessionToken() {
        deleteItem(account: Self.sessionTokenAccount)
    }

    // MARK: - Low-level Security.framework Helpers

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func saveData(_ data: Data, account: String) throws {
        let query = baseQuery(account: account)
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus != errSecSuccess {
                throw KeychainError.osStatus(addStatus)
            }
            return
        }

        // Fallback: delete stale entry and re-add.
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let retryStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if retryStatus != errSecSuccess {
            throw KeychainError.osStatus(retryStatus)
        }
    }

    private func loadData(account: String) -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return data
    }

    private func deleteItem(account: String) {
        let query = baseQuery(account: account)
        SecItemDelete(query as CFDictionary)
    }
}
