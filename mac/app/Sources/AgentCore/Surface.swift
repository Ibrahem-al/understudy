import AppKit

/// The seconds that the Mac has been awake. Whatever a task may take isn't used up while the lid is closed.
package enum Awake { package static var now: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 } }

package struct Failure: Error, CustomStringConvertible { package let description: String; package init(_ s: String) { description = s } }

/// One thing the model asked for.
package struct Action {
    package let kind: String, text: String?, harmless: Bool
    package var id: Int?, x: Double?, y: Double?
    /// The user has agreed to this step, so what stands around it may not change any more.
    var guarded = false
    /// Where a drag ends, with which button, and how long a key is held.
    package let toX: Double?, toY: Double?, right: Bool, seconds: Double?
    package init(_ d: [String: Any]) {
        func number(_ k: String) -> Double? { ((d[k] as? NSNumber)?.doubleValue ?? (d[k] as? String).flatMap(Double.init)).flatMap { $0.isFinite && abs($0) < 1e9 ? $0 : nil } }
        kind = d["do"] as? String ?? ""
        // Ids begin at 1, and a 0 is meant as none, where a step can do without.
        id = number("id").flatMap { Int(exactly: $0) }.flatMap { $0 == 0 && ["scroll", "find", "wait", "goto", "key", "type"].contains(d["do"] as? String ?? "") ? nil : $0 }
        text = d["text"] as? String ?? (d["text"] as? NSNumber)?.stringValue
        (x, y) = (number("x"), number("y"))
        (toX, toY, right, seconds) = (number("to_x"), number("to_y"), d["button"] as? String == "right", number("seconds"))
        harmless = d["harmless"] as? Bool ?? false
    }
    /// What a click tells a page that has asked for a text. With any other one a text means nothing.
    var reply: String { kind == "click" && id == 90_001 ? text ?? "" : "" }
    package var described: String { ([kind] + [id.map { "[\($0)]" }, text.map { "\"\($0.prefix(60))\"" }, x.map { "\(Int($0)),\(Int(y ?? 0))" }].compactMap { $0 }).joined(separator: " ") }
}

/// What an action would press or fill in.
package struct Control: Equatable {
    package var role = "", name = "", secret = false, card = false, message = false
    /// The button that Return would press here.
    package var submits: String?
    /// The app doesn't say which button that is, and this is the one that it may be.
    package var isGuess = false
    /// The text of the box or dialog it is in. "Accept" alone doesn't tell cookies from a contract.
    package var around = ""
    /// Whether that is a dialog.
    package var isInDialog = false
    /// Whether it was on show when the window was last marked, so that the step after that hasn't brought it up.
    package var isOld = false
    /// What the page says its language is, such as "de".
    package var language = ""
    package init(role: String = "", name: String = "", secret: Bool = false, card: Bool = false, message: Bool = false, submits: String? = nil, around: String = "", isInDialog: Bool = false, language: String = "") {
        (self.role, self.name, self.secret, self.card, self.message, self.submits, self.around, self.isInDialog, self.language) = (role, name, secret, card, message, submits, around, isInDialog, language)
    }
}

package struct Item { package let id: Int, rect: CGRect, named: Bool }
package struct View { package var lines: [String] = [], items: [Item] = []
    package init(lines: [String] = [], items: [Item] = []) { (self.lines, self.items) = (lines, items) }
    /// How much there is to read, besides the address.
    var letters: Int { lines.dropFirst().reduce(0) { $0 + $1.count } }
}

/// What became of the field that had the keyboard: there was none to leave, it was left, or that brought up a question of the page.
package enum Left { case nothing, field, question }

/// A web page or a hidden app window that can be read as text and acted on.
package protocol Surface: AnyObject, Sendable {
    /// The site or app, in words the user knows.
    var place: String { get async }
    /// The address, for a page the user could open too.
    var link: String? { get async }
    func view() async throws -> View
    /// Returns once the content has stopped changing, or after a short limit.
    func settle() async throws
    func about(_ a: Action) async throws -> Control?
    /// The text of the smallest box around it that says more than the control itself, such as the row of a list. A list that is drawn anew can use
    /// the same button for another row, and then only this tells.
    func row(_ a: Action) async throws -> String
    /// In the user's own app: what a drag ends on, or what the thing is that a step opens in the Finder.
    func under(_ a: Action) async throws -> (isDrop: Bool, text: String)?
    /// Remembers what is on show, for `Control.isOld`, and gives all of its text, also what one has to scroll to.
    func mark() async throws -> View
    /// Nothing more is pressed from here on, also not by an action that is under way. Comes before `close`, which can take a while.
    func halt()
    /// nil when it worked, otherwise what went wrong, in words the model can use.
    func act(_ a: Action) async throws -> String?
    /// The field that has the keyboard is left, as it will be when `a` is done, so that the user is asked about what will really be there.
    func leaveField(for a: Action) async throws -> Left
    /// Where a text is in all of it, also out of view, or nil when this can't be told here.
    func find(_ text: String) async throws -> String?
    func picture() async throws -> CGImage
    /// Where in the picture the control with this number is, or nil when it isn't what one sees at that place: scrolled out of sight, or behind something.
    func spot(_ a: Action) async throws -> CGRect?
    func close() async
    /// Shows another page in the same window. False when this can't, such as for an app.
    func go(to url: URL) async -> Bool
    /// The same for a window with the user's login, on the same site.
    func goSignedIn(to url: URL) async -> Bool
    /// The page to come back to, when the user's login has ended here and they have to sign in again.
    var signedOut: URL? { get async }
    /// How many pages this has shown. The numbers of controls start anew with each.
    var loads: Int { get async }
    /// A Mac app, where shortcuts do things and not everything can be recognized.
    var isApp: Bool { get }
    /// The user's own app, in front of them.
    var isTheirApp: Bool { get }
    /// Asks an app to quit, so nothing unsaved is lost. Returns what it asks back, if it stays open for that.
    func leave() async -> String?
    /// What an agent should know that has just opened this.
    var hint: String { get }
    /// Saves an app's file if anything was done, and makes sure of it. Returns what went wrong.
    func save() async -> String?
    /// The window, if it is on the user's screen, where only the agent's own app can take a picture of it.
    var shot: (window: Int, size: CGSize)? { get async }
    var isOnScreen: Bool { get }
}
package extension Surface {
    func under(_: Action) async throws -> (isDrop: Bool, text: String)? { nil }
    func row(_: Action) async throws -> String { "" }
    func mark() async throws -> View { try await view() }
    func find(_: String) async throws -> String? { nil }
    func spot(_: Action) async throws -> CGRect? { nil }
    func halt() {}
    func leaveField(for _: Action) async throws -> Left { .nothing }
    func go(to _: URL) async -> Bool { false }
    func goSignedIn(to _: URL) async -> Bool { false }
    var signedOut: URL? { get async { nil } }
    var loads: Int { get async { 0 } }
    var isApp: Bool { false }
    var isTheirApp: Bool { false }
    func leave() async -> String? { nil }
    var hint: String { "" }
    func save() async -> String? { "this can't be saved" }
    var shot: (window: Int, size: CGSize)? { get async { nil } }
    var isOnScreen: Bool { false }
}

package enum Picture {
    /// What is around a control, with the control marked, for the user who is asked about it. As a small PNG.
    package static func about(_ r: CGRect, in image: CGImage) -> Data? {
        let w = CGFloat(image.width), h = CGFloat(image.height), wide = min(max(356, r.width + 70), w).rounded(), high = min(wide * 126 / 178, h).rounded()
        guard r.width > 2, r.height > 2, r.midX > 0, r.midY > 0, r.midX < w, r.midY < h else { return nil }
        // More of what is above it: that is usually what it is about.
        let part = CGRect(x: min(max(r.midX - wide / 2, 0), w - wide).rounded(), y: min(max(r.midY - high * 0.64, 0), h - high).rounded(), width: wide, height: high)
        guard let cut = image.cropping(to: part), let c = CGContext(data: nil, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        c.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        let mark = CGRect(x: r.minX - part.minX, y: part.maxY - r.maxY, width: r.width, height: r.height).insetBy(dx: -6, dy: -6)
        c.setStrokeColor(CGColor(srgbRed: 0.88, green: 0.54, blue: 0, alpha: 1))
        c.setLineWidth(5)
        c.addPath(CGPath(roundedRect: mark, cornerWidth: min(10, mark.height / 2), cornerHeight: min(10, mark.height / 2), transform: nil))
        c.strokePath()
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
    /// The picture with each control's number drawn on it, as a JPEG.
    package static func marked(_ image: CGImage, _ items: [Item]) -> Data? {
        let w = image.width, h = image.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        for i in items where i.rect.width > 2 && i.rect.maxX > 0 && i.rect.maxY > 0 && Int(i.rect.minX) < w && Int(i.rect.minY) < h && (!i.named || items.count <= 40) {
            let r = CGRect(x: i.rect.minX, y: CGFloat(h) - i.rect.maxY, width: i.rect.width, height: i.rect.height)
            NSColor.systemRed.setStroke()
            NSBezierPath(rect: r).stroke()
            let label = NSAttributedString(string: " \(i.id) ", attributes: [.font: NSFont.boldSystemFont(ofSize: 11), .foregroundColor: NSColor.white, .backgroundColor: NSColor.systemRed])
            label.draw(at: CGPoint(x: r.minX, y: min(r.maxY, CGFloat(h) - 14)))
        }
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) }
    }
}
