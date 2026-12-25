@testable import AgentCore
import AppKit
import Testing
import WebKit

/// A line break, a tab or a space in a text that is typed must never press, send or go on somewhere else without a question.
/// Out of sight and in the user's own Safari, where a stand-in takes its place.
@MainActor @Suite(.serialized) struct KeysInTextTests {
    /// Writes down whatever a text may set off.
    private static let watch = #"""
    <script>window.did=[];for(const k of ['keydown','keypress','keyup'])addEventListener(k,e=>did.push(k+' '+e.key),true);
    addEventListener('submit',e=>{e.preventDefault();did.push('sent '+e.submitter?.textContent)},true);addEventListener('click',e=>did.push('click '+e.target.id),true)</script>
    """#
    /// The field, what comes after it, and the button. A page with a field for a password counts as one to sign in, and the user's own is closed then.
    private static func page(_ name: String, isFront: Bool) -> String {
        let secret = "<input id=p type=\(isFront ? "text" : "password") aria-label=Secret>", editor = "<div id=x contenteditable role=textbox aria-label=Text></div>"
        let body = switch name {
        case "order": "<form><input id=x aria-label=Text>\(secret)<button id=go>Place order</button></form><p>Total: 48 dollars</p>"
        case "project": "<p>Type the name to confirm</p><form><input id=x aria-label=Text>\(secret)<button id=go>Delete project</button></form>"
        case "notes": "<form><textarea id=x aria-label=Text></textarea>\(secret)<button id=go>Delete notes</button></form>"
        case "editor": editor + secret + "<button id=go>Publish</button>"
        default: editor + secret + "<button id=go>Publish</button><script>x.addEventListener('beforeinput',e=>e.preventDefault())</script>" // one that only takes keys
        }
        return "<!doctype html><meta charset=utf-8><title>Practice</title>" + body + watch
    }

    @Test(arguments: ["order", "project", "notes", "editor", "keys only"], [false, true]) func onAPageItIsOnlyText(name: String, isFront: Bool) async throws {
        _ = NSApplication.shared
        var asked: [String] = []
        let u = URL(string: "https://shop.example/x")!, safari = PretendSafari { _ in Self.page(name, isFront: true) }, file = FileManager.default.temporaryDirectory.appendingPathComponent("keys-\(UUID()).html")
        let s: Session, read: (String) async throws -> String
        if isFront {
            let f = Front(safari: safari, knowsPrivate: true, apps: .init(running: { [] }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false })
            s = Session(askedByUser: true, front: f, opener: { t in guard let w = try await f.surface(t) else { throw Failure("only Safari here") }; return w }, ask: { q, _ in asked.append(q); return false }, login: { _, _, _ in true })
            read = { try await safari.pages[0].web.evaluateJavaScript($0) as? String ?? "?" }
        } else {
            try Self.page(name, isFront: false).write(to: file, atomically: true, encoding: .utf8)
            let w = WebSurface(file, downloads: FileManager.default.temporaryDirectory)
            try await w.settle()
            s = Session(askedByUser: false, opener: { _ in w }, ask: { q, _ in asked.append(q); return false }, login: { _, _, _ in true })
            read = { await w.state("{s:\($0)}")["s"] as? String ?? "?" }
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let t = try await s.open(u.absoluteString).text
        func id(_ kind: String) throws -> Int { Int(try #require(Words.matches(#"\[(\d+) "# + kind + #" ""#, t).first, "no \(kind) in \(t)")[1])! }
        let field = try id("(?:field|textbox)"), button = try id("button"), isLine = ["order", "project"].contains(name)
        for (kind, text) in [("type", "SAVE10\n"), ("type", "\r\n"), ("type", "x\t\n"), ("type", "x\tsecret"), ("type", "x\u{3}"), ("set", "x\t\n"), ("set", "x\tsecret"), ("set", "SAVE10\n")] {
            let r = try await s.act([Action(["do": kind, "text": text, "id": field])])
            // A line break that a field with one line leaves out is no failure.
            #expect(!r.failed, "\(kind) \(text.debugDescription): \(r.text)")
            #expect(try await read("did.join()+'|'+document.activeElement.id+'|'+p.value") == "|x|", "\(kind) \(text.debugDescription)")
        }
        #expect(try await read("(x.value??x.innerText).trim()") == (name == "keys only" ? "" : "SAVE10"))
        if isLine {
            #expect(try await read("x.value") == "SAVE10")
            // One in the middle is a part of the text that is missing then, and that is said.
            #expect(try await s.act([Action(["do": "set", "text": "12 Main Street\nSpringfield", "id": field])]).text.contains("12 Main StreetSpringfield"))
        }
        // With the button itself nothing happens either. The key would press it, and that waits for a yes, or is never done where a password belongs to it.
        for text in ["\n", " ", "x\n"] { _ = try await s.act([Action(["do": "type", "text": text, "id": button])]) }
        #expect(try await s.act([Action(["do": "key", "text": "return", "id": button])]).text.contains("NOT DONE"))
        #expect(try await read("did.join()+'|'+p.value") == "|" && asked.isEmpty)
        await s.close()
    }
}
