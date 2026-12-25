import AppKit
import ApplicationServices
import AVFoundation

/// macOS's permission to read and press other apps' windows (Accessibility). It is asked for from the menu or a terminal: the connection for
/// agents has no command for it.
package enum Access {
    package enum Step { case nothing, ask, reopen }
    /// What macOS calls a page of its settings. "Accessibility" has another name since macOS 27, so it is read from macOS itself.
    private static func title(_ key: String, _ usual: String) -> String {
        let s = Bundle(path: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex")?.localizedString(forKey: key, value: usual, table: "Localizable") ?? usual
        return s.isEmpty || s == key || s.count > 60 ? usual : s
    }
    package static let pageName = title("ACCESSIBILITY", "Accessibility"), automationName = title("AUTOMATION", "Automation")
    package static var isAllowed: Bool { AXIsProcessTrusted() }

    /// macOS asks on behalf of whoever started the program. From a terminal that would be the terminal, so the app is opened for it.
    package static func step(isAllowed: Bool, openedByMacOS: Bool) -> Step { !openedByMacOS ? .reopen : isAllowed ? .nothing : .ask }

    /// Has macOS ask the user, and opens the page where they say yes. Asking is also what puts the app on the list there.
    @discardableResult package static func ask() -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        return NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// The page where the user can switch this on. Safari's own settings can't be opened from outside, so that one only brings Safari to the front.
    /// False when it didn't come up.
    @MainActor package static func open(_ w: Switch) -> Bool {
        switch w {
        case .accessibility: ask()
        case .automation: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
        case .javascript: Rules.find("Safari").map { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) } ?? false
        }
    }

    /// Whether macOS lets the voice hear. A program inside this app counts as this app there, wherever it lies in it (tried). So this app needs the text and
    /// the right for it (Resources), and can say how it is. `ask`: macOS hasn't asked the user yet, and does at the first conversation. This never asks.
    package enum Microphone { case ask, off, on }
    package static var microphone: Microphone { switch AVCaptureDevice.authorizationStatus(for: .audio) { case .authorized: .on; case .notDetermined: .ask; default: .off } }
    package static func microphoneSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }
}

package extension Switch {
    /// As macOS or Safari names it.
    var name: String { switch self { case .accessibility: Access.pageName; case .automation: Access.automationName; case .javascript: "Allow JavaScript from Apple Events" } }
    /// Where it is, in words that can be said out loud.
    var place: String {
        switch self {
        case .accessibility: "It’s in System Settings, under Privacy & Security. Switch on \(Home.name) there."
        case .automation: "It’s in System Settings, under Privacy & Security. Switch on Safari below \(Home.name)."
        case .javascript: "It’s in Safari’s settings, under Developer. If there is no such page, switch on “Show features for web developers” under Advanced first."
        }
    }
    var reason: String {
        switch self {
        case .accessibility: "So that I can work in your apps, and press play and pause for you."
        case .automation: "So that I can open, show and close tabs in your Safari."
        case .javascript: "So that I can read and click in the pages in your Safari."
        }
    }
}
