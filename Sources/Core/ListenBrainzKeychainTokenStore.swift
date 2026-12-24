import Foundation

/// One secret in the Keychain. Kept this small so that the migration rules in
/// `ListenBrainzKeychainTokenStore` can be tested without a real Keychain.
protocol SecretItemStoring {
    func read() throws -> Data?
    func write(_ data: Data) throws
    func delete() throws
}

/// Keeps the ListenBrainz token in the Keychain and moves over the token that
/// earlier versions left in a file. Only used on iOS: the macOS app is ad-hoc
/// signed, so it stays with `ListenBrainzTokenStore`.
///
/// A token file always wins over the Keychain. It exists only while the
/// Keychain has not been confirmed to hold the same token, and it is deleted
/// after reading the Keychain copy back, so no failure can lose the token.
final class ListenBrainzKeychainTokenStore: ListenBrainzTokenStoring {
    // Shared by all instances: a shortcut creates its own store in the app's
    // process, and a migration must not overwrite a token saved meanwhile.
    private static let lock = NSLock()

    private let keychain: SecretItemStoring
    private let file: ListenBrainzTokenStore

    init(keychain: SecretItemStoring, file: ListenBrainzTokenStore = ListenBrainzTokenStore()) {
        self.keychain = keychain
        self.file = file
    }

    func readToken() throws -> String? {
        try Self.lock.withLock {
            if let token = try file.readToken() {
                if storeInKeychain(token) {
                    try? file.deleteToken()
                }
                return token
            }
            return try keychain.read()
                .flatMap { String(data: $0, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfBlank
        }
    }

    func saveToken(_ token: String) throws {
        try Self.lock.withLock {
            if storeInKeychain(token), (try? file.deleteToken()) != nil {
                return
            }
            // Without a usable Keychain, or with an old file that cannot be
            // removed, the file has to carry the new token.
            try file.saveToken(token)
        }
    }

    func deleteToken() throws {
        try Self.lock.withLock {
            let fileResult = Result { try file.deleteToken() }
            try keychain.delete()
            try fileResult.get()
        }
    }

    private func storeInKeychain(_ token: String) -> Bool {
        let data = Data(token.utf8)
        do {
            try keychain.write(data)
            return try keychain.read() == data
        } catch {
            return false
        }
    }
}

#if os(iOS)
import Security

struct KeychainError: Error {
    let status: OSStatus
}

/// Readable after the first unlock, because shortcuts can submit a listen while
/// the device is locked, and never copied to another device or a backup.
struct KeychainSecretItem: SecretItemStoring {
    let service: String
    let account: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func read() throws -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }

    func write(_ data: Data) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}
#endif
