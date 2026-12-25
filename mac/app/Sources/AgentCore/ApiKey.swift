import Foundation
import Security

/// The user's own Anthropic API key, in the login Keychain and nowhere else. macOS gives it to this app without a question and asks the user before any other
/// program gets it. On a Mac without an Apple certificate it asks once more after each update, because it knows such an app only by its exact build.
package enum ApiKey {
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Ids.key, kSecAttrAccount: "anthropic-api-key"]
    /// Only the installed app reads and writes the Keychain directly here. `Claude` still falls back to `/usr/bin/security` for a key put there by hand.
    private static var isApp: Bool { Home.test == nil && Bundle.main.bundleIdentifier == Home.bundleID }

    /// Nil when there is none.
    static func load() throws -> String? {
        guard isApp else { return nil }
        var out: CFTypeRef?
        let s = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess, let d = out as? Data else { throw Failure("macOS didn't give out the Anthropic API key (\(s)). Press Always Allow when it asks, or paste the key again in \(Home.name)'s Settings") }
        return d.isEmpty ? nil : String(decoding: d, as: UTF8.self)
    }
    /// Without reading it, so macOS has nothing to ask. Also one that was put there by hand.
    package static var isThere: Bool {
        var out: CFTypeRef?
        return isApp && SecItemCopyMatching([kSecClass: kSecClassGenericPassword, kSecAttrService: Ids.key, kSecReturnAttributes: true] as CFDictionary, &out) == errSecSuccess
    }
    /// Changed in place where there is one: an app of another build may do that, but not delete it.
    package static func save(_ key: String) throws {
        guard isApp else { throw Failure("only the installed app keeps the key") }
        let value: [CFString: Any] = [kSecValueData: Data(key.utf8)]
        var s = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if s == errSecItemNotFound { s = SecItemAdd(item.merging(value) { $1 }.merging([kSecAttrLabel: "\(Home.name): Anthropic API key"]) { $1 } as CFDictionary, nil) }
        guard s == errSecSuccess else { throw Failure("the key could not be saved in the Keychain (\(s))") }
    }
    /// What was pasted, if it can be a key. It is never shown or written anywhere, also not when it is wrong.
    package static func cleaned(_ pasted: String) -> String? {
        let k = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.range(of: #"^sk-ant-[A-Za-z0-9_-]{20,300}$"#, options: .regularExpression) == nil ? nil : k
    }
}
