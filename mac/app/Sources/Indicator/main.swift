import AppKit

/// The pill under the menu bar that shows computer use is happening, with a Stop button.
///
/// Whoever controls the computer starts this program and keeps its standard input open:
///   in   one JSON object per line: {"tasks": ["Download the invoice", …], "agent": "Claude", "screen": false}
///        No tasks hides the pill. When the input closes (also after a crash) the program ends, so the pill can't be left behind.
///   out  "ready" once it can show, "stop" when the user clicks Stop
/// Nothing here animates or polls, so it costs no CPU while it is up.
struct Status: Decodable {
    var tasks: [String]
    var agent: String?
    /// True while the user's own screen is in use, false for hidden work.
    var screen: Bool?
}

func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }

final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Works on the first click, although the pill never becomes the active window.
final class StopButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class Pill: NSObject {
    private static let height: CGFloat = 30, maxWidth: CGFloat = 480
    private let panel = PillPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let dot = NSView(), title = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: ""), more = NSTextField(labelWithString: "")
    private let stop = StopButton(title: "Stop", target: nil, action: nil)
    private let row = NSStackView()

    override init() {
        super.init()
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.title = "Computer use"

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        for f in [detail, more] { f.font = .systemFont(ofSize: 12); f.textColor = .secondaryLabelColor }
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stop.target = self
        stop.action = #selector(stopped)
        stop.bezelStyle = .accessoryBarAction
        stop.controlSize = .small
        stop.setAccessibilityLabel("Stop computer use")

        for v in [dot, title, detail, more, stop] { row.addArrangedSubview(v) }
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 8)
        row.translatesAutoresizingMaskIntoConstraints = false

        let back = NSVisualEffectView()
        back.material = .popover
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = Self.height / 2
        back.layer?.masksToBounds = true
        back.layer?.borderWidth = 1
        back.addSubview(row)
        panel.contentView = back
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
            row.leadingAnchor.constraint(equalTo: back.leadingAnchor), row.trailingAnchor.constraint(equalTo: back.trailingAnchor),
            row.topAnchor.constraint(equalTo: back.topAnchor), row.bottomAnchor.constraint(equalTo: back.bottomAnchor),
            row.widthAnchor.constraint(lessThanOrEqualToConstant: Self.maxWidth),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func show(_ s: Status) {
        guard let first = s.tasks.first else { return panel.orderOut(nil) }
        let onScreen = s.screen == true, color: NSColor = onScreen ? .systemOrange : .systemBlue
        dot.layer?.backgroundColor = color.cgColor
        panel.contentView?.layer?.borderColor = color.withAlphaComponent(0.55).cgColor
        title.stringValue = "\(s.agent ?? "An agent") is using \(onScreen ? "your screen" : "the computer, hidden")"
        detail.stringValue = first
        more.stringValue = "+\(s.tasks.count - 1) more"
        more.isHidden = s.tasks.count < 2
        detail.toolTip = s.tasks.joined(separator: "\n")
        place()
        panel.orderFrontRegardless()
    }

    /// Centered under the menu bar of the main display.
    @objc private func place() {
        guard let screen = NSScreen.screens.first else { return }
        let width = min(ceil(row.fittingSize.width), Self.maxWidth), area = screen.visibleFrame
        panel.setFrame(NSRect(x: round(area.midX - width / 2), y: area.maxY - Self.height - 6, width: width, height: Self.height), display: true)
    }

    @objc private func stopped() {
        title.stringValue = "Stopping…"
        say("stop")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let pill = Pill()
Thread.detachNewThread {
    while let line = readLine() {
        guard let s = try? JSONDecoder().decode(Status.self, from: Data(line.utf8)) else { continue }
        DispatchQueue.main.async { pill.show(s) }
    }
    exit(0)
}
DispatchQueue.main.async { say("ready") }
app.run()
