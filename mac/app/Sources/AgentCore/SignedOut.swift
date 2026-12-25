import Foundation

/// How to tell that a login has ended. When in doubt it says so: the user is asked once too often, instead of a model working on a sign-in page.
enum SignedOut {
    private static func has(_ t: String, _ p: String) -> Bool { t.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }

    /// By its address. `away`: on another site, where the page that lets this site in counts too. On the site itself that page is for people
    /// who are signed in, and lets another program in.
    static func looksLikeSignIn(_ u: URL, away: Bool = false) -> Bool {
        let host = u.host() ?? "", path = u.path()
        if has(host, #"^((log-?in|sign-?in|auth|sso|idp|identity)\d*[.-]|accounts\.google\.)"#) { return true }
        if has(path, #"(^|[/_.-])(oauth2?|openid|authorize|device|saml2?)([/_.-]|$)"#) { return away }
        return has(path, #"(^|[/_.-])(log[-_]?in|sign[-_]?in|log[-_]?on|session/new|sso|service-?login)([/_.-]|$)"#)
    }

    /// Whether an address gives something away to whoever is asked for it: a code or a ticket that signs in.
    static func carriesACode(_ u: URL) -> Bool {
        let parts = [u.query(), u.fragment()].compactMap { $0 }.flatMap { $0.split { "&;".contains($0) } }.map { $0.prefix { $0 != "=" }.lowercased().removingPercentEncoding ?? "" }
        return u.user() != nil || parts.contains { has($0, #"^(code|(service|auth)?-?ticket|(access|id|auth|refresh|login|session|sso)?[-_]?token|state|nonce|jwt|samlresponse|samlart|relaystate|assertion|otp|sid|session[-_]?(id|state)?|auth(_?key|_?code)?|oauth.*|passkey|magic)$"#) }
    }
    /// Whether this is a file and not a page, as far as its address tells.
    static func looksLikeFile(_ u: URL) -> Bool {
        let ext = u.pathExtension.lowercased()
        return !ext.isEmpty && ext.count <= 5 && ext.allSatisfy { $0.isLetter || $0.isNumber } && ext.contains(where: \.isLetter) && !["html", "htm", "xhtml", "php", "asp", "aspx", "jsp", "do", "cgi"].contains(ext)
            || has(u.query() ?? "", #"(^|&)(response-content-disposition|rscd|filename)="#)
    }

    /// What a page in the user's own Safari is, from its address and what our script saw of it. A page that asks for a password is only a sign-in when that
    /// is what it is there for, and not when a shop has the field in a corner. `signedIn`: it shows a way out, or `hasMenu`, something else of an account. `unclear` stands for
    /// everything where somebody may be signed in all the same. `code`: it asks for a code that was sent to them.
    static func kind(_ u: URL, password: Bool, name: Bool, isShort: Bool, canLeave: Bool, canSignIn: Bool, hasMenu: Bool = false, code: Bool = false) -> SafariSurface.Kind {
        let isPlaceForIt = has(u.host() ?? "", #"^((log-?in|sign-?in|auth|sso|idp|identity)\d*[.-]|accounts\.google\.)"#)
        if isPlaceForIt, password || name || isShort { return .signIn } // also the step with a code, which has no such field
        if looksLikeSignIn(u, away: true), password || name { return .signIn }
        if password || code, isShort { return .signIn }
        return canLeave ? .signedIn : canSignIn ? .signedOut : hasMenu ? .signedIn : .unclear
    }

    /// Not a page to come back to.
    static func looksLikeSignOut(_ u: URL) -> Bool { has(u.path(), #"(log|sign)[-_]?(out|off)"#) }

    /// The first page of a sign-in may ask only who it is.
    static let wantsName = #"!!document.querySelector('input[autocomplete~=username],input[type=password],input[name=username],input[name=login],input[name=loginfmt],input[name=identifier]')"#
    /// One password field is a sign-in. A new password comes with a second one, or says that it is new.
    static let wantsPassword = #"""
    (()=>{const p=[...document.querySelectorAll('input[type=password]')].filter(e=>{const b=e.getBoundingClientRect(),s=getComputedStyle(e);return b.width>8&&b.height>8&&s.visibility!='hidden'&&+s.opacity!=0});return p.length==1&&!/new-password/.test(p[0].autocomplete)})()
    """#
}
