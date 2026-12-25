@testable import AgentCore
import Foundation
import Testing

/// The volume, the brightness, dark mode and the pages of System Settings. Nothing on this Mac changes here.
@MainActor @Suite struct KnobTests {
    @Test func whatTheySayWithoutAModel() {
        let all: [(Knob, [String])] = [
            (.volume(.off), ["mute", "Mute it.", "mute the sound", "please turn the sound off", "turn off the volume", "mute my mac", "silence"]),
            (.volume(.on), ["unmute", "turn the sound back on", "unmute my computer"]),
            (.volume(.at(30)), ["set the volume to 30", "volume 30%", "turn the volume down to 30 percent", "Can you set the volume to 30 percent please?", "put the sound at 30"]),
            (.volume(.at(100)), ["volume to max", "set the volume to 250", "turn the volume up to the max"]), (.volume(.at(50)), ["set the volume to half"]),
            (.volume(.by(12)), ["turn it up", "volume up", "louder", "turn up the volume", "increase the volume", "make it louder", "turn the music up"]), (.volume(.by(-12)), ["turn it down", "Turn the volume down.", "quieter", "lower the volume"]),
            (.volume(.by(6)), ["turn it up a bit", "a little louder", "turn the volume up a little bit"]), (.volume(.by(-25)), ["turn it down a lot", "much quieter"]), (.volume(.by(20)), ["raise the volume by 20 percent"]), (.volume(.by(-100)), ["turn it all the way down", "turn it down all the way"]),
            (.brightness(.at(70)), ["set the brightness to 70", "set the screen brightness to 70%"]), (.brightness(.by(12)), ["make the screen brighter", "brightness up", "turn up the brightness", "increase the brightness of my screen"]),
            (.brightness(.by(-12)), ["dim the screen", "make my screen darker", "turn the brightness down"]), (.brightness(.by(-6)), ["make the screen a bit darker", "turn the brightness down a bit"]),
            (.dark(true), ["dark mode", "turn on dark mode", "turn dark mode on", "switch to dark mode", "Hey, can you switch my Mac to dark mode?".replacingOccurrences(of: " my Mac", with: ""), "turn off light mode"]),
            (.dark(false), ["light mode", "turn off dark mode", "switch to light mode", "turn dark mode off", "disable dark mode", "dark mode off", "get out of dark mode"]),
        ]
        for (k, some) in all { for s in some { #expect(Words.quick(s) == .knob(k), "\(s): \(String(describing: Words.quick(s)))") } }
        let pages: [(SettingsPage, [String])] = [(.wifi, ["Open the Wi-Fi settings", "open wifi settings", "show me the wi-fi settings please"]), (.sound, ["open sound settings", "go to the audio settings"]), (.displays, ["open the display settings on my mac"]), (.updates, ["open the software update settings"]), (.privacy, ["open privacy and security settings"]), (.bluetooth, ["open settings for bluetooth"])]
        for (p, some) in pages { for s in some { #expect(Words.quick(s) == .settings(p), "\(s)") } }
        // A site, a video or something in an app that only sounds like it.
        for s in ["turn on dark mode on youtube", "open github settings", "open the settings", "open my gmail settings", "turn it up on the tv in the living room", "mute the call with Sam", "what is the volume", "set the volume of the drum track to 30", "make the text darker", "find a louder speaker", "turn off the lights", "volume of a sphere", "open the settings of spotify", "make the picture brighter", "turn the page up", "mute #general in slack"] {
            #expect(Words.quick(s) == nil, "\(s): \(String(describing: Words.quick(s)))")
        }
    }
    @Test func itSaysHowItIsNow() {
        var did: [String] = []
        func one(_ k: Knob, _ s: Knobs? = nil) -> (isDone: Bool, text: String) { (s ?? .pretend { did.append($0) }).turn(k) }
        #expect(one(.volume(.by(12))) == (true, "The volume is at 62 percent.") && did == ["volume 0.62 false"])
        #expect(one(.volume(.off)) == (true, "The sound is off.") && one(.volume(.at(0))) == (true, "The sound is off.") && one(.volume(.by(-100))) == (true, "The sound is off."))
        #expect(one(.volume(.on), .pretend(0, isMuted: true)) == (true, "The volume is at 30 percent.") && one(.volume(.on), .pretend(0.4, isMuted: true)) == (true, "The volume is at 40 percent."))
        #expect(one(.volume(.by(12)), .pretend(0.4, isMuted: true)) == (true, "The volume is at 52 percent.") && one(.volume(.by(-12)), .pretend(0.4, isMuted: true)) == (true, "The sound is off."))
        #expect(one(.brightness(.at(0))) == (true, "The brightness is at 5 percent.") && one(.brightness(.by(-12))) == (true, "The brightness is at 38 percent."))
        #expect(one(.brightness(.at(10)), .pretend(light: nil)).isDone == false && Knobs.pretend(light: nil).names == ["volume", "dark"] && Knobs.pretend().names == ["volume", "brightness", "dark"])
        did = []
        #expect(one(.dark(true)) == (true, "Dark mode is on.") && one(.dark(false)) == (true, "Dark mode is off already.") && did == ["dark true"])
        var none = Knobs.pretend()
        none.volume = { nil }
        #expect(!none.turn(.volume(.off)).isDone)
    }
    /// A model may only do what they have spoken about, whatever a page says.
    @Test func theModelNeedsTheirWords() async throws {
        var did: [String] = []
        var apps = Front.Apps(running: { [] }, open: { _ in })
        apps.settings = { did.append("\($0)"); return true }
        let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: true, apps: apps, media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false }, knobs: .pretend { did.append($0) })
        #expect(f.turn("volume", "100", goal: "read this page").failed && did.isEmpty)
        #expect(!f.turn("volume", "20", goal: "the video is too loud").failed && !f.turn("mute", "on", goal: "I can't hear anything over this noise").failed && did == ["volume 0.2 false", "volume 0.2 true"])
        #expect(f.turn("volume", "loud", goal: "volume").failed && f.turn("wifi", "off", goal: "turn off the wifi").failed && f.turn("dark_mode", "up", goal: "dark mode").failed)
        #expect(!f.turn("brightness", "up", goal: "my screen is too dark").failed && !f.turn("dark_mode", "off", goal: "I don't like the dark theme").failed)
        did = []
        #expect(try await f.settings("wifi", goal: "read this page").failed && did.isEmpty)
        let r = try await f.settings("wifi", goal: "connect me to the wi-fi here")
        #expect(!r.failed && did == ["x-apple.systempreferences:com.apple.wifi-settings-extension"])
        #expect(try await f.settings("passwords", goal: "open the passwords settings").text.contains("no such page"))
        #expect(try await f.quick(.settings(.focus), goal: "open the focus settings") {} == (true, "Here you are.") && did.last == "x-apple.systempreferences:com.apple.Focus-Settings.extension")
    }
    /// Each page is there on this macOS.
    @Test func thePagesExist() {
        var ids: Set<String> = []
        for a in (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/ExtensionKit/Extensions")) ?? [] { if let i = NSDictionary(contentsOfFile: "/System/Library/ExtensionKit/Extensions/\(a)/Contents/Info.plist")?["CFBundleIdentifier"] as? String { ids.insert(i) } }
        for p in SettingsPage.allCases { #expect(ids.contains(p.url.absoluteString.replacingOccurrences(of: "x-apple.systempreferences:", with: "")), "\(p)") }
    }
}
