// What the app and the island's widget both compile (scripts/island.sh builds this file into each).

import Foundation

/// All the widget is given to draw.
struct IslandState: Codable, Hashable {
    enum Kind: String, Codable, Hashable { case work, screen, ask }
    var kind: Kind
    var title, text: String
    var detail = ""
    /// A question's id, the hash of all its words, and a secret made for this showing of it. An answer must carry all three.
    var question = 0, hash = "", key = ""
    /// A question's buttons, and which of them refuses.
    var buttons: [Button] = [], refuse: Int?
    /// The title of the Stop button, empty without one.
    var stop = ""
    struct Button: Codable, Hashable { let title: String, strong: Bool }
}

struct IslandPressed: Equatable {
    /// `button` is a place in `IslandState.buttons`, or one of these.
    static let stop = -1, showInPill = -2
    let button: Int, question: Int, hash: String, key: String
}

/// Where presses arrive. Only the app listens, so a press that runs anywhere else does nothing.
enum IslandInbox {
    @MainActor static var received: (IslandPressed) -> Void = { _ in }
}

// Older SDKs have an ActivityKit that can be imported but is marked unusable on the Mac, so its version is asked for too.
#if canImport(ActivityKit, _version: 313.3)
import ActivityKit
import AppIntents

@available(macOS 27.3, *)
struct IslandAttributes: ActivityAttributes {
    typealias ContentState = IslandState
}

/// A button in the island. As a LiveActivityIntent it runs in the app's own process, not in the widget's.
@available(macOS 27.3, *)
struct IslandPress: LiveActivityIntent {
    static let title: LocalizedStringResource = "Answer in the island"
    static let isDiscoverable = false // not for Shortcuts, Spotlight or Siri
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication // not from a locked screen

    @Parameter(title: "Button") var button: Int
    @Parameter(title: "Question") var question: Int
    @Parameter(title: "Words") var hash: String
    @Parameter(title: "Key") var key: String

    init() {}
    init(_ button: Int, _ s: IslandState) {
        self.button = button
        question = s.question
        hash = s.hash
        key = s.key
    }

    @MainActor func perform() async throws -> some IntentResult {
        IslandInbox.received(.init(button: button, question: question, hash: hash, key: key))
        return .result()
    }
}
#endif
