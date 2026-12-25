import Foundation
import Security

/// The user's own Anthropic API key, in the login Keychain and nowhere else. macOS gives it to this app without a question and asks the user before any other
/// program gets it. On a Mac without an Apple certificate it asks once more after each update, because it knows such an app only by its exact build.
package enum ApiKey {
    /// What was pasted has the app's own name, so that `/usr/bin/security`, which looks for `Ids.key`, never comes upon it: macOS would ask the user about that.
    static let service = Ids.app
    private static let item = item(service)
    /// Where a pasted key was kept before that.
    private static let older = item(Ids.key)
    private static func item(_ service: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "anthropic-api-key"] }
    /// The Keychain. A test has one of its own.
    struct Chain { var find = SecItemCopyMatching, add = SecItemAdd, change = SecItemUpdate, remove = SecItemDelete }
    /// Only the installed app reads and writes the Keychain directly here. `Claude` still falls back to `/usr/bin/security` for a key put there by hand.
    private static var isApp: Bool { Home.test == nil && Bundle.main.bundleIdentifier == Home.bundleID }

    /// Nil when there is none.
    static func load() throws -> String? { isApp ? try load(Chain()) : nil }
    static func load(_ c: Chain) throws -> String? {
        for i in [item, older] {
            var out: CFTypeRef?
            let s = c.find(i.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
            if s == errSecItemNotFound { continue }
            guard s == errSecSuccess, let d = out as? Data else { throw Failure("macOS didn't give out the Anthropic API key (\(s)). Press Always Allow when it asks, or paste the key again in \(Home.name)'s Settings") }
            if !d.isEmpty { return String(decoding: d, as: UTF8.self) }
        }
        return nil
    }
    /// Without reading it, so macOS has nothing to ask. Also one that was put there by hand.
    package static var isThere: Bool { isApp && isThere(Chain()) }
    static func isThere(_ c: Chain) -> Bool {
        [item, [kSecClass: kSecClassGenericPassword, kSecAttrService: Ids.key]].contains { i in
            var out: CFTypeRef?
            return c.find(i.merging([kSecReturnAttributes: true]) { $1 } as CFDictionary, &out) == errSecSuccess
        }
    }
    /// Changed in place where there is one: an app of another build may do that, but not delete it.
    package static func save(_ key: String) throws {
        guard isApp else { throw Failure("only the installed app keeps the key") }
        try save(key, Chain())
    }
    static func save(_ key: String, _ c: Chain) throws {
        let value: [CFString: Any] = [kSecValueData: Data(key.utf8)]
        var s = c.change(item as CFDictionary, value as CFDictionary)
        if s == errSecItemNotFound { s = c.add(item.merging(value) { $1 }.merging([kSecAttrLabel: "\(Home.name): Anthropic API key"]) { $1 } as CFDictionary, nil) }
        guard s == errSecSuccess else { throw Failure("the key could not be saved in the Keychain (\(s))") }
        // The one from before is no longer read. Where macOS keeps it for another build, it stays.
        _ = c.remove(older as CFDictionary)
    }
    /// What was pasted, if it can be a key. It is never shown or written anywhere, also not when it is wrong.
    package static func cleaned(_ pasted: String) -> String? {
        let k = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.range(of: #"^sk-ant-[A-Za-z0-9_-]{20,300}$"#, options: .regularExpression) == nil ? nil : k
    }
}
