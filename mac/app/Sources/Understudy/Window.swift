import AgentCore
import AppKit

/// What the window shows, as plain data: a page is made anew whenever something changes, and only the rows that differ are drawn again.
struct Page: Equatable {
    enum Mark: Equatable { case none, working, asking, waiting, paused, good, bad }
    enum Tag: Equatable {
        case card(Card.Tag), pause(Int), goOn(Int), first(Int), again(Int), apps(Bool), agents(Bool), away(Bool), screen(Double), microphone(Bool), microphoneSettings, keep(Bool), claude(Bool), listensFor(Int), signIn(String), signOut(String), ask(String), closeApp(String), everything
        case connect(String), shortcut(String), atLogin(Bool), delete(String), key, checkKey, monthLimit(Double), dayLimit(Double)
    }
    struct Act: Equatable {
        let title: String, tag: Tag
        /// Agrees to something. Then no click that was on its way may count.
        var isYes: Bool { switch tag { case .goOn: true; default: false } }
        /// Allows something from now on.
        var gives: Bool { switch tag { case .apps(true), .agents(true), .microphone(true), .away(true), .key, .monthLimit, .dayLimit: true; case .screen(let n): n > 0; case .listensFor: true; default: false } }
    }
    struct Row: Equatable {
        let id: String
        var mark = Mark.none, title: String, text = "", acts: [Act] = []
        /// One of several, side by side, and which one it is now.
        var choice: [Act] = [], chosen = 0
        /// A button that opens this list. A tick is at the one it is now.
        var list: (title: String, acts: [Act], now: Int?)? = nil
        /// All of it, when the row is opened, and what can be done with it then.
        var whole = "", moreActs: [Act] = []
        static func == (a: Row, b: Row) -> Bool {
            a.id == b.id && a.mark == b.mark && a.title == b.title && a.text == b.text && a.acts == b.acts && a.choice == b.choice && a.chosen == b.chosen && a.whole == b.whole && a.moreActs == b.moreActs
                && a.list?.title == b.list?.title && a.list?.acts == b.list?.acts && a.list?.now == b.list?.now
        }
    }
    struct Part: Equatable { let title: String; var rows: [Row] }
    var title: String, act: Act? = nil, asks: [Card] = [], parts: [Part] = []
    /// When there is nothing at all.
    var none = ""
    /// The same, but for what the rows say.
    func isLike(_ p: Page) -> Bool { title == p.title && act == p.act && asks == p.asks && none == p.none && parts.map(\.title) == p.parts.map(\.title) && parts.map { $0.rows.map(\.id) } == p.parts.map { $0.rows.map(\.id) } }
}

/// The window's own colours, light and dark. Amber only stands for what needs the user, as at the notch.
enum Paint {
    private static func pair(_ light: Int, _ dark: Int) -> NSColor {
        func c(_ v: Int) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) }
    }
    static let ground = pair(0xFBFCFD, 0x171A20), side = pair(0xF0F2F5, 0x1F232B), line = pair(0xE0E4EA, 0x2A2F39), text = pair(0x171C26, 0xFFFFFF), grey = pair(0x596273, 0xA9AFBA)
    static let button = pair(0xE5E8ED, 0x333844), buttonText = pair(0x171C26, 0xFFFFFF), strong = pair(0x171C26, 0xFFFFFF), strongText = pair(0xFFFFFF, 0x0B0D12), chosen = pair(0xDDE2EA, 0x333A47)
    static let blue = pair(0x2A6BDB, 0x6AA6FF), green = pair(0x1B8453, 0x5CCB95), amber = pair(0xA86100, 0xFFB84D), needs = pair(0xFFF3DB, 0x2B2416), needsText = pair(0x6A5320, 0xD3C6A8)
    static let track = pair(0xE5E8ED, 0x262B35), thumb = pair(0xFFFFFF, 0x4B5364)
}

/// A ground in one colour, which changes with light and dark.
class Ground: NSView {
    var color: NSColor { didSet { needsDisplay = true } }
    private let radius: CGFloat
    init(_ c: NSColor, _ r: CGFloat = 0) { (color, radius) = (c, r); super.init(frame: .zero) }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_: NSRect) { color.setFill(); NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill() }
    func hold(_ v: NSView, _ top: CGFloat = 0, _ left: CGFloat = 0, _ bottom: CGFloat = 0, _ right: CGFloat = 0) {
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([v.topAnchor.constraint(equalTo: topAnchor, constant: top), v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: left), v.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottom), v.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -right)])
    }
}

private extension Page.Mark {
    @MainActor var view: NSView {
        switch self {
        case .none: NSView()
        case .working: Ring(17, Paint.blue)
        case .asking: Look.icon("exclamationmark.circle", 15, Paint.amber, "Needs you")
        case .waiting: Look.icon("line.3.horizontal", 13, Paint.grey, "Waiting")
        case .paused: Look.icon("pause.fill", 13, Paint.grey, "Paused")
        case .good: Look.icon("checkmark", 14, Paint.green, "Done")
        case .bad: Look.icon("xmark", 14, Paint.grey, "Didn’t work")
        }
    }
}

private extension NSStackView {
    /// Words above each other, which take all the room that the buttons beside them leave.
    func wide(_ some: NSView...) {
        distribution = .fill
        setHuggingPriority(.init(1), for: .horizontal)
        for v in some.isEmpty ? arrangedSubviews : some {
            v.setContentCompressionResistancePriority(.init(200), for: .horizontal)
            v.setContentHuggingPriority(.init(1), for: .horizontal)
            v.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }
}

/// Allow or Off, side by side.
private final class Choice: Ground {
    init(_ acts: [Page.Act], _ chosen: Int, _ run: @escaping (Page.Tag) -> Void) {
        super.init(Paint.track, 10)
        let all = NSStackView(views: acts.enumerated().map { i, a in
            let b = ShapeButton(a.title, .bare, height: 30, look: .init(fill: Paint.thumb, text: Paint.text, hover: Paint.line), radius: 8, isOn: i == chosen) { if i != chosen { run(a.tag) } }
            b.gives = a.gives
            b.setAccessibilityRole(.radioButton)
            b.setAccessibilityValue(i == chosen)
            return b
        })
        all.spacing = 0
        hold(all, 3, 3, 3, 3)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }
}

/// One line of a list. Its words change in place; its buttons are only made anew when they are others.
private final class PageRow: Ground {
    private var row: Page.Row?, isOpen = false
    private let run: (Page.Tag) -> Void, mark = NSStackView(), title = Look.label("", 15, .semibold, Paint.text), text = Look.label("", 13, .regular, Paint.grey), whole = Look.label("", 14, .regular, Paint.text, lines: 0), acts = NSStackView(), more = NSStackView(), below = NSStackView()
    init(_ run: @escaping (Page.Tag) -> Void) {
        self.run = run
        super.init(.clear)
        let words = NSStackView(views: [title, text]), line = NSStackView(views: [mark, words, acts]), top = Ground(Paint.line)
        (words.orientation, words.alignment, words.spacing) = (.vertical, .leading, 2)
        (line.spacing, line.alignment, acts.spacing, more.spacing) = (14, .centerY, 8, 8)
        (whole.isSelectable, text.maximumNumberOfLines) = (true, 2)
        (text.cell as? NSTextFieldCell)?.wraps = true
        text.lineBreakMode = .byWordWrapping
        text.cell?.truncatesLastVisibleLine = true
        (below.orientation, below.alignment, below.spacing) = (.vertical, .leading, 12)
        below.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 16, right: 0)
        for v in [whole, more] as [NSView] { below.addArrangedSubview(v) }
        let all = NSStackView(views: [line, below])
        (all.orientation, all.alignment, all.spacing) = (.vertical, .leading, 0)
        hold(all, 1)
        top.translatesAutoresizingMaskIntoConstraints = false
        addSubview(top)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor), top.leadingAnchor.constraint(equalTo: leadingAnchor), top.trailingAnchor.constraint(equalTo: trailingAnchor), top.heightAnchor.constraint(equalToConstant: 1),
            line.widthAnchor.constraint(equalTo: all.widthAnchor), line.heightAnchor.constraint(greaterThanOrEqualToConstant: 61), whole.widthAnchor.constraint(equalTo: all.widthAnchor),
        ])
        words.wide(title, text)
        mark.widthAnchor.constraint(equalToConstant: 20).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    func show(_ r: Page.Row) {
        guard r != row else { return }
        let old = row
        row = r
        (title.stringValue, title.toolTip, text.stringValue, text.isHidden) = (r.title, r.title, r.text, r.text.isEmpty)
        if old?.mark != r.mark { mark.arrangedSubviews.forEach { $0.removeFromSuperview() }; mark.addArrangedSubview(r.mark.view); mark.isHidden = r.mark == .none }
        if old?.acts != r.acts || old?.choice != r.choice || old?.chosen != r.chosen || old?.list?.title != r.list?.title || old?.list?.acts != r.list?.acts || old?.list?.now != r.list?.now || old?.whole.isEmpty != r.whole.isEmpty { arrange(r) }
        whole.stringValue = r.whole
        if old?.moreActs != r.moreActs { more.arrangedSubviews.forEach { $0.removeFromSuperview() }; for a in r.moreActs { more.addArrangedSubview(button(a)) } }
        below.isHidden = !isOpen || r.whole.isEmpty
        setAccessibilityLabel("\(r.title). \(r.text)")
    }
    private func button(_ a: Page.Act) -> NSButton {
        let b = ShapeButton(a.title, .soft, look: .window) { [weak self] in self?.run(a.tag) }
        if a.isYes { b.isYes = true; b.hold() }
        b.gives = a.gives
        return b
    }
    private func arrange(_ r: Page.Row) {
        acts.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for a in r.acts { acts.addArrangedSubview(button(a)) }
        if !r.choice.isEmpty { acts.addArrangedSubview(Choice(r.choice, r.chosen, run)) }
        if let l = r.list { acts.addArrangedSubview(ListButton(l.title, l.acts, l.now, run)) }
        if !r.whole.isEmpty { acts.addArrangedSubview(ShapeButton(isOpen ? "Less" : "Details", .soft, look: .window) { [weak self] in self?.turn() }) }
    }
    private func turn() {
        guard let r = row else { return }
        isOpen.toggle()
        below.isHidden = !isOpen
        arrange(r)
    }
}

/// A button that opens a short list.
private final class ListButton: ShapeButton {
    private let acts: [Page.Act], now: Int?, pick: (Page.Tag) -> Void
    /// Whether the user's own hand has opened the list.
    private var isByHand = false
    init(_ title: String, _ acts: [Page.Act], _ now: Int?, _ pick: @escaping (Page.Tag) -> Void) {
        (self.acts, self.now, self.pick) = (acts, now, pick)
        super.init(title, .soft, look: .window) {}
        image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
        (imagePosition, imageHugsTitle, contentTintColor) = (.imageTrailing, true, Paint.buttonText)
        constraints.first { $0.firstAttribute == .width }?.constant += 18
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(title)
        action = #selector(open)
    }
    @objc private func open() {
        isByHand = Press.isByHand
        let m = NSMenu()
        for (i, a) in acts.enumerated() {
            let n = m.addItem(withTitle: a.title, action: #selector(choose), keyEquivalent: "")
            (n.target, n.tag, n.state) = (self, i, i == now ? .on : .off)
        }
        m.popUp(positioning: now.flatMap(m.item(at:)), at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }
    @objc private func choose(_ i: NSMenuItem) { if isByHand || !acts[i.tag].gives { pick(acts[i.tag].tag) } }
}

/// What needs the user, as the notch shows it too, with the same buttons.
private final class PageAsk: Ground {
    let card: Card
    private(set) var yes: [ShapeButton] = []
    init(_ c: Card, _ run: @escaping (Page.Tag) -> Void) {
        card = c
        super.init(Paint.needs, 14)
        let words = NSStackView(views: [Look.label(c.title, 16, .semibold, Paint.text, lines: 0), Look.label(c.text, 14, .regular, Paint.text, lines: 0), Look.label(c.detail.isEmpty ? "Nothing happens until you answer." : c.detail, 13, .regular, Paint.needsText, lines: 0)])
        (words.orientation, words.alignment, words.spacing) = (.vertical, .leading, 3)
        let buttons = NSStackView(views: c.buttons.map { b in
            let v = ShapeButton(b.title, b.strong ? .main : .soft, look: b.strong ? .windowMain : .window) { run(.card(b.tag)) }
            v.isYes = b.isYes
            if b.isYes { yes.append(v) }
            return v
        })
        buttons.spacing = 10
        // The hidden page, with the button marked that a yes presses.
        if let p = c.picture.flatMap(NSImage.init(data:)) { words.setCustomSpacing(12, after: words.arrangedSubviews[2]); words.addArrangedSubview(Pill.shown(p)) }
        let all = NSStackView(views: [Look.icon("exclamationmark.circle", 19, Paint.amber, "Needs you"), words, buttons])
        (all.spacing, all.alignment) = (18, .centerY)
        hold(all, 18, 20, 18, 20)
        words.wide(words.arrangedSubviews[0], words.arrangedSubviews[1], words.arrangedSubviews[2])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(c.title). \(c.text). \(c.detail)")
    }
}

/// All that is right of the list of sections.
@MainActor
final class PageView: Ground {
    private let run: (Page.Tag) -> Void, all = NSStackView(), scroll = NSScrollView(), document = Ground(.clear)
    private var page: Page?, rows: [String: PageRow] = [:], asks: [PageAsk] = [], spots: [ObjectIdentifier: NSPoint] = [:]
    init(_ run: @escaping (Page.Tag) -> Void) {
        self.run = run
        super.init(Paint.ground)
        (all.orientation, all.alignment, all.spacing) = (.vertical, .leading, 0)
        document.hold(all, 34, 44, 34, 44)
        document.translatesAutoresizingMaskIntoConstraints = false
        (scroll.documentView, scroll.drawsBackground, scroll.hasVerticalScroller, scroll.autohidesScrollers, scroll.automaticallyAdjustsContentInsets) = (document, false, true, true, false)
        hold(scroll)
        NSLayoutConstraint.activate([document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor), document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor)])
    }
    func show(_ p: Page) {
        guard p != page else { return }
        let old = page
        page = p
        // Taken out and put back, a row would lose the keyboard and what is marked in it.
        if let old, old.isLike(p) { for r in p.parts.flatMap(\.rows) { rows[r.id]?.show(r) }; return settle() }
        let kept = asks
        asks = p.asks.map { c in kept.first { $0.card == c } ?? PageAsk(c) { [weak self] in self?.run($0) } }
        for a in asks where !kept.contains(where: { $0 === a }) { a.yes.forEach { $0.hold() } }
        let used = Set(p.parts.flatMap { $0.rows.map(\.id) })
        rows = rows.filter { used.contains($0.key) }
        all.arrangedSubviews.forEach { $0.removeFromSuperview() }
        func add(_ v: NSView, after: CGFloat) { all.addArrangedSubview(v); all.setCustomSpacing(after, after: v); v.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true }
        let title = Look.label(p.title, 28, .bold, Paint.text), head = NSStackView(views: [title, Look.gap()] + (p.act.map { a in [ShapeButton(a.title, .main, look: .windowMain) { [weak self] in self?.run(a.tag) }] } ?? []))
        title.setAccessibilityRole(.staticText)
        head.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        add(head, after: 22)
        for a in asks { add(a, after: 22) }
        for part in p.parts where !part.rows.isEmpty {
            add(Look.label(part.title, 14, .semibold, Paint.grey), after: 8)
            for (i, r) in part.rows.enumerated() {
                let v = rows[r.id] ?? PageRow { [weak self] in self?.run($0) }
                rows[r.id] = v
                v.show(r)
                add(v, after: i == part.rows.count - 1 ? 0 : 0)
            }
            let end = Ground(Paint.line)
            end.heightAnchor.constraint(equalToConstant: 1).isActive = true
            add(end, after: 26)
        }
        if p.asks.isEmpty, p.parts.allSatisfy(\.rows.isEmpty), !p.none.isEmpty { add(Look.label(p.none, 15, .regular, Paint.grey, lines: 0), after: 0) }
        settle()
    }
    /// A yes that has moved on the page waits again, as at the notch.
    private func settle() {
        layoutSubtreeIfNeeded()
        var now: [ObjectIdentifier: NSPoint] = [:]
        for b in asks.flatMap(\.yes) {
            let q = b.convert(NSPoint.zero, to: document)
            now[ObjectIdentifier(b)] = q
            if let old = spots[ObjectIdentifier(b)], abs(old.x - q.x) > 1 || abs(old.y - q.y) > 1 { b.hold() }
        }
        spots = now
    }
    func hold() { asks.flatMap(\.yes).forEach { $0.hold() } }
    func up() { scroll.contentView.scroll(to: .zero) }
}

/// The app's one window. It is made when it is opened and gone when it is closed, so it costs nothing in between.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    enum Section: Int, CaseIterable {
        case home, conversations, access, settings
        var title: String { ["Home", "Conversations", "Access", "Settings"][rawValue] }
        var symbol: String { ["line.3.horizontal", "bubble.left", "key", "slider.horizontal.3"][rawValue] }
    }
    var page: (Section) -> Page, run: (Page.Tag) -> Void
    /// What stands at the lower end of the list: how to talk to it.
    var hint: () -> String?, opens: (Section) -> Void
    private(set) var window: NSWindow?
    private var view: PageView?, list: NSStackView?, foot: NSStackView?, key: String?, section = Section.home
    init(page: @escaping (Section) -> Page, hint: @escaping () -> String?, opens: @escaping (Section) -> Void = { _ in }, run: @escaping (Page.Tag) -> Void) { (self.page, self.hint, self.opens, self.run) = (page, hint, opens, run) }

    /// Also while it lies in the Dock: what it shows then is what comes back.
    var isOpen: Bool { window != nil }
    func open(_ s: Section? = nil) {
        if let s { section = s }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
            (w.title, w.titleVisibility, w.titlebarAppearsTransparent, w.isReleasedWhenClosed, w.delegate, w.contentMinSize, w.tabbingMode) = (Home.name, .hidden, true, false, self, NSSize(width: 760, height: 480), .disallowed)
            w.contentView = build()
            w.center()
            w.setFrameAutosaveName("main")
            window = w
        }
        opens(section)
        refresh()
        // In the Dock, and with a menu of its own, only as long as it is open.
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = NSApp.mainMenu ?? Self.menu()
        SignInWindow.front()
        window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_: Notification) {
        (window, view, list, foot) = (nil, nil, nil, nil)
        DispatchQueue.main.async { [weak self] in
            guard self?.window == nil else { return }
            NSApp.setActivationPolicy(.accessory)
            SignInWindow.giveBack()
        }
    }
    /// It has come to the front, maybe in the middle of a click.
    func windowDidBecomeKey(_: Notification) { refresh(); view?.hold() }
    /// Before something that can't be undone.
    func ask(_ title: String, _ text: String, _ yes: String, _ then: @escaping () -> Void) {
        guard let window else { return }
        let a = NSAlert()
        (a.messageText, a.informativeText) = (title, text)
        a.addButton(withTitle: yes)
        a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { then() } }
    }
    func refresh() {
        guard let view else { return }
        view.show(page(section))
        for case let b as SideButton in list?.arrangedSubviews ?? [] { b.isChosen = b.section == section }
        showKey()
    }
    private func showKey() {
        let k = hint()
        guard let foot, k != key || foot.arrangedSubviews.isEmpty else { return }
        key = k
        foot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let k { foot.addArrangedSubview(KeyCap(k, Paint.text, Paint.grey)); foot.addArrangedSubview(Look.label("talk or type", 13, .regular, Paint.grey)) }
    }
    @objc func go(_ i: NSMenuItem) { if let s = Section(rawValue: i.tag) { choose(s) } }
    private func choose(_ s: Section) { section = s; opens(s); refresh(); view?.up() }

    func build() -> NSView {
        let side = Ground(Paint.side), v = PageView { [weak self] in self?.run($0) }, l = NSStackView(views: Section.allCases.map { s in SideButton(s) { [weak self] in self?.choose(s) } }), all = NSStackView(views: [side, v]), foot = NSStackView()
        (l.orientation, l.alignment, l.spacing) = (.vertical, .leading, 4)
        for b in l.arrangedSubviews { b.widthAnchor.constraint(equalTo: l.widthAnchor).isActive = true }
        foot.spacing = 10
        (self.foot, key) = (foot, nil)
        showKey()
        for x in [l, foot] { x.translatesAutoresizingMaskIntoConstraints = false; side.addSubview(x) }
        (all.spacing, all.alignment, all.distribution) = (0, .top, .fill)
        NSLayoutConstraint.activate([
            side.widthAnchor.constraint(equalToConstant: 220), side.heightAnchor.constraint(equalTo: all.heightAnchor), v.heightAnchor.constraint(equalTo: all.heightAnchor),
            l.topAnchor.constraint(equalTo: side.topAnchor, constant: 54), l.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 14), l.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -14),
            foot.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 20), foot.bottomAnchor.constraint(equalTo: side.bottomAnchor, constant: -20),
        ])
        l.setAccessibilityRole(.radioGroup)
        l.setAccessibilityLabel("Sections")
        (view, list) = (v, l)
        return all
    }
    /// For pictures of it.
    func sample(_ s: Section, _ size: NSSize) -> NSView {
        section = s
        let v = build()
        v.frame.size = size
        refresh()
        v.layoutSubtreeIfNeeded()
        return v
    }

    static func menu() -> NSMenu {
        let bar = NSMenu()
        func sub(_ title: String, _ items: [(String, Selector?, String)]) {
            let i = NSMenuItem(), m = NSMenu(title: title)
            for (t, s, k) in items { t.isEmpty ? m.addItem(.separator()) : { _ = m.addItem(withTitle: t, action: s, keyEquivalent: k) }() }
            i.submenu = m
            bar.addItem(i)
        }
        sub(Home.name, [("Hide \(Home.name)", #selector(NSApplication.hide(_:)), "h"), ("", nil, ""), ("Quit \(Home.name)", #selector(NSApplication.terminate(_:)), "q")])
        sub("Edit", [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        sub("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return bar
    }
}

/// One section in the list on the left.
private final class SideButton: NSButton {
    let section: MainWindow.Section
    private let run: () -> Void, icon: NSImageView, words: NSTextField
    var isChosen = false { didSet { if isChosen != oldValue { needsDisplay = true; icon.contentTintColor = isChosen ? Paint.text : Paint.grey; words.font = .systemFont(ofSize: 14, weight: isChosen ? .semibold : .medium) }; setAccessibilityValue(isChosen) } }
    init(_ s: MainWindow.Section, _ run: @escaping () -> Void) {
        (section, self.run, icon, words) = (s, run, Look.icon(s.symbol, 13, Paint.grey), Look.label(s.title, 14, .medium, Paint.text))
        super.init(frame: .zero)
        (isBordered, title, target, action) = (false, "", self, #selector(go))
        let row = NSStackView(views: [icon, words])
        row.spacing = 11
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([heightAnchor.constraint(equalToConstant: 36), row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), row.centerYAnchor.constraint(equalTo: centerYAnchor), icon.widthAnchor.constraint(equalToConstant: 18)])
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(s.title)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
    override func draw(_: NSRect) { if isChosen { Paint.chosen.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill() } }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill() }
    @objc private func go() { run() }
}
