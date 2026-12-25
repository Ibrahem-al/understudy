namespace Understudy.Tests;

/// <summary>The volume, the brightness, dark mode and the pages of Settings. Nothing on this PC changes here.</summary>
public class KnobTests : Checks
{
    private static Knob volume(Way w, int n = 0) => Knob.Volume(w, n);
    private static Knob brightness(Way w, int n) => Knob.Brightness(w, n);
    private static Knob dark(bool on) => Knob.Dark(on);
    [Fact] public void WhatTheySayWithoutAModel()
    {
        var all = new (Knob, string[])[]
        {
            (volume(Way.Off), ["mute", "Mute it.", "mute the sound", "please turn the sound off", "turn off the volume", "mute my pc", "silence"]),
            (volume(Way.On), ["unmute", "turn the sound back on", "unmute my computer"]),
            (volume(Way.At, 30), ["set the volume to 30", "volume 30%", "turn the volume down to 30 percent", "Can you set the volume to 30 percent please?", "put the sound at 30"]),
            (volume(Way.At, 100), ["volume to max", "set the volume to 250", "turn the volume up to the max"]), (volume(Way.At, 50), ["set the volume to half"]),
            (volume(Way.By, 12), ["turn it up", "volume up", "louder", "turn up the volume", "increase the volume", "make it louder", "turn the music up"]), (volume(Way.By, -12), ["turn it down", "Turn the volume down.", "quieter", "lower the volume"]),
            (volume(Way.By, 6), ["turn it up a bit", "a little louder", "turn the volume up a little bit"]), (volume(Way.By, -25), ["turn it down a lot", "much quieter"]), (volume(Way.By, 20), ["raise the volume by 20 percent"]), (volume(Way.By, -100), ["turn it all the way down", "turn it down all the way"]),
            (brightness(Way.At, 70), ["set the brightness to 70", "set the screen brightness to 70%"]), (brightness(Way.By, 12), ["make the screen brighter", "brightness up", "turn up the brightness", "increase the brightness of my screen"]),
            (brightness(Way.By, -12), ["dim the screen", "make my screen darker", "turn the brightness down"]), (brightness(Way.By, -6), ["make the screen a bit darker", "turn the brightness down a bit"]),
            (dark(true), ["dark mode", "turn on dark mode", "turn dark mode on", "switch to dark mode", "Hey, can you switch to dark mode?", "turn off light mode"]),
            (dark(false), ["light mode", "turn off dark mode", "switch to light mode", "turn dark mode off", "disable dark mode", "dark mode off", "get out of dark mode"]),
        };
        foreach (var (k, some) in all) foreach (var s in some) Expect(Words.Quickly(s) == k, $"{s}: {Words.Quickly(s)}");
        var pages = new (string, string[])[] { ("wifi", ["Open the Wi-Fi settings", "open wifi settings", "show me the wi-fi settings please"]), ("sound", ["open sound settings", "go to the audio settings"]), ("displays", ["open the display settings on my pc"]),
            ("updates", ["open the windows update settings"]), ("privacy", ["open privacy and security settings"]), ("bluetooth", ["open settings for bluetooth"]) };
        foreach (var (p, some) in pages) foreach (var s in some) Expect(Words.Quickly(s) is { What: Words.Quick.Settings } o && o.Page == SettingsPage.Named(p), $"{s}: {Words.Quickly(s)}");
        // A site, a video or something in an app that only sounds like it.
        foreach (var s in new[] { "turn on dark mode on youtube", "open github settings", "open the settings", "open my gmail settings", "turn it up on the tv in the living room", "mute the call with Sam", "what is the volume", "set the volume of the drum track to 30", "make the text darker", "find a louder speaker",
            "turn off the lights", "volume of a sphere", "open the settings of spotify", "make the picture brighter", "turn the page up", "mute #general in slack" }) Expect(Words.Quickly(s) == null, $"{s}: {Words.Quickly(s)}");
    }
    [Fact] public void ItSaysHowItIsNow()
    {
        List<string> did = [];
        IKnobs k(double level = 0.5, bool isMuted = false, double? light = 0.5) => new PretendKnobs(level, isMuted, light, did: did.Add);
        (bool, string) one(Knob what, IKnobs? on = null) => (on ?? k()).Turn(what);
        Expect(one(volume(Way.By, 12)) == (true, "The volume is at 62 percent.") && did.SequenceEqual(["volume 0.62 false"]), string.Join(", ", did));
        Expect(one(volume(Way.Off)) == (true, "The sound is off.") && one(volume(Way.At, 0)) == (true, "The sound is off.") && one(volume(Way.By, -100)) == (true, "The sound is off."));
        Expect(one(volume(Way.On), k(0, true)) == (true, "The volume is at 30 percent.") && one(volume(Way.On), k(0.4, true)) == (true, "The volume is at 40 percent."));
        Expect(one(volume(Way.By, 12), k(0.4, true)) == (true, "The volume is at 52 percent.") && one(volume(Way.By, -12), k(0.4, true)) == (true, "The sound is off."));
        Expect(one(brightness(Way.At, 0)) == (true, "The brightness is at 5 percent.") && one(brightness(Way.By, -12)) == (true, "The brightness is at 38 percent."));
        Expect(!one(brightness(Way.At, 10), k(light: null)).Item1);
        did.Clear();
        var one2 = k();
        Expect(one2.Turn(dark(true)) == (true, "Dark mode is on.") && k().Turn(dark(false)) == (true, "Dark mode is off already.") && did.SequenceEqual(["dark true"]));
        Expect(!new PretendKnobs { Volume = null }.Turn(volume(Way.Off)).IsDone);
    }
}
