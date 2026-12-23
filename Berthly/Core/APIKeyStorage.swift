// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import Foundation
import Security

// MARK: - Storage

nonisolated protocol APIKeyStorage: Sendable {
    func containsKey() -> Bool
    func read() throws -> String?
    func write(_ key: String) throws
    func delete() throws
}

/// The user's own Anthropic key, as a generic password in their login Keychain.
nonisolated struct KeychainAPIKeyStorage: APIKeyStorage {
    nonisolated struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)."
        }
    }

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "app.berthly.Berthly.anthropic-api-key",
            kSecAttrAccount: "anthropic"
        ]
    }

    /// Doesn't ask for the data, so macOS never shows its access prompt just to draw a button.
    func containsKey() -> Bool {
        SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func read() throws -> String? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    func write(_ key: String) throws {
        let value = [kSecValueData: Data(key.utf8)] as [CFString: Any]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            let label = [kSecAttrLabel: "Berthly: Anthropic API key"] as [CFString: Any]
            status = SecItemAdd(query.merging(value) { $1 }.merging(label) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
