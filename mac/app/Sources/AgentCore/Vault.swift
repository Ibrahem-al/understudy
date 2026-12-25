import CryptoKit
import Foundation
import Security

/// The saved logins, one encrypted file per site. Its name is sealed in with it, so a file can't be passed off as another site's.
package struct Vault: Sendable {
    /// What is kept of a site: its cookies, what its pages stored (as WebKit packs it), and the host the user signed in at.
    package struct Saved: Codable, Equatable, Sendable { package var host: String, cookies: Data, storage: Data? }

    let folder: URL, key: @Sendable () throws -> SymmetricKey
    package init(folder: URL, key: @escaping @Sendable () throws -> SymmetricKey) { (self.folder, self.key) = (folder, key) }

    /// The user's own. A test copy has another folder, and a key that is gone when it ends.
    package static let own = Vault(folder: Home.file("Logins"), key: Home.test == nil ? Key.own : { [k = SymmetricKey(size: .bits256)] in k })

    private func file(_ site: String) throws -> URL {
        guard site.range(of: #"^[a-z0-9]([a-z0-9._-]*[a-z0-9])?$"#, options: .regularExpression) != nil, !site.contains("..") else { throw Failure("\(site) can't have a saved login") }
        return folder.appendingPathComponent(site + ".login")
    }
    /// Whether this can be the name of a site at all.
    func canKeep(_ site: String) -> Bool { (try? file(site)) != nil }
    private func label(_ site: String) -> Data { Data("understudy login 1 \(site)".utf8) }

    package func has(_ site: String) -> Bool { (try? file(site)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    package var sites: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".login") && !$0.hasPrefix(".") }.map { String($0.dropLast(6)) }.sorted() }

    package func save(_ s: Saved, for site: String) throws { try write(s, to: file(site), label(site)) }
    private func write(_ s: some Encodable, to: URL, _ label: Data) throws {
        let new = folder.appendingPathComponent(".\(UUID().uuidString)"), f = FileManager.default, e = PropertyListEncoder()
        e.outputFormat = .binary
        guard let d = try AES.GCM.seal(e.encode(s), using: key(), authenticating: label).combined else { throw Failure("the login could not be encrypted") }
        try f.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try f.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) // it may have been there already
        guard f.createFile(atPath: new.path, contents: d, attributes: [.posixPermissions: 0o600]), rename(new.path, to.path) == 0 else { try? f.removeItem(at: new); throw Failure("the login could not be saved") }
    }

    /// nil when there is none, or when it is damaged or was sealed with another key. Then the user has to sign in anew.
    package func load(_ site: String) throws -> Saved? { try read(Saved.self, file(site), label(site)) }
    private func read<T: Decodable>(_: T.Type, _ file: URL, _ label: Data) throws -> T? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        let k = try key() // a Keychain that doesn't answer is no reason to call the login lost
        guard let box = try? AES.GCM.SealedBox(combined: d), let open = try? AES.GCM.open(box, using: k, authenticating: label) else { return nil }
        return try? PropertyListDecoder().decode(T.self, from: open)
    }

    /// The sites the user allowed. Sealed too, or any program that can write files could add one.
    private var list: (file: URL, label: Data) { (folder.appendingPathComponent("allowed"), Data("understudy allowed sites 1".utf8)) }
    func allowed() throws -> [String: Date] { try read([String: Date].self, list.file, list.label) ?? [:] }
    func save(allowed: [String: Date]) throws {
        if allowed.isEmpty { try remove(list.file) } else { try write(allowed, to: list.file, list.label) }
    }
    private func remove(_ f: URL) throws { if FileManager.default.fileExists(atPath: f.path) { try FileManager.default.removeItem(at: f) } }

    package func forget(_ site: String) throws {
        try remove(file(site))
    }

    /// The one key, in the login Keychain. macOS lets only the program that made it read it without asking the user, and goes by the app's
    /// signature. The newer kind of Keychain would need a provisioning profile, which this app doesn't have.
    enum Key {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var known: SymmetricKey?

        @Sendable static func own() throws -> SymmetricKey {
            // Tests, the command and other programs with this code never get as far as the user's Keychain.
            guard Home.test == nil, Bundle.main.bundleIdentifier == Home.bundleID else { throw Failure("only the installed app can open the saved logins") }
            lock.lock()
            defer { lock.unlock() }
            if let known { return known }
            let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "understudy-logins", kSecAttrAccount: Home.bundleID]
            func read() throws -> SymmetricKey? {
                var out: CFTypeRef?
                let s = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
                if s == errSecItemNotFound { return nil }
                // Never a new key in place of one that can't be read: that would lose every login.
                guard s == errSecSuccess, let d = out as? Data, d.count == 32 else { throw Failure("the Keychain does not give out the key for the saved logins (\(s))") }
                return SymmetricKey(data: d)
            }
            if let k = try read() { known = k; return k }
            let new = SymmetricKey(size: .bits256)
            let s = SecItemAdd(item.merging([kSecValueData: new.withUnsafeBytes { Data($0) }, kSecAttrLabel: "\(Home.name): key for saved logins", kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly, kSecAttrSynchronizable: false]) { $1 } as CFDictionary, nil)
            guard s == errSecSuccess || s == errSecDuplicateItem, let k = try read() else { throw Failure("the key for the saved logins could not be kept (\(s))") }
            known = k
            return k
        }
    }
}
