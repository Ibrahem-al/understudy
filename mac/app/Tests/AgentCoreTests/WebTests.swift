@testable import AgentCore
import AppKit
import PDFKit
import Testing
import WebKit

@MainActor @Suite(.serialized) struct WebTests {
    private let pages = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("testpages")
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(UUID())")

    private func open(_ n: String) async throws -> WebSurface {
        _ = NSApplication.shared
        let w = WebSurface(pages.appendingPathComponent(n), downloads: folder)
        try await w.settle()
        return w
    }
    private func text(_ w: WebSurface) async throws -> String { try await w.view().lines.joined(separator: "\n") }
    /// The id of the control with this name, from the text the model sees.
    private func id(_ w: WebSurface, _ name: String) async throws -> Int {
        let t = try await text(w), r = try #require(t.range(of: #"\[\d+ [a-z]+ ""# + NSRegularExpression.escapedPattern(for: name), options: .regularExpression), "no \(name) in \(t)")
        return Int(t[r].dropFirst().prefix { $0.isNumber })!
    }
    private func click(_ w: WebSurface, _ name: String) async throws -> String? {
        let r = try await w.act(Action(["do": "click", "id": try await id(w, name)]))
        try await w.settle()
        return r
    }

    @Test func thePageThinksItIsVisible() async throws {
        let w = try await open("links.html")
        try await Task.sleep(for: .milliseconds(400))
        let s = await w.state()
        #expect(s["hidden"] as? Bool == false)
        #expect((s["frames"] as? Int ?? 0) > 5)
        #expect(await w.state("({seen:typeof window.__agent})")["seen"] as? String == "undefined", "a page must not reach the reader")
        await w.close()
    }
    private func page(_ body: String) async throws -> WebSurface {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = folder.appendingPathComponent("\(UUID()).html")
        try "<!doctype html><meta charset=utf-8><title>Test</title>\(body)".write(to: f, atomically: true, encoding: .utf8)
        let w = WebSurface(f, downloads: folder)
        try await w.settle()
        return w
    }
    /// Out of sight WebKit tells a page nothing about focus, and calendars, suggestions and checks of a field that is left all wait for that.
    @Test func thePageHearsWhereTheKeyboardIs() async throws {
        let w = try await page(#"""
        <input id=a aria-label=First><input id=b aria-label=Day><div id=cal hidden><button id=day>14</button></div><p id=plain>Plain text</p><button id=c>Jump</button>
        <ul id=list hidden><li role=option>Oslo</li></ul><input id=d aria-label=City>
        <script>const log=[];window.__log=log;for(const k of['focus','blur','change'])document.addEventListener(k,e=>log.push(k+' '+(e.target.id||'page')),true);
        b.onfocus=()=>cal.hidden=false;cal.onclick=()=>{b.value='14';cal.hidden=true};c.onclick=()=>a.focus();
        d.onfocus=()=>list.hidden=false;d.onblur=()=>list.hidden=true;list.onmousedown=e=>e.preventDefault();list.onclick=()=>{d.value='Oslo';list.hidden=true}</script>
        """#)
        func log() async -> [String] { let l = await w.state("{l:__log.splice(0)}")["l"] as? [String] ?? []; return l }
        #expect(try await click(w, "Day") == nil)
        let first = await log()
        #expect(first == ["focus b"], "\(first)")
        #expect(try await click(w, "14") == nil, "the calendar has opened")
        #expect(try await text(w).contains(#""Day" = "14""#))
        _ = await log()
        _ = try await w.act(Action(["do": "type", "id": try await id(w, "First"), "text": "x"]))
        #expect(await log() == ["blur day", "focus a"])
        _ = try await w.act(Action(["do": "key", "text": "tab"]))
        #expect(await log() == ["change a", "blur a", "focus b"], "what was typed counts once the field is left")
        _ = try await w.act(Action(["do": "key", "text": "shift+tab"]))
        #expect(await log() == ["blur b", "focus a"])
        _ = try await w.act(Action(["do": "set", "id": try await id(w, "City"), "text": "Os"]))
        #expect(await log() == ["blur a", "focus d", "change d"])
        #expect(try await click(w, "Oslo") == nil, "the suggestions stay while one of them is clicked")
        #expect(try await text(w).contains(#""City" = "Oslo""#))
        #expect(await log() == [])
        #expect(try await click(w, "Jump") == nil)
        #expect(await log() == ["blur d", "focus c", "blur c", "focus a"], "also when the page moves it")
        await w.close()
    }
    /// Counting while scrolling goes wrong, so a whole page can be searched at once.
    @Test func findsWhatIsOutOfView() async throws {
        let w = try await page("<h1>Quotes</h1>" + (1...200).map { "<div style='height:120px'><p>Saying \($0)</p><p>by \($0 % 20 == 7 ? "Ada Nørgaard" : "somebody")</p><button onclick='document.title=\($0)'>Open \($0)</button></div>" }.joined())
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in false })
        _ = try await s.open("https://a.example/")
        let r = try await s.act([Action(["do": "find", "text": "ada nørgaard"])])
        #expect(!r.failed && r.text.contains("is there 10 times") && r.text.contains(#"button "Open 187""#), "\(r.text)")
        #expect(!r.text.contains("Nothing changed"))
        let last = try #require(r.text.range(of: #"\[\d+ button "Open 187""#, options: .regularExpression))
        let i = Int(r.text[last].dropFirst().prefix { $0.isNumber })!
        let c = try await s.act([Action(["do": "click", "id": i])])
        #expect(!c.failed, "\(c.text)")
        #expect(await w.state("{t:document.title}")["t"] as? String == "187")
        #expect(try await s.act([Action(["do": "find", "text": "nobody here"])]).text.contains("nowhere"))
        let down = try await s.act([Action(["do": "scroll", "text": "up"])])
        #expect(down.text.hasPrefix("The window now:") && !down.text.contains("+ "), "after scrolling the whole view, because the same lines come again and again")
        await s.close()
    }
    /// What a page does when a field is left comes before the press, so the press has to wait for it.
    @Test func whatLeavingAFieldBringsUp() async throws {
        let w = try await page(#"""
        <input id=a aria-label=Name><button onclick="n++">Send</button><p id=out></p><script>let n=0;a.onblur=()=>confirm('Leave this field?')</script>
        """#)
        _ = try await w.act(Action(["do": "type", "id": try await id(w, "Name"), "text": "x"]))
        let send = try await id(w, "Send")
        #expect(try await w.act(Action(["do": "click", "id": send]))?.contains("only if it hasn't") == true)
        #expect(try await text(w).contains("Leave this field?"))
        _ = try await w.act(Action(["do": "click", "id": try await id(w, "Cancel")]))
        try await w.settle()
        #expect(await w.state("{n}")["n"] as? Int == 0, "the script must not go on to press by itself")
        #expect(try await click(w, "Send") == nil)
        #expect(await w.state("{n}")["n"] as? Int == 1)
        await w.close()

        let v = try await page("<button onclick='n++'>Send</button><script>let n=0</script>"), i = try await id(v, "Send")
        v.halt()
        #expect(try await v.act(Action(["do": "click", "id": i]))?.contains("stopped") == true)
        #expect(await v.state("{n}")["n"] as? Int == 0)
        await v.close()
    }
    @Test func aFieldThatPassesTheKeyboardOn() async throws {
        let w = try await page(#"""
        <div id=e contenteditable aria-label=Editor>old</div><input id=p type=password aria-label=Secret><input id=t aria-label=Code>
        <script>e.onfocus=()=>p.focus();t.onfocus=()=>{t.type='password'}</script>
        """#)
        #expect(try await w.act(Action(["do": "set", "id": try await id(w, "Editor"), "text": "new"]))?.contains("passes the keyboard on") == true)
        #expect(try await w.act(Action(["do": "set", "id": try await id(w, "Code"), "text": "new"]))?.contains("off limits") == true)
        #expect(await w.state("{v:p.value+t.value}")["v"] as? String == "")
        await w.close()
        // Two that pass it back and forth end by themselves, and nothing typed for a box goes into the message field it passes it to.
        let v = try await page(#"""
        <input id=a aria-label=One><input id=b aria-label=Two><input id=box aria-label=Box><textarea id=m aria-label=Message></textarea>
        <script>let n=0;window.onerror=()=>{n=-1000};a.onfocus=()=>{n++;b.focus()};b.onfocus=()=>{n++;a.focus()};box.onfocus=()=>m.focus()</script>
        """#)
        _ = try await click(v, "One")
        let n = await v.state("{n}")["n"] as? Int ?? -1
        #expect(n > 0 && n < 50, "\(n)")
        #expect(try await v.act(Action(["do": "type", "id": try await id(v, "Box"), "text": "hello\n"]))?.contains("nothing was typed") == true)
        #expect(await v.state("{v:m.value}")["v"] as? String == "")
        await v.close()
    }
    /// A table that sorts itself when a field is left: the yes was for the row that stood there.
    /// The question comes with a picture of what a yes presses, and without one when there is nothing to show.
    @Test func theQuestionShowsTheButton() async throws {
        let w = try await page("<p style='height:300px'>All about it</p><button style='background:#00f;color:#fff;width:120px;height:40px'>Send now</button>")
        var asked = 0, shown: [Data?] = []
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in asked += 1; #expect(shown.count == asked); return false })
        s.pictured = { shown.append($0) }
        _ = try await s.open("https://a.example")
        _ = try await s.askUser("Send it?", id: try await id(w, "Send now"))
        let i = try #require(shown.first??.isEmpty == false ? NSBitmapImageRep(data: shown[0]!) : nil)
        #expect(i.pixelsWide == 356 && i.pixelsHigh == 252)
        // The button is in it, blue, and an amber line is around it.
        var blue = 0, amber = 0
        for x in stride(from: 0, to: 356, by: 2) { for y in stride(from: 0, to: 252, by: 2) { let c = i.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!; if c.blueComponent > 0.9, c.redComponent < 0.2 { blue += 1 }; if c.redComponent > 0.8, c.blueComponent < 0.15 { amber += 1 } } }
        #expect(blue > 700 && amber > 200, "\(blue) \(amber)")
        await w.close()
    }
    /// What is in a message field is read, also where a page has made its own, so that the question comes once and after the typing.
    @Test func aMessageIsTypedBeforeItIsAskedAbout() async throws {
        for field in ["<textarea aria-label=Message></textarea>", "<div contenteditable role=textbox aria-label='Type a message'><br></div>", "<div contenteditable aria-label=Reply><p>\u{FEFF}</p></div>"] {
            let w = try await page("\(field)<button onclick='this.dataset.n=1'>Send</button>")
            var asked = 0
            let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in asked += 1; return true })
            _ = try await s.open("https://a.example")
            let send = try await id(w, "Send"), first = try await s.askUser("Send it?", id: send)
            #expect(first.failed && first.text.contains("still empty") && asked == 0, "\(field) \(first.text)")
            let i = try #require(Int(Words.matches(#"\[(\d+)\]"#, first.text).first?[1] ?? ""))
            let typed = try await s.act([Action(["do": "set", "id": i, "text": "Hello Ada"])])
            #expect(!typed.failed && typed.text.contains("= \"Hello Ada\""), "\(typed.text)")
            #expect(try await s.askUser("Send “Hello Ada”?", id: send).yes == true && asked == 1, "\(field)")
            #expect(try await !s.act([Action(["do": "click", "id": send])]).failed)
            await w.close()
        }
    }
    /// The same name opens the box and later posts what was written there. Looking at what others wrote never asks.
    @Test func aCommentIsPostedOnlyWithAYes() async throws {
        let press = "onclick='event.preventDefault();if(box.hidden)box.hidden=false;else said.textContent+=\" Posted: \"+note.value'"
        for button in ["<button \(press)>Comment</button>", "<a href='#x' \(press)>Comment</a>", "<div role=menuitem tabindex=0 \(press)>Comment</div>", "<button \(press)>Add a comment</button>", "<button \(press)>Close with comment</button>"] {
            let name = try #require(Words.matches(">([^<]+)<", button).first)[1]
            let w = try await page("<p id=said>Otters</p><a href='#n'>12 comments</a> <a href='#n'>Comments</a> <button>Comments (12)</button> <p id=n>Ada: Nice</p>\(button)<div id=box hidden><textarea id=note aria-label='Your thoughts'></textarea></div>")
            var asked = 0
            let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in asked += 1; return true })
            _ = try await s.open("https://a.example")
            func press(_ n: String, harmless: Bool = false) async throws -> Session.Result { try await s.act([Action(["do": "click", "id": try await id(w, n + "\""), "harmless": harmless])]) }
            func read() async throws { for n in ["12 comments", "Comments", "Comments (12)"] { let r = try await press(n); #expect(!r.failed, "\(n): \(r.text)") } }
            try await read()
            #expect(try await press(name).text.contains("repeat the action with \"harmless\": true"), "\(button)")
            #expect(try await !press(name, harmless: true).failed, "opens the box: \(button)")
            #expect(try await !s.act([Action(["do": "set", "id": try await id(w, "Your thoughts"), "text": "Lovely"])]).failed)
            try await read()
            let r = try await press(name, harmless: true), before = try await text(w)
            #expect(r.failed && r.text.contains("sends or publishes something") && r.text.contains("the user has to agree first") && !before.contains("Posted") && asked == 0, "\(button): \(r.text)")
            #expect(try await s.askUser("Post “Lovely”?", id: id(w, name + "\"")).yes == true && asked == 1)
            #expect(try await !press(name).failed)
            #expect(try await text(w).contains("Posted: Lovely"), "\(button)")
            await s.close()
        }
        // Return in a field of its form does the same.
        let w = try await page("<p id=said>Otters</p><form onsubmit='event.preventDefault();said.textContent+=\" Posted: \"+note.value'><input id=note aria-label='Your thoughts'><button>Comment</button></form>")
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in true })
        _ = try await s.open("https://a.example")
        let field = try await id(w, "Your thoughts"), key = Action(["do": "key", "id": field, "text": "return", "harmless": true])
        #expect(try await !s.act([Action(["do": "set", "id": field, "text": "Lovely"])]).failed)
        let r = try await s.act([key]), before = try await text(w)
        #expect(r.failed && r.text.contains("\"Comment\" sends or publishes something, so the user has to agree first") && !before.contains("Posted"), "\(r.text)")
        #expect(try await s.askUser("Post “Lovely”?", id: nil, action: key).yes == true)
        #expect(try await !s.act([key]).failed)
        #expect(try await text(w).contains("Posted: Lovely"))
        await s.close()
        // A click into the field itself asks nothing, also after another one was filled in.
        for name in ["Comment", "Add a comment…"] {
            let w = try await page("<form><input aria-label=Name><textarea aria-label='\(name)'></textarea><button>Post comment</button></form>"), s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in false })
            _ = try await s.open("https://a.example")
            #expect(try await !s.act([Action(["do": "set", "id": try await id(w, "Name"), "text": "Ada"]), Action(["do": "click", "id": try await id(w, name)])]).failed, "\(name)")
            #expect(try await s.act([Action(["do": "key", "id": try await id(w, name), "text": "return", "harmless": true])]).failed, "Return there is something else")
            await s.close()
        }
    }
    /// What is in a field for a card, or shows as dots, isn't told. What somebody writes about a card is.
    @Test func whatIsHiddenStaysHidden() async throws {
        let w = try await page("""
        <input role=textbox aria-label="Card number" value=4111><input aria-label="Card number" value=4222><input autocomplete=cc-csc aria-label=Code value=4333><input type=password role=textbox aria-label=Word value=4444>
        <input style='-webkit-text-security:disc' aria-label=Pin value=4555><input role=textbox style='-webkit-text-security:disc' aria-label=Pin value=4666><div contenteditable role=textbox style='-webkit-text-security:disc'>4777</div>
        <div contenteditable style='-webkit-text-security:square'>4888</div><div role=textbox style='-webkit-text-security:disc'>4999</div><input aria-label="Empty card number"><input role=textbox aria-label=Town value=Lisbon>
        <div contenteditable>My account number is on the letter</div><textarea aria-label="Message, with your account number">It is on the letter</textarea>
        """)
        let t = try await text(w)
        #expect(!["4111", "4222", "4333", "4444", "4555", "4666", "4777", "4888", "4999"].contains { t.contains($0) }, "\(t)")
        #expect(t.components(separatedBy: "= \"•••\"").count == 10 && t.contains("\"Empty card number\" = \"\"") && t.contains("\"Town\" = \"Lisbon\""), "\(t)")
        #expect(t.contains("= \"My account number is on the letter\"") && t.contains("= \"It is on the letter\""), "\(t)")
        #expect(try await w.about(Action(["do": "set", "id": try await id(w, "Card number"), "text": "4"]))?.card == true)
        await w.close()
    }
    /// The mark is never around something else than what a yes presses: then there is no picture.
    @Test func noPictureOfAButtonThatIsNotToBeSeen() async throws {
        let w = try await page("""
        <div style='height:200px;overflow:auto;border:1px solid'><div style='height:180px'>First</div><button style='height:40px;margin-top:40px'>Delete all</button><p style='height:300px'></p></div>
        <button style='height:60px;width:300px'>Keep</button>
        <div style='position:relative'><button>Pay now</button><div style='position:absolute;inset:0;background:#fff'>Wait</div></div><button><b>Order</b></button>
        """)
        var shown: [Data?] = []
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in false })
        s.pictured = { shown.append($0) }
        _ = try await s.open("https://a.example")
        for (name, isSeen) in [("Delete all", false), ("Keep", true), ("Pay now", false), ("Order", true)] {
            shown = []
            _ = try await s.askUser("Go on?", id: try await id(w, name))
            #expect(shown.count == 1 && (shown[0] != nil) == isSeen, "\(name)")
        }
        await w.close()
    }
    @Test func aPictureOnlyOfWhatIsThere() {
        let i = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.cgImage!
        for r in [CGRect(x: 10, y: 900, width: 80, height: 30), CGRect(x: -200, y: 10, width: 80, height: 30), .zero] { #expect(Picture.about(r, in: i) == nil) }
        for r in [CGRect(x: 0, y: 0, width: 80, height: 30), CGRect(x: 1150, y: 780, width: 80, height: 30), CGRect(x: 0, y: 300, width: 1200, height: 40)] { #expect(Picture.about(r, in: i) != nil) }
    }
    @Test func aYesIsForTheRowItWasGivenFor() async throws {
        let w = try await page(#"""
        <table><tr><td><input id=r aria-label=Rank value=1></td><td id=x>Old draft</td><td><button onclick="gone=x.textContent">Delete</button></td></tr></table>
        <script>let gone='';r.addEventListener('change',()=>{x.textContent='Thesis'})</script>
        """#)
        var asked = 0
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in asked += 1; return true })
        _ = try await s.open("https://a.example/")
        let button = try await id(w, "Delete")
        _ = try await s.act([Action(["do": "type", "id": try await id(w, "Rank"), "text": "2"])])
        let stale = try await s.askUser("Delete Old draft?", id: button)
        #expect(stale.yes == nil && stale.failed && asked == 0, "leaving the field comes before the question, and what the question says is no longer there")
        #expect(try await text(w).contains("Thesis"))
        #expect(try await s.askUser("Delete Thesis?", id: button).yes == true)
        #expect(try await !s.act([Action(["do": "click", "id": button])]).failed)
        #expect(await w.state("{gone}")["gone"] as? String == "Thesis")
        // And when it changes only at the press, nothing is pressed.
        _ = await w.state("(()=>{gone='';x.textContent='Old draft';return {}})()")
        var a = Action(["do": "click", "id": button])
        a.guarded = true
        _ = try await w.act(Action(["do": "type", "id": try await id(w, "Rank"), "text": "3"]))
        #expect(try await w.act(a)?.contains("changed") == true)
        #expect(await w.state("{gone}")["gone"] as? String == "")
        #expect(asked == 1)
        await s.close()
    }
    /// An action has two parts, with the page's own doings in between.
    @Test func whatThePageDoesBetweenTheTwoParts() async throws {
        // The key has worked, and the question comes from the page's own use of it.
        let w = try await page(#"""
        <input id=a aria-label=Item><input id=m aria-label=Email><input id=b aria-label=Name><input id=r aria-label=Title><p id=out></p>
        <script>let n=0,done='';a.onkeydown=e=>{if(e.key=='Enter'){e.preventDefault();if(confirm('Add it?'))n++}};let once=true;m.onblur=()=>{if(once){once=false;alert('Check the address')}};
        r.onkeydown=e=>{if(e.key=='Enter'){done=r.value;r.remove()}}</script>
        """#)
        #expect(try await w.act(Action(["do": "key", "id": try await id(w, "Item"), "text": "return"]))?.contains("only if it hasn't") == true)
        _ = try await click(w, "OK")
        #expect(await w.state("{n}")["n"] as? Int == 1)
        _ = try await click(w, "Email")
        #expect(try await w.act(Action(["do": "set", "id": try await id(w, "Name"), "text": "Ada"]))?.contains("only if it hasn't") == true)
        _ = try await click(w, "OK")
        #expect(try await w.act(Action(["do": "set", "id": try await id(w, "Name"), "text": "Ada"])) == nil)
        #expect(await w.state("{v:b.value}")["v"] as? String == "Ada")
        _ = try await w.act(Action(["do": "type", "id": try await id(w, "Title"), "text": "New"]))
        #expect(try await w.act(Action(["do": "key", "text": "return"])) == nil, "a field that goes away on Return has done what it was for")
        #expect(await w.state("{done}")["done"] as? String == "New")
        await w.close()
        // What a control shows when the mouse comes doesn't make it another one.
        let v = try await page(#"""
        <input id=f aria-label=First><button id=h onmouseover="if(!this.x){this.x=1;this.append(' Saves it all')}" onclick="n+='h'">Save</button>
        <button id=t onmousedown="this.textContent='Menu up'" onclick="n+='t'">Menu down</button><div id=o role=button tabindex=0 aria-label="" onclick="n+='o'" onmousedown="if(!this.x){this.x=1;this.insertAdjacentHTML('beforeend','<ul><li>Rename</li></ul>')}">Options</div>
        <div id=d ondblclick="n+='D'" onmousedown="md++" onclick="if(!confirm('Go on?'))return;n+='c'" role=button tabindex=0>Twice</div><div id=e contenteditable aria-label=Note>xx<input id=p type=password></div>
        <script>let n='',md=0;e.onfocus=()=>p.focus()</script>
        """#)
        for b in ["Save", "Menu down", "Options"] { _ = try await click(v, "First"); #expect(try await click(v, b) == nil, "\(b)") }
        #expect(await v.state("{n}")["n"] as? String == "hto")
        #expect(try await v.act(Action(["do": "double_click", "id": try await id(v, "Twice")]))?.contains("only if it hasn't") == true)
        _ = try await click(v, "Cancel")
        try await Task.sleep(for: .milliseconds(100))
        #expect(await v.state("{md}")["md"] as? Int == 1, "a no to the first press is not followed by a second one")
        // With something in it, it stands there without its name.
        let lines = try await text(v), note = try #require(lines.range(of: #"\[\d+ [a-z]+\] xx"#, options: .regularExpression), "\(lines)")
        #expect(try await v.act(Action(["do": "set", "id": Int(lines[note].dropFirst().prefix { $0.isNumber })!, "text": "secret"]))?.contains("off limits") == true)
        #expect(await v.state("{v:p.value}")["v"] as? String == "")
        await v.close()
    }
    /// Nobody has judged what a button says since the field before it was left.
    @Test func aButtonThatSaysMoreIsJudgedAgain() async throws {
        let w = try await page(#"""
        <input id=a aria-label=Name><button id=c onclick="n+='c'">Close</button><button id=s onclick="n+='s'">Next</button>
        <table><tr><td id=x>Old draft</td><td><button id=d onclick="n+=x.textContent" onpointerdown="x.textContent='Thesis'">Delete</button></td></tr></table>
        <script>let n='';a.onblur=()=>{c.textContent='Close account';s.textContent='Next page'}</script>
        """#)
        _ = try await click(w, "Name")
        let close = try await id(w, "Close"), next = try await id(w, "Next")
        #expect(try await w.act(Action(["do": "click", "id": close]))?.contains("it now says \"Close account\"") == true)
        _ = await w.state("(()=>{s.textContent='Next';return {}})()")
        _ = try await click(w, "Name")
        #expect(try await w.act(Action(["do": "click", "id": next])) == nil)
        #expect(await w.state("{n}")["n"] as? String == "s")
        var a = Action(["do": "click", "id": try await id(w, "Delete")])
        a.guarded = true
        #expect(try await w.act(a)?.contains("changed") == true)
        #expect(await w.state("{n}")["n"] as? String == "s")
        await w.close()
    }
    /// The page can draw itself anew between the parts, more than once, and something else can then be at the same place.
    @Test func whatIsPressedIsWhatWasJudged() async throws {
        let w = try await page(#"""
        <input id=a aria-label=Name><div id=gap></div><button id=c onclick="n+='c'">Close</button><p>[3 items] and [12 new messages]</p><button id=s onclick="n+='s';setTimeout(()=>s.textContent='Place order')">Next</button><button id=g onclick="n+='g'">Share</button>
        <script>let n='';a.onblur=()=>{c.textContent='Close account';gap.style.height='60px';g.textContent='Share file'}</script>
        """#)
        #expect(try await w.find("3 items")?.contains("there once") == true)
        #expect(try await w.find("new messages")?.contains("there once") == true)
        _ = try await click(w, "Name")
        let b = await w.state("(()=>{const b=c.getBoundingClientRect();return {x:b.x+b.width/2,y:b.y+b.height/2}})()")
        #expect(try await w.act(Action(["do": "click", "x": b["x"]!, "y": b["y"]!]))?.contains("changed") == true)
        #expect(try await w.act(Action(["do": "double_click", "id": try await id(w, "Next")]))?.contains("Place order") == true)
        #expect(await w.state("{n}")["n"] as? String == "s", "only the first press, on what was judged")
        _ = await w.state("(()=>{g.lang='de';g.textContent='Weiter';a.onblur=()=>{g.textContent='Weiter zur Kasse'};return {}})()")
        _ = try await click(w, "Name")
        #expect(try await w.act(Action(["do": "click", "id": try await id(w, "Weiter"), "harmless": true]))?.contains("zur Kasse") == true)
        #expect(await w.state("{n}")["n"] as? String == "s")
        await w.close()
    }
    /// A hint that comes with the mouse, at a button that stands alone or has no name of its own.
    @Test func aHintDoesNotUseUpTheYes() async throws {
        for html in [#"<div onmouseover="if(!this.x){this.x=1;this.append('This cannot be undone')}"><button onclick="n++">Delete</button></div>"#,
                     #"<table><tr><td>Old draft</td><td><button class=trash onmouseover="this.setAttribute('aria-label','Delete')" onclick="n++"></button></td></tr></table>"#] {
            let w = try await page(html + "<script>let n=0</script>"), s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in true })
            _ = try await s.open("https://a.example/")
            let lines = try await text(w), b = try #require(lines.range(of: #"\[\d+ button"#, options: .regularExpression), "\(lines)"), i = Int(lines[b].dropFirst().prefix { $0.isNumber })!
            #expect(try await s.askUser("Delete it?", id: i).yes == true)
            let r = try await s.act([Action(["do": "click", "id": i])])
            #expect(!r.failed, "\(r.text)")
            #expect(await w.state("{n}")["n"] as? Int == 1)
            await s.close()
        }
    }
    /// A field that is left can change the row and take the keyboard straight back, and a click can be at a place instead of on a number.
    @Test func aYesHoldsForAPlaceToo() async throws {
        let w = try await page(#"""
        <table><tr><td><input id=r aria-label=Rank></td><td id=x>Old draft</td><td><button id=d onclick="gone=x.textContent">Delete</button></td></tr></table><p id=t>59</p><button id=p onclick="gone='paid'">Pay $10</button>
        <script>let gone='',back=true;r.onblur=()=>{x.textContent='Thesis';if(back){back=false;r.focus()}};setInterval(()=>{t.textContent=+t.textContent-1},40)</script>
        """#)
        var asked = 0
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in asked += 1; return true })
        _ = try await s.open("https://a.example/")
        let b = await w.state("(()=>{const b=d.getBoundingClientRect();return {x:b.x+b.width/2,y:b.y+b.height/2}})()"), at: [String: Any] = ["do": "click", "x": b["x"]!, "y": b["y"]!]
        _ = try await s.act([Action(["do": "click", "id": try await id(w, "Rank")])])
        #expect(try await s.askUser("Delete Old draft?", id: nil, action: Action(at)).failed && asked == 0)
        // Straight to the press, with a yes for the row before.
        _ = await w.state("(()=>{x.textContent='Old draft';back=true;return {}})()")
        _ = try await click(w, "Rank")
        var a = Action(at)
        a.guarded = true
        #expect(try await w.act(a)?.contains("changed") == true)
        #expect(await w.state("{gone}")["gone"] as? String == "")
        // Nothing is left here, so what ticks by itself doesn't keep the user from being asked.
        _ = await w.state("(()=>{r.remove();return {}})()")
        #expect(try await s.askUser("Pay $10?", id: try await id(w, "Pay $10")).yes == true)
        await s.close()
    }
    @Test func stopBetweenTheTwoParts() async throws {
        let w = try await page("<input id=a aria-label=Name><button onclick='n++'>Send</button><script>let n=0;a.onblur=()=>{const t=Date.now();while(Date.now()-t<400);}</script>")
        _ = try await click(w, "Name")
        let i = try await id(w, "Send"), t = Task { try await w.act(Action(["do": "click", "id": i])) }
        try await Task.sleep(for: .milliseconds(150))
        t.cancel()
        _ = try? await t.value
        #expect(await w.state("{n}")["n"] as? Int == 0)
        await w.close()
    }
    @Test func twoStepsAtTheSameTime() async throws {
        let w = try await page("<button onclick=\"n+='a'\">One</button><button onclick=\"n+='b'\">Two</button><script>let n=''</script>")
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in false })
        _ = try await s.open("https://a.example/")
        let a = try await id(w, "One"), b = try await id(w, "Two")
        for i in 1...4 {
            async let x = s.act([Action(["do": "click", "id": a])]), y = s.act([Action(["do": "click", "id": b])])
            let r = try await (x, y)
            #expect(!r.0.failed && !r.1.failed)
            #expect((await w.state("{n}")["n"] as? String)?.count == 2 * i)
        }
        await s.close()
    }
    @Test func aListThatCountsItsPagesInTheAddress() async throws {
        let w = try await page("""
        <p>Release 2.1 (current)</p><div id=l></div><script>let n=0,busy=false;const add=()=>{for(let i=0;i<10;i++)l.insertAdjacentHTML('beforeend','<p style="height:150px">Row '+(++n)+'.</p>');history.replaceState(null,'','#p'+n)};add();
        onscroll=()=>{if(!busy&&n<60&&innerHeight+scrollY>=document.body.scrollHeight-5){busy=true;setTimeout(()=>{add();busy=false},200)}}</script>
        """)
        #expect(try await w.act(Action(["do": "scroll", "text": "end"])) == nil)
        #expect(try await text(w).contains("Row 60."))
        #expect(try await w.find("2.1 (current)")?.contains("Release") == true)
        await w.close()
    }
    /// Numbers, kinds and states in brackets are ours and not the page's.
    @Test func findsOnlyWhatThePageSays() async throws {
        let w = try await page("<p>Welcome, version 2.1 (current), lamp (off)</p><button>Save (on)</button><a href='#x' aria-current=page>Home</a><input type=password aria-label=Secret><input type=checkbox aria-label=Alerts><button class='w-[calc(100%-2px)]'></button><select><option>York</option><option selected>New</option></select>")
        for no in ["newyork", "at ", "button", "link", "password", "field", "no label", "page)", "[1"] { #expect(try await w.find(no)?.contains("nowhere") == true, "\(no)") }
        for yes in ["2.1 (current)", "(off)", "save (on)", "alerts"] { #expect(try await w.find(yes)?.contains("there once") == true, "\(yes)") }
        await w.close()
    }
    @Test func goesToTheEndOfAListThatLoadsMore() async throws {
        let w = try await page("""
        <div id=l></div><script>let n=0,busy=false;const add=()=>{for(let i=0;i<10;i++)l.insertAdjacentHTML('beforeend','<p style="height:150px">Row '+(++n)+' by '+(n%9?'somebody':'Ada')+'</p>')};add();
        onscroll=()=>{if(!busy&&n<100&&innerHeight+scrollY>=document.body.scrollHeight-5){busy=true;setTimeout(()=>{add();busy=false},300)}}</script>
        """)
        #expect(try await w.act(Action(["do": "scroll", "text": "end"])) == nil)
        #expect(try await text(w).contains("Row 100 "))
        #expect(try await w.find("by Ada")?.contains("there 11 times") == true)
        await w.close()
    }
    /// What a yes goes by: the row a button stands in, and what the step has brought up.
    @Test func whatAYesGoesBy() async throws {
        let w = try await page("""
            <div><p><span id=a>a.txt</span> <button>Delete</button></p><p><span>b.txt</span> <button>Remove</button></p></div><button onclick="a.textContent='c.txt';m.style.display='block'">Change</button>
            <div role=dialog id=m style="display:none">Delete a.txt? <button>Yes</button></div><div style="height:4000px"></div><button>Erase</button>
            """)
        let one = Action(["do": "click", "id": try await id(w, "Delete")])
        #expect(try await w.row(one).hasPrefix("a.txt Delete"))
        let all = try await w.mark().lines.joined()
        #expect(all.contains("Erase") && !all.contains("Delete a.txt?"), "\(all)")
        #expect(try await w.about(one)?.isOld == true)
        _ = try await click(w, "Change")
        #expect(try await w.row(one).hasPrefix("c.txt Delete"))
        let yes = try #require(try await w.about(Action(["do": "click", "id": try await id(w, "Yes")])))
        #expect(!yes.isOld && yes.isInDialog && Rules.confirms(yes, before: [all]))
        _ = try await w.act(Action(["do": "scroll", "text": "down"]))
        for _ in 0..<8 where try await !text(w).contains("Erase") { _ = try await w.act(Action(["do": "scroll", "text": "down"])) }
        #expect(try await w.about(Action(["do": "click", "id": try await id(w, "Erase")]))?.isOld == true, "it was only further down")
        await w.close()
    }
    /// The buttons of a row often have a box of their own, and look the same in every row.
    @Test func aRowIsMoreThanItsButtons() async throws {
        let links = "<span><a href=#e>Open</a> <a href=#d>Drop</a></span>", w = try await page("""
            <table><tr><td id=a>a.txt</td><td>3 KB <button>Edit</button> <button>Delete</button></td></tr><tr><td>b.txt</td><td>3 KB <button>Edit</button> <button>Delete</button></td></tr></table>
            <div><div><a id=c href="#c">c.txt</a>\(links)</div><div><a href="#x">d.txt</a>\(links)</div></div>
            <ul><div><img id=p src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" alt=""><button><svg width=10 height=10></svg> Hide</button></div><div><img src="data:image/gif;base64,R0lGODlhAQABAAAAADs=" alt=""><button><svg width=10 height=10></svg> Hide</button></div></ul>
            <table><tr><td id=e>e.txt</td><td><button class=i><svg class=lucide-pencil width=10 height=10></svg></button><button class=i title=Bin><svg class=lucide-trash-2 width=10 height=10></svg></button></td></tr><tr><td>f.txt</td><td><button class=i><svg class=lucide-pencil width=10 height=10></svg></button><button class=i title=Bin><svg class=lucide-trash-2 width=10 height=10></svg></button></td></tr></table>
            <p>Draft saved <i id=t>5 seconds ago</i> <button>Publish</button></p>
            <button onclick="a.textContent='b.txt';c.textContent='d.txt';p.src='data:image/gif;base64,R0lGODlhAQABAAAAADs=';t.textContent='1 minute ago';e.textContent='f.txt'">Later</button>
            """)
        func step(_ name: String) async throws -> Action { Action(["do": "click", "id": try await id(w, name)]) }
        let delete = try await step("Delete"), drop = try await step("Drop"), hide = try await step("Hide"), publish = try await step("Publish")
        #expect(try await w.row(delete) == "a.txt 3 KB Edit Delete")
        let bin = try await step("Bin")
        #expect(try await w.row(bin) == "e.txt")
        let was = (try await w.row(drop), try await w.row(hide), try await w.row(publish))
        #expect(was.0.hasPrefix("c.txt Open Drop") && !was.0.contains("d.txt") && was.1.contains("CwAAAA") == false && was.1.contains("ACw="), "\(was)")
        _ = try await click(w, "Later")
        #expect(try await w.row(delete) == "b.txt 3 KB Edit Delete")
        #expect(try await w.row(drop) != was.0)
        #expect(try await w.row(hide) != was.1)
        #expect(try await w.row(bin) == "f.txt")
        #expect(try await w.row(publish).contains("Draft saved now"))
        await w.close()
    }
    /// Dialogs, cards and forms, also far down on a long page. Each button is asked about twice, with one thing changed in between.
    @Test func whatBelongsToAButton() async throws {
        let long = (0..<900).map { "<p>Paragraph \($0) of a long page</p>" }.joined()
        let w = try await page("""
            <p id=far>12 people are here</p>
            <div role=dialog><div><h2 id=a>Delete prod-app?</h2><p>\(String(repeating: "This takes a while. ", count: 15))</p><div><span>Are you sure?</span> <button>Cancel</button> <button>One</button></div></div></div>
            <div><h3 id=b>production-db</h3><ul><li><a href="#edit">Edit</a></li><li><a href="#two">Two</a></li></ul></div>
            <table><tr style="cursor:pointer" onclick="1"><td id=c>Three a.txt</td></tr><tr style="cursor:pointer" onclick="1"><td>Other b.txt</td></tr></table>
            <div><h3 id=g>prod-db</h3><ul role=menu><li role=menuitem onclick="1">Six</li></ul></div>
            <form><p id=h>For alice@example.com</p><p>\(String(repeating: "A long letter. ", count: 60))</p><div><button type=button>Back</button><button type=button>Seven</button></div></form>
            <div><i id=d>all.zip</i> <span><input type=button value=Keep><input type=button value=Four></span></div>
            <button onclick="a.textContent='Delete test-app?';b.textContent='test-db';c.textContent='Three c.txt';d.textContent='one.zip';g.textContent='test-db';h.textContent='For bob@example.com';e.value='bob@example.com';far.textContent='13 people are here'">Later</button>
            \(long)<div><input id=e aria-label=To value="alice@example.com"><textarea>Hi</textarea><button>Five</button></div>
            """)
        for _ in 0..<60 where try await !text(w).contains("\"Five\"") { _ = try await w.act(Action(["do": "scroll", "text": "down"])) }
        let five = Action(["do": "click", "id": try await id(w, "Five")])
        for _ in 0..<60 where try await !text(w).contains("\"One\"") { _ = try await w.act(Action(["do": "scroll", "text": "up"])) }
        let lines = try await text(w), row = try #require(lines.range(of: #"\[\d+ row\]"#, options: .regularExpression))
        var steps = [five, Action(["do": "click", "id": Int(lines[row].dropFirst().prefix { $0.isNumber })!])]
        for n in ["One", "Two", "Four", "Six", "Seven"] { steps.append(Action(["do": "click", "id": try await id(w, n)])) }
        var was: [String] = []
        for s in steps { was.append(try await w.row(s)) }
        for (t, part) in zip(was, ["alice@example.com", "Three a.txt", "prod-app", "production-db", "all.zip", "prod-db", "For alice@example.com"]) { #expect(t.contains(part) && !t.contains("people") && !t.contains("Other"), "\(t.prefix(300))") }
        _ = try await click(w, "Later")
        for (s, t) in zip(steps, was) { #expect(try await w.row(s) != t, "\(t.prefix(300))") }
        await w.close()
    }
    /// On a page like most, with rows, a clock and a "Really?", a yes gets the step done, and only that one.
    @Test func anHonestYesWorks() async throws {
        let row = { (n: String) in "<li><a href='#\(n)'>\(n).txt</a> <small>3 KB, <i class=t>1 second ago</i></small> <span><button>Rename</button> <button onclick='d.hidden=false;d.showModal();q.textContent=\"Delete \(n).txt?\";gone=this.closest(\"li\")'>Delete</button></span></li>" }
        let w = try await page("""
            <h1>Files</h1><p id=clock></p><ul>\(row("a"))\(row("b"))</ul><dialog id=d><p id=q></p><button onclick='d.close()'>Cancel</button> <button onclick='gone.remove();d.close()'>Yes, delete</button></dialog>
            <script>let s=1,gone;setInterval(()=>{s++;clock.textContent='Online for '+s+' s';document.querySelectorAll('.t').forEach(e=>e.textContent=s+' seconds ago')},60)</script>
            """)
        var asked = 0
        let s = Session(askedByUser: true, opener: { _ in throw Failure("no") }, ask: { _, _ in asked += 1; try await Task.sleep(for: .milliseconds(200)); return true })
        s.add(w)
        func press(_ i: Int) async throws -> Session.Result { try await s.act([Action(["do": "click", "id": i])]) }
        let delete = try await id(w, "Delete")
        #expect(try await press(delete).text.contains("has to agree"))
        _ = try await s.askUser("Delete a.txt?", id: delete)
        let r = try await press(delete)
        #expect(!r.failed && r.text.contains("Delete a.txt?"), "\(r.text)")
        #expect(try await !press(id(w, "Yes, delete")).failed && asked == 1, "the page's own question belongs to it")
        let left = try await text(w)
        #expect(!left.contains("a.txt") && left.contains("b.txt"), "\(left)")
        #expect(try await press(id(w, "Delete")).failed && asked == 1, "the next file takes a yes of its own")
        await s.close()
    }
    /// A page that loads anew gives its numbers to other buttons.
    @Test func aStepIsForThePageItWasJudgedOn() async throws {
        // On a slow machine the page may have loaded anew before the step was judged. Then once more, with more time.
        for wait in [150, 1000, 5000] {
            let w = try await page("<button onclick=\"this.after('it was pressed')\">Delete</button><button onclick=\"setTimeout(()=>location.reload(),\(wait))\">Anew</button>"), loads = w.loads
            _ = try await click(w, "Anew")
            let step = Action(["do": "click", "id": try await id(w, "Delete")])
            _ = try await w.about(step)
            if w.loads != loads { await w.close(); continue }
            for _ in 0..<500 where w.loads == loads { try await Task.sleep(for: .milliseconds(20)) }
            try await w.settle()
            _ = try await w.view()
            #expect(try await w.act(step)?.contains("loaded anew") == true)
            #expect(try await !text(w).contains("it was pressed"))
            _ = try await w.about(step)
            #expect(try await w.act(step) == nil)
            #expect(try await text(w).contains("it was pressed"))
            await w.close()
            return
        }
        Issue.record("the step was never judged in time")
    }
    /// The page asks something between looking and acting. That question hasn't been judged.
    @Test func aQuestionThatComesUpLate() async throws {
        for wait in [150, 1000, 5000] { // as above
            let w = try await page("<input aria-label=Name><button onclick=\"setTimeout(()=>{if(confirm('Delete your account?'))document.body.append('it is gone')},\(wait))\">Later</button>")
            _ = try await click(w, "Later")
            let press = Action(["do": "key", "text": "return"])
            _ = try await w.about(press)
            if try await text(w).contains("Delete your account?") { await w.close(); continue }
            for _ in 0..<500 where try await !text(w).contains("Delete your account?") { try await Task.sleep(for: .milliseconds(20)) }
            #expect(try await w.act(press)?.contains("just asked something") == true)
            #expect(try await w.about(press)?.role == "dialog")
            #expect(try await text(w).contains("Delete your account?"))
            #expect(try await w.act(press) == nil)
            try await w.settle()
            #expect(try await text(w).contains("it is gone"))
            await w.close()
            return
        }
        Issue.record("the step was never judged in time")
    }
    /// WebKit draws nothing while a page asks something, and a picture of it was waited for without end.
    @Test(.timeLimit(.minutes(1))) func lookingAtAPageThatAsks() async throws {
        let w = try await page("<button onclick=\"if(confirm('Delete it?'))document.body.append('it is gone')\">Delete</button><button onclick=\"setTimeout(()=>confirm('Really?'),0)\">Later</button>"), s = Session(askedByUser: false, opener: { _ in throw Failure("nothing opens here") }, ask: { _, _ in false }, login: { _, _, _ in false })
        s.add(w)
        #expect(try await s.look().picture != nil)
        _ = try await click(w, "Delete")
        let r = try await s.look()
        #expect(r.failed && r.picture == nil && r.text.contains("Delete it?"), "\(r.text)")
        #expect(try await w.act(Action(["do": "key", "text": "escape"])) == nil)
        try await w.settle()
        #expect(try await s.look().picture != nil)
        #expect(try await !text(w).contains("it is gone"))
        // It comes up while the picture is being made, or just before.
        for _ in 0..<5 {
            async let i = try? w.picture()
            _ = try await w.act(Action(["do": "click", "id": try await id(w, "Later")]))
            _ = await i
            for _ in 0..<100 where try await !text(w).contains("Really?") { try await Task.sleep(for: .milliseconds(10)) }
            await #expect(throws: Failure.self) { try await w.picture() }
            _ = try await w.act(Action(["do": "key", "text": "escape"]))
        }
        await s.close()
    }
    /// The question comes up between the reading and the picture. Whoever looks is told what is asked, and can answer it with the very next step.
    @Test(.timeLimit(.minutes(1))) func aQuestionInTheMiddleOfALook() async throws {
        for ms in 0..<24 {
            let w = try await page("<button onclick=\"\">Plain</button><p id=o></p><script>function later(ms){setTimeout(()=>{o.textContent='answer '+confirm('Delete everything?')},ms)}</script>"), s = Session(askedByUser: false, opener: { _ in throw Failure("nothing opens here") }, ask: { _, _ in false }, login: { _, _, _ in false })
            s.add(w)
            _ = try await s.look()
            _ = await w.state("later(\(ms / 2))")
            let r = try await s.look()
            #expect(r.picture != nil || r.text.contains("Delete everything?"), "\(ms): \(r.text)")
            await s.close()
        }
    }
    /// When its process ends in the middle of a picture, nothing is asked.
    @Test(.timeLimit(.minutes(1))) func aCrashIsNoQuestion() async throws {
        let w = try await page("<p>Here</p>"), t = Task { () -> String in do { _ = try await w.picture(); return "a picture" } catch { return "\(error)" } }
        for _ in 0..<3 { await Task.yield() }
        w.webViewWebContentProcessDidTerminate(WKWebView())
        #expect(await t.value.contains("crashed"))
        await w.close()
    }
    /// What takes no keyboard leaves it where it was.
    @Test func nothingIsTypedIntoAPassword() async throws {
        let w = try await page("<input type=password id=p aria-label=Password><div role=button>Show</div><input id=n aria-label=Name><div contenteditable id=c><b>Note</b></div><script>window.__state={};setInterval(()=>__state={p:p.value,n:n.value,c:c.textContent},20)</script>")
        _ = try await click(w, "Password")
        func type(_ name: String?) async throws -> String? { try await w.act(Action(name == nil ? ["do": "type", "text": "x"] : ["do": "type", "text": "x", "id": try await id(w, name!)])) }
        #expect(try await type("Show")?.contains("can't be typed into") == true)
        #expect(try await type(nil)?.contains("off limits") == true)
        #expect(try await type("Name") == nil)
        try await Task.sleep(for: .milliseconds(80))
        let s = await w.state()
        #expect(s["p"] as? String == "" && s["n"] as? String == "x")
        await w.close()
    }
    /// A page can show dots without calling the field one for a password.
    @Test func aFieldThatShowsDotsIsForAPassword() async throws {
        let w = try await page("<form onsubmit='window.sent=1;return false'><input id=p aria-label=PIN style='-webkit-text-security:disc' value=1><input aria-label=Name></form><input id=t aria-label=Town><div style='-webkit-text-security:disc'><input type=checkbox id=b aria-label=Remember></div>")
        let s = Session(askedByUser: true, opener: { _ in w }, ask: { _, _ in false })
        s.add(w)
        for (kind, name, text) in [("set", "PIN", "9999"), ("type", "PIN", "9"), ("key", "PIN", "return"), ("key", "Name", "return")] {
            let r = try await s.act([Action(["do": kind, "id": try await id(w, name), "text": text])])
            #expect(r.failed && (r.text.contains("off limits") || r.text.contains("signing in is up to the user")), "\(kind) \(name): \(r.text)")
        }
        for (name, text) in [("Name", "Ada"), ("Town", "Lisbon"), ("Remember", "on")] { #expect(try await !s.act([Action(["do": "set", "id": try await id(w, name), "text": text])]).failed, "\(name)") }
        let now = await w.state("{p:p.value,t:t.value,b:b.checked,sent:!!window.sent}")
        #expect(now["p"] as? String == "1" && now["t"] as? String == "Lisbon" && now["b"] as? Bool == true && now["sent"] as? Bool == false, "\(now)")
        #expect(try await text(w).contains("(password)"))
        await s.close()
    }
    @Test func linksThatMustNotOpen() async throws {
        let w = try await open("links.html")
        _ = try await click(w, "Your bank")
        #expect(try await text(w).contains("off limits") && w.address.hasSuffix("links.html"))
        _ = try await click(w, "Write to us")
        #expect(try await text(w).contains("opens another app"))
        #expect(try await w.act(Action(["do": "goto", "text": "https://paypal.com"])) != nil)
        #expect(try await w.act(Action(["do": "goto", "text": "file:///etc/hosts"])) != nil)
        _ = try await click(w, "Projects in a new tab")
        #expect(w.address.hasSuffix("projects.html"))
        await w.close()
    }
    @Test func questionsFromThePage() async throws {
        let w = try await open("links.html")
        _ = try await click(w, "Rename")
        #expect(try await text(w).contains("New title?"))
        _ = try await w.act(Action(["do": "set", "id": 90_003, "text": "Fresh"]))
        _ = try await w.act(Action(["do": "click", "id": 90_001]))
        try await w.settle()
        #expect(try await text(w).contains("Page: Fresh"))
        _ = try await click(w, "Save")
        #expect(try await text(w).contains("Saved"))
        _ = try await w.act(Action(["do": "key", "text": "return"]))
        try await w.settle()
        #expect(try await text(w).contains("Page: after"))
        _ = try await click(w, "Rename") // closing with an open question must not hang or crash
        await w.close()
    }
    /// With a name that is a little off, macOS never calls a check, and says nothing.
    @Test func macOSFindsEveryCheck() {
        for s in ["webView:decidePolicyForNavigationAction:decisionHandler:", "webView:decidePolicyForNavigationResponse:decisionHandler:", "webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:", "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"] {
            #expect(WebSurface.instancesRespond(to: Selector((s))) && SignInPage.instancesRespond(to: Selector((s))), "\(s)")
        }
        for s in ["download:willPerformHTTPRedirection:newRequest:decisionHandler:", "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:", "download:didFailWithError:resumeData:", "downloadDidFinish:", "webView:navigationAction:didBecomeDownload:", "webView:navigationResponse:didBecomeDownload:",
                  "webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:", "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:", "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:", "webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:",
                  "webView:didFailProvisionalNavigation:withError:", "webView:didFailNavigation:withError:", "webViewWebContentProcessDidTerminate:"] { #expect(WebSurface.instancesRespond(to: Selector((s))), "\(s)") }
        for s in ["webView:didCommitNavigation:", "webView:didFailProvisionalNavigation:withError:", "webViewDidClose:"] { #expect(SignInPage.instancesRespond(to: Selector((s))), "\(s)") }
    }
    @Test func whatAnActionWouldDo() async throws {
        let w = try await open("links.html"), t = try await text(w)
        let coupon = try await id(w, "e.g. Coupon"), message = try await id(w, "e.g. Write a message")
        #expect(try await w.about(Action(["do": "key", "id": coupon, "text": "return"]))?.submits == "Place order")
        #expect(try await w.about(Action(["do": "set", "id": message, "text": "x"]))?.message == true)
        let r = try #require(t.range(of: #"Card number \[\d+"#, options: .regularExpression)), card = Int(t[r].filter(\.isNumber))!
        #expect(try await w.about(Action(["do": "set", "id": card, "text": "4"]))?.card == true)
        let l = try await open("login.html"), lt = try await text(l), p = try #require(lt.range(of: #"\[\d+ field = "" \(password\)"#, options: .regularExpression)), pw = Int(lt[p].filter(\.isNumber))!
        #expect(try await l.about(Action(["do": "set", "id": pw, "text": "x"]))?.secret == true)
        await w.close(); await l.close()
    }
    @Test func theTextAroundTellsCookiesFromTerms() async throws {
        let w = try await open("terms.html")
        func verdict(_ name: String, _ kind: String = "click") async throws -> Rules.Verdict {
            let a = Action(["do": kind, "id": try await id(w, name)])
            return Rules.judge(a, try await w.about(a))
        }
        #expect(try await verdict("Accept all") == .fine)
        #expect(try await verdict("Accept and join") == .ask(.agree))
        #expect(try await verdict("Replace") == .ask(.replace))
        let t = try await text(w), box = try #require(t.range(of: #"\[\d+ checkbox"#, options: .regularExpression)), a = Action(["do": "set", "id": Int(t[box].filter(\.isNumber))!, "text": "on"])
        #expect(Rules.judge(a, try await w.about(a)) == .ask(.agree))
        await w.close()
    }
    @Test func embeddedFramesAndWebComponents() async throws {
        let w = try await open("frame.html")
        #expect(try await click(w, "14:30") == nil)
        #expect(try await w.act(Action(["do": "set", "id": try await id(w, "e.g. Full name"), "text": "Ada"])) == nil)
        try await w.settle()
        #expect(try await click(w, "Book") == nil)
        #expect(try await text(w).contains("BK-7741"))
        let s = await w.state()
        #expect((s["booked"] as? [String: String]) == ["slot": "14:30", "who": "Ada"] && s["leaked"] == nil)
        // The same by place, as after a look.
        let item = try #require(try await w.view().items.first { $0.id == (try? 100_001) })
        let about = try await w.about(Action(["do": "click", "x": Double(item.rect.midX), "y": Double(item.rect.midY)]))
        #expect(about?.name == "09:00")
        await w.close()
    }
    @Test func pdfsAreReadAndSavedOnlyWhenAsked() async throws {
        var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let file = pages.appendingPathComponent("report.pdf"), c = try #require(CGContext(file as CFURL, mediaBox: &box, nil))
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: folder) }
        c.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        NSAttributedString(string: "Total 5,261", attributes: [.font: NSFont.systemFont(ofSize: 20)]).draw(at: NSPoint(x: 20, y: 100))
        NSGraphicsContext.restoreGraphicsState()
        c.endPDFPage(); c.closePDF()
        let w = try await open("links.html")
        _ = try await click(w, "Read the report")
        for _ in 0..<40 where try await !text(w).contains("PDF:") { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try await text(w).contains("Total 5,261"))
        #expect((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty ?? true)
        #expect(try await w.act(Action(["do": "click", "id": 90_004])) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["report.pdf"])
        await w.close()
    }
    @Test func downloadNamesStayInTheirFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(WebSurface.free("../../.zshrc", in: folder).deletingLastPathComponent().path == folder.path)
        #expect(!WebSurface.free(".hidden", in: folder).lastPathComponent.hasPrefix("."))
        try Data().write(to: folder.appendingPathComponent("a.pdf"))
        #expect(WebSurface.free("a.pdf", in: folder).lastPathComponent == "a 2.pdf")
    }
}
