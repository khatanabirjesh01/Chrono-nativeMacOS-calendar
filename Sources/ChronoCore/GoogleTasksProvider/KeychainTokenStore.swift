import Foundation
import Security

public struct GoogleOAuthToken: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date
    public let scope: String
    public let tokenType: String

    public init(
        accessToken: String,
        refreshToken: String?,
        expiresAt: Date,
        scope: String,
        tokenType: String = "Bearer"
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scope = scope
        self.tokenType = tokenType
    }

    public var isExpired: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

public protocol TokenStoring: Sendable {
    func saveToken(_ token: GoogleOAuthToken, forAccount accountId: String) throws
    func loadToken(forAccount accountId: String) throws -> GoogleOAuthToken?
    func deleteToken(forAccount accountId: String) throws
}

/// Stores OAuth 2.0 tokens in macOS Keychain (`kSecClassGenericPassword`). Never stores passwords or plaintext tokens on disk.
public final class KeychainTokenStore: TokenStoring, Sendable {
    private let service: String

    public init(service: String = "com.chrono.macos.google-tasks-oauth") {
        self.service = service
    }

    public func saveToken(_ token: GoogleOAuthToken, forAccount accountId: String) throws {
        let data = try JSONEncoder().encode(token)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountId
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw ChronoError.saveFailed(reason: "Keychain add failed (OSStatus \(addStatus)).")
            }
        } else if status != errSecSuccess {
            throw ChronoError.saveFailed(reason: "Keychain update failed (OSStatus \(status)).")
        }
    }

    public func loadToken(forAccount accountId: String) throws -> GoogleOAuthToken? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw ChronoError.authenticationFailed(reason: "Keychain read failed (OSStatus \(status)).")
        }
        return try JSONDecoder().decode(GoogleOAuthToken.self, from: data)
    }

    public func deleteToken(forAccount accountId: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountId
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw ChronoError.saveFailed(reason: "Keychain delete failed (OSStatus \(status)).")
        }
    }
}
