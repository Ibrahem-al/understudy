namespace Understudy;

/// <summary>What plays or pauses what is on.</summary>
public enum Media { Play, Pause, Next, Previous }

/// <summary>How far one of the few things of the PC itself goes that change when the user asks. In percent of the whole.</summary>
public enum Way { At, By, On, Off }

/// <summary>How loud it is, how bright, and dark mode. All of them can be put back in a second. Everything else in Settings is only opened for them.</summary>
public sealed record Knob(string What, Way Way, int N = 0)
{
    public static Knob Volume(Way w, int n = 0) => new("volume", w, n);
    public static Knob Brightness(Way w, int n) => new("brightness", w, n);
    public static Knob Dark(bool on) => new("dark", on ? Way.On : Way.Off);
    /// <summary>About what a few presses of the key do.</summary>
    internal const int Step = 12;

    /// <summary>What a model asked for: <paramref name="to"/> is a number, "up", "down", "on" or "off".</summary>
    public static Knob? From(string what, string to)
    {
        var t = to.ToLowerInvariant().Trim(' ', '%', '\t', '\n', '\r');
        var isNumber = int.TryParse(t, System.Globalization.NumberStyles.AllowLeadingSign, System.Globalization.CultureInfo.InvariantCulture, out var n);
        (Way Way, int N)? way = isNumber && (t.StartsWith('+') || t.StartsWith('-')) ? (Way.By, Math.Clamp(n, -100, 100)) : isNumber ? (Way.At, Math.Clamp(n, 0, 100))
            : t switch { "up" => (Way.By, Step), "down" => (Way.By, -Step), "on" => (Way.On, 0), "off" => (Way.Off, 0), _ => null };
        return (what, way) switch
        {
            (_, null) => null,
            ("volume", { } w) => Volume(w.Way, w.N),
            ("mute", { Way: Way.On }) => Volume(Way.Off),
            ("mute", { Way: Way.Off }) => Volume(Way.On),
            ("brightness", { Way: Way.At or Way.By } w) => Brightness(w.Way, w.N),
            ("dark_mode", { Way: Way.On or Way.Off } w) => Dark(w.Way == Way.On),
            _ => null,
        };
    }
    /// <summary>Whether the user has said anything about it. A page has no business in how loud it is here.</summary>
    public bool IsMeant(string goal) => Rx.Has(goal, @"\b(" + What switch
    {
        "volume" => "volume|sounds?|audio|loud(er|ly)?|quiet(er|ly)?|(un)?mute|silen(t|ce)|hear|noise|speakers?|music|(turn|lower|raise|bring) (it|that|this)",
        "brightness" => "bright(er|ness|en)?|dark(er|ness)?|dim(mer)?|screen|display|glare",
        _ => "dark|light|theme|appearance|night",
    } + @")\b");
}

public static partial class Words
{
    /// <summary>"Turn it up a bit", "set the volume to 30", "dark mode on". <paramref name="t"/> is in small letters, without "please" and the like around it.</summary>
    private static Knob? KnobIn(string t)
    {
        string[]? all(string p) => Matches("^(?:" + p + ")$", t).FirstOrDefault();
        const string pc = "(?:pc|mac|computer|laptop)", sound = "(?:(?:the |my |this )?(?:volume|sound|audio)(?: (?:level|of (?:the|my|this) (?:" + pc + "|video|music)|on (?:the|my|this) " + pc + "))?)", it = "(?:it|this|that|the (?:video|music|song|movie|tv)|" + sound + ")";
        const string screen = "(?:(?:the |my |this )?(?:screen|display|monitor))", light = "(?:(?:the |my )?(?:(?:screen|display) )?brightness(?: of (?:the|my) (?:screen|display))?)";
        const string some = "( (?:just )?(?:a (?:little |tiny )?(?:bit|little|touch|notch|tad)|slightly|some|a lot|way|much|all the way|by [0-9]{1,3} ?(?:%|percent)?))?", number = "([0-9]{1,3} ?(?:%|percent)?|half(?: way)?|max(?:imum)?|full|zero|the max(?:imum)?|the minimum|min(?:imum)?)";
        static int? digits(string s) => Matches("[0-9]+", s).FirstOrDefault() is { } m && int.TryParse(m[0], out var n) ? Math.Min(n, 100) : null;
        // How far, from what they have said about it.
        static int far(string s) => digits(s) ?? (s.Contains("all the way") ? 100 : s.Contains("a lot") || s.Contains("way") || s.Contains("much") ? 25 : s == "" || s.Contains("some") ? Knob.Step : 6);
        static int at(string s) => digits(s) ?? (s.StartsWith("half") ? 50 : s.Contains("max") || s.Contains("full") ? 100 : 0);
        static int signed(string s, bool down) => down ? -far(s) : far(s);

        if (all($"(?:mute|silence)(?: {it}| (?:the |my |this )?{pc})?|(?:turn|switch) (?:off {sound}|{sound} off)|(?:sound|volume|audio) off") != null) return Knob.Volume(Way.Off);
        if (all($"unmute(?: {it}| (?:the |my |this )?{pc})?|(?:turn|switch) (?:(?:back )?on {sound}|{sound} (?:back )?on)|(?:sound|volume|audio) on") != null) return Knob.Volume(Way.On);
        if (all($"(?:(?:set|turn|put|change|make|bring|get) )?{sound}(?: (?:up|down))? (?:to|at) {number}|volume {number}") is { } a) return Knob.Volume(Way.At, at(a[1] + a[2]));
        if (all($"(?:turn|crank|bring|put) (?:{it}(?: back)? (up|down)|(up|down) {it}){some}") is { } b) return Knob.Volume(Way.By, signed(b[3], b[1] + b[2] == "down"));
        if (all($"(?:turn|crank|bring|put) {it} all the way (up|down)") is { } c) return Knob.Volume(Way.By, c[1] == "down" ? -100 : 100);
        if (all($"(?:volume|sound|audio) (up|down){some}") is { } d) return Knob.Volume(Way.By, signed(d[2], d[1] == "down"));
        if (all($"(increase|raise|decrease|lower|reduce) {sound}{some}") is { } e) return Knob.Volume(Way.By, signed(e[2], e[1] is "decrease" or "lower" or "reduce"));
        if (all($"(?:make {it} )?((?:a (?:little |tiny )?(?:bit |little )?|much |way )?)(louder|quieter|softer)") is { } f) return Knob.Volume(Way.By, signed(f[1].Trim(' '), f[2] != "louder"));

        if (all($"(?:(?:set|turn|put|change|make|bring|get) )?{light}(?: (?:up|down))? (?:to|at) {number}") is { } g) return Knob.Brightness(Way.At, at(g[1]));
        if (all($"(?:turn|bring|put) (?:{light}(?: back)? (up|down)|(up|down) {light}){some}") is { } h) return Knob.Brightness(Way.By, signed(h[3], h[1] + h[2] == "down"));
        if (all($"brightness (up|down){some}") is { } i) return Knob.Brightness(Way.By, signed(i[2], i[1] == "down"));
        if (all($"(increase|raise|decrease|lower|reduce) {light}{some}") is { } j) return Knob.Brightness(Way.By, signed(j[2], j[1] is "decrease" or "lower" or "reduce"));
        if (all($"make {screen} ((?:a (?:little |tiny )?(?:bit |little )?|much |way )?)(brighter|darker|dimmer)|(brighten|dim) {screen}{some}") is { } k) return Knob.Brightness(Way.By, signed((k[1] + k[4]).Trim(' '), (k[2] + k[3]) is "darker" or "dimmer" or "dim"));

        const string on = "(?:(?:turn|switch) on|enable|activate|use|(?:switch|change|go|put it|set it) (?:back )?(?:to|in|into))", off = "(?:(?:turn|switch) off|disable|deactivate|get out of)", of = "(?: (?:on|for) (?:the|my|this) " + pc + ")?";
        if (all($"(?:{on} )?(?:the )?dark (?:mode|theme)(?: on)?{of}|(?:turn|switch) (?:the )?dark (?:mode|theme) (?:back )?on{of}|{off} (?:the )?light (?:mode|theme){of}") != null) return Knob.Dark(true);
        if (all($"(?:{on} )?(?:the )?light (?:mode|theme)(?: on)?{of}|(?:turn|switch) (?:the )?dark (?:mode|theme) (?:back )?off{of}|dark mode off|{off} (?:the )?dark (?:mode|theme){of}") != null) return Knob.Dark(false);
        return null;
    }
    /// <summary>"Open the Wi-Fi settings".</summary>
    private static SettingsPage? SettingsIn(string t)
    {
        const string go = "(?:open up|open|show me|show|pull up|bring up|go to|take me to|get me to)", app = "(?: (?:in|on|of|from) (?:the )?(?:windows settings|system settings|settings app|settings|(?:my|this|the) (?:pc|mac|computer|laptop)))?";
        return Matches($"^{go} (?:up )?(?:the |my )?(.+?) (?:settings|preferences|settings page){app}$|^{go} (?:the )?(?:settings|preferences) (?:for|of) (?:the |my )?(.+?)$", t).FirstOrDefault() is { } m && m[1] is not ("system" or "mac" or "pc" or "windows" or "the") ? SettingsPage.Named(m[1] + m[2]) : null;
    }
}

/// <summary>The pages of Settings that are opened for the user when they ask. What is on them stays up to the user.</summary>
public sealed record SettingsPage(string Name, string Id, string[] Others)
{
    public static readonly SettingsPage[] All =
    [
        P("wifi", "network-wifi", "wi-fi", "wireless"), P("bluetooth", "bluetooth", "devices"), P("network", "network-status", "internet", "ethernet"), P("vpn", "network-vpn"), P("hotspot", "network-mobilehotspot", "mobile hotspot"), P("airplane", "network-airplanemode", "airplane mode", "flight mode"),
        P("sound", "sound", "audio", "volume", "speaker", "speakers", "output"), P("displays", "display", "display", "screen", "monitor", "resolution"), P("brightness", "display"), P("nightlight", "nightlight", "night light", "night shift"),
        P("battery", "powersleep", "power", "energy", "charging", "sleep"), P("notifications", "notifications", "notification"), P("focus", "quiethours", "do not disturb", "focus assist"),
        P("appearance", "colors", "dark mode", "theme", "colors", "colours", "themes"), P("wallpaper", "personalization-background", "background", "desktop picture", "desktop background"), P("taskbar", "taskbar"), P("start", "personalization-start", "start menu"), P("lockscreen", "lockscreen", "lock screen", "screensaver", "screen saver"),
        P("keyboard", "typing", "typing"), P("trackpad", "devices-touchpad", "touchpad"), P("mouse", "mousetouchpad"), P("printers", "printers", "printer", "printers and scanners", "scanner"), P("language", "regionlanguage", "language and region", "region"), P("clock", "dateandtime", "date and time", "date", "time", "time zone"),
        P("storage", "storagesense", "disk space"), P("updates", "windowsupdate", "windows update", "software update", "update", "software updates"), P("about", "about", "about this pc", "pc info"), P("accessibility", "easeofaccess", "ease of access"), P("magnifier", "easeofaccess-magnifier"), P("narrator", "easeofaccess-narrator"),
        P("privacy", "privacy", "privacy and security", "security"), P("microphone", "privacy-microphone"), P("camera", "privacy-webcam", "webcam"), P("startup", "startupapps", "startup apps", "login items", "startup items"), P("apps", "appsfeatures", "installed apps", "apps and features"), P("defaultapps", "defaultapps", "default apps", "default browser"),
        P("clipboard", "clipboard"), P("multitasking", "multitasking", "snap"), P("accounts", "emailandaccounts", "email and accounts", "internet accounts"), P("backup", "backup"),
    ];
    private static SettingsPage P(string name, string id, params string[] others) => new(name, id, others);
    public string Address => "ms-settings:" + Id;
    private static string Bare(string s) => string.Concat(s.ToLowerInvariant().Replace("&", "and").Where(char.IsLetter));
    public static SettingsPage? Named(string s) { var n = Bare(s); return n == "" ? null : All.FirstOrDefault(p => p.Others.Prepend(p.Name).Any(o => Bare(o) == n)); }
    /// <summary>Whether the user's words are about it, or about settings at all.</summary>
    public bool IsMeant(string goal)
    {
        // Without what people say about a thousand other things.
        string[] usual = ["about", "general", "time", "date", "background", "power", "output", "accounts", "start", "typing", "sleep", "devices", "apps", "security", "region", "language", "backup", "snap", "update", "focus"];
        var names = Others.Append(Name).Except(usual).Select(System.Text.RegularExpressions.Regex.Escape);
        return Rx.Has(goal.Replace('’', '\''), @"\b(" + string.Join('|', new[] { "settings?", "preferences" }.Concat(names).Concat(Also)) + @")\b");
    }
    /// <summary>What they speak of when they mean it.</summary>
    private string[] Also => Name switch
    {
        "bluetooth" => ["air ?pods?", "headphones?", "earbuds?", "headset", "pair(ing)?"],
        "storage" => ["(disk|free|enough|hard drive) (space|storage)", @"(space|storage)\b.{0,30}\b(left|free|full)", "how much (space|storage)", "disk", "(is|computer|pc|windows|laptop|hard drive|drive)('?s)?( almost| nearly)? full", "(out of|low on) (space|storage)"],
        "wallpaper" => ["(desktop|pc|windows|screen|computer|laptop|my|new|different)(.s)? background", "background (picture|image|photo|of (my|the) (desktop|screen|pc|computer))"],
        "battery" => ["low power", "power (mode|saving|saver|use|usage|consumption)", "sav(e|ing) power", "(go(es|ing)?|put|fall(s|ing)?) (it |(the|my) (pc|computer|laptop|screen) )?to sleep"],
        "sound" => ["(output|input)( device)?", "microphones?", "mic"],
        "about" => ["about (this|my|the) (pc|computer|laptop)", "(windows|os|system|which|what) version", "version of windows", "serial number", "(what|which) (pc|windows)", "how much (ram|memory)"],
        "clock" => ["(date|time) (and|&) (date|time)", "(12|24|twelve|twenty.four).hour", "(my|the) time'?s wrong", "clock", @"(wrong|change|set|fix|adjust|correct)( the| my)?( \w+)? (time|date)", "(time|date) (is |on (my|this|the) (pc|computer|laptop)|shown)"],
        "accounts" => ["(mail|google|e-?mail|internet|outlook|exchange|my) accounts?", "accounts? (on|of|in) (this|my|the) (pc|computer|laptop)"],
        "updates" => ["up to date", "updates?"],
        "start" => ["start menu"],
        "language" => ["(display|windows|pc|computer|system|keyboard) language", "language (of|on) (my|this|the|windows)"],
        "apps" => ["(installed|uninstall|remove) (apps?|programs?)", "uninstall"],
        "privacy" => ["(windows|pc|computer) security"],
        _ => [],
    };
    public bool Equals(SettingsPage? o) => o?.Name == Name;
    public override int GetHashCode() => Name.GetHashCode();
}

/// <summary>What changes them. The real ones are Windows's own, and tests have some that only pretend.</summary>
public interface IKnobs
{
    /// <summary>Between 0 and 1. Null when there is nothing that plays sound.</summary>
    (double Level, bool IsMuted)? Volume { get; }
    bool SetVolume(double? level, bool? isMuted);
    /// <summary>Null for a screen that can't be changed from here, as most that stand on a desk.</summary>
    double? Brightness { get; }
    bool SetBrightness(double level);
    bool IsDark { get; }
    bool SetDark(bool on);
}
public static class KnobTurning
{
    /// <summary>Does it and says how it is now, in words for the user.</summary>
    public static (bool IsDone, string Text) Turn(this IKnobs k, Knob what)
    {
        static int percent(double d) => (int)Math.Round(d * 100, MidpointRounding.AwayFromZero);
        double after(double now) => what.Way switch { Way.At => what.N / 100.0, Way.By => Math.Clamp(now + what.N / 100.0, 0, 1), _ => now };
        switch (what.What)
        {
            case "volume":
                if (k.Volume is not { } now) return (false, "There is nothing here that plays sound.");
                // Turned down it stays off if it was, and turned up or set to something it is heard again.
                var isHeard = what.Way == Way.On || what.Way != Way.Off && what.N > 0;
                // A sound that is on at nothing isn't what "on" means.
                double? level = what.Way switch { Way.Off => null, Way.On => now.Level < 0.01 ? 0.3 : null, _ => after(now.Level) };
                if (!k.SetVolume(level, what.Way == Way.Off ? true : now.IsMuted && isHeard ? false : null) || k.Volume is not { } then) return (false, "The volume didn’t change.");
                var isOff = then.IsMuted || percent(then.Level) == 0;
                return (isOff != isHeard || what.Way != Way.Off && !isHeard, isOff ? "The sound is off." : $"The volume is at {percent(then.Level)} percent.");
            case "brightness":
                if (k.Brightness is not { } light) return (false, "I can’t change the brightness of this screen from here.");
                // Never quite dark, or they couldn't see how to undo it.
                return k.SetBrightness(Math.Max(after(light), 0.05)) && k.Brightness is { } bright ? (true, $"The brightness is at {percent(bright)} percent.") : (false, "The brightness didn’t change.");
            default:
                var on = what.Way == Way.On;
                if (k.IsDark == on) return (true, $"Dark mode is {(on ? "on" : "off")} already.");
                return k.SetDark(on) ? (true, $"Dark mode is {(on ? "on" : "off")}.") : (false, "Dark mode didn’t change.");
        }
    }
}
/// <summary>For a test copy and for tests: nothing on this PC changes.</summary>
public sealed class PretendKnobs(double level = 0.5, bool isMuted = false, double? light = 0.5, bool isDark = false, Action<string>? did = null) : IKnobs
{
    private static string S(FormattableString s) => FormattableString.Invariant(s);
    public (double, bool)? Volume { get; set; } = (level, isMuted);
    public bool SetVolume(double? l, bool? m) { var (v, q) = Volume ?? default; Volume = (l ?? v, m ?? q); did?.Invoke(S($"volume {Math.Round(l ?? v, 4)} {((m ?? q) ? "true" : "false")}")); return true; }
    public double? Brightness { get; private set; } = light;
    public bool SetBrightness(double l) { Brightness = l; did?.Invoke(S($"brightness {Math.Round(l, 4)}")); return true; }
    public bool IsDark { get; private set; } = isDark;
    public bool SetDark(bool on) { IsDark = on; did?.Invoke("dark " + (on ? "true" : "false")); return true; }
}
