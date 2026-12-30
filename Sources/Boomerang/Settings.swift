import Foundation
import Security

/// A few of OpenAI's prebuilt voices, under the names ChromePilot uses for them.
enum Voice: String, CaseIterable {
    case charon = "marin", orus = "cedar", puck = "coral", kore = "ash", aoede = "sage", zephyr = "shimmer"
    var title: String { rawValue.capitalized }
    var character: String { "OpenAI voice" }
}

/// User preferences. The API key lives in the Keychain, everything else in UserDefaults.
enum Settings {
    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: ["voiceOutput": true])
    }

    /// On: Boomerang speaks. Off: it stays silent and its words appear under the cursor.
    static var voiceOutput: Bool {
        get { defaults.bool(forKey: "voiceOutput") }
        set { defaults.set(newValue, forKey: "voiceOutput") }
    }

    static var voice: Voice {
        get { defaults.string(forKey: "voice").flatMap(Voice.init) ?? .charon }
        set { defaults.set(newValue.rawValue, forKey: "voice") }
    }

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

    /// Cached so a rebuilt (re-signed) app asks for Keychain access at most once per launch.
    private static var cachedKey: String?

    static var apiKey: String? {
        if let cachedKey { return cachedKey }
        var query = keyQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        cachedKey = key
        return key
    }

    static func saveAPIKey(_ key: String) -> Bool {
        SecItemDelete(keyQuery as CFDictionary)
        var item = keyQuery
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return false }
        cachedKey = key
        return true
    }
}
