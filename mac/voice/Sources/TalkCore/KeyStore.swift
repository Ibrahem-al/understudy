import Foundation
import Security

/// The Anthropic API key, kept in the Mac's login keychain and nowhere else.
public enum KeyStore {
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Ids.key, kSecAttrAccount: "anthropic-api-key"]

    public static func load() -> String? {
        var q = item, out: CFTypeRef?
        q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Whether the key can be read without macOS asking the user. For the check of a new place; the key itself goes nowhere.
    public static var isReadable: String {
        SecKeychainSetUserInteractionAllowed(false); defer { SecKeychainSetUserInteractionAllowed(true) }
        var q = item, out: CFTypeRef?
        q[kSecReturnData] = true; q[kSecUseAuthenticationUI] = kSecUseAuthenticationUIFail
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        return s == errSecSuccess ? "readable" : s == errSecItemNotFound ? "there is none" : "not without a question (\(s))"
    }

    /// An empty key removes it.
    @discardableResult public static func save(_ key: String) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // Changed in place where there is one: an app of another build may do that, but not delete it.
        if !key.isEmpty, SecItemUpdate(item as CFDictionary, [kSecValueData: Data(key.utf8)] as CFDictionary) == errSecSuccess { return true }
        SecItemDelete(item as CFDictionary)
        if key.isEmpty { return true }
        var q = item
        q[kSecValueData] = Data(key.utf8); q[kSecAttrLabel] = "Talk Back: Anthropic API key"
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
