import AppKit
import TalkCore

/// The app's one window: a circle that shows who is talking, the words, and a button.
@MainActor final class TalkWindow: NSWindow {
    private let orb = Orb(), status = NSTextField(labelWithString: ""), words = NSTextField(wrappingLabelWithString: ""), source = NSTextField(labelWithString: "")
    private let problem = NSTextField(wrappingLabelWithString: ""), button = NSButton(title: "Start talking", target: nil, action: nil), gear = NSButton(), saving = NSButton(title: "", target: nil, action: nil)
    private var recording = false
    private var settings: SettingsPanel?
    private let calls: Calls
    /// `pictured`: only for `picture`, which has no call.
    private var pictured: Calls.Look? { didSet { show() } }
    private var look: Calls.Look { pictured ?? calls.look }

    init(_ calls: Calls) {
        self.calls = calls
        super.init(contentRect: NSRect(x: 0, y: 0, width: 380, height: 500), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Talk Back"; titlebarAppearsTransparent = true; titleVisibility = .hidden; isMovableByWindowBackground = true; isReleasedWhenClosed = false
        setFrameAutosaveName("Talk Back"); if frame.origin == .zero { center() }

        status.font = .systemFont(ofSize: 20, weight: .semibold)
        words.font = .systemFont(ofSize: 14); words.textColor = .secondaryLabelColor; words.alignment = .center; words.maximumNumberOfLines = 5; words.lineBreakMode = .byTruncatingHead
        words.cell?.truncatesLastVisibleLine = true
        source.font = .systemFont(ofSize: 11, weight: .medium); source.textColor = .tertiaryLabelColor
        problem.font = .systemFont(ofSize: 12); problem.textColor = .systemOrange; problem.alignment = .center; problem.maximumNumberOfLines = 3
        button.bezelStyle = .glass; button.controlSize = .extraLarge; button.keyEquivalent = "\r"; button.target = self; button.action = #selector(toggle)
        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings"); gear.isBordered = false; gear.target = self; gear.action = #selector(openSettings); gear.contentTintColor = .secondaryLabelColor

        saving.isBordered = false; saving.font = .systemFont(ofSize: 11); saving.contentTintColor = .secondaryLabelColor; saving.target = self; saving.action = #selector(showTranscripts); saving.toolTip = "Show the transcripts in the Finder"

        let v = NSVisualEffectView(); v.material = .underWindowBackground; contentView = v
        for x in [orb, status, words, source, problem, button, gear, saving] as [NSView] { x.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(x) }
        NSLayoutConstraint.activate([
            orb.centerXAnchor.constraint(equalTo: v.centerXAnchor), orb.topAnchor.constraint(equalTo: v.topAnchor, constant: 52), orb.widthAnchor.constraint(equalToConstant: 180), orb.heightAnchor.constraint(equalToConstant: 180),
            status.centerXAnchor.constraint(equalTo: v.centerXAnchor), status.topAnchor.constraint(equalTo: orb.bottomAnchor, constant: 18),
            source.centerXAnchor.constraint(equalTo: v.centerXAnchor), source.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 3),
            words.topAnchor.constraint(equalTo: source.bottomAnchor, constant: 10), words.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 28), words.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -28),
            problem.leadingAnchor.constraint(equalTo: words.leadingAnchor), problem.trailingAnchor.constraint(equalTo: words.trailingAnchor), problem.bottomAnchor.constraint(equalTo: button.topAnchor, constant: -10),
            button.centerXAnchor.constraint(equalTo: v.centerXAnchor), button.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -48), saving.centerXAnchor.constraint(equalTo: v.centerXAnchor), saving.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -16), button.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
            gear.topAnchor.constraint(equalTo: v.topAnchor, constant: 10), gear.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14),
        ])
        calls.changed = { [weak self] in self?.show() }; calls.told = { [weak self] in self?.got($0) }; calls.level = { [weak self] in self?.orb.level($0) }
        show()
        if calls.isOn { words.stringValue = "Go ahead, I'm listening." }
    }

    private var was = Calls.Look.off
    private func show() {
        // Somebody may have started the call elsewhere.
        if look != was {
            if look == .starting { recording = Settings.saveSound; problem.stringValue = ""; words.stringValue = "Just a moment…" }
            if was == .starting, look == .listening { words.stringValue = "Go ahead, I'm listening." }
            if look == .finishing { words.stringValue = "" }
            was = look
        }
        status.stringValue = switch look { case .off: "Ready"; case .starting: "Getting ready…"; case .finishing: Settings.saveTranscripts ? "Finishing the transcript…" : "Ending…"; case .listening: "Listening"; case .thinking: "Thinking"; case .speaking: "Speaking"; case .resting: "Working, microphone off" }
        button.title = look == .off ? "Start talking" : "End"
        button.isEnabled = look != .starting && look != .finishing
        let color: NSColor = switch look { case .off, .starting, .listening, .finishing, .resting: .systemTeal; case .thinking: .systemIndigo; case .speaking: .systemPurple }
        orb.set(color, busy: [.thinking, .starting, .finishing].contains(look))
        orb.alphaValue = look == .off ? 0.55 : 1
        if look == .off { words.stringValue = "Press Start talking, then just talk.\nYou can interrupt at any time." }
        let sound = look == .off || look == .starting ? Settings.saveSound : recording
        saving.title = sound ? (look == .off ? "Calls are recorded with sound on this Mac. Show" : "● Recording the sound of this call. Show")
            : Settings.saveTranscripts ? (look == .off ? "Transcripts are saved on this Mac. Show" : "Saving a transcript on this Mac. Show") : "Transcripts are off"
        saving.contentTintColor = sound ? .systemRed : .secondaryLabelColor
        if look != .speaking { source.stringValue = " " }
    }

    private var testFolder: URL?
    func test(_ folder: URL, seconds: Double) { testFolder = folder; toggle(); Task { try? await Task.sleep(for: .seconds(seconds)); calls.finish() } }

    @objc private func toggle() { if calls.isOn { calls.finish() } else { calls.start(test: testFolder) } }

    private func got(_ e: Conversation.Event) {
        switch e {
        case .hearing(let t): if look == .listening { words.stringValue = "“\(t)”" }
        case .user(let t): words.stringValue = t.hasPrefix("Person ") || t.hasPrefix("Someone: ") ? t : "“\(t)”"; problem.stringValue = ""
        case .speaking(let s): source.stringValue = s.map { $0 == .haiku ? "Answer from Claude Haiku (online)" : "On this Mac" } ?? " "
        case .agent(let t, _): words.stringValue = t
        case .problem(let p): problem.stringValue = p
        case .listening, .interrupted, .thinking, .carriedOn, .answered, .said, .dropped, .notMeant, .task, .saying, .nobody, .goodbye, .rest, .resting, .awake, .over: break
        }
    }

    @objc func showTranscripts() { CallTranscript.showFolder() }

    static func picture(into folder: URL) {
        NSApp.appearance = NSAppearance(named: .aqua)
        let none = Calls(), idle = TalkWindow(none), busy = TalkWindow(none), taped = TalkWindow(none), panel = SettingsPanel(changed: {})
        busy.pictured = .listening; busy.words.stringValue = "Person 1: What should we cook tonight?\nPerson 2: Something quick, I'm hungry already."
        taped.recording = true; taped.pictured = .listening
        for (name, w) in [("idle", idle), ("listening", busy), ("recording", taped), ("settings", panel)] as [(String, NSWindow)] {
            let v = w.contentView!; v.layoutSubtreeIfNeeded(); let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name + ".png"))
        }
    }

    @objc func openSettings() {
        settings = SettingsPanel(changed: { [weak self] in
            if !Settings.saveSound { self?.recording = false }
            self?.show()
            self?.calls.settings()
        })
        beginSheet(settings!)
    }
}

/// A soft circle that grows with the sound of your voice.
@MainActor final class Orb: NSView {
    private let disc = CAGradientLayer(), ring = CALayer()
    private var color = NSColor.tertiaryLabelColor

    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        disc.type = .radial; disc.startPoint = CGPoint(x: 0.38, y: 0.68); disc.endPoint = CGPoint(x: 1.05, y: -0.05)
        layer!.addSublayer(ring); layer!.addSublayer(disc)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        ring.frame = bounds.insetBy(dx: 14, dy: 14); disc.frame = bounds.insetBy(dx: 30, dy: 30)
        ring.cornerRadius = ring.bounds.width / 2; disc.cornerRadius = disc.bounds.width / 2
    }
    override func updateLayer() { paint() }
    override var wantsUpdateLayer: Bool { true }

    func set(_ c: NSColor, busy: Bool) {
        color = c; needsDisplay = true
        disc.removeAnimation(forKey: "busy")
        if busy, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let a = CABasicAnimation(keyPath: "transform.scale"); a.fromValue = 0.94; a.toValue = 1.04; a.duration = 0.7; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); disc.add(a, forKey: "busy")
        }
        if busy { level(0) }
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            disc.colors = [color.blended(withFraction: 0.45, of: .white)?.cgColor ?? color.cgColor, color.cgColor]
            ring.backgroundColor = color.withAlphaComponent(0.18).cgColor
        }
    }

    func level(_ v: Float) {
        let s = 1 + CGFloat(min(1, v * 3)) * 0.22
        CATransaction.begin(); CATransaction.setAnimationDuration(0.12); ring.transform = CATransform3DMakeScale(s, s, 1); CATransaction.commit()
    }
}

@MainActor final class SettingsPanel: NSPanel {
    private let ask = NSButton(checkboxWithTitle: "Ask Claude Haiku the harder questions", target: nil, action: nil), key = NSSecureTextField(), voice = NSPopUpButton(), listens = NSPopUpButton(), quiet = NSButton(checkboxWithTitle: "In a group, answer only when spoken to", target: nil, action: nil), closer = NSButton(checkboxWithTitle: "Let Claude Haiku tell who is spoken to", target: nil, action: nil), closerNote = NSTextField(wrappingLabelWithString: "In a group, questions, requests and what is said after its answers then go to Anthropic as text, with the few lines before them, even if they were meant for somebody else."), tasks = NSButton(checkboxWithTitle: "Hand spoken tasks to Understudy", target: nil, action: nil), record = NSButton(checkboxWithTitle: "Save a transcript of each call on this Mac", target: nil, action: nil), recordNote = NSTextField(wrappingLabelWithString: "Text only, no sound. It holds what everyone near the microphone said, so tell them.")
    private let tape = NSButton(checkboxWithTitle: "Save the sound of each call too", target: nil, action: nil), tapeNote = NSTextField(wrappingLabelWithString: "To find out why something was misheard. Ask everyone in the room first. The sound stays on this Mac, beside the transcripts."), trash = NSButton(title: "", target: nil, action: nil)
    private let note = NSTextField(wrappingLabelWithString: "")
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 250), styleMask: [.titled], backing: .buffered, defer: false)
        record.state = Settings.saveTranscripts ? .on : .off; recordNote.font = .systemFont(ofSize: 11); recordNote.textColor = .secondaryLabelColor
        tape.state = Settings.saveSound ? .on : .off; tapeNote.font = .systemFont(ofSize: 11); tapeNote.textColor = .secondaryLabelColor
        trash.controlSize = .small; trash.bezelStyle = .rounded; trash.target = self; trash.action = #selector(throwAway); count()
        ask.state = Settings.askHaiku ? .on : .off; quiet.state = Settings.onlyWhenSpokenTo ? .on : .off
        quiet.toolTip = "When people talk with each other, it stays quiet. Say “Talk Back” to be sure it answers. Alone with it, nothing changes."
        closer.state = Settings.closerLook ? .on : .off; closerNote.font = .systemFont(ofSize: 11); closerNote.textColor = .secondaryLabelColor
        tasks.state = Settings.spokenTasks ? .on : .off
        tasks.toolTip = "Ask for something on the web or in an app, like “find out when the museum opens”, and Understudy does it. For a file of yours, say its name: this Mac looks for it and asks whether it's the right one. Understudy has to be running and allow this, and Claude Haiku has to be on. Steps that need an okay are only answered on the screen."
        key.placeholderString = KeyStore.load() == nil ? "Anthropic API key" : "Key saved. Paste a new one to replace it."
        note.stringValue = "When it's on, the words of a harder question and the recent conversation go to Anthropic. Your voice never does. Most small talk stays on this Mac. Switch it off and everything runs on this Mac, with weaker answers."
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        let names = Self.voices(); voice.addItems(withTitles: names); voice.selectItem(withTitle: Settings.voice)
        let choices = KeepListening.choices
        listens.addItems(withTitles: choices.map { $0 < 60 ? "\($0) seconds" : $0 == 60 ? "1 minute" : "\($0 / 60) minutes" })
        listens.selectItem(at: choices.firstIndex(of: Int(Settings.listensFor)) ?? 1)
        let done = NSButton(title: "Done", target: self, action: #selector(save)); done.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(dismiss)); cancel.keyEquivalent = "\u{1b}"
        let voiceRow = NSStackView(views: [NSTextField(labelWithString: "Voice"), voice]), listensRow = NSStackView(views: [NSTextField(labelWithString: "Keeps listening after a task"), listens]), buttons = NSStackView(views: [cancel, done])
        let s = NSStackView(views: [voiceRow, listensRow, ask, key, note, quiet, closer, closerNote, tasks, record, recordNote, tape, tapeNote, trash, buttons]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 12; s.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 18, right: 20)
        s.translatesAutoresizingMaskIntoConstraints = false; contentView = NSView(); contentView!.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: contentView!.topAnchor), s.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor), s.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor), s.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            s.widthAnchor.constraint(equalToConstant: 360), key.widthAnchor.constraint(equalToConstant: 320), note.widthAnchor.constraint(equalToConstant: 320), closerNote.widthAnchor.constraint(equalToConstant: 320), recordNote.widthAnchor.constraint(equalToConstant: 320), tapeNote.widthAnchor.constraint(equalToConstant: 320), buttons.trailingAnchor.constraint(equalTo: s.trailingAnchor, constant: -20),
        ])
    }

    private static func voices() -> [String] {
        let folder = Bundle.main.url(forResource: "Models", withExtension: nil)?.appendingPathComponent("voices")
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []).filter { $0.hasSuffix(".safetensors") && !$0.hasPrefix("default") }.map { String($0.dropLast(12)) }.sorted()
    }

    @objc private func save() {
        if !key.stringValue.isEmpty, !KeyStore.save(key.stringValue) { note.stringValue = "The key couldn't be saved in the keychain."; note.textColor = .systemOrange; return }
        Settings.askHaiku = ask.state == .on; Settings.onlyWhenSpokenTo = quiet.state == .on; Settings.closerLook = closer.state == .on; Settings.spokenTasks = tasks.state == .on; Settings.saveTranscripts = record.state == .on; Settings.saveSound = tape.state == .on
        if let v = voice.titleOfSelectedItem { Settings.voice = v }
        if KeepListening.choices.indices.contains(listens.indexOfSelectedItem) { Settings.listensFor = Double(KeepListening.choices[listens.indexOfSelectedItem]) }
        dismiss(); changed()
    }
    private func count() { let n = CallSound.saved().count; trash.title = n == 0 ? "No saved sound" : "Move the sound of \(n) call\(n == 1 ? "" : "s") to the Trash"; trash.isEnabled = n > 0 }
    @objc private func throwAway() { for f in CallSound.saved() { try? FileManager.default.trashItem(at: f, resultingItemURL: nil) }; count() }
    @objc private func dismiss() { sheetParent?.endSheet(self) }
}
