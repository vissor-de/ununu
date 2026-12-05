// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Security

/// The signing key as a generic password in the login Keychain: service "app.ununu.rules-signing", account "ed25519",
/// the base64 of the raw private key.
enum SigningKeychain {
    static let service = "app.ununu.rules-signing"
    static let account = "ed25519"

    fileprivate enum Failure: Error, CustomStringConvertible {
        case exists
        case notFound
        case status(OSStatus)

        var description: String {
            switch self {
            case .exists: "A Keychain item for \(service) / \(account) already exists. Nothing was written."
            case .notFound: "No Keychain item for \(service) / \(account)."
            case .status(let status): "Keychain error \(status): \(SecCopyErrorMessageString(status, nil) as String? ?? "unknown")"
            }
        }
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// Refuses when an item exists.
    static func store(privateKey: String) throws {
        let existing = SecItemCopyMatching(query as CFDictionary, nil)
        if existing == errSecSuccess { throw Failure.exists }
        guard existing == errSecItemNotFound else { throw Failure.status(existing) }
        var item = query
        item[kSecValueData as String] = Data(privateKey.utf8)
        item[kSecAttrLabel as String] = "Ununu rules signing key"
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { throw Failure.exists }
        guard status == errSecSuccess else { throw Failure.status(status) }
    }

    static func privateKey() throws -> String {
        var item = query
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { throw Failure.notFound }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.status(status) }
        return String(decoding: data, as: UTF8.self)
    }
}
