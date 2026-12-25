import Foundation

/// The sites where the user lets tasks work with their own login. Asked once per site, and taken back in the window.
@MainActor
package final class Logins {
    private let file: URL?, vault: Vault?
    /// The list in the vault is read when it is first needed, because that takes the key.
    package private(set) var isRead: Bool
    package private(set) var sites: [String: Date] = [:]
    private var refused: [String: Date] = [:]

    package init(file: URL?) {
        (self.file, vault, isRead) = (file, nil, true)
        if let file, let d = try? Data(contentsOf: file) { sites = (try? JSONDecoder().decode([String: Date].self, from: d)) ?? [:] }
    }
    /// For our own browser: nobody else can add to this list.
    package init(vault: Vault) { (file, self.vault, isRead) = (nil, vault, false) }
    package func read() throws {
        guard !isRead, let vault else { return }
        sites = try vault.allowed().filter { !revoked.contains($0.key) }
        isRead = true
        if !revoked.isEmpty { try write() }
    }
    /// Taken back while the list couldn't be read or saved. It counts all the same.
    private var revoked: Set<String> = []
    private func write() throws {
        if let file { try JSONEncoder().encode(sites).write(to: file, options: .atomic) }
        if let vault, isRead { try vault.save(allowed: sites); revoked = [] }
    }
    private func save() { do { try write() } catch { NSLog("the list of allowed logins was not saved: \(error)") } }

    /// After an app's name in the list and in questions, because a site can have the same one.
    nonisolated package static let app = " (app)"
    package func allows(_ site: String) -> Bool { sites[site] != nil }
    package func allow(_ site: String) { try? read(); sites[site] = Date(); refused[site] = nil; revoked.remove(site); save() }
    package func forget(_ site: String) throws {
        sites[site] = nil
        if vault != nil { revoked.insert(site) }
        if !isRead { try read() } else { try write() }
    }
    /// Every site at once. The list is only deleted, which takes no key, so this counts also when it can't be read.
    package func forgetAll() throws {
        (sites, revoked, isRead) = ([:], [], true)
        try write()
    }
    package func refuse(_ site: String) { refused[site] = Date() }
    /// After a no, agents can't keep asking.
    package func wasRefused(_ site: String) -> Bool { (refused[site]?.timeIntervalSinceNow ?? -.infinity) > -1800 }

    /// Where each customer has a name of their own under a shared address. There, every name is a login of its own.
    nonisolated private static let shared: Set<String> = ["github.io", "github.dev", "gitlab.io", "vercel.app", "vercel.dev", "now.sh", "netlify.app", "pages.dev", "workers.dev", "r2.dev", "web.app", "firebaseapp.com", "appspot.com", "run.app", "herokuapp.com", "myshopify.com", "atlassian.net", "zendesk.com",
                                             "slack.com", "notion.site", "blogspot.com", "wordpress.com", "tumblr.com", "azurewebsites.net", "azurestaticapps.net", "cloudapp.net", "onmicrosoft.com", "cloudfront.net", "amazonaws.com", "awsapps.com", "amazoncognito.com", "amplifyapp.com", "sharepoint.com",
                                             "fly.dev", "onrender.com", "railway.app", "deno.dev", "replit.app", "replit.dev", "repl.co", "glitch.me", "stackblitz.io", "webcontainer.io", "codesandbox.io", "csb.app", "gitpod.io", "surge.sh", "ngrok.io", "ngrok.app", "ngrok.dev", "ngrok-free.app", "ngrok-free.dev",
                                             "trycloudflare.com", "loca.lt", "supabase.co", "hf.space", "streamlit.app", "gradio.live", "lovable.app", "bolt.host", "base44.app", "wixsite.com", "wixstudio.com", "editorx.io", "weebly.com", "webflow.io", "framer.app", "framer.website", "squarespace.com", "square.site",
                                             "godaddysites.com", "strikingly.com", "mystrikingly.com", "jimdosite.com", "carrd.co", "bubbleapps.io", "neocities.org", "000webhostapp.com", "pythonanywhere.com", "substack.com", "hashnode.dev", "gitbook.io", "readthedocs.io", "readme.io", "statuspage.io", "typeform.com",
                                             "freshdesk.com", "okta.com", "oktapreview.com", "auth0.com", "onelogin.com", "service-now.com", "salesforce.com", "force.com", "myworkdayjobs.com", "bamboohr.com", "instructure.com", "teachable.com", "thinkific.com", "bigcartel.com", "duckdns.org", "ddns.net", "dyndns.org", "sslip.io", "nip.io"]
    nonisolated private static let second: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu", "gob", "or", "ne", "go", "govt", "nhs", "sch"]

    /// The service whose customers share an address, when this site is one of them.
    nonisolated static func shared(_ site: String) -> String? { let two = site.split(separator: ".").suffix(2).joined(separator: "."); return two != site && shared.contains(two) ? two : nil }

    /// "gist.github.com" → "github.com": what one login covers. When in doubt it is narrower, which only means one more question.
    nonisolated package static func site(_ host: String) -> String {
        let h = host.lowercased().trimmingCharacters(in: .init(charactersIn: ".")), p = h.split(separator: ".").map(String.init)
        guard p.count > 2, !p.allSatisfy({ Int($0) != nil }) else { return h }
        let two = p.suffix(2).joined(separator: ".")
        return p.suffix(shared.contains(two) || (p.last!.count == 2 && second.contains(p[p.count - 2])) ? 3 : 2).joined(separator: ".")
    }
}
