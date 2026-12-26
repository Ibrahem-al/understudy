import AgentCore
import AppKit
import Carbon.HIToolbox

/// One task in the list, with its buttons. It changes in place, so a click isn't lost when the text changes under it.
@MainActor
private final class TaskRow: NSView {
    enum Press { case up, down, add, pause, resume, stop }
    private static let all: [(Press, String, String)] = [(.up, "chevron.up", "Do this earlier"), (.down, "chevron.down", "Do this later"), (.add, "text.bubble", "Add something or change it"), (.pause, "pause.fill", "Pause"), (.resume, "play.fill", "Go on"), (.stop, "stop.fill", "Stop")]
    private let title = Look.label("", 15, .semibold), status = Look.label("", 13, .regular, Look.grey), ring = Ring(15), mark = Look.icon("line.3.horizontal", 12, Look.grey)
    private var buttons: [(Press, NSButton)] = [], line: TaskLine?, isInside = false
    private let pressed: (Press, TaskLine) -> Void

    init(_ pressed: @escaping (Press, TaskLine) -> Void) {
        self.pressed = pressed
        super.init(frame: .zero)
        let texts = NSStackView(views: [title, status]), marks = NSStackView(views: [ring, mark]), top = NSBox()
        (texts.orientation, texts.alignment, texts.spacing) = (.vertical, .leading, 1)
        for (p, symbol, what) in Self.all { buttons.append((p, ShapeButton(what, [.up, .down, .add].contains(p) ? .bare : .soft, symbol: symbol, height: 32) { [weak self] in if let self, let line { self.pressed(p, line) } })) }
        let row = NSStackView(views: [marks, texts, Look.gap()] + buttons.map(\.1))
        row.spacing = 8
        row.setCustomSpacing(12, after: marks)
        (top.boxType, top.borderWidth, top.fillColor) = (.custom, 0, Look.line)
        for v in [row, top] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v); NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: leadingAnchor), v.trailingAnchor.constraint(equalTo: trailingAnchor)]) }
        NSLayoutConstraint.activate([
            row.centerYAnchor.constraint(equalTo: centerYAnchor), marks.widthAnchor.constraint(equalToConstant: 16), heightAnchor.constraint(equalToConstant: 57),
            top.topAnchor.constraint(equalTo: topAnchor), top.heightAnchor.constraint(equalToConstant: 1),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    func show(_ l: TaskLine) {
        guard l != line else { return }
        if l.status != line?.status { ring.steps += 1 }
        line = l
        (title.stringValue, status.stringValue, title.toolTip) = (l.title, l.status, l.title)
        status.textColor = l.state == .asking ? Look.amber : Look.grey
        (ring.isHidden, mark.isHidden) = (l.state != .working, l.state == .working)
        mark.image = NSImage(systemSymbolName: l.state == .asking ? "exclamationmark.circle" : l.state == .paused ? "pause.fill" : "line.3.horizontal", accessibilityDescription: nil)
        mark.contentTintColor = l.state == .asking ? Look.amber : Look.grey
        arrange()
        // What only shows under the pointer is always there for VoiceOver.
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(l.title). \(l.status)")
        setAccessibilityCustomActions(Self.all.filter { can($0.0, l) }.map { p, _, what in NSAccessibilityCustomAction(name: what) { [weak self] in self?.pressed(p, l); return true } })
    }
    private func can(_ p: Press, _ l: TaskLine) -> Bool { switch p { case .up: l.canGoUp; case .down: l.canGoDown; case .add: l.byUser; case .pause: l.state != .paused && l.state != .asking; case .resume: l.state == .paused; case .stop: true } }
    /// Moving and changing it come up under the pointer, so that the list stays easy to read.
    private func arrange() { if let l = line { for (p, b) in buttons { b.isHidden = !can(p, l) || [.up, .down, .add].contains(p) && !isInside } } }
    override func mouseEntered(with _: NSEvent) { isInside = true; arrange() }
    override func mouseExited(with _: NSEvent) { isInside = false; arrange() }
}

/// What the shortcut opens at the notch: the call, a field to type into, and the tasks. The app you were in stays active behind it.
@MainActor
final class CommandBox: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ r: NSRect, to _: NSScreen?) -> NSRect { r }
    }
    /// What was typed, and the task it belongs to, if it adds to one.
    var entered: (String, _ to: Int?) -> Void = { _, _ in }, opened: () -> Void = {}
    /// Set together, all for the list. `move` counts places in line from 1.
    var lines: () -> [TaskLine] = { [] }, canContinue: (Int) -> Bool = { _ in false }, move: (Int, _ by: Int) -> Void = { _, _ in }, pause: (Int, Bool) -> Void = { _, _ in }, stop: (Int) -> Void = { _ in }, stopAll: () -> Void = {}
    private var rows: [Int: TaskRow] = [:], order: [Int] = [], adding: TaskLine?
    private let list = NSStackView(), more = Look.label("", 13, .regular, Look.grey)
    private static let most = 6
    private var usual: String { call == nil ? "What should I do?" : "Or type it" }
    /// Somebody is talking and the microphone is on, or may be.
    private var isTalking: Bool { call?.isOpen == true }
    /// They have begun to type in this call.
    private var hasTyped = false
    /// Earlier tasks, newest first, for the up arrow.
    var earlier: () -> [String] = { [] }
    private let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: Look.width, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Tells when all of its text is replaced at once, as by typing over what is selected when the box opens.
    private final class Field: NSTextField, NSTextViewDelegate {
        var isReplaced: () -> Void = {}
        @objc(textView:shouldChangeTextInRange:replacementString:)
        func textView(_ v: NSTextView, shouldChangeTextIn r: NSRange, replacementString _: String?) -> Bool {
            if r.length > 0, r.length == (v.string as NSString).length { isReplaced() }
            return true
        }
    }
    private let field = Field(), flat: Bool
    /// The box was opened again with a correction still in it, or the task it belonged to has ended.
    private var isOld = false, isEnded = false
    /// Which task the field is adding to, or that the task ended before the edit was sent.
    private let target = Look.label("", 13, .medium, Look.grey)
    /// The upper line, left and right of the notch: what it does, and what the user can do.
    private let micro = Look.icon("microphone.fill", 13, Look.blue, "Microphone"), voice = Wave(5, 14, Look.green, thick: 3, space: 3, words: "speaking"), ring = Ring(14), state = Look.label("", 13, .semibold), key = NSStackView(), hint = Look.label("", 13, .medium, Look.grey)
    /// The call, when one is on: the words it heard and what it says.
    private let wave = Wave(36, 44, Look.blue), heard = Look.label("", 23, .semibold, lines: 3, width: Look.width - 2 * Look.side), said = Look.label("", 23, .semibold, lines: 8, width: Look.width - 2 * Look.side)
    private var head: NSLayoutConstraint?, shape: Shape?, call: Call?, problem = "", showsList = true
    /// Under the list: what doesn't fit, and the way to end all of it.
    private lazy var foot = NSStackView(views: [more, Look.gap(), ShapeButton("Stop all", .soft, height: 28) { [weak self] in self?.stopAll() }])
    private lazy var tasks = TapView { [weak self] in guard let self else { return }; showsList.toggle(); update() }
    private let tasksText = Look.label("", 13, .medium, Look.grey)
    /// Something stands in the field that they have typed, or taken from before, while a call is on.
    var typing: () -> Void = {}
    /// Closed by the user, and not because something else came to the front.
    var closed: () -> Void = {}
    var isOpen: Bool { panel.isVisible }
    func owns(_ w: NSWindow) -> Bool { w === panel }
    var frame: NSRect? { panel.isVisible ? panel.frame : nil }
    /// It has another size or place now.
    var moved: () -> Void = {}
    /// The shortcut, when it can start a call.
    var talkKey: () -> String? = { nil }
    /// The button in the field, for the user's own click only.
    /// Whether macOS still has to ask the user for the microphone.
    var asks: () -> Bool = { false }
    var canTalk: () -> Bool = { false }, talk: () -> Void = {}
    private lazy var button: TalkButton = .init { [weak self] in guard let self else { return }; talk(); panel.makeFirstResponder(field) }
    var isEmpty: Bool { field.stringValue.isEmpty }
    private var back = -1

    init(flat: Bool = false) {
        self.flat = flat
        super.init()
        Neck.set(panel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.title = "New task"
        panel.delegate = self
        panel.contentView = build()
        NotificationCenter.default.addObserver(self, selector: #selector(hangAgain), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    /// A display was plugged in or out, or has another size.
    @objc private func hangAgain() {
        guard panel.isVisible, let shape, let screen = panel.screen ?? NSScreen.screens.first else { return }
        let perch = Perch(screen)
        sit(under: perch.bar)
        panel.setFrame(perch.hanging(NSSize(width: Look.width, height: ceil(shape.fittingSize.height))), display: true)
        moved()
    }

    func build() -> NSView {
        (field.isBordered, field.drawsBackground, field.focusRingType, field.delegate) = (false, false, .none, self)
        (field.font, field.textColor) = (.systemFont(ofSize: 15), .white)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setAccessibilityLabel("Task")
        field.isReplaced = { [weak self] in if let self, isOld || isEnded { add(to: nil) } }
        let back = Rounded(Look.field, 22), inside = Look.width - 2 * Look.side
        field.translatesAutoresizingMaskIntoConstraints = false
        back.addSubview(field)
        button.translatesAutoresizingMaskIntoConstraints = false
        back.addSubview(button)
        (heard.alignment, heard.maximumNumberOfLines) = (.center, 3)
        for v in [state, hint] { v.setContentCompressionResistancePriority(.required, for: .horizontal) }
        for v in [micro, voice, ring, key] as [NSView] { v.setContentHuggingPriority(.required, for: .horizontal) }
        key.spacing = 0
        let left = NSStackView(views: [micro, voice, ring, state]), right = NSStackView(views: [key, hint])
        (left.spacing, right.spacing) = (8, 8)
        let top = NSView()
        for v in [left, right] { v.translatesAutoresizingMaskIntoConstraints = false; top.addSubview(v); v.centerYAnchor.constraint(equalTo: top.centerYAnchor).isActive = true }
        tasksText.translatesAutoresizingMaskIntoConstraints = false
        tasks.addSubview(tasksText)
        (list.orientation, list.alignment, list.spacing) = (.vertical, .leading, 0)
        let waving = NSView()
        wave.translatesAutoresizingMaskIntoConstraints = false
        waving.addSubview(wave)
        self.waving = waving
        target.isHidden = true
        let all = NSStackView(views: [top, waving, heard, said, back, target, list, foot, tasks])
        (all.orientation, all.alignment, all.spacing) = (.vertical, .leading, 14)
        all.setCustomSpacing(8, after: top)
        all.setCustomSpacing(10, after: back)
        all.edgeInsets = NSEdgeInsets(top: 0, left: Look.side, bottom: 22, right: Look.side)
        let head = top.heightAnchor.constraint(equalToConstant: 37)
        self.head = head
        // The upper line keeps out of the notch, which is in its middle.
        NSLayoutConstraint.activate([
            head, top.widthAnchor.constraint(equalToConstant: inside), left.leadingAnchor.constraint(equalTo: top.leadingAnchor, constant: -6), right.trailingAnchor.constraint(equalTo: top.trailingAnchor, constant: 6),
            waving.widthAnchor.constraint(equalToConstant: inside), waving.heightAnchor.constraint(equalTo: wave.heightAnchor), wave.centerXAnchor.constraint(equalTo: waving.centerXAnchor), wave.centerYAnchor.constraint(equalTo: waving.centerYAnchor),
            back.widthAnchor.constraint(equalToConstant: inside), back.heightAnchor.constraint(equalToConstant: 44), field.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 18), field.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -8), field.centerYAnchor.constraint(equalTo: back.centerYAnchor), button.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -6), button.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            list.widthAnchor.constraint(equalToConstant: inside), target.widthAnchor.constraint(equalToConstant: inside), foot.widthAnchor.constraint(equalToConstant: inside), all.widthAnchor.constraint(equalToConstant: Look.width),
            tasks.widthAnchor.constraint(equalToConstant: inside), tasks.heightAnchor.constraint(equalToConstant: 20), tasksText.leadingAnchor.constraint(equalTo: tasks.leadingAnchor), tasksText.centerYAnchor.constraint(equalTo: tasks.centerYAnchor),
        ])
        let s = Shape(all, top: 0, bottom: 30)
        shape = s
        show(nil, "")
        update()
        return s
    }
    private var waving = NSView()

    /// What the call does. Changes in place, because words come several times a second.
    func show(_ c: Call?, _ why: String) {
        let was = isTalking, isRested = call?.isOpen == true && c?.isOpen == false
        if c?.number != call?.number { hasTyped = false }
        (call, problem) = (c, why)
        if was != isTalking { showsList = !isTalking; update() } // the words have the room while they talk
        // It has the task. The box makes room for the work, unless they are typing.
        if isRested, panel.isVisible, isEmpty, c?.problem.isEmpty != false {
            // Opened again by the ring, it is a new box and shows nothing of that call.
            for t in [heard, said] { (t.stringValue, t.isHidden) = ("", true) }
            waving.isHidden = true
            wave.hear("")
            return goAway()
        }
        func set(_ t: NSTextField, _ s: String) { if t.stringValue != s { t.stringValue = s }; if t.isHidden != s.isEmpty { t.isHidden = s.isEmpty } }
        let words = c?.heard ?? "", answer = c?.said ?? "", isSpeaking = (c?.state == .speaking || c?.state == .resting) && !answer.isEmpty
        // While it speaks, the answer is what matters, with the question small above it.
        set(heard, isSpeaking && !words.isEmpty ? "You: \(words)" : words)
        heard.font = .systemFont(ofSize: isSpeaking ? 14 : Look.size(of: words) + 2, weight: isSpeaking ? .regular : .semibold)
        (heard.textColor, heard.alignment) = (isSpeaking ? Look.grey : .white, isSpeaking ? .left : .center)
        // Why there is no call stands here too, since the notch is in the middle of the upper line.
        let isAsking = c?.state == .starting && asks()
        set(said, isSpeaking ? answer : c == nil ? why : !c!.problem.isEmpty ? c!.problem : isAsking ? "macOS asks once if \(Home.name) may use the microphone. Press Allow." : "")
        said.font = isSpeaking ? .systemFont(ofSize: Look.size(of: answer) + (answer.count <= 110 ? 2 : 0), weight: answer.count > 320 ? .regular : .semibold) : .systemFont(ofSize: 15, weight: .medium)
        waving.isHidden = c?.state != .listening && c?.state != .starting || isAsking
        wave.hear(c?.state == .listening ? words : "")
        if adding == nil { field.placeholderString = usual }
        top()
        fit()
    }
    /// How loud the user is right now.
    func hear(_ level: Double) { if panel.isVisible || flat { wave.hear(level) } }
    private func top() {
        let all = lines(), running = all.filter { $0.state == .working }.count
        let asking = all.filter { $0.state == .asking }.count, kept = all.filter { $0.state == .paused && $0.status == TaskLine.kept }.count
        let paused = all.filter { $0.state == .paused }.count - kept, waiting = all.count - running - asking - paused - kept
        let counts = [running > 0 ? "\(running) running" : nil, asking > 0 ? "\(asking) \(asking == 1 ? "needs" : "need") you" : nil,
                      waiting > 0 ? "\(waiting) waiting" : nil, paused > 0 ? "\(paused) paused" : nil, kept > 0 ? "\(kept) for later" : nil].compactMap { $0 }.joined(separator: ", ")
        let summary = asking > 0 ? "\(asking) \(asking == 1 ? "needs" : "need") you" : all.count == 1 ? counts : "\(all.count) tasks"
        state.stringValue = switch call?.state { case nil, .off: all.isEmpty ? "New task" : "Tasks"; case .starting: "Starting…"; case .listening: "Listening"; case .thinking: "Thinking…"; case .speaking: "Speaking"; case .resting: call?.said.isEmpty == false ? "Speaking" : running > 0 ? "Working" : all.isEmpty ? "Done" : "Tasks"; case .ending: "Ending…" }
        // Whatever it does: the microphone is on. Without this sign it is off.
        micro.isHidden = !isTalking
        let isSpeaking = call?.state == .speaking || call?.isOpen == false && call?.said.isEmpty == false
        let hides = isTalking || !canTalk()
        if button.isHidden, !hides { button.hold() }
        button.isHidden = hides
        (voice.isHidden, ring.isHidden) = (!isSpeaking, isSpeaking || call?.state != .thinking && (call?.isOpen != false || running == 0))
        let press = talkKey()
        let words = isTalking ? call?.state == .speaking ? "Talk over it any time" : call?.state == .thinking ? "mic off" : "ends it" : call == nil && !all.isEmpty ? summary : press == nil ? "" : call == nil && !problem.isEmpty ? "to close" : "to talk"
        hint.stringValue = words
        for v in key.arrangedSubviews { v.removeFromSuperview() }
        if let press, isTalking ? call?.state != .speaking : call != nil || all.isEmpty { key.addArrangedSubview(KeyCap(press)) }
        (key.isHidden, hint.isHidden) = (key.arrangedSubviews.isEmpty, words.isEmpty)
        tasksText.stringValue = "\(counts)  \(showsList ? "Hide" : "Show")"
        tasks.setAccessibilityLabel("\(counts). \(showsList ? "Hides" : "Shows") the tasks")
        tasks.isHidden = !isTalking || all.isEmpty
    }

    /// Shows the tasks as they are now. Called whenever something changes at the desk.
    func update() {
        guard panel.isVisible || flat || rows.isEmpty else { return }
        let all = lines(), shown = showsList ? all.prefix(Self.most) : []
        for l in shown {
            let r = rows[l.id] ?? TaskRow { [weak self] in self?.press($0, $1) }
            rows[l.id] = r
            r.show(l)
        }
        rows = rows.filter { id, _ in shown.contains { $0.id == id } }
        if order != shown.map(\.id) {
            order = shown.map(\.id)
            for v in list.arrangedSubviews { v.removeFromSuperview() }
            for r in order.compactMap({ rows[$0] }) { list.addArrangedSubview(r); r.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true }
        }
        (list.isHidden, foot.isHidden, more.stringValue) = (order.isEmpty, order.isEmpty || all.count < 2, all.count > Self.most ? "and \(all.count - Self.most) more" : "")
        if let a = adding {
            let live = all.first { $0.id == a.id }
            if live == nil, isEmpty { add(to: nil) } else {
                if let live { adding = live }
                isEnded = live == nil
                showTarget()
            }
        }
        top()
        fit()
    }
    private func fit() {
        guard let shape, panel.isVisible else { return }
        let h = ceil(shape.fittingSize.height), old = panel.frame
        guard h != old.height else { return }
        panel.setFrame(NSRect(x: old.minX, y: old.maxY - h, width: Look.width, height: h), display: true)
        panel.invalidateShadow()
        moved()
    }
    private func press(_ p: TaskRow.Press, _ l: TaskLine) {
        switch p {
        case .up: move(l.id, -1)
        case .down: move(l.id, 1)
        case .add: add(to: l)
        case .pause: pause(l.id, true)
        case .resume: pause(l.id, false)
        case .stop: stop(l.id)
        }
        panel.makeFirstResponder(field)
    }
    /// What is typed next belongs to this task, or is a task of its own again.
    func add(to l: TaskLine?) {
        (adding, isOld, isEnded) = (l, false, false)
        field.placeholderString = l.map { "Add or change: \($0.title.prefix(60))" } ?? usual
        showTarget()
        fit()
    }
    private func showTarget() {
        guard let a = adding else { target.isHidden = true; return }
        target.isHidden = false
        target.textColor = isEnded ? Look.amber : Look.grey
        target.stringValue = isEnded ? "“\(a.title.prefix(50))” ended. Return \(canContinue(a.id) ? "goes on with it" : "starts a new task")." : "For: \(a.title.prefix(60))"
    }

    /// Its upper line is as high as the menu bar, so that it stands beside the notch.
    func sit(under bar: CGFloat) { head?.constant = max(bar, 37) }
    func toggle() { panel.isVisible ? close() : open() }

    func prepare() {
        back = -1
        showsList = !isTalking
        if isEmpty { add(to: nil) }
        isOld = adding != nil
        update()
    }

    func open() {
        // At the notch of the screen the pointer is on, or at the upper edge of one without a notch.
        let p = NSEvent.mouseLocation, screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main ?? NSScreen.screens[0], perch = Perch(screen)
        sit(under: perch.bar)
        prepare()
        panel.setFrame(perch.hanging(NSSize(width: Look.width, height: ceil(shape?.fittingSize.height ?? 120))), display: true)
        panel.makeKeyAndOrderFront(nil)
        button.hold()
        update()
        shape?.grow(from: NSSize(width: max(perch.notch, 60), height: perch.bar))
        panel.makeFirstResponder(field)
        opened()
        moved()
    }
    /// What was typed stays, in case the box was closed by accident.
    func close() { panel.orderOut(nil); closed(); moved() }
    /// A page that opens for the user comes to the front. A call goes on then, and the pill shows it.
    func windowDidResignKey(_: Notification) { goAway() }
    /// A click somewhere else: closed, or during a call only out of the way.
    func clickedOutside() { if panel.isVisible { goAway() } }
    private func goAway() { if call == nil { close() } else { panel.orderOut(nil); left() } }
    /// Gone from the screen, while the call goes on.
    var left: () -> Void = {}

    func control(_: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.insertNewline(_:)):
            let t = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return true }
            let to = adding?.id
            field.stringValue = ""
            add(to: nil)
            // What comes of it is said out loud, so the call goes on without the box.
            call == nil ? close() : call?.isOpen == false || hasTyped ? goAway() : ()
            entered(t, to)
        case #selector(NSResponder.cancelOperation(_:)): adding == nil || call != nil || !isEmpty ? close() : add(to: nil) // during a call it always switches the microphone off
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            guard adding == nil else { return false }
            let list = earlier()
            back = min(max(back + (s == #selector(NSResponder.moveUp(_:)) ? 1 : -1), -1), list.count - 1)
            field.stringValue = back < 0 ? "" : list[back]
            textView.moveToEndOfDocument(nil)
            type()
        default: return false
        }
        return true
    }
    func controlTextDidChange(_: Notification) {
        if isEmpty, adding != nil { add(to: nil) }
        type()
    }
    private func type() { if call != nil, !isEmpty { hasTyped = true; typing() } }
}

/// Switches the microphone on, so only a real click counts: one that a program made carries that program's number, and VoiceOver's press is a program's too.
/// With VoiceOver the shortcut does the same.
final class TalkButton: NSView {
    private let run: () -> Void
    private var isDown = false, ready = Date.distantPast
    /// A click that was on its way to something else when the box opened must not switch the microphone on.
    func hold(_ s: Double = 0.7) { ready = Date().addingTimeInterval(s) }
    private var isInside = false { didSet { needsDisplay = true } }
    init(_ run: @escaping () -> Void) {
        self.run = run
        super.init(frame: .zero)
        let i = Look.icon("microphone.fill", 14, .white)
        i.translatesAutoresizingMaskIntoConstraints = false
        addSubview(i)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 32), heightAnchor.constraint(equalToConstant: 32), i.centerXAnchor.constraint(equalTo: centerXAnchor), i.centerYAnchor.constraint(equalTo: centerYAnchor)])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        toolTip = "Talk"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Talk")
        setAccessibilityHelp("With VoiceOver, use the shortcut")
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
    override func mouseEntered(with _: NSEvent) { isInside = true }
    override func mouseExited(with _: NSEvent) { isInside = false }
    override func mouseDown(with e: NSEvent) { isDown = Press.isReal(e.cgEvent) && Date() >= ready }
    override func mouseUp(with e: NSEvent) {
        defer { isDown = false }
        if isDown, Press.isReal(e.cgEvent), bounds.contains(convert(e.locationInWindow, from: nil)) { run() }
    }
    override func draw(_: NSRect) { (isInside ? Look.soft.blended(withFraction: 0.14, of: .white) ?? Look.soft : Look.soft).setFill(); NSBezierPath(ovalIn: bounds).fill() }
}

/// A rounded ground for a field.
final class Rounded: NSView {
    private let color: NSColor, radius: CGFloat
    init(_ c: NSColor, _ r: CGFloat) { (color, radius) = (c, r); super.init(frame: .zero) }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override func draw(_: NSRect) { color.setFill(); NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill() }
}

/// One keyboard shortcut that works in every app. It needs no permission and costs nothing while you type.
@MainActor
final class Hotkey {
    static let choices = ["option+space", "option+shift+space", "command+shift+space", "control+shift+space", "option+return"], takeBack = "control+option+escape"
    private var key: EventHotKeyRef?, handler: EventHandlerRef?
    private let id: UInt32, pressed: (_ isReal: Bool) -> Void
    init(_ id: UInt32, _ pressed: @escaping (_ isReal: Bool) -> Void) { (self.id, self.pressed) = (id, pressed) }
    func drop() { if let key { UnregisterEventHotKey(key); self.key = nil } }

    static func shown(_ s: String) -> String {
        s.split(separator: "+").map { ["option": "⌥", "shift": "⇧", "command": "⌘", "control": "⌃", "space": "Space", "return": "↩", "escape": "Esc"][String($0)] ?? $0.uppercased() }.joined()
    }

    /// The key and what is held with it, as Carbon counts them.
    private static func keys(_ s: String) -> (code: Int, mods: Int)? {
        let parts = s.split(separator: "+").map(String.init)
        guard let last = parts.last, let code = ["space": kVK_Space, "return": kVK_Return, "escape": kVK_Escape][last] else { return nil }
        let mods = parts.dropLast().reduce(0) { $0 | (["option": optionKey, "shift": shiftKey, "command": cmdKey, "control": controlKey][$1] ?? 0) }
        return mods == 0 ? nil : (code, mods)
    }
    /// Whether this key press is the shortcut `s`. It opens our box, and does nothing in the app that is in front.
    static func isIt(_ s: String, _ e: CGEvent) -> Bool {
        guard let k = keys(s) else { return false }
        let held = [(CGEventFlags.maskAlternate, optionKey), (.maskShift, shiftKey), (.maskCommand, cmdKey), (.maskControl, controlKey)].reduce(0) { e.flags.contains($1.0) ? $0 | $1.1 : $0 }
        return e.getIntegerValueField(.keyboardEventKeycode) == Int64(k.code) && held == k.mods
    }

    /// False when another app has this shortcut.
    func set(_ s: String) -> Bool {
        drop()
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, e, me in
                var which = EventHotKeyID()
                GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &which)
                return MainActor.assumeIsolated {
                    let h = Unmanaged<Hotkey>.fromOpaque(me!).takeUnretainedValue()
                    guard h.id == which.id else { return OSStatus(eventNotHandledErr) }
                    h.pressed(Press.isReal(e.flatMap(CopyEventCGEvent)?.takeRetainedValue()))
                    return noErr
                }
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        // The settings are only a file: nothing in it may make the microphone's key out of one that is used while typing.
        guard Self.choices.contains(s) || s == Self.takeBack, let (code, mods) = Self.keys(s) else { return false }
        return RegisterEventHotKey(UInt32(code), UInt32(mods), EventHotKeyID(signature: 0x5553_5459, id: id), GetApplicationEventTarget(), 0, &key) == noErr
    }
}

/// Tells a finger from a program that presses keys or clicks: what programs send carries their number.
enum Press {
    static func isReal(_ e: CGEvent?) -> Bool { e.map { $0.getIntegerValueField(.eventSourceUnixProcessID) == 0 } ?? false }
    /// Whether this press lands in a window of ours. Where one of them lets clicks through, it doesn't.
    @MainActor static func isInOurWindow(_ e: CGEvent, _ isKey: Bool) -> Bool {
        if isKey { return NSApp.keyWindow?.isVisible == true }
        // Where it was pressed, because the mouse may have moved on since. It counts from the top of the first screen, and windows from the bottom.
        let at = NSPoint(x: e.location.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - e.location.y), n = NSWindow.windowNumber(at: at, belowWindowWithWindowNumber: 0)
        return NSApp.windows.contains { $0.isVisible && $0.windowNumber == n }
    }
    /// For tests, which have no mouse.
    @MainActor static var event: () -> NSEvent? = { NSApp.currentEvent }
    /// Whether what is going on right now came from the user's own mouse or keys. A press through Accessibility has no event of its own: then there is an old one, or none.
    @MainActor static var isByHand: Bool {
        guard let e = event(), [.leftMouseDown, .leftMouseUp, .keyDown].contains(e.type) else { return false }
        return isReal(e.cgEvent) && ProcessInfo.processInfo.systemUptime - e.timestamp < 1
    }
}
