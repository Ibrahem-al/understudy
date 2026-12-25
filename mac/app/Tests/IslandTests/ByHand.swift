@testable import understudy
import AppKit
import Testing

/// What the user's own finger does, without a mouse: the button is held, and the event that is going on carries no program's number.
@MainActor func press(_ b: NSButton?, from pid: Int64 = 0, isHeld: Bool = true) throws {
    let c = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
    c.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
    c.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1e9)
    let e = try #require(NSEvent(cgEvent: c))
    Press.event = { e }
    (b as? ShapeButton)?.isHeld = isHeld && pid == 0
    b?.performClick(nil)
    (b as? ShapeButton)?.isHeld = false
    Press.event = { NSApp.currentEvent }
}
