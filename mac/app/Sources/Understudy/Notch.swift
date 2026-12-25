import AgentCore
import AppKit

/// The black shape that grows out of the notch, and the parts that the box and the pill are made of. It is black in light mode too, as the notch is.
enum Look {
    private static func hex(_ v: Int) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    static let grey = hex(0xA9AFBA), blue = hex(0x6AA6FF), green = hex(0x5CCB95), soft = hex(0x262A33), field = hex(0x16191F), line = hex(0x20242C)
    /// Only for what needs the user.
    static let amber = hex(0xFFB84D)
    static let width: CGFloat = 560, side: CGFloat = 28
    static let dark = NSAppearance(named: .darkAqua)
    /// Above the menu bar, whose own windows are on 24 to 26, and below open menus.
    static let level = NSWindow.Level(rawValue: 28)

    @MainActor static func label(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .white, lines: Int = 1, width: CGFloat = 0) -> NSTextField {
        let f = lines == 1 ? NSTextField(labelWithString: s) : NSTextField(wrappingLabelWithString: s)
        (f.font, f.textColor, f.maximumNumberOfLines, f.isSelectable) = (.systemFont(ofSize: size, weight: weight), color, lines, false)
        f.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        if lines > 1 { f.cell?.truncatesLastVisibleLine = true }
        if width > 0 { f.preferredMaxLayoutWidth = width; f.widthAnchor.constraint(equalToConstant: width).isActive = true }
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }
    @MainActor static func icon(_ name: String, _ size: CGFloat, _ color: NSColor, _ words: String? = nil) -> NSImageView {
        let i = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: words) ?? NSImage())
        i.contentTintColor = color
        i.symbolConfiguration = .init(pointSize: size, weight: .semibold)
        i.setContentHuggingPriority(.required, for: .horizontal)
        i.setContentCompressionResistancePriority(.required, for: .horizontal)
        return i
    }
    /// Takes the room that is left in a row.
    @MainActor static func gap() -> NSView { let g = NSView(); g.setContentHuggingPriority(.init(1), for: .horizontal); g.setContentCompressionResistancePriority(.init(1), for: .horizontal); return g }
    /// Large when it is short, so that it can be read at a glance.
    static func size(of s: String) -> CGFloat { s.count <= 110 ? 21 : s.count <= 320 ? 16 : 14 }
}

/// Where the shape hangs on a screen: the middle and the width of its notch, and how much the menu bar takes at the top.
struct Perch: Equatable {
    let top: CGFloat, bottom: CGFloat, middle: CGFloat, notch: CGFloat, bar: CGFloat
    init(frame: NSRect, visible: NSRect, left: NSRect? = nil, right: NSRect? = nil) {
        (top, bottom) = (frame.maxY, frame.minY)
        if let left, let right, right.minX > left.maxX { (notch, middle, bar) = (right.minX - left.maxX, (right.minX + left.maxX) / 2, max(frame.maxY - visible.maxY, left.height)) }
        else { (notch, middle, bar) = (0, frame.midX, max(frame.maxY - visible.maxY, 0)) }
    }
    @MainActor init(_ s: NSScreen) { self.init(frame: s.frame, visible: s.visibleFrame, left: s.auxiliaryTopLeftArea, right: s.auxiliaryTopRightArea) }
    /// Under the menu bar, so that nothing in it is covered. This is for what comes by itself and stays.
    func below(_ s: NSSize) -> NSRect { at(top - bar - s.height, s) }
    /// From the edge of the screen, over the middle of the menu bar. This is for what the user has opened.
    func hanging(_ s: NSSize) -> NSRect { at(top - s.height, s) }
    /// Under the open box, but never so low that its buttons are off the screen: then it covers a part of the box.
    func under(_ box: NSRect, _ s: NSSize) -> NSRect { at(min(max(box.minY - 8 - s.height, bottom + 8), top - bar - s.height), s) }
    func at(_ y: CGFloat, _ s: NSSize) -> NSRect { NSRect(x: (middle * 2 - s.width).rounded() / 2, y: y.rounded(), width: s.width, height: s.height) }
}

/// A piece of the shape. Its content sets its size.
final class Shape: NSView {
    var top: CGFloat { didSet { if top != oldValue { needsDisplay = true } } }
    private let bottom: CGFloat
    init(_ content: NSView, top: CGFloat, bottom: CGFloat) {
        (self.top, self.bottom) = (top, bottom)
        super.init(frame: .zero)
        appearance = Look.dark
        wantsLayer = true
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor), content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor)])
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override func draw(_: NSRect) { NSColor.black.setFill(); NSBezierPath(cgPath: Self.path(bounds, top, bottom)).fill() }
    override func setFrameSize(_ s: NSSize) {
        if s != frame.size, layer?.mask != nil { layer?.mask = nil } // the mask is for the size it had
        super.setFrameSize(s)
        needsDisplay = true
    }

    static func path(_ r: CGRect, _ top: CGFloat, _ bottom: CGFloat) -> CGPath {
        let p = CGMutablePath(), t = min(top, r.width / 2, r.height / 2), b = min(bottom, r.width / 2, r.height - t)
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.midX, y: r.maxY), radius: max(t, 0))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.midY), radius: max(t, 0))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.midX, y: r.minY), radius: max(b, 0))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.midY), radius: max(b, 0))
        p.closeSubpath()
        return p
    }

    /// Grows (or shrinks) from the size it had, by its upper edge. Done by the window server in a third of a second; nothing moves after that.
    func grow(from old: NSSize) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window?.isVisible == true, let layer, old != bounds.size, old.width > 0 else { return }
        layoutSubtreeIfNeeded()
        let mask = CAShapeLayer(), from = CGRect(x: bounds.midX - old.width / 2, y: bounds.maxY - old.height, width: old.width, height: old.height)
        mask.frame = bounds
        mask.path = Self.path(bounds, top, bottom)
        let a = CASpringAnimation(keyPath: "path")
        (a.fromValue, a.stiffness, a.damping, a.mass) = (Self.path(from, top, bottom), 420, 36, 1)
        a.duration = min(a.settlingDuration, 0.45)
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.duration) = (0, 0.22)
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { [weak self] in if self?.layer?.mask === mask { self?.layer?.mask = nil; self?.window?.invalidateShadow() } } }
        layer.mask = mask
        mask.add(a, forKey: "grow")
        for v in subviews { v.wantsLayer = true; v.layer?.add(fade, forKey: "fade") }
        CATransaction.commit()
    }
}

/// The piece between the notch and what hangs under the menu bar. Clicks go through it to the menu bar.
@MainActor
final class Neck {
    static let flare: CGFloat = 10
    func owns(_ w: NSWindow) -> Bool { w === panel }
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    final class Drawing: NSView {
        var flare: CGFloat = 0 { didSet { needsDisplay = true } }
        /// As wide as the notch, and at its lower end round into what hangs there.
        override func draw(_: NSRect) {
            let r = bounds, f = min(flare, r.height), p = NSBezierPath()
            p.move(to: NSPoint(x: f, y: r.maxY))
            p.line(to: NSPoint(x: f, y: f))
            p.appendArc(withCenter: NSPoint(x: 0, y: f), radius: f, startAngle: 0, endAngle: -90, clockwise: true)
            p.line(to: NSPoint(x: r.maxX, y: 0))
            p.appendArc(withCenter: NSPoint(x: r.maxX, y: f), radius: f, startAngle: -90, endAngle: -180, clockwise: true)
            p.line(to: NSPoint(x: r.maxX - f, y: r.maxY))
            p.close()
            NSColor.black.setFill()
            p.fill()
        }
    }
    private let drawing = Drawing()
    init() {
        Neck.set(panel)
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.contentView = drawing
    }
    static func frame(_ p: Perch, flare: CGFloat) -> NSRect { p.below(NSSize(width: p.notch + 2 * flare, height: 0)).insetBy(dx: 0, dy: 0).union(p.hanging(NSSize(width: p.notch + 2 * flare, height: p.bar))) }
    func show(_ p: Perch?, flare: CGFloat) {
        guard let p, p.notch > 0, p.bar > 0 else { return panel.orderOut(nil) }
        drawing.flare = flare
        panel.setFrame(Self.frame(p, flare: flare), display: true)
        panel.orderFrontRegardless()
    }
    static func set(_ p: NSPanel) {
        p.level = Look.level
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        (p.isOpaque, p.backgroundColor, p.hasShadow, p.hidesOnDeactivate, p.isReleasedWhenClosed, p.animationBehavior, p.appearance) = (false, .clear, true, false, false, .none, Look.dark)
    }
}

/// A round button. Works on the first click, although its window isn't the active one, and not with the keyboard: Return in the box must never say yes.
class ShapeButton: NSButton {
    enum Kind { case main, soft, bare }
    /// Other colours than at the notch, for the window.
    struct Colors { let fill: NSColor, text: NSColor, hover: NSColor; static let window = Colors(fill: Paint.button, text: Paint.buttonText, hover: Paint.line), windowMain = Colors(fill: Paint.strong, text: Paint.strongText, hover: Paint.line) }
    private let kind: Kind, run: () -> Void, look: Colors?, radius: CGFloat?, isOn: Bool
    /// Whether it agrees to something. Then only the user's own mouse can press it: an agent that has the screen could say yes to itself otherwise.
    var isYes = false { didSet { if isYes { refusesFirstResponder = true } } }
    /// It allows something for longer. Also only for the user's own hand, but the keyboard is fine.
    var gives = false
    /// While the user's own mouse button is down on it.
    var isHeld = false
    private var isInside = false { didSet { needsDisplay = true } }
    init(_ title: String, _ kind: Kind = .soft, symbol: String? = nil, height: CGFloat = 36, look: Colors? = nil, radius: CGFloat? = nil, isOn: Bool = false, _ run: @escaping () -> Void) {
        (self.kind, self.run, self.look, self.radius, self.isOn) = (kind, run, look, radius, isOn)
        super.init(frame: .zero)
        (isBordered, refusesFirstResponder, target, action) = (false, true, self, #selector(go))
        focusRingType = look == nil ? .none : .default
        // In the window the keyboard can reach it. At the notch it never can, and a yes never anywhere.
        refusesFirstResponder = look == nil
        let color: NSColor = look?.text ?? (kind == .main ? .black : .white)
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(.init(pointSize: height * 0.38, weight: .semibold))
            (imagePosition, contentTintColor, toolTip) = (.imageOnly, color, title)
            setAccessibilityLabel(title)
            widthAnchor.constraint(equalToConstant: height).isActive = true
        } else {
            attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: height > 30 ? 14 : 13, weight: .semibold), .foregroundColor: color])
            widthAnchor.constraint(equalToConstant: ceil(attributedTitle.size().width) + height).isActive = true
        }
        heightAnchor.constraint(equalToConstant: height).isActive = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    /// The click that brings the window to the front presses nothing in it.
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { look == nil }
    override func mouseEntered(with _: NSEvent) { isInside = true }
    override func mouseExited(with _: NSEvent) { isInside = false }
    override func draw(_ r: NSRect) {
        let fill: NSColor? = if let look { (kind != .bare || isOn ? look.fill : isInside ? look.hover : nil)?.usingColorSpace(.sRGB) } else { switch kind { case .main: .white; case .soft: Look.soft; case .bare: isInside ? Look.soft : nil } }
        if let fill {
            (isInside && isEnabled && kind != .bare ? fill.blended(withFraction: 0.14, of: kind == .main ? .black : .white) ?? fill : fill).withAlphaComponent(isEnabled ? 1 : 0.7).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius ?? bounds.height / 2, yRadius: radius ?? bounds.height / 2).fill()
        }
        guard !isEnabled, image == nil else { return super.draw(r) }
        // macOS greys out the words of a button that waits, until nobody can read them.
        let t = NSMutableAttributedString(attributedString: attributedTitle), size = t.size()
        if let c = t.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor { t.addAttribute(.foregroundColor, value: c.withAlphaComponent(0.75), range: NSRange(location: 0, length: t.length)) }
        t.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: radius ?? bounds.height / 2, yRadius: radius ?? bounds.height / 2).fill() }
    @objc private func go() {
        // What stands there after the first click of two is something else: the next question, the next task.
        if look != nil, let e = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(e.type), e.clickCount > 1 { return }
        guard !isYes || isHeld, !(isYes || gives) || Press.isByHand else { return NSLog("“\(title)” was pressed by a program, and that doesn't count") }
        if isEnabled { run() }
    }
    override func mouseDown(with e: NSEvent) {
        isHeld = Press.isReal(e.cgEvent)
        super.mouseDown(with: e) // comes back when the button is up again
        isHeld = false
    }
    /// It has come up or moved, maybe under the pointer in the middle of a click, and that click must not count.
    func hold() {
        isEnabled = false
        holds += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self, holds] in if self?.holds == holds { self?.isEnabled = true } }
    }
    private var holds = 0
}

/// Work that goes on. It stands still, because something that turns all day costs power all day; it moves on a bit with each step of the work.
final class Ring: NSView {
    var steps = 0 { didSet { if steps != oldValue { needsDisplay = true } } }
    private let color: NSColor
    init(_ size: CGFloat, _ color: NSColor = Look.blue, steps: Int = 0) {
        (self.color, self.steps) = (color, steps)
        super.init(frame: .zero)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: size), heightAnchor.constraint(equalToConstant: size)])
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override func draw(_: NSRect) {
        let r = min(bounds.width, bounds.height) / 2 - 1.5, c = NSPoint(x: bounds.midX, y: bounds.midY), start = 90 - CGFloat(steps % 8) * 45
        for (from, to, alpha) in [(CGFloat(0), CGFloat(360), 0.3), (start - 90, start, 1)] {
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: r, startAngle: from, endAngle: to)
            (p.lineWidth, p.lineCapStyle) = (2, .round)
            color.withAlphaComponent(alpha).setStroke()
            p.stroke()
        }
    }
}

/// Moves with the words that are heard: flat until there are some, and flat again soon after. So it shows that they arrive, and not just that something moves.
final class Wave: NSView {
    private let count: Int, high: CGFloat, thick: CGFloat, space: CGFloat, color: NSColor
    private var words: String, calm: DispatchWorkItem?
    init(_ count: Int, _ high: CGFloat, _ color: NSColor, thick: CGFloat = 3, space: CGFloat = 4, words: String = "") {
        (self.count, self.high, self.color, self.thick, self.space, self.words) = (count, high, color, thick, space, words)
        super.init(frame: .zero)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: CGFloat(count) * (thick + space) - space), heightAnchor.constraint(equalToConstant: high)])
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    /// Moves with the words, for as long as nothing says how loud they are.
    func hear(_ s: String) {
        guard s != words else { return }
        words = s
        moved()
    }
    /// How loud it was, the newest first. It runs from the middle to both sides.
    private var levels: [Double] = []
    func hear(_ level: Double) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return } // then only with the words
        levels = Array(([level] + levels).prefix(count / 2 + 1))
        moved()
    }
    private func moved() {
        calm?.cancel()
        needsDisplay = true
        let c = DispatchWorkItem { MainActor.assumeIsolated { [weak self] in self?.words = ""; self?.levels = []; self?.needsDisplay = true } }
        calm = c
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: c)
    }
    override func draw(_: NSRect) {
        color.setFill()
        let seed = Double(words.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31 &+ $1.value) % 997 }) / 100
        for i in 0 ..< count {
            let x = Double(i), from = abs(x - Double(count - 1) / 2), a = !levels.isEmpty ? (Int(from) < levels.count ? levels[Int(from)] * (1.6 - from / Double(count)) : 0) : words.isEmpty ? 0 : abs(sin(x * 0.55 + seed) + 0.6 * sin(x * 1.37 + seed * 2)) * sin(.pi * (x + 0.5) / Double(count))
            let h = max(thick, (high * min(1, a * 0.75)).rounded())
            NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * (thick + space), y: (high - h) / 2, width: thick, height: h), xRadius: thick / 2, yRadius: thick / 2).fill()
        }
    }
}

/// A key, as it is drawn on a keyboard.
final class KeyCap: NSView {
    private let edge: NSColor
    init(_ s: String, _ color: NSColor = .white, _ edge: NSColor = NSColor(white: 0.32, alpha: 1)) {
        self.edge = edge
        super.init(frame: .zero)
        let t = Look.label(s, 12, .semibold, color)
        t.setContentCompressionResistancePriority(.required, for: .horizontal)
        t.translatesAutoresizingMaskIntoConstraints = false
        addSubview(t)
        NSLayoutConstraint.activate([t.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7), t.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7), t.topAnchor.constraint(equalTo: topAnchor, constant: 2), t.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)])
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override func draw(_: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        edge.setStroke()
        p.stroke()
    }
}
