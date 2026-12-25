/// Whether the user really pressed the key that starts a call. Understudy says so, but this app looks for itself: see `OwnKey`.
public enum KeyProof {
    /// The shortcuts that Understudy offers. Others don't count, so that nobody can make a key of everyday typing the one that starts a call.
    public static let known = ["option+space", "option+shift+space", "command+shift+space", "control+shift+space", "option+return"]
    /// What Understudy has when its settings don't say.
    public static let usual = "option+shift+space"

    /// Without having seen the shortcut: whether a key and a modifier such as ⌥ were pressed right before the app was opened, or since. All in seconds before now.
    /// `opened` 0: it was open already, and only what was pressed right now counts.
    public static func fits(opened: Double, key: Double, modifier: Double, modifierIsDown: Bool) -> Bool {
        (0..<10).contains(opened) && key < opened + (opened > 0 ? 4 : 1.5) && (modifierIsDown || modifier < opened + (opened > 0 ? 4 : 1.5))
    }
}
