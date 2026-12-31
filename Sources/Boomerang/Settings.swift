import Foundation
import Security
import LocalAuthentication

/// User preferences. The API key lives in the Keychain, everything else in UserDefaults.
enum Settings {
    private static let defaults = UserDefaults.standard

    /// Whether saying the name connects a disconnected call. Off unless asked for, because
    /// it keeps the mic, and macOS's mic indicator, on after hanging up.
    static var wakeWord: Bool {
        get { defaults.bool(forKey: "wakeWhileDisconnected") }
        set { defaults.set(newValue, forKey: "wakeWhileDisconnected") }
    }

    // MARK: API key

    private static let keyQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.boomerang.app",
        kSecAttrAccount as String: "openai-api-key",
    ]

    // UI checks only consult memory. Keychain prompts can wait indefinitely.
    @MainActor private(set) static var apiKey: String?
    @MainActor private(set) static var keyLocked = false
    private static let keyQueue = DispatchQueue(label: "com.boomerang.keychain", qos: .userInitiated)

    @MainActor
    static func restoreKey(interactive: Bool) async {
        guard apiKey == nil else { return }
        let (key, status): (String?, OSStatus) = await withCheckedContinuation { continuation in
            keyQueue.async { continuation.resume(returning: readKey(interactive: interactive)) }
        }
        if apiKey == nil {
            apiKey = key
            keyLocked = key == nil && status != errSecItemNotFound
        }
    }

    /// Existing installations use the login Keychain, which can ignore LAContext.
    /// Suppress optional prompts only during the startup lookup, restoring the previous
    /// setting before any explicit user request on the same serial queue.
    private static func readKey(interactive: Bool) -> (String?, OSStatus) {
        var query = keyQuery
        query[kSecReturnData as String] = true
        var wasAllowed = DarwinBoolean(false)
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
            guard SecKeychainGetUserInteractionAllowed(&wasAllowed) == errSecSuccess,
                  SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else {
                return (nil, errSecInteractionNotAllowed)
            }
        }
        defer { if !interactive { SecKeychainSetUserInteractionAllowed(wasAllowed.boolValue) } }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return (nil, status) }
        return (key, status)
    }

    @MainActor
    static func saveAPIKey(_ key: String) async -> Bool {
        let saved = await withCheckedContinuation { continuation in
            keyQueue.async { continuation.resume(returning: storeKey(key)) }
        }
        if saved {
            apiKey = key
            keyLocked = false
        }
        return saved
    }

    private static func storeKey(_ key: String) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(keyQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = keyQuery
            item.merge(attributes) { _, new in new }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return false }
        } else if status != errSecSuccess {
            return false
        }
        return true
    }
}
