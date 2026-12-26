import Foundation

/// Searching the web: with Google, on its page of web results alone (`udm=14`). It has no mail, flights or appointments of whoever is signed in, no adverts among the results and no answer
/// written by a model. Out of sight Google often wants to see first that somebody is human; there DuckDuckGo takes its place, which has no accounts.
package enum Search {
    package static func google(_ words: String) -> URL { address("https://www.google.com/search?udm=14&q=", words) }
    static func duck(_ words: String) -> URL { address("https://duckduckgo.com/?q=", words) }
    private static func address(_ start: String, _ words: String) -> URL {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~ ")
        return URL(string: start + (words.addingPercentEncoding(withAllowedCharacters: plain) ?? "").replacingOccurrences(of: " ", with: "+"))!
    }
    private static let googles = ["www.google.com", "google.com"], ducks = ["duckduckgo.com", "www.duckduckgo.com"]

    /// The words of an address that is a search of the web and nothing else: no other parameter that could tell or open something. For DuckDuckGo “!” and “\” would send them on to another site.
    static func words(_ u: URL) -> String? {
        guard let c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.scheme == "https", c.port == nil, c.user == nil, c.password == nil, c.fragment == nil, let h = c.host?.lowercased(), let all = c.percentEncodedQueryItems,
              let q = all.first(where: { $0.name == "q" })?.value?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding, !q.isEmpty, all.filter({ $0.name == "q" }).count == 1 else { return nil }
        let rest = all.filter { $0.name != "q" }
        if googles.contains(h), c.percentEncodedPath == "/search" { return rest.allSatisfy { $0.name == "udm" && $0.value == "14" } ? q : nil }
        return ducks.contains(h) && ["", "/"].contains(c.percentEncodedPath) && rest.isEmpty && isOnlyWords(q) ? q : nil
    }
    static func isOnlyWords(_ s: String) -> Bool { !s.contains { "!\\！＼".contains($0) } }
    /// A search with Google becomes one for web results alone. Every other address stays as it is.
    static func plain(_ u: URL) -> URL { if let h = u.host()?.lowercased(), googles.contains(h), let w = words(u) { google(w) } else { u } }
    /// Whether a page is one of web results alone, whatever else Google has added to its address. There is nothing of the user's on it but their name and picture, and `view` leaves these out.
    static func isWeb(_ u: URL) -> Bool {
        guard u.scheme == "https", u.port == nil, let c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return false }
        return u.host()?.lowercased() == "www.google.com" && u.path(percentEncoded: true) == "/search" && c.queryItems?.filter { $0.name == "udm" }.map(\.value) == ["14"]
    }
    /// Google's own address on the way to a result, which only leads on.
    static func isOnward(_ u: URL) -> Bool { u.scheme == "https" && googles.contains(u.host()?.lowercased() ?? "") && ["/goto", "/url"].contains(u.path(percentEncoded: true)) }
    /// Whether Google shows something else before it lets one search: whether somebody is human, or its cookies.
    static func isHeldUp(_ u: URL) -> Bool {
        guard let h = u.host()?.lowercased(), h.range(of: #"(^|\.)google\.([a-z]{2,3}|com?\.[a-z]{2})$"#, options: .regularExpression) != nil else { return false }
        return h.hasPrefix("consent.") || u.path(percentEncoded: true).hasPrefix("/sorry/")
    }
}
