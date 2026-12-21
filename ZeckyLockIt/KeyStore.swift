import Foundation
import LocalAuthentication
import Security

/// Secrets in the Mac Keychain, this device only.
///
/// Same promise as the iPhone app: items live in the data protection
/// Keychain with `WhenUnlockedThisDeviceOnly`, so they are never synced to
/// iCloud Keychain, never restored to another Mac, and unreadable while the
/// Mac is locked. Nothing here is ever logged.
enum KeyStore {
    /// The recovery phrase. Kept apart from every other item.
    static let phraseService = "app.zecky.lockit.mac.phrase"

    enum Failure: Error, CustomStringConvertible {
        case keychain(OSStatus)
        case unexpectedData

        var description: String {
            switch self {
            case .keychain(let status):
                let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
                return "Keychain error \(status): \(text)"
            case .unexpectedData:
                return "Keychain returned unexpected data"
            }
        }
    }

    private static func query(_ service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "zecky",
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
        ]
    }

    /// Stores `data`, replacing anything already stored for `service`.
    /// With `access`, reading it later needs what that access asks for
    /// (for example Touch ID or the Mac password).
    static func save(_ data: Data, service: String, access: SecAccessControl? = nil) throws {
        // An unguarded item is changed in place: a failed write never leaves
        // nothing behind (iPhone audit C-03, C-06). A guarded item cannot
        // change its access in place, so it is replaced.
        if access == nil {
            let update: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            let status = SecItemUpdate(query(service) as CFDictionary, update as CFDictionary)
            if status == errSecSuccess { return }
            guard status == errSecItemNotFound else { throw Failure.keychain(status) }
        }
        try delete(service: service)
        var item = query(service)
        if let access {
            item[kSecAttrAccessControl as String] = access
        } else {
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        }
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    /// Returns the stored data, or nil when nothing is stored. A `context`
    /// that already confirmed the owner opens a guarded item without asking
    /// again; without one, a guarded item is never shown a prompt.
    static func read(service: String, context: LAContext? = nil) throws -> Data? {
        var q = query(service)
        if let context {
            q[kSecUseAuthenticationContext as String] = context
        } else {
            let silent = LAContext()
            silent.interactionNotAllowed = true
            q[kSecUseAuthenticationContext as String] = silent
        }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let data = result as? Data else { throw Failure.unexpectedData }
        return data
    }

    /// A lock setting as read from the Keychain (audit WP2-05).
    enum Setting<T> {
        case unset, value(T), unreadable
        var isUnreadable: Bool { if case .unreadable = self { return true }; return false }
    }

    /// Reads and decodes a lock setting. Nothing saved is `.unset`; a
    /// Keychain error or data that does not decode is `.unreadable`, never
    /// "unset", so a damaged item cannot switch a setting back to a weaker
    /// default (audit WP2-05, as `SecurityKeys.load` already does).
    static func setting<T: Decodable>(_ type: T.Type, service: String) -> Setting<T> {
        let data: Data?
        do { data = try read(service: service) } catch { return .unreadable }
        return decode(type, from: data)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> Setting<T> {
        guard let data else { return .unset }
        guard let value = try? JSONDecoder().decode(type, from: data) else { return .unreadable }
        return .value(value)
    }

    /// Keeps an unreadable item's bytes under "<service>.unreadable" before
    /// it is started over, so nothing is lost. False when the bytes cannot
    /// be read either: then the item is left as it is.
    static func setAside(service: String) -> Bool {
        guard let data = (try? read(service: service)) ?? nil else { return false }
        return (try? save(data, service: "\(service).unreadable")) != nil
    }

    /// Removes the item. Nothing stored is not an error.
    static func delete(service: String) throws {
        let status = SecItemDelete(query(service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.keychain(status)
        }
    }

    /// The protection the Keychain actually recorded for an item, so a
    /// test can prove it is "this device only" and not synced.
    static func protection(service: String) throws -> (accessible: String, synced: Bool)? {
        var q = query(service)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let attributes = result as? [String: Any] else { throw Failure.unexpectedData }
        let accessible = attributes[kSecAttrAccessible as String] as? String ?? "?"
        let synced = (attributes[kSecAttrSynchronizable as String] as? Bool) ?? false
        return (accessible, synced)
    }
}

/// "Confirm it's you": Touch ID, or the Mac login password when there is
/// no Touch ID. Guards showing the recovery phrase, like Face ID on iPhone.
enum OwnerCheck {
    /// False on a Mac without a login password (and so without Touch ID).
    static var available: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    static func confirm(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Self-test with a random dummy value. Never touches the recovery phrase.
/// Switches that change what Lock it sends or whom it trusts, kept in the
/// Keychain (this device only) instead of the settings file, which another
/// program of this user could write (audit WP5-01). A value found in the
/// settings file is moved over once and removed there. Kept as text:
/// "1"/"0" for a switch.
enum SecureSetting {
    private static let lock = NSLock()
    private static var cache: [String: Data?] = [:]

    static func service(_ key: String) -> String { "app.zecky.lockit.mac.setting.\(key)" }

    private static func raw(_ key: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[key] { return hit }
        let stored: Data?
        do { stored = try KeyStore.read(service: service(key)) } catch { return nil }   // not cached: read again later
        var value = stored
        // Once: moved over from the settings file. Only when the Keychain
        // answered "nothing saved", never after a read error.
        if value == nil, let old = UserDefaults.standard.object(forKey: key) {
            let text: String? = (old as? String) ?? (old as? Bool).map { $0 ? "1" : "0" }
            if let text, (try? KeyStore.save(Data(text.utf8), service: service(key))) != nil {
                value = Data(text.utf8)
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        cache.updateValue(value, forKey: key)
        return value
    }

    static func bool(_ key: String, default value: Bool) -> Bool {
        guard let data = raw(key) else { return value }
        return String(decoding: data, as: UTF8.self) == "1"
    }

    static func setBool(_ key: String, _ value: Bool) { setString(key, value ? "1" : "0") }

    static func string(_ key: String) -> String? { raw(key).map { String(decoding: $0, as: UTF8.self) } }

    static func setString(_ key: String, _ value: String?) {
        lock.lock(); defer { lock.unlock() }
        if let value {
            try? KeyStore.save(Data(value.utf8), service: service(key))
            cache.updateValue(Data(value.utf8), forKey: key)
        } else {
            try? KeyStore.delete(service: service(key))
            cache.updateValue(nil, forKey: key)
        }
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func remove(_ key: String) { setString(key, nil) }

    /// For the tests: forget what was read, so the Keychain is read again.
    static func forgetCache() { lock.lock(); cache = [:]; lock.unlock() }
}

enum KeyStoreSelfTest {
    static func run() -> String {
        let service = "app.zecky.lockit.mac.selftest"
        var dummy = Data(count: 32)
        let random = dummy.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard random == errSecSuccess else { return "Keychain: random source failed" }
        do {
            try KeyStore.save(dummy, service: service)
            guard try KeyStore.read(service: service) == dummy else { return "Keychain: read back a different value" }
            guard let p = try KeyStore.protection(service: service) else { return "Keychain: item missing after save" }
            let deviceOnly = p.accessible == (kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
            guard deviceOnly, !p.synced else { return "Keychain: wrong protection (\(p.accessible), synced \(p.synced))" }
            try KeyStore.delete(service: service)
            guard try KeyStore.read(service: service) == nil else { return "Keychain: delete did not remove the item" }
            return "Keychain: OK (this device only, not synced)"
        } catch {
            try? KeyStore.delete(service: service)
            return "Keychain: \(error)"
        }
    }
}
