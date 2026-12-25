/// By what macOS and the two programs know each other: Understudy and the voice inside it. Compiled in, so no other program can change it.
/// `mac/setup.sh` writes `IdsLocal.swift` beside this file, which isn't in the repo: with the ids of mac/local.env, and on a Mac without an Apple
/// certificate with the one that was made there. mac/app has the same two files.
#if !LOCAL_IDS
package enum Ids {
    package static let app = "dev.understudy.app", voice = "dev.understudy.voice"
    /// The Keychain item with the Anthropic API key.
    package static let key = "dev.understudy.voice"
    /// One more folder where the speech model may already lie.
    package static let models: String? = nil
    /// The certificate that both are signed with when it isn't one of Apple's: its SHA-1, as code signing names it. Nil: they need the same Apple team.
    package static let certificate: String? = nil
}
#endif

package extension Ids {
    /// What the signature of the other program has to be. Nil when there is nothing to hold it against: then nobody is let in.
    static func requirement(_ identifier: String, team: String?, certificate: String? = Ids.certificate) -> String? {
        if let certificate { return "identifier \"\(identifier)\" and certificate leaf = H\"\(certificate)\"" }
        return team.map { "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\($0)\"" }
    }
}
