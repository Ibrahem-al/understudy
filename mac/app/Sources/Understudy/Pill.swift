import AgentCore
import AppKit

/// One thing the shape shows by itself: work, a question or a result.
struct Card: Equatable {
    /// `waits` and `held` are a question and paused work that the user has folded away.
    enum Kind: Equatable { case hidden, screen, ask, good, bad, call, waits, held }
    struct Button: Equatable {
        let title: String, tag: Tag
        var strong = false
        /// Whether it agrees to something. Then no click that was on its way may count.
        var isYes: Bool { switch tag { case .goOn, .resume, .giveHour, .settings, .yes, .link, .turnOn: true; default: false } }
    }
    enum Tag: Equatable { case stop(Int), stopAgent(String), stopAll, takeBack, giveHour(Int), goOn, resume, settings, turnOn(Int), later, link(Int), yes(Int), no(Int), copy(Int), page(Int), further(Int), furtherCutOff, show(Int), dismiss(Int), hangUp, tasks, history, unfold }
    let kind: Kind, title: String, text: String
    var detail = "", buttons: [Button] = []
    /// Work out of sight that just goes on: how many tasks there are. Then it is only a ring and this number.
    var count = 0
    /// Of a call: the microphone is off, and only the voice goes on.
    var isDeaf = false
    /// The hidden page with the button marked that a yes presses.
    var picture: Data?
    /// One line for work that goes on, several for something to read.
    var wide: Bool { [.ask, .good, .bad].contains(kind) }
    /// Only a small sign.
    var isQuiet: Bool { kind == .waits || kind == .held || kind == .hidden && count > 0 }
    /// Whether a click somewhere else closes or folds it.
    var goesAway: Bool { wide || kind == .hidden && count == 0 }
}

private final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to _: NSScreen?) -> NSRect { r }
}

/// What hangs from the notch by itself, under the menu bar: what is going on, questions and results. It never takes the keyboard, and nothing in it moves or
/// polls, so it costs no CPU. Work that needs nobody is only a ring and a number, no wider than the notch.
@MainActor
final class Pill: NSObject {
    var pressed: (Card.Tag) -> Void = { _ in }
    private(set) var cards: [Card] = []
    private let panel = PillPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true), neck = Neck()
    private var built: [(card: Card, lines: Int, view: NSView)] = [], lines = Pill.most, shape: Shape?, steps = 0
    /// The open box, which this then hangs under.
    private var box: NSRect?
    private let flat: Bool // for pictures of it: nobody can press anything there

    init(flat: Bool = false) {
        self.flat = flat
        super.init()
        Neck.set(panel)
        panel.title = Home.name
        NotificationCenter.default.addObserver(self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func owns(_ w: NSWindow) -> Bool { w === panel || neck.owns(w) }
    var isMouseInside: Bool { panel.isVisible && panel.frame.contains(NSEvent.mouseLocation) }

    func show(_ all: [Card], under new: NSRect? = nil) {
        // The open box has the tasks in it.
        let all = new == nil ? all : all.filter { !$0.isQuiet }
        guard all != cards || new != box else { return }
        let old = panel.isVisible && (new == nil) == (box == nil) ? panel.frame.size : NSSize(width: 60, height: 1), isNew = all != cards, had = room
        (cards, box) = (all, new)
        guard !cards.isEmpty else { panel.orderOut(nil); neck.show(nil, flare: 0); panel.contentView = nil; built = []; shape = nil; spots = [:]; return }
        if isNew || room != had { let s = build(cards, within: room); shape = s; panel.contentView = s }
        place()
        panel.orderFrontRegardless()
        if isNew { shape?.grow(from: old) }
        panel.invalidateShadow()
    }

    /// How high it can be.
    private var room: CGFloat {
        guard let screen = NSScreen.screens.first else { return .infinity }
        let p = Perch(screen)
        return (box.map { $0.minY - 8 } ?? p.top - p.bar) - p.bottom - 8
    }
    /// In the middle of the main display.
    @objc private func place() {
        guard let screen = NSScreen.screens.first, let shape, shape.fittingSize.width > 0 else { return }
        let p = Perch(screen), quiet = cards.allSatisfy(\.isQuiet), size = NSSize(width: ceil(shape.fittingSize.width), height: ceil(shape.fittingSize.height))
        if let box, screen.frame.contains(NSPoint(x: box.midX, y: box.midY)) {
            shape.top = 22
            panel.setFrame(p.under(box, size), display: true)
            neck.show(nil, flare: 0)
        } else {
            shape.top = p.notch > 0 && !quiet ? 22 : 0
            panel.setFrame(p.below(quiet ? NSSize(width: max(size.width, p.notch), height: size.height) : size), display: true)
            neck.show(p, flare: quiet ? 0 : Neck.flare)
        }
        settle(shape, at: panel.frame.origin)
    }
    /// Where each yes is on the screen. One that was somewhere else a moment ago waits again before it works.
    private var spots: [ObjectIdentifier: NSPoint] = [:]
    func settle(_ shape: Shape, at o: NSPoint) {
        shape.layoutSubtreeIfNeeded()
        var now: [ObjectIdentifier: NSPoint] = [:]
        func walk(_ v: NSView) {
            if let b = v as? ShapeButton, b.isYes {
                let p = b.convert(NSPoint.zero, to: shape), q = NSPoint(x: o.x + p.x, y: o.y + p.y)
                now[ObjectIdentifier(b)] = q
                if let old = spots[ObjectIdentifier(b)], abs(old.x - q.x) > 1 || abs(old.y - q.y) > 1 { b.hold() }
            }
            v.subviews.forEach(walk)
        }
        walk(shape)
        spots = now
    }

    /// So high that it fits below the menu bar or the open box. A question is there whole; results are shortened for it.
    func build(_ cards: [Card], within room: CGFloat) -> Shape {
        lines = Self.most
        var s = build(cards)
        while lines > 2, cards.contains(where: { $0.kind == .good || $0.kind == .bad }), s.fittingSize.height > room { lines /= 2; s = build(cards) }
        return s
    }
    func build(_ cards: [Card]) -> Shape {
        if cards.contains(where: \.isQuiet) { steps += 1 }
        if cards.count == 1, let c = cards.first, c.isQuiet { built = []; return Shape(quiet(c, footer: false), top: 0, bottom: 12) }
        // A card that stays the same keeps its view, so a change in another one can't swallow a click or block its Allow again.
        let old = built
        built = cards.map { c in (c, lines, old.first { $0.card == c && ($0.lines == lines || c.kind != .good && c.kind != .bad) }?.view ?? (c.isQuiet ? quiet(c, footer: true) : c.wide ? wide(c) : row(c))) }
        let all = NSStackView()
        (all.orientation, all.alignment, all.spacing) = (.vertical, .centerX, 0)
        for (i, b) in built.enumerated() {
            if i > 0 {
                let l = NSBox()
                (l.boxType, l.borderWidth, l.fillColor) = (.custom, 0, Look.line)
                all.addArrangedSubview(l)
                NSLayoutConstraint.activate([l.heightAnchor.constraint(equalToConstant: 1), l.widthAnchor.constraint(equalTo: all.widthAnchor, constant: -2 * Look.side)])
            }
            all.addArrangedSubview(b.view)
            if b.card.isQuiet { b.view.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true }
        }
        return Shape(all, top: 22, bottom: 26)
    }

    /// The most lines of a result. Two of that size still fit on a small screen.
    static let most = 20
    private static let text = Look.width - 2 * Look.side
    static func isTooLong(_ s: String, _ most: Int = Pill.most) -> Bool {
        let f = NSFont.systemFont(ofSize: Look.size(of: s))
        func height(_ s: String) -> CGFloat { (s as NSString).boundingRect(with: NSSize(width: text - 4, height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: f]).height }
        return height(s) > height("A") * (CGFloat(most) + 0.5)
    }

    private func button(_ b: Card.Button, height: CGFloat = 36) -> NSButton {
        let isClose = if case .dismiss = b.tag { true } else { false }
        let v = ShapeButton(isClose ? "Close" : b.title, b.strong ? .main : isClose ? .bare : .soft, symbol: isClose ? "xmark" : nil, height: isClose ? 26 : height) { [weak self] in self?.pressed(b.tag) }
        v.isYes = b.isYes && !flat
        if v.isYes { v.hold() }
        return v
    }

    /// The ring and the number. A click shows the tasks, or what was folded.
    private func quiet(_ c: Card, footer: Bool) -> NSView {
        let mark: NSView = switch c.kind { case .waits: Look.icon("exclamationmark.circle", 13, Look.amber); case .held: Look.icon("pause.fill", 11, Look.grey); default: Ring(footer ? 14 : 13, steps: steps) }
        let many = switch c.kind { case .waits: c.count == 1 ? "A question waits for you" : "\(c.count) questions wait for you"; case .held: c.count == 1 ? "1 task is paused" : "\(c.count) tasks are paused"; default: c.count == 1 ? "1 task goes on" : "\(c.count) tasks go on" }
        let words = Look.label(footer ? many : "\(c.count)", 13, footer ? .medium : .bold, c.kind == .waits ? Look.amber : footer ? Look.grey : .white)
        words.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [mark, words]), all = TapView { [weak self] in self?.pressed(c.kind == .waits ? .unfold : .tasks) }
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        all.addSubview(row)
        NSLayoutConstraint.activate([all.heightAnchor.constraint(equalToConstant: footer ? 38 : 24), row.centerYAnchor.constraint(equalTo: all.centerYAnchor, constant: footer ? 0 : 2), all.widthAnchor.constraint(greaterThanOrEqualTo: row.widthAnchor, constant: 16)])
        (footer ? row.leadingAnchor.constraint(equalTo: all.leadingAnchor, constant: Look.side) : row.centerXAnchor.constraint(equalTo: all.centerXAnchor)).isActive = true
        all.toolTip = "\(c.title)\(c.text.isEmpty ? "" : ": \(c.text)")"
        all.setAccessibilityLabel(c.kind == .waits ? "\(many). \(c.text). Shows it" : "\(c.count) \(c.count == 1 ? "task" : "tasks"). \(c.title). \(c.text). Shows the tasks")
        return all
    }

    /// One line: the microphone, the user's screen, or work that is paused.
    private func row(_ c: Card) -> NSView {
        let mark = c.kind == .call ? c.isDeaf ? Look.icon("speaker.wave.2.fill", 13, Look.green) : Look.icon("microphone.fill", 13, Look.green) : c.kind == .screen ? Look.icon("cursorarrow.motionlines", 13, Look.blue) : Look.icon("pause.fill", 12, Look.grey)
        let title = Look.label(c.title, 13, .semibold), text = Look.label(c.text, 13, .regular, Look.grey), more = Look.label(c.detail, 13, .regular, Look.grey)
        text.toolTip = c.text
        for t in [title, more] { t.setContentCompressionResistancePriority(.required, for: .horizontal) }
        (text.isHidden, more.isHidden) = (c.text.isEmpty, c.detail.isEmpty)
        let all = NSStackView(views: [mark, title, text, more] + c.buttons.map { button($0, height: 28) })
        all.spacing = 8
        all.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 9)
        NSLayoutConstraint.activate([all.heightAnchor.constraint(equalToConstant: 46), all.widthAnchor.constraint(lessThanOrEqualToConstant: Look.width)])
        return grouped(all, c)
    }

    /// A question or a result.
    private func wide(_ c: Card) -> NSView {
        let isAsk = c.kind == .ask
        let picture = c.picture.flatMap(NSImage.init(data:)).map(Self.shown)
        // Who asks, and for what, is never cut off.
        let mark = isAsk ? Look.icon("exclamationmark.circle", 14, Look.amber) : c.kind == .good ? Look.icon("checkmark", 13, Look.green) : Look.icon("xmark", 13, Look.grey)
        let hint = Look.label(isAsk && c.title.count < 45 ? "Waits for your answer" : "", 13, .medium, Look.grey), title = Look.label(isAsk ? c.title : c.kind == .good ? "Done" : c.title.isEmpty ? "Voice" : "It didn’t work", 13, .semibold, isAsk ? Look.amber : .white, lines: isAsk ? 0 : 1)
        hint.setContentCompressionResistancePriority(.required, for: .horizontal)
        if isAsk { title.preferredMaxLayoutWidth = hint.stringValue.isEmpty ? Self.text - 50 : 320 }
        let head = NSStackView(views: [mark, title, Look.gap(), hint] + c.buttons.filter { if case .dismiss = $0.tag { true } else { false } }.map { button($0) })
        (head.spacing, head.alignment) = (8, .centerY)
        let w = Self.text - (picture == nil ? 0 : Self.shot.width + 24), body = NSStackView()
        (body.orientation, body.alignment, body.spacing) = (.vertical, .leading, 8)
        if !isAsk, !c.title.isEmpty { body.addArrangedSubview(Look.label("You: \(c.title)", 14, .regular, Look.grey, lines: 2, width: w)) }
        body.addArrangedSubview(Look.label(c.text, Look.size(of: c.text), c.text.count > 320 ? .regular : .semibold, lines: isAsk ? 0 : lines, width: w)) // a question is never cut off
        // The voice says "the rest is on the screen", so a result that doesn't fit has to say where the rest is.
        let detail = c.detail.isEmpty && !isAsk && !c.title.isEmpty && Self.isTooLong(c.text, lines) ? "Shortened here. Copy gives you all of it." : c.detail
        if !detail.isEmpty { body.addArrangedSubview(Look.label(detail, 14, .regular, Look.grey, lines: isAsk ? 0 : 2, width: w)) }
        let buttons = c.buttons.filter { if case .dismiss = $0.tag { false } else { true } }
        if !buttons.isEmpty {
            let row = NSStackView(views: buttons.map { button($0) })
            row.spacing = 10
            if let last = body.arrangedSubviews.last { body.setCustomSpacing(14, after: last) }
            body.addArrangedSubview(row)
        }
        let middle = NSStackView(views: [body] + (picture.map { [$0] } ?? []))
        (middle.alignment, middle.spacing) = (.top, 24)
        let all = NSStackView(views: [head, middle])
        (all.orientation, all.alignment, all.spacing) = (.vertical, .leading, 10)
        all.edgeInsets = NSEdgeInsets(top: 14, left: Look.side, bottom: 22, right: Look.side)
        NSLayoutConstraint.activate([all.widthAnchor.constraint(equalToConstant: Look.width), head.widthAnchor.constraint(equalToConstant: Self.text), head.heightAnchor.constraint(greaterThanOrEqualToConstant: 22)])
        return grouped(all, c)
    }

    static let shot = NSSize(width: 178, height: 126)
    static func shown(_ i: NSImage) -> NSView {
        let v = NSImageView(image: i)
        v.imageScaling = .scaleProportionallyUpOrDown
        v.wantsLayer = true
        v.layer?.cornerRadius = 12
        v.layer?.masksToBounds = true
        v.setAccessibilityLabel("The hidden page, with the button marked")
        NSLayoutConstraint.activate([v.widthAnchor.constraint(equalToConstant: shot.width), v.heightAnchor.constraint(equalToConstant: shot.height)])
        return v
    }
    private func grouped(_ v: NSView, _ c: Card) -> NSView {
        v.setAccessibilityElement(true)
        v.setAccessibilityRole(.group)
        v.setAccessibilityLabel("\(c.title). \(c.text)")
        return v
    }
}

/// A part that is pressed as a whole.
final class TapView: NSView {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) {
        self.run = run
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
    override func mouseDown(with _: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { run() } }
    override func accessibilityPerformPress() -> Bool { run(); return true }
}
