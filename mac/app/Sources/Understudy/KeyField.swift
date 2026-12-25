import AgentCore
import AppKit

/// What the user's tasks cost and with which key: the one place where they put in their Anthropic API key. It goes from the field into the Keychain, once for this app
/// and once for the voice, which reads its own. Nothing shows it again.
extension Engine {
    /// What Claude has cost this month and today, in dollars.
    struct Spent: Equatable {
        var month = 0.0, day = 0.0
        init(month: Double = 0, day: Double = 0) { (self.month, self.day) = (month, day) }
        init(_ p: Purse) async { (month, day) = (await p.thisMonth, await p.today) }
    }
    func costs(spent: Spent) -> [Page.Row] {
        let s = settings, isThere = ApiKey.isThere
        let text = switch keyWorks {
        case _ where !isThere: "Without one only sites and apps open by name. You make it at platform.claude.com."
        case true?: "In your Keychain, and Anthropic accepts it."
        case false?: "Anthropic doesn’t accept this key. Paste another one."
        case nil: keyProblem.isEmpty ? "In your Keychain. Your tasks are paid with it." : keyProblem
        }
        func list(_ now: Double, _ all: [Double], _ tag: (Double) -> Page.Tag) -> (title: String, acts: [Page.Act], now: Int?) {
            let all = Set(all + [now]).sorted()
            return (Purse.dollars(now), all.map { .init(title: Purse.dollars($0), tag: tag($0)) }, all.firstIndex(of: now))
        }
        return [
            .init(id: "claude key", mark: isThere && keyWorks == false ? .bad : .none, title: "Anthropic API key", text: text,
                  acts: (isThere ? [.init(title: "Check", tag: .checkKey)] : []) + [.init(title: isThere ? "Replace…" : "Paste key…", tag: .key)]),
            .init(id: "spent", title: String(format: "$%.2f so far this month, $%.2f of it today", spent.month, spent.day), text: "Your own tasks and talking cost something. What agents do themselves is free here."),
            .init(id: "day", title: "At most in a day", text: "Then your tasks stop until tomorrow.", list: list(s.dayLimit, [1, 2, 5, 10, 20, 50]) { .dayLimit($0) }),
            .init(id: "month", title: "At most in a month", text: "Then they stop until the next one.", list: list(s.monthLimit, [10, 25, 50, 100, 150, 200, 300]) { .monthLimit($0) }),
        ]
    }
    /// Whether Anthropic takes the key that is saved. It costs nothing.
    func checkKey(then done: @escaping () -> Void) {
        Task {
            do { (keyWorks, keyProblem) = (try await connect().isAccepted(), "") } catch { (keyWorks, keyProblem) = (nil, error is URLError ? "Anthropic can’t be reached right now." : "\(error)") }
            done()
        }
    }

    /// Asks in a sheet of the window. What is wrong with it is said there, and the field stays.
    func askForKey(in window: NSWindow, _ problem: String = "", then done: @escaping () -> Void) {
        let a = NSAlert(), field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        (a.messageText, a.informativeText) = ("Your Anthropic API key", problem.isEmpty ? "It begins with sk-ant-. It stays in this Mac’s Keychain and is only sent to Anthropic." : problem)
        field.placeholderString = "sk-ant-…"
        a.accessoryView = field
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Make a Key…")
        a.window.initialFirstResponder = field
        a.beginSheetModal(for: window) { [weak self] pressed in
            let pasted = field.stringValue
            field.stringValue = ""
            guard pressed != .alertThirdButtonReturn else { NSWorkspace.shared.open(URL(string: "https://platform.claude.com/settings/keys")!); return }
            guard let self, pressed == .alertFirstButtonReturn else { return }
            func again(_ why: String) { DispatchQueue.main.async { self.askForKey(in: window, why, then: done) } }
            guard let key = ApiKey.cleaned(pasted) else { return again("That doesn’t look like a key of Anthropic’s. It begins with sk-ant- and has no spaces in it.") }
            Task {
                // Without internet it is saved all the same, and the first task shows it.
                let works = try? await Claude(purse: self.purse, key: key).isAccepted()
                if works == false { return again("Anthropic doesn’t accept this key. Copy it once more, or make a new one.") }
                do {
                    try self.keep(key: key)
                    Self.clearClipboard(holding: key)
                    self.keyWorks = works
                    done()
                } catch { again("\(error)") }
            }
        }
    }

    static func clearClipboard(holding key: String, on pasteboard: NSPasteboard = .general) {
        guard let current = pasteboard.string(forType: .string), ApiKey.cleaned(current) == key else { return }
        pasteboard.clearContents()
    }

    private func keep(key: String) throws {
        try ApiKey.save(key)
        forgetKey()
        guard Home.test == nil, let voice = Self.voiceApp?.executableURL else { return }
        // Through its standard input, so it never shows up in a list of programs.
        let p = Process(), input = Pipe()
        (p.executableURL, p.arguments, p.environment) = (voice, ["--set-key"], Helper.environment())
        (p.standardInput, p.standardOutput, p.standardError) = (input, FileHandle.nullDevice, FileHandle.nullDevice)
        try p.run()
        try input.fileHandleForWriting.write(contentsOf: Data(key.utf8))
        try input.fileHandleForWriting.close()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure("Typed tasks have the key now, but the voice couldn’t save it. Try it once more.") }
    }
}
