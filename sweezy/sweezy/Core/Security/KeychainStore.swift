import Foundation
import Security
import os

enum KeychainStore {
    private static let service = "sweezy.auth"
    private static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    /// Who is signed in, asked for while screens are drawn. Every Keychain read is a call to another process, so these
    /// are kept in memory until the next save or delete. Tokens are always read from the Keychain itself.
    private static let remembered: Set<String> = ["user_id", "user_email", "user_name"]
    private static let memory = OSAllocatedUnfairLock(initialState: (revision: 0, values: [String: String?]()))

    /// Changes with every save and delete.
    static var revision: Int { memory.withLock { $0.revision } }

    private static func forget() {
        memory.withLock {
            $0.revision += 1
            $0.values = [:]
        }
    }

    static func save(_ value: String, for key: String) throws {
        defer { forget() }
        let data = Data(value.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
        }
        var addQuery = query
        addQuery.merge(update) { _, new in new }
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func get(_ key: String) -> String? {
        lookup(key).value
    }

    /// `isFinal` is false when the Keychain could not answer yet, for example before the first unlock after a restart.
    static func lookup(_ key: String) -> (value: String?, isFinal: Bool) {
        guard remembered.contains(key) else { return read(key) }
        let (revision, known) = memory.withLock { ($0.revision, $0.values[key]) }
        if let known { return (known, true) }
        let answer = read(key)
        if answer.isFinal {
            memory.withLock {
                // A save may have come in between.
                if $0.revision == revision { $0.values[key] = .some(answer.value) }
            }
        }
        return answer
    }

    private static func read(_ key: String) -> (value: String?, isFinal: Bool) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let result = item as? [String: Any],
              let data = result[kSecValueData as String] as? Data else {
            return (nil, status == errSecItemNotFound || status == errSecMissingEntitlement)
        }

        // Upgrade legacy items once. Previously every read performed a Keychain
        // write, multiplying launch latency across session and account lookups.
        let currentAccessibility = result[kSecAttrAccessible as String] as CFTypeRef?
        if currentAccessibility == nil || !CFEqual(currentAccessibility, accessibility) {
            let updateQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: key
            ]
            let attributes: [String: Any] = [
                kSecAttrAccessible as String: accessibility
            ]
            SecItemUpdate(updateQuery as CFDictionary, attributes as CFDictionary)
        }
        return (String(data: data, encoding: .utf8), true)
    }

    static func delete(_ key: String) {
        defer { forget() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}


 
