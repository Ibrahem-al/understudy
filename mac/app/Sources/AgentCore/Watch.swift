import AppKit

/// Notices the user's own mouse and keyboard while an agent has their screen, and tells it from what programs press: those events carry the number
/// of the program. It keeps nothing of what is typed. Needs macOS's Accessibility permission; without it there is the Stop button and the shortcut.
@MainActor
package final class Watch {
    /// The rule by itself: when it counts as the user taking the Mac back, and when as Esc twice.
    package struct Judge {
        package enum Kind { case move(Double), press, escape }
        package enum Verdict { case nothing, touched, ended }
        private var path = 0.0, moved = 0.0, escaped = -10.0
        package init() {}
        /// A hand that only lies on the trackpad moves the pointer by a point or two.
        package mutating func hear(_ k: Kind, at now: Double) -> Verdict {
            switch k {
            case .move(let d):
                if now - moved > 0.5 { path = 0 }
                (path, moved) = (path + d, now)
                return path >= 6 ? .touched : .nothing
            case .press: return .touched
            case .escape:
                defer { escaped = now }
                return now - escaped <= 1 ? .ended : .touched
            }
        }
    }

    /// The user moved the mouse or pressed something. Called on the main thread, within the event.
    package var touched: () -> Void = {}, ended: () -> Void = {}
    /// It was a click, a scroll or a key, and not only the pointer. Comes before `touched`.
    package var pressed: () -> Void = {}
    /// Whether that was in a window of this app, or its shortcut. Then it isn't told as `pressed`.
    package var isOurs: (_ e: CGEvent, _ isKey: Bool) -> Bool = { _, _ in false }
    private var judge = Judge(), tap: CFMachPort?, source: CFRunLoopSource?
    package init() {}
    package var isOn: Bool { tap != nil }

    package func start() {
        guard tap == nil, Access.isAllowed else { return }
        judge = Judge()
        let kinds: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: kinds.reduce(0) { $0 | 1 << $1.rawValue }, callback: { _, type, e, me in
            MainActor.assumeIsolated { Unmanaged<Watch>.fromOpaque(me!).takeUnretainedValue().got(type, e) }
            return Unmanaged.passUnretained(e)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }
    package func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(tap)
        (self.tap, source) = (nil, nil)
    }

    private func got(_ t: CGEventType, _ e: CGEvent) {
        if t == .tapDisabledByTimeout || t == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return }
        guard e.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return }
        let k: Judge.Kind = switch t {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged: .move(abs(Double(e.getIntegerValueField(.mouseEventDeltaX))) + abs(Double(e.getIntegerValueField(.mouseEventDeltaY))))
        case .keyDown: e.getIntegerValueField(.keyboardEventKeycode) == 53 ? .escape : .press
        default: .press
        }
        if case .move = k {} else if !isOurs(e, t == .keyDown) { pressed() }
        switch judge.hear(k, at: ProcessInfo.processInfo.systemUptime) {
        case .nothing: break
        case .touched: touched()
        case .ended: ended()
        }
    }
}
