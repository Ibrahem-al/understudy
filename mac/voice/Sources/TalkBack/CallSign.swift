import AppKit

/// Shows in the menu bar that a call is on, whoever started it, and can end it. This is Talk Back's own sign, so it doesn't depend on what Understudy shows.
@MainActor final class CallSign: NSObject {
    private var item: NSStatusItem?
    private let end: () -> Void, open: () -> Void
    init(end: @escaping () -> Void, open: @escaping () -> Void) { self.end = end; self.open = open }

    func show(_ on: Bool, ending: Bool = false, resting: Bool = false) {
        guard on else { if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; return }
        let i = item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); item = i; i.isVisible = true
        let text = ending ? "Talk Back is ending the call" : resting ? "Talk Back's microphone is off, and the work goes on" : "Talk Back is listening"
        i.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: text); i.button?.contentTintColor = ending || resting ? nil : .systemTeal; i.button?.toolTip = text
        let m = NSMenu(), head = NSMenuItem(title: text, action: nil, keyEquivalent: ""), stop = NSMenuItem(title: "End Call", action: ending ? nil : #selector(ended), keyEquivalent: ""), window = NSMenuItem(title: "Show Window", action: #selector(opened), keyEquivalent: "")
        for x in [stop, window] { x.target = self }
        m.items = [head, .separator(), stop, window]; i.menu = m
    }
    @objc private func ended() { end() }
    @objc private func opened() { open() }
}
