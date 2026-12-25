import Foundation
import IOKit.pwr_mgt

/// Whether somebody may be watching or listening, from what keeps the display awake: a video, a call, a presentation, a game. macOS tells this without a permission.
package enum Playing {
    package static func isOn() -> Bool {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let d = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return true }
        return isOn(d.values.flatMap { $0 })
    }
    static func isOn(_ all: [[String: Any]], now: Date = Date()) -> Bool {
        all.contains { a in
            guard (a["AssertLevel"] as? NSNumber)?.intValue != 0, let type = a["AssertType"] as? String else { return false }
            let isAudio = (a["AssertName"] as? String)?.hasPrefix("com.apple.audio.") == true
            guard isAudio || ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"].contains(type) else { return false }
            // What only keeps the Mac awake says nothing about the user, and neither does what has been on for half a day.
            let name = (a["Process Name"] as? String ?? "").lowercased()
            guard !keepers.contains(where: name.contains) else { return false }
            return (a["AssertStartWhen"] as? Date).map { now.timeIntervalSince($0) < 6 * 3600 } ?? true
        }
    }
    private static let keepers = ["caffein", "stayawake", "amphetamine", "keepingyouawake", "lungo", "theine", "powerd", "jolt", "owly", "sleepless", "wakey"]
}
