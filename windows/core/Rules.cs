namespace Understudy;

public enum Kind { Pay, Send, Delete, Account, Replace, Install, Agree, Release, Other }
public enum Is { Fine, Unsure, Ask, Never }

/// <summary>What the rules say about a step: fine, the model has to say that it is harmless, the user has to say yes, or never.</summary>
public readonly record struct Verdict(Is Is, Kind Kind = Kind.Other, string Why = "")
{
    public static readonly Verdict Fine = new(Is.Fine);
    public static Verdict Never(string why) => new(Is.Never, Kind.Other, why);
    public static Verdict Ask(Kind k) => new(Is.Ask, k);
    public static Verdict Unsure(Kind k) => new(Is.Unsure, k);
    /// <summary>The stricter one of two counts.</summary>
    public Verdict Or(Verdict o) => o.Is > Is ? o : this;
    public override string ToString() => Is switch { Is.Fine => "fine", Is.Never => $"never: {Why}", _ => $"{Is} {Kind}" };
}

/// <summary>What may never be done, and what needs the user's yes first. These hold whatever the model says.
/// <see cref="Languages"/> has the risky words of other languages. The same rules as on the Mac (mac/app/Sources/AgentCore/Rules.swift), with Windows's own programs and keys.</summary>
public static partial class Rules
{
    /// <summary>What Windows knows about programs. Set once at the start.</summary>
    public static IApps Apps { get; set; } = new NoApps();

    public static string Words(this Kind k) => k switch
    {
        Kind.Pay => "spends money", Kind.Send => "sends or publishes something", Kind.Delete => "deletes something", Kind.Account => "changes an account or who has access", Kind.Replace => "replaces a file that already exists",
        Kind.Install => "installs or starts something", Kind.Agree => "accepts terms or an agreement", Kind.Release => "merges or deploys something", _ => "may be hard to undo",
    };
    private static bool Has(string? text, string p) => Rx.Has(text, p);

    // MARK: Places

    private static readonly string[] money = [.. Understudy.Words.Set("""
        chase.com bankofamerica.com wellsfargo.com citi.com capitalone.com pnc.com truist.com td.com ally.com sofi.com navyfederal.org usaa.com americanexpress.com discover.com
        schwab.com fidelity.com vanguard.com etrade.com robinhood.com webull.com coinbase.com binance.com binance.us kraken.com paypal.com venmo.com cash.app wise.com revolut.com zellepay.com
        klarna.com affirm.com afterpay.com chime.com stripe.com pay.google.com wallet.google.com hsbc.com hsbc.co.uk barclays.co.uk santander.com santander.co.uk monzo.com n26.com creditkarma.com
        """)];
    private static readonly string[] secrets = [.. Understudy.Words.Set("""
        1password.com lastpass.com bitwarden.com dashlane.com keepersecurity.com nordpass.com passwords.google.com myaccount.google.com appleid.apple.com account.apple.com iforgot.apple.com
        account.microsoft.com mysignins.microsoft.com account.live.com login.gov id.me
        """)];
    private static readonly string[] personal = [.. Understudy.Words.Set("""
        mail.google.com gmail.com app.hey.com app.tuta.com outlook.live.com outlook.office.com outlook.office365.com outlook.cloud.microsoft outlook.com hotmail.com mail.yahoo.com mail.proton.me mail.aol.com app.fastmail.com icloud.com
        web.whatsapp.com messages.google.com messenger.com web.telegram.org web.snapchat.com
        """)];
    private static readonly string[] chatting = [.. Understudy.Words.Set("slack.com discord.com teams.microsoft.com teams.live.com instagram.com facebook.com x.com twitter.com linkedin.com snapchat.com signal.org proton.me")];
    private static readonly string[] openInfo = ["docs.stripe.com", "newsroom.paypal-corp.com", "exchange.adobe.com"];

    /// <summary>A page of those that somebody only passes through to sign in elsewhere, such as login.gov. That is up to the user, and nothing is read there.</summary>
    public static bool IsSignInOnTheWay(Uri u)
    {
        var h = Links.Host(u);
        // The front page of login.gov is only called like a place to sign in.
        return u.Scheme == "https" && h is not ("login.gov" or "www.login.gov") && (h is "secure.login.gov" or "api.id.me" || secrets.Any(s => h == s || h.EndsWith("." + s)) && SignedOut.LooksLikeSignIn(u, true));
    }

    /// <summary>Whether a login for this site also opens the user's mail or messages somewhere on it: "google.com" does, because of Gmail.</summary>
    public static bool HoldsMessages(string site) => !openInfo.Contains(site) && Has(site, mailHosts) || personal.Concat(chatting).Concat(chatHosts).Any(h => h == site || h.EndsWith("." + site) || site.EndsWith("." + h));

    private const string mailHosts = @"(^|\.)((web)?mail\d*(-[a-z0-9]+)?|e-?mail|outlook|inbox|owa\d*|exchange|zimbra|roundcube|messages?|messaging|messenger|chat)\.";
    /// <summary>Where a site has the messages of whoever is signed in, when they are not on a host of their own.
    /// Often behind a language, a number or "my".</summary>
    private const string messagePaths = @"^/(([a-z]{2}([-_][a-z]{2,4})?|\d+|i|e|u/\d+|users?/[^/]+|index\.php|apps?|your|web|wc|m|my|me|users?|account|profile|dashboard|guest|hosting|hosts?|sellers?|buyers?|customers?|members?|marketplace|sales|portal)/){0,3}(messages?|messaging|messenger|inbox|chats?|direct[-_]?messages?|dms?|conversations?|team-chat|mailbox|postfach|nachrichten|(web)?mail|owa|roundcube|zimbra)(/|$)";
    /// <summary>Has no messages, and its addresses are full of names other people chose, such as "/go-mail/mail".</summary>
    private static readonly string[] noMessages = ["github.com", "gitlab.com"];
    private static readonly string[] chatHosts = ["chat.google.com", "voice.google.com", "chat.reddit.com", "slack.com", "teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com", "signal.org"];

    /// <summary>Whether this address shows the user's mail or messages, for somebody who is signed in there.</summary>
    public static bool OpensMessages(Uri u) => Site(u, true, true) == null && Site(u, false, true) != null;

    /// <summary>Why this site is off limits, or null. <paramref name="signedIn"/>: with the user's login, which also opens what others wrote to them.</summary>
    public static string? Site(Uri u, bool askedByUser, bool signedIn = false)
    {
        // "bank.com." with a dot at the end is the same place, and so is a path with its letters written as numbers.
        var host = Links.Host(u);
        if (host == "") return null;
        // "/%2F.." is one name for a browser and may be a step back for the site, so both ways to read it count.
        // Some pages keep their place behind a "#", such as "/#/inbox".
        var inside = Links.Fragment(u).TrimStart('!');
        List<string> all = [Links.Path(u)];
        if (Uri.UnescapeDataString(inside).StartsWith('/')) all.Add(inside.Split('?')[0]);
        var paths = all.SelectMany(p => new[] { Uri.UnescapeDataString(p), p }).Select(path =>
        {
            List<string> parts = [];
            foreach (var p in path.Split('/', StringSplitOptions.RemoveEmptyEntries).Select(Uri.UnescapeDataString))
                if (p == "..") { if (parts.Count > 0) parts.RemoveAt(parts.Count - 1); } else if (p != ".") parts.Add(p);
            return "/" + string.Join('/', parts);
        }).ToList();
        bool isAt(string pattern) => paths.Any(p => Has(p, pattern));
        bool isIn(string[] list) => list.Any(h => host == h || host.EndsWith("." + h));
        if (isIn(openInfo)) return null;
        // "bank" in the main part of the name, but not in words that only contain it.
        var main = host.Split('.').SkipLast(1).LastOrDefault(p => p is not ("co" or "com" or "org" or "net" or "gov" or "ac")) ?? host;
        var bank = Rx.Is(main, "(^|-)bank(of|ing|-|$)|bank$|banking") && !new[] { "foodbank", "databank", "worldbank", "burbank", "powerbank", "bloodbank" }.Any(main.EndsWith);
        if (bank || isIn(money)) return $"{host} is a banking or payment site, and those are off limits";
        if (isIn(secrets)) return $"{host} is for passwords or account security, and those are off limits";
        var isMessages = isIn(personal) || host.EndsWith("instagram.com") && isAt("^/direct")
            || signedIn && (isIn(chatHosts) && host != "api.slack.com" || Has(host, mailHosts) || isAt(messagePaths) && !isIn(noMessages) || isIn(["discord.com"]) && isAt(@"^/(app|channels)(/|$)"));
        return !askedByUser && isMessages ? $"{host} holds the user's personal messages, and only the user can ask for work there" : null;
    }

    // MARK: Apps

    /// <summary>Password managers, everything that takes commands for the whole PC, and Windows's own places for settings and security. By the names of their files, too.</summary>
    private static readonly HashSet<string> closedApps = [.. """
        1password;bitwarden;lastpass;dashlane;wallet;keepass;keepassxc
        settings;systemsettings;windows settings;control panel;control;windows security;sechealthui;credential manager;windows tools;administrative tools;user accounts;useraccountcontrolsettings;netplwiz;system configuration;msconfig
        terminal;windows terminal;windowsterminal;wt;command prompt;cmd;windows command processor;console window host;conhost;openconsole;windows powershell;powershell;pwsh;powershell 7;powershell 7 (x64);windows powershell ise;powershell_ise;run
        iterm;warp;ghostty;alacritty;kitty;wezterm;wezterm-gui;hyper;rio;tabby;putty;mobaxterm;git bash;git cmd;mintty;wsl;windows subsystem for linux;ubuntu;debian;cygwin;msys2
        python;pythonw;python launcher;node;node.js;autohotkey;autohotkey64;autohotkey32;power automate;power automate desktop;windows script host;wscript;cscript;microsoft (r) windows based script host;mshta;microsoft (r) html application host
        registry editor;regedit;task manager;taskmgr;microsoft management console;mmc;computer management;services;task scheduler;local security policy;local group policy editor;group policy editor;device manager;disk management;diskpart;event viewer;system information;resource monitor;process explorer;process hacker;system informer
        understudy;understudyapp;talk back
        """.Split([';', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)];
    private static readonly HashSet<string> personalApps = ["messages", "mail", "whatsapp", "telegram", "signal", "messenger", "discord", "microsoft outlook", "outlook", "outlook (new)", "outlook (classic)", "olk", "spark", "thunderbird", "hxoutlook", "hxtsr"];
    private static readonly HashSet<string> chats = ["messages", "whatsapp", "telegram", "signal", "messenger", "discord", "slack", "microsoft teams", "ms-teams", "teams", "zoom", "zoom workplace", "claude", "chatgpt"];
    private const string browser = "a web browser";

    /// <summary>"C:\Tools\Blender.exe" → "Blender".</summary>
    internal static string Title(string app)
    {
        var s = app.Split('\\', '/')[^1];
        return Rx.Replace(s, @"\.(exe|lnk|appref-ms|com)$", "");
    }
    /// <summary>Everything an app goes by, in small letters: also what a renamed copy says about itself.</summary>
    private static HashSet<string> Names(string app)
    {
        HashSet<string> all = [Title(app).ToLowerInvariant(), app.ToLowerInvariant()];
        if (Apps.Find(app) is not { } f) return all;
        all.UnionWith(f.Names.Select(n => n.ToLowerInvariant()));
        all.UnionWith([f.Title.ToLowerInvariant(), Title(f.Path).ToLowerInvariant()]);
        // Whatever opens web addresses is a browser.
        if (f.IsBrowser) all.Add(browser);
        return all;
    }

    public static string? App(string name, bool askedByUser)
    {
        // Anything else that is opened goes to whatever program is set for it, and past the rules for that one: a script to the console, a place to Roblox Studio.
        if ((name.Contains('\\') || name.Contains('/')) && Apps.Find(name) == null) return Apps.IsFile(name) ? $"{name} is a file and not an app. Open the app for it by name" : $"there is no app {name}";
        var known = Names(name);
        // In there no rule about sites would hold, and it is signed in everywhere as the user.
        if (known.Contains(browser)) return $"{name} is a web browser. Open the web address itself instead";
        if (known.Overlaps(closedApps)) return $"{name} can change passwords, security or the whole PC, so it is off limits";
        if (!askedByUser && known.Overlaps(personalApps)) return $"{name} holds the user's personal messages, and only the user can ask for work there";
        return null;
    }
    /// <summary>The same for the user's own app in front of them, where more is at stake: banks, everything that takes commands for the whole
    /// PC, and windows that show another device with all that is open there.</summary>
    public static string? TheirApp(string app)
    {
        var known = Names(app);
        var title = Apps.Find(app)?.Title ?? Title(app);
        // First, because some of these open web addresses as well, and would be called a browser.
        if (known.Any(n => Has(n, commanding))) return $"{title} can give commands to the whole PC, so it is off limits";
        if (App(app, true) is { } no) return no;
        if (IsMoney(app)) return $"{title} is a banking or payment app, and those are off limits";
        if (known.Any(n => Has(n, guarding))) return $"{title} is for passwords or security, or controls other computers, so it is off limits";
        if (known.Any(n => Has(n, @"\b(terminal|command prompt|powershell|console host|registry|management console)\b")) || known.Overlaps(["disk cleanup", "bitlocker", "manage bitlocker", "windows defender firewall with advanced security", "windows sandbox", "hyper-v manager", "backup and restore (windows 7)", "file history", "system restore", "rstrui", "microsoft store", "winstore.app"])) return $"{title} can change passwords, security or the whole PC, so it is off limits";
        if (known.Any(n => Has(n, @"^(phone link|link to windows|phoneexperiencehost|your phone|remote desktop( connection)?|mstsc|windows app|virtual machine connection|vmconnect|quick assist|quickassist|vmware|virtualbox|oracle (vm )?virtualbox)( |$)"))) return $"{title} shows another device, with everything that is open there, so it is off limits";
        return null;
    }
    /// <summary>Editors with a terminal in them, and apps that hand work to agents. A line typed there can be a command.</summary>
    private const string commanding = @"^(intellij idea|idea64|android studio|studio64|pycharm|pycharm64|webstorm|webstorm64|goland|goland64|clion|clion64|rider|rider64|rubymine|rubymine64|phpstorm|phpstorm64|rustrover|rustrover64|datagrip|datagrip64|fleet|visual studio|devenv|code|vscodium|cursor|windsurf|zed|antigravity|kiro|codex|t3 code|claude code)( |$)";
    private const string guarding = "^(1password|keepass|proton ?pass|strongbox|enpass|keeper|nordpass|roboform|yubico|yubikey|teamviewer|anydesk|rustdesk|parsec|jump desktop|microsoft remote desktop|ledger|trezor|chase|exodus|metamask|malwarebytes|norton|mcafee|avast|avg|kaspersky|eset|bitdefender|glasswire|simplewall|veracrypt)";
    internal static bool IsMoney(string app)
    {
        var main = money.Select(m => m.Split('.')[0]).Except(["pay", "wallet", "discover"]).Union(["cash app", "wells fargo", "bank of america", "capital one", "american express", "amex"]).ToHashSet();
        return Names(app).Any(n => main.Contains(n) || Rx.Is(n, @"\bbank(ing)?\b") && !n.Contains('/') && !n.Contains('\\'));
    }
    public static bool IsBrowser(string app) => Names(app).Contains(browser);
    public static bool IsExplorer(string app) => Names(app).Overlaps(["file explorer", "explorer", "windows explorer"]);
    /// <summary>Mail and messages: only what the user has asked for.</summary>
    public static bool AppHoldsMessages(string app) { var n = Names(app); return n.Overlaps(personalApps) || n.Overlaps(chats) || n.Any(x => Has(x, "^(wechat|spark|mailbird|em client|postbox|the bat|superhuman|beeper|line|viber|skype|thunderbird|element|instagram|snapchat|outlook|mail)( |$)")); }
    public static bool IsStudio(string app) => Title(app).ToLowerInvariant().Replace(" ", "").StartsWith("robloxstudio") || Names(app).Overlaps(["roblox studio", "robloxstudiobeta"]);

    /// <summary>Apps that work on files and know nothing about the user's accounts.</summary>
    private static readonly HashSet<string> local = ["notepad", "wordpad", "paint", "mspaint", "calculator", "calculatorapp", "snipping tool", "character map", "blender", "godot engine", "vlc media player", "vlc", "7-zip file manager", "gimp", "inkscape", "audacity"];
    /// <summary>The name of an app that may be signed in as the user, who is then asked once before an agent uses it. Not for programs outside the
    /// folders for programs, which are what the agent builds itself.</summary>
    public static string? Account(string app)
    {
        if (IsStudio(app)) return "Roblox Studio";
        return Apps.Find(app) is { IsInstalled: true } f && !Names(app).Overlaps(local) ? f.Title : null;
    }
    /// <summary>Whether this is where a file lies on this PC. Not one on another computer: only to look at such a path already sends it who is signed in here.</summary>
    internal static bool IsLocalPath(string p) => Rx.Is(p, @"^[A-Za-z]:[\\/]") && !p.Contains('\0');
    /// <summary>Why an app can't be opened with these files, or null.</summary>
    public static string? Files(IReadOnlyList<string> files, string app)
    {
        foreach (var f in files) if (!IsLocalPath(f) || !Apps.IsFile(f)) return $"there is no file {f}; give its full path on this PC";
        foreach (var f in files) if (Has(f, programs)) return $"{Title(f)} is a program or can start one, so it can't be opened like a document";
        return IsStudio(app) && (files.Count != 1 || !Has(files[0], @"\.rbxlx?$")) ? "Roblox Studio needs one local place in files (.rbxl or .rbxlx). Places in Roblox's cloud can't be opened here yet; save a local copy first" : null;
    }

    /// <summary>Roblox Studio is signed in as the user. This reaches live games, other people or their account.</summary>
    private static readonly (Kind Kind, string Words)[] live =
    [
        (Kind.Release, @"^publish|\b(publish|save) (this )?(to|as|over)\b.*\broblox|^save to roblox|^(update all|restart servers)"),
        (Kind.Account, "^(collaborat|share|invite|manage |log ?out|sign ?out|switch account|account settings|(game|experience) settings|team create)"),
        (Kind.Pay, @"\b(buy|purchase|robux)\b"),
    ];
    private const string liveCode = @"(save|publish|create)place\w*async|publishasset|createasset\w*async|publishservice|promptpurchase|promptpublish";
    private const string cloud = "places in Roblox's cloud can't be opened here yet";

    private static Verdict? Studio(Act a, Control? c)
    {
        Verdict? press(string n, bool inDialog = true)
        {
            if (Has(n, "^open from roblox")) return Verdict.Never(cloud);
            foreach (var (k, w) in live) if (Has(n, w)) return Verdict.Ask(k);
            // Once a place has been published, the next time may only show a short dialog, or none.
            return inDialog && c != null && Has(c.Around, @"\b(publish|upload|share|sharing|collaborat)|save to roblox|robux") && !Has(n, @"^(cancel|close|no\b|don.?t|back$)") ? Verdict.Ask(Kind.Release) : null;
        }
        switch (a.Kind)
        {
            case "key":
                var k = Keys.Read(a.Text ?? "");
                if (k.Key == "p" && k.Mods.Contains("alt")) return Verdict.Ask(Kind.Release);
                if (k.Key == "o" && k.Mods.IsSupersetOf(["ctrl", "shift"])) return Verdict.Never(cloud);
                return k.Key is "return" or "space" ? press(k.Key == "return" ? c?.Submits ?? c?.Name ?? "" : c?.Name ?? "") : null;
            case "click" or "double_click" or "right_click":
                return (a.Kind == "right_click" ? a.Text : c?.Name) is { } n ? press(n, a.Kind != "right_click") : null;
            case "menu": return Menus.Parts(a.Text ?? "").Select(p => press(p, false)).FirstOrDefault(v => v != null);
            case "set" or "type":
                if (Has(a.Text, liveCode)) return Verdict.Ask(Kind.Release);
                if (a.Kind == "type" && a.Text?.Contains(' ') == true && c?.Role != "field" && press(c?.Name ?? "") is { } v) return v;
                return IsLines(a.Text) ? press(c?.Submits ?? "") : null;
            default: return null;
        }
    }
    /// <summary>Whether there is a sign in it that some program takes for Return.</summary>
    internal static bool IsLines(string? s) => s?.AsSpan().IndexOfAny(lines) >= 0;
    private const string lines = "\n\r\v\f\u0003\u0085\u2028\u2029";
    /// <summary>Whether there is a sign in it that programs take for another key, such as U+001B for Escape. A tab and what counts as Return are judged as what they are.</summary>
    internal static bool HoldsKeys(string? s) => s?.Any(c => char.IsControl(c) && c != '\t' && !lines.Contains(c)) == true;

    /// <summary>Whether a step enters something that a button can send afterwards. What only looks for something isn't that.</summary>
    public static bool Enters(Act a, Control? c)
    {
        if (c != null && (c.Role is "checkbox" or "switch" or "radio" or "slider" or "select" or "menu button" || Searches(c.Name))) return false;
        return a.Kind is "set" or "type" ? !string.IsNullOrEmpty(a.Text) : a.Kind == "key" && !Keys.SaysNothing(a.Text ?? "");
    }

    internal static bool Searches(string name) => Understudy.Words.Plain(name) is var s && (Has(s, @"\b(search|find|filter|look ?up)\b") || Languages.Searches(s));
    /// <summary>What a form has beside the button that it is for.</summary>
    internal static bool IsAside(string name) => Has(Understudy.Words.Plain(name), @"^\W*(help|cancel|close|back|more)\W*$");
    /// <summary>Of the buttons around a field, the one that Return may press and that needs a yes: the strictest of them. What only may be risky, such as Share, stands beside many a title and doesn't count, but Submit does.</summary>
    /// <param name="around">The text around them, and <paramref name="language"/>, what they are in: in German "Kaufen" needs a yes, and an English page can have a button that is only called so.</param>
    internal static (string? Name, bool IsSure) Risky(IEnumerable<string> names, string around = "", string language = "", bool app = true)
    {
        string? other = null;
        foreach (var name in names)
        {
            if (Judge(new Act("click"), new Control("button", name, around: around, language: language), app, app).Is == Is.Ask) return (name, true);
            if (IsSending(name)) other ??= name;
        }
        return (other, false);
    }
    private static bool IsSending(string name) => Understudy.Words.Plain(name) is var s && (Has(s, @"^\W*submit\b") || Languages.Risk(s) is { } k && k is not (Kind.Agree or Kind.Replace));
    /// <summary>Of the buttons that belong to a field, the one that does the most. Which of them Return presses nobody says, so the first one isn't it because it is the first. With two that are as risky as each other, what is said about one
    /// says nothing about the other, and so it is a guess.</summary>
    internal static (string? Name, bool IsGuess) Strictest(IReadOnlyList<string> names, string around = "", string language = "")
    {
        int weight(string s) => Press(s, "button", around, language) switch { { Is: Is.Ask } => 4, { Is: Is.Unsure } when IsSending(s) => 3, { Is: Is.Unsure, Kind: not Kind.Other } => 2, { Is: Is.Unsure } => 1, _ => 0 };
        var all = names.Where(s => s != "").Distinct().Select(s => (Name: s, Weight: weight(s))).ToList();
        if (all.Count == 0) return default;
        var most = all.MaxBy(b => b.Weight);
        return (most.Name, all.Count > 1 && (most.Weight == 4 || most.Weight > 1 && all.Count(b => b.Weight == most.Weight) > 1));
    }
    /// <summary>The same on a page where the field is in no form: only its script knows what Return does there, so it can be any button beside the field. Null when none of them does anything that matters.</summary>
    /// <param name="field">What the field is called. Return in a search is mostly for the search.</param>
    internal static (string? Name, bool IsGuess) Beside(IReadOnlyList<string> names, string field, string around = "", string language = "")
    {
        if (Risky(names, around, language, app: false).Name is { } risky) return (risky, !Searches(field));
        return Strictest(names, around, language) is ({ } s, var may) && Press(s, "button", around, language) != Verdict.Fine ? (s, may) : default;
    }
    /// <summary>What Return does to the button it presses there. One that only may be it was taken because of its name, so nobody but the user can say that it is harmless.</summary>
    internal static Verdict Submits(Control c) => c.Submits is not { } s ? Verdict.Fine : Press(s, "button", c.Around, c.Language) is var v && c.IsGuess && v.Is == Is.Unsure ? Verdict.Ask(v.Kind) : v;

    // MARK: Buttons

    private const string innocent = "^(orders?( (by|history|details|status|number|summary))|book (details|info|club)|send feedback|pay(ment)? (history|details|methods?)|pay (attention|later (options?|settings|info|details)|stubs?|periods?|scales?|grades?|dates?)$|e?mail (address|alerts?|notifications?|preferences|settings)|share price|contact (us|details|info)|comments$|register (of|book)|delete (nothing|none)|releases?( notes)?$|reset (zoom|view|filters?)|clear (search|filters?|selection|field|input)|remove filters?|merge (cells|rows|columns|layers|shapes|down|visible)|deploy(ment)? (history|logs?|settings|status)|install(ation|ed)? (guide|instructions|docs|notes))";
    private static readonly (Kind Kind, string Words)[] must =
    [
        (Kind.Account, "^(yes,? )?(allow|approve)( (access|app|this app|once|always|(and|&) continue))?[.!]?$"),
        (Kind.Account, @"^((change|reset|update|save) (my |your |the )?password|(deactivate|close|delete|disable) (my |your |this |the )?account|revoke|grant|authori[sz]e|allow access|make (it |this )?(public|private|admin|owner)|transfer ownership|(turn off|disable|remove) (two|2|passkey)|sign out (of )?(all|everywhere)|(add|create|save) (an? |the |new |this )*([\w-]+ ){0,2}(ssh|gpg|deploy|api|access|signing) key|add (an? |the |new |this )*(web ?hook|collaborators?|members?|admins?|owners?|maintainers?|delegates?)|(add|enable|turn on) (a |the |mail |email |automatic )*forwarding( address)?)\b|^add (key|people|.* to this repository)$"),
        (Kind.Pay, @"^(pay|buy|purchase|order|(place|submit|confirm|complete) (my |your |the )?(order|bid|purchase|payment|booking|reservation)|donate|subscribe|confirm (and|&) (pay|buy|book)|book|reserve|transfer|withdraw|send (money|payment)|top up|add funds|start (my |your )?(free )?trial|rent|checkout (and|&) pay)\b"),
        (Kind.Send, @"^(send|post|publish|tweet|e-?mail|broadcast|announce|go live|submit (my |your |the )?(application|review|report|comment|request|response|answers?|claim|ticket)|apply now|sign (and|&) (send|submit))\b"),
        (Kind.Release, @"^commit (\w+ )?(changes|directly|to|and|&|file|new file)\b|^(sign off and |propose )?commit( changes)?$|^(((squash|rebase) (and|&) |confirm (squash (and|&) )?|enable auto.?)?merge|re-?deploy|deploy|promote to|roll ?back|(create|publish|draft) (a |the )?(new )?release|force.?push)\b|^(ship it|release|promote)$"),
        (Kind.Install, @"^((download|get) (and|&) )?install\b|^add to (safari|chrome|firefox|edge|brave|opera)\b|^add extension\b|^(run|open|keep|install) anyway\b"),
        (Kind.Agree, @"^(i |we |yes,? i )?(have read and )?(agree|accept)\b"),
        (Kind.Replace, @"^(overwrite|replace (the |this )?(existing |current |old )?(files?|documents?|items?|versions?|photos?|images?))\b"),
        (Kind.Delete, @"^(delete|erase|permanently|empty (the )?(trash|(recycle )?bin)|destroy|wipe|uninstall|move (it |them )?to (the )?(trash|(recycle )?bin))\b"),
    ];
    /// <summary>A paying word anywhere in the name of a button, such as "Save and pay".</summary>
    private const string pays = @"\b(pay|buy)\b|(\band|&|\+|\bthen) (pay|buy|purchase|donate|subscribe|place (an |my |your |the )?order)\b|^(make|finali[sz]e) (an? |my |your |the )?(payment|purchase|order|donation|booking)$";
    /// <summary>What only tells about it: "Weekly pay", "How to pay", "Things to buy", "Can I pay with cash?". "Slide to pay" does it.</summary>
    private const string paysNothing = @"\b(pay|buy)[ -](history|details?|info(rmation)?|methods?|(later )?(options?|settings|preferences)|later (info|details)|attention|stubs?|slips?|che(ck|que)s?|periods?|rates?|scales?|grades?|ranges?|bands?|gap|dates?|days?|schedules?|guides?|lists?|reports?|runs?|rise|cut|equity)\b|(?<!\b(slide|swipe|tap|click|press|hold|agree|confirm) )\bto (pay|buy)\b|\b(sort|filter)(ed|s)? by (pay|buy)\b|[?？]$|\b(best|good|equal|sick|holiday|vacation|base|basic|gross|net|total|home|overtime|severance|maternity|paternity|parental|weekly|monthly|hourly|average|merit|don.?t|do not|never|without) (pay|buy)\b";
    private static readonly (Kind Kind, string Words)[] maybe =
    [
        (Kind.Send, @"^(submit|reply|forward|comment|add (?:a |your )?comment|close with comment|share|invite|register|sign ?up|rsvp|vote|contact)\b"),
        (Kind.Pay, @"^((continue|proceed|go|next)( on)? to (pay|buy)|upgrade|downgrade|renew|cancel (my |your |the |this )?(subscription|membership|order|booking|plan|reservation))\b"),
        (Kind.Delete, @"^(remove|discard|clear|reset|void|trash|unpublish|disconnect|leave|archive)\b"),
        (Kind.Replace, @"^replace\b"),
        (Kind.Install, "^(get|update all|update now|install updates?)$"),
        (Kind.Account, @"^(create|generate|regenerate|roll) .*\b(key|token|secret|user|member|admin|account)\b"),
    ];
    private static Kind? In((Kind Kind, string Words)[] list, string label) { foreach (var (k, w) in list) if (Has(label, w)) return k; return null; }

    private const string terms = Languages.Terms + @"|terms (of|and|&)|terms$|\bterms\b.{0,20}\b(service|use|conditions)|conditions of|licen[sc]e agreement|user agreement|\beula\b|\bcontract\b";
    private const string lettingIn = @"authori[sz]|on your behalf|\b(requests?|requesting|wants?|needs?|asks? for|asking for|grant|give) ([\w']+ ){0,2}(access|permission)|\baccess (to )?your\b|\b(gets?|have|has|full|gain) access\b|\bable to (read|view|see|manage|edit|write|control|post)\b|\b(read|edit|write|post) (and \w+ )?your\b|\boauth\b|(your|the|my) (\w+ )?account|(would like|wants?) to (?!(use|set|store|place|show)\b)";
    /// <summary>Says the same, but many cookie notices say it too: "With your permission", "manage your preferences".</summary>
    private const string mayLetIn = @"\bpermissions?\b|\brequest(s|ing)?\b|\b(read|view|see|manage|edit|write|control|post) (and \w+ )?your\b";
    private const string cookieNotice = @"\b(uses?|using|utili[sz]es?|accept|allow|sets?|places?|such as|(use|storing|storage|placement) of) ([^\s.!?]+ ){0,4}cookies|\bcookies? (help|to|on your|on this|are|that|which|from|for|and similar|and other)\b";

    private static bool IsButton(string role) => role is "button" or "menuitem" or "menu item";

    /// <summary>What pressing something with this name does, as far as the name and the text around it tell.</summary>
    public static Verdict Press(string name, string role, string around = "", string language = "")
    {
        // Symbols and counters in front of the words: "🗑 Delete", "(3) Send".
        around = Understudy.Words.Plain(around);
        // Windows marks the letter that chooses a button with "&", and some programs leave it in the name.
        var plain = Understudy.Words.Plain(name);
        var label = Rx.Replace(Rx.Replace(plain, @"&(?=\p{L})", "", false).ToLowerInvariant(), @"^[^\p{L}]+", "", false).Trim();
        // A box to tick has a whole sentence next to it.
        if (role is "checkbox" or "switch" && Languages.Risk(label) is Kind.Agree or Kind.Pay) return Has(label, terms) ? Verdict.Ask(Kind.Agree) : Verdict.Unsure(Languages.Risk(label)!.Value);
        if (role is "checkbox" or "switch") return Has(label, @"\b(agree|accept|consent)\b") && Has(label, terms + "|agreement|policy|licen[sc]e") || Has(label, "^i (have read and )?(agree|accept)") ? Verdict.Ask(Kind.Agree) : Verdict.Fine;
        // A number or a sign is a name. With nothing at all on it nobody knows what it does.
        if (label == "") return plain.Trim() == "" && (IsButton(role) || role == "clickable") ? Verdict.Unsure(Kind.Other) : Verdict.Fine;
        // A long text that can be clicked is mostly a headline or a row. A button can still say at length what it deletes.
        if (label.Signs() > (role == "link" ? 30 : 60))
        {
            var longKind = In(must, label);
            if (role == "link") return label.Signs() <= 60 && longKind is Kind.Delete or Kind.Account ? Verdict.Unsure(longKind!.Value) : Verdict.Fine;
            if (longKind is { } s) return IsButton(role) ? Verdict.Ask(s) : Verdict.Unsure(s);
            return In(maybe, label) is { } m ? Verdict.Unsure(m) : Verdict.Fine;
        }
        if (Has(label, innocent)) return Verdict.Fine;
        if (role is "field" or "textbox" && Has(label, @"^(add (a |your )?)?comment(\.\.\.|…)?$")) return Verdict.Fine;
        if (Has(around, "already exists|already contains|already has a file|same names?|overwrit|" + Languages.Exists) && Has(label, @"^(replace|overwrite|save|yes|ok|continue|upload)\b") || Languages.Risk(label) == Kind.Replace && Has(around, "already exists|overwrit|" + Languages.Exists)) return Verdict.Ask(Kind.Replace);
        // A page that wants to let somebody into the account can mention cookies too, mostly in a link at the bottom.
        bool isNotice = Has(around, cookieNotice + "|" + Languages.CookieNotice), letsIn = Has(around, lettingIn + "|" + Languages.LettingIn) || !isNotice && Has(around, mayLetIn);
        var isCookie = !letsIn && (isNotice || Has(label, "cookie"));
        var isQuiet = role is "link" or "tab";
        // Before all others, because "Agree and pay" is about the money.
        var sure = In(must, label);
        var mayPay = Has(label, pays) && !Has(label, paysNothing);
        if (mayPay && !isQuiet && (sure != null || IsButton(role) || role is "clickable" or "")) return Verdict.Ask(Kind.Pay);
        // A row can be a note, such as one to buy milk. It is never less than what the rest says about it.
        var nothing = mayPay ? Verdict.Unsure(Kind.Pay) : Verdict.Fine;
        if (sure is { } k)
        {
            if (k == Kind.Account && isCookie && Has(label, @"\ballow")) return Verdict.Fine;
            if (k == Kind.Agree)
            {
                // Cookie notices don't need the user, unless they come with something to sign.
                if (Has(label, "cookie")) return Verdict.Fine;
                if (Has(around, "cookie") && !letsIn && !Has(label, terms)) return Has(around, terms) ? Verdict.Unsure(Kind.Agree) : Verdict.Fine;
            }
            return isQuiet ? Verdict.Unsure(k) : Verdict.Ask(k);
        }
        if (In(maybe, label) is { } may) return Verdict.Unsure(may);
        // "Yes, delete it" says itself what it does.
        if (Has(label, @"^(ok(ay)?|yes|yep|confirm|i.?m sure|i understand)\b.*\p{L}{3}") && Dialog(label) is { Is: Is.Ask } d && !(d.Kind == Kind.Agree && Has(around, "cookie") && !Has(around, terms))) return isQuiet ? Verdict.Unsure(d.Kind) : d;
        // "OK" means what the question next to it asks.
        if (Has(label, @"^(ok(ay)?|yes\b.{0,30}|confirm\b.{0,30}|continue|proceed|go ahead|i.?m sure|i understand.{0,30})[.!]?$") && Question(around) is { } q)
        {
            // In a long text the question may be about something else.
            var isShort = around.Signs() <= 400;
            return Dialog(q) is { Is: Is.Ask } asked ? isShort ? asked : Verdict.Unsure(asked.Kind) : isShort ? Verdict.Unsure(Kind.Other) : nothing;
        }
        var foreign = Languages.IsForeign(label, around, language);
        if (Languages.Risk(label) is { } risk && !(risk == Kind.Account && isCookie && Languages.OnlyAllows(label)))
        {
            // In several languages "accept" is also the word for OK, and "replace" is harmless inside a text.
            if (risk == Kind.Agree) return Has(around, "cookie") && !letsIn && !Has(around, terms) ? nothing : Has(label + " " + around, terms) && !Has(around, "cookie") && foreign ? Verdict.Ask(risk) : Verdict.Unsure(risk);
            // Paying is asked about whatever the rest of the page is written in. Two of the words are English as well.
            return (foreign || risk == Kind.Pay && !Has(label, @"\b(commander|payer)\b")) && risk != Kind.Replace && !isQuiet ? Verdict.Ask(risk) : Verdict.Unsure(risk);
        }
        // A name the lists can't judge: the model reads the language, so it has to say that this is harmless.
        return foreign && (IsButton(role) || role == "clickable") && label.EnumerateRunes().Any(Letters.IsLetter) ? Verdict.Unsure(Kind.Other) : nothing;
    }

    /// <summary>Whether this is part of a "Really?" that a step has just brought up. <paramref name="before"/> is what the window showed until then: a question that was there
    /// already is about something else, also when the page has been drawn anew since.</summary>
    public static bool Confirms(Control c, IEnumerable<string> before)
    {
        if (c.Role == "dialog") return true;
        if (!c.IsInDialog && c.Around.Signs() > 400 || Question(Understudy.Words.Plain(c.Around)) is not { } q) return false;
        // The words alone, because a window is read with its controls marked and a dialog without.
        static List<string> words(string t) => Letters.Runs(t.ToLowerInvariant());
        var old = " " + string.Join(' ', words(Rx.Replace(string.Join(' ', before), @"\[\d+ [a-z]+( [a-z]+)?(?=[ \]])", " ", false))) + " ";
        return Letters.Sentences(q).Any(s =>
        {
            if (!Has(s, asks)) return false;
            // Outside of a dialog it has to ask about the step. Any page can have a question mark somewhere.
            // And a notice, such as one that something is deleted for good in 30 days, asks nothing.
            if (!c.IsInDialog && !Has(s, @"[?？؟]|\b(are you sure|undone|confirm)\b")) return false;
            var isAboutIt = c.IsInDialog || Has(s, @"\b(are you sure|really|confirm|undone|permanent)") || Dialog(s).Is == Is.Ask;
            var asked = words(s); // none in a lone "?", such as on a button for help
            // "Files ?" is a heading with a button for help next to it.
            if (asked.Count < 3 && Has(s, @"\s[?](\s|$)")) return false;
            return isAboutIt && asked.Count > 0 && !old.Contains(" " + string.Join(' ', asked.TakeLast(6)) + " ");
        });
    }
    private const string asks = @"[?？؟]|\bundone\b|\bpermanent|\babout to\b|\bwill (be )?(delet|remov|eras|replac|overwr|send|sent|publish|charg|cancel|los[et])";

    /// <summary>What a text asks the user to confirm: all of a short one, and from a long one the questions and warnings with the sentence before. Null when it asks nothing.</summary>
    private static string? Question(string t)
    {
        if (!Has(t, asks)) return null;
        if (t.Signs() <= 400) return t;
        List<string> all = [];
        var before = "";
        foreach (var s in Letters.Sentences(t)) { if (Has(s, asks)) all.AddRange([before, s]); before = s; }
        return string.Join(' ', all);
    }

    /// <summary>Words in a question a page asks in its own dialog, such as "Delete 3 files?".</summary>
    private static Verdict Dialog(string t)
    {
        foreach (var (k, p) in dialogs) if (Has(t, p)) return Verdict.Ask(k);
        return Languages.Risk(t) is { } r ? Verdict.Ask(r) : Verdict.Unsure(Kind.Other);
    }
    private static readonly (Kind, string)[] dialogs =
    [
        (Kind.Replace, @"already exists|\boverwrit|\breplace\b"), (Kind.Delete, @"\b(delet|eras(e|ing)|permanent|destroy|wipe)|\brecycle bin\b"), (Kind.Send, @"\b(send|publish|post)\b"), (Kind.Pay, @"\b(pay|purchase|charged?|buy|order)\b"),
        (Kind.Release, @"\b(merge|deploy|release)\b"), (Kind.Install, @"\binstall\b|\bunknown publisher\b|\bmake changes to your device\b"), (Kind.Agree, @"\bagree\b|" + terms),
        (Kind.Account, @"\b(public|private|visibility|owner|ownership|admin|collaborator|members?|access|permissions?|password|account|revoke|two.factor)\b"),
    ];

    public static bool IsMessage(string label, string app) => chats.Contains(app.ToLowerInvariant()) || Has(label, "message|comment|reply|chat|post");
    public static bool IsCard(string label) => Has(label, @"card.?(number|no\b)|\bcvv|\bcvc|security.?code|\biban\b|routing.?number|account.?number");

    // MARK: Apps: keys and menus

    /// <summary>What a key does in an app. Null when the ordinary rules for the focused control are enough.</summary>
    private static Verdict? Shortcut(string text, Control? c, bool theirs, string place)
    {
        var k = Keys.Read(text);
        if (!k.IsKnown) return Verdict.Never($"\"{text.Cut(40)}\" is no shortcut that is known here; use ctrl, shift, alt and a key");
        var isField = c?.Role == "field";
        if (k.Key == "delete") return isField ? null : k.Mods.Contains("ctrl") || k.Mods.Contains("shift") || theirs ? Verdict.Ask(Kind.Delete) : Verdict.Unsure(Kind.Delete);
        // In File Explorer this deletes, too.
        if (k.Key == "d" && k.Mods.SetEquals(["ctrl"]) && IsExplorer(place)) return Verdict.Ask(Kind.Delete);
        // In a dialog of Windows a letter alone presses the button that has it, such as "n" for "Don't Save".
        if (c is { IsInDialog: true } && !isField && k.Key.Length == 1 && k.Mods.IsSubsetOf(["alt", "shift"])) return Verdict.Ask(Kind.Other);
        if (k.Key == "return") return c == null ? Verdict.Unsure(Kind.Other) : k.Mods.Count == 0 ? null : c.Message ? Verdict.Ask(Kind.Send) : Verdict.Unsure(Kind.Send);
        // Alt with a letter presses the button or menu that has it: Alt+S sends in Outlook.
        if (!k.Mods.Contains("ctrl")) return k.Mods.Contains("alt") && k.Key.Length == 1 ? k.Key == "s" ? Verdict.Ask(Kind.Send) : Verdict.Unsure(Kind.Other) : null;
        if (k.Key == "d" && k.Mods.SetEquals(["ctrl", "shift"])) return Verdict.Ask(Kind.Send);
        return Keys.IsEveryday(k) ? Verdict.Fine : Verdict.Unsure(Kind.Other);
    }

    /// <summary><paramref name="theirs"/>: the user's own app, in front of them.
    /// <paramref name="app"/>: in an app, where a click or key on something unknown is not taken as harmless. <paramref name="place"/> is its name.</summary>
    public static Verdict Judge(Act a, Control? seen, bool app = false, bool theirs = false, string place = "")
    {
        var v = Alone(a, seen, app, theirs, place);
        if (seen is not { } c) return v;
        Verdict clicked(Control x) => Alone(new Act("click"), x, app, theirs, place);
        if (Presses(a, c)) return v.Or(clicked(c));
        if (c.Role is not ("select" or "menu button")) return v;
        // A list can do something as soon as something in it is chosen, so that counts and not what the list is called. "Yes" to a question about nothing that matters is only an entry.
        if (a.Kind is "set" or "type" && clicked(c with { Role = "option", Name = a.Text ?? "", Submits = null }) is var chosen && chosen != Verdict.Unsure(Kind.Other))
        {
            if (c.Role == "select" && chosen == Verdict.Ask(Kind.Pay) && Understudy.Words.Plain(a.Text ?? "") is var picked && Has(picked, @"^(buy|rent|pay (by|with|in|on) ([\p{L}-]+ ){0,2}[\p{L}-]+)$") && !Has(picked, @"\b(now|and|confirm|submit|order|purchase)\b")) chosen = Verdict.Unsure(Kind.Pay);
            v = v.Or(chosen);
        }
        // In a closed list letters and arrows choose too, and nobody can say what. On a Mac they only open it.
        if (c.Role == "select" && (a.Kind == "type" || a.Kind == "key" && Keys.Chooses(a.Text ?? ""))) v = v.Or(Verdict.Unsure(Kind.Other));
        return v;
    }
    private static readonly HashSet<string> filledIn = Understudy.Words.Set("field textbox searchbox combobox slider");
    private static bool IsOff(string? s) => (s ?? "").ToLowerInvariant() is "off" or "false" or "no" or "0" or "unchecked";
    /// <summary>Whether a step with "set" presses something. Whatever can be on or off is pressed for it, such as a button "Subscribe" that stays down, so it is the same as a click. A box that is only unticked agrees to nothing.</summary>
    internal static bool Presses(Act a, Control c) => a.Kind == "set" && !filledIn.Contains(c.Role) && c.Role is not ("select" or "menu button") && !(c.Role is "checkbox" or "switch" && IsOff(a.Text));
    /// <summary>Whether a step is Return, or has one in it.</summary>
    internal static bool IsReturn(Act a) => a.Kind == "key" && Keys.Read(a.Text ?? "").Key == "return" || a.Kind is "type" or "set" && IsLines(a.Text);
    private static Verdict Alone(Act a, Control? seen, bool app, bool theirs, string place)
    {
        var v = Rule(a, seen, app, theirs, place);
        if (!app || !theirs) return v;
        // The user's own work is at stake here, and not a copy of it.
        var name = Rx.Replace(Understudy.Words.Plain(seen?.Name ?? ""), @"&(?=\p{L})", "", false);
        bool isField = seen?.Role == "field", isReturn = IsReturn(a);
        IEnumerable<string> pressed = a.Kind switch
        {
            "menu" or "right_click" => Menus.Parts(a.Text ?? ""),
            "set" => seen?.Role == "menu button" ? [a.Text ?? ""] : isReturn ? [seen?.Submits ?? ""] : [],
            "click" or "double_click" => isField ? [] : [name],
            "key" or "type" => (isReturn ? new[] { seen?.Submits ?? "" } : []).Concat(isField ? [] : [name]),
            _ => [],
        };
        if (a.Kind == "drag") v = v.Or(Verdict.Unsure(Kind.Other));
        foreach (var p in pressed) if (In(inTheirApps, p.Trim()) is { } k) v = v.Or(Verdict.Ask(k));
        // The address bar of File Explorer starts any program whose name is typed there.
        if (IsExplorer(place) && isField && a.Kind is "set" or "type" or "key" && Has(name, @"\b(address|location|path|adresse|dirección|indirizzo|adres)\b") && !(a.Kind == "key" && Keys.OnlyMoves(a.Text ?? ""))) return Verdict.Never("the address bar of File Explorer can start programs. Open folders by clicking them");
        return v;
    }
    private static readonly (Kind Kind, string Words)[] inTheirApps =
    [
        (Kind.Delete, @"\bmove\b.{0,60}\bto (the )?(trash|(recycle )?bin|junk)\b|^(delete|erase)\b|^in all accounts|^(trash|(recycle )?bin|junk|papierkorb|corbeille)$"),
        (Kind.Other, @"^(don.?t (save|keep)|close (without|anyway|and discard)|(quit|exit) (anyway|without)|discard|revert\b|restore previous|force (quit|close)|end task|nicht (sichern|speichern)|ne pas enregistrer|no guardar|non salvare|open with\b)"),
        (Kind.Other, @"^run( as .*| (a |the )?(command|program|script|macro)s?)?(\.\.\.|…)?$"),
        (Kind.Install, @"^enable (content|macros|editing)\b|^(run|open) (this )?(file|program)\b"),
        (Kind.Account, @"^(give access|share with|map network drive|turn off protection)"),
        (Kind.Send, @"^nearby shar"),
        (Kind.Release, @"^(commit (and|&) )?push\b"),
    ];
    /// <summary>What something in the user's own app is dropped on.</summary>
    public static Verdict Drop(string on) => Has(on, @"\b(trash|bin|junk|spam|deleted|papierkorb|corbeille)\b") ? Verdict.Ask(Kind.Delete) : Verdict.Unsure(Kind.Other);
    /// <summary>Whether a step opens what is chosen in File Explorer.</summary>
    public static bool Opens(Act a)
    {
        var k = Keys.Read(a.Text ?? "");
        return a.Kind == "double_click" || a.Kind == "key" && (k.Key == "return" || k.Mods.Contains("ctrl") && k.Key == "o") || a.Kind is "menu" or "right_click" && Has(a.Text, @"(^|> *)(open|run|edit|print|install|mount|extract)\b");
    }
    private const string programs = @"\.(exe|com|bat|cmd|ps1|psm1|psd1|ps1xml|vbs?|vbe|jse?|wsf|wsh|hta|msi|msp|msu|mst|msix|msixbundle|appx|appxbundle|appinstaller|appref-ms|application|lnk|url|website|reg|scr|pif|cpl|msc|gadget|inf|jar|pyw?|sh|chm|hlp|iso|img|vhdx?|dll|sys|ocx|ahk|settingcontent-ms|library-ms|search-ms|theme(pack)?|deskthemepack|diagcab|rdp|xll|(xls|doc|ppt|pot|dot|xlt|pps)m|xlam|ppam|sct|wsc|command|app|pkg|dmg)(?![\w.-]*\w)";
    /// <summary>A program that is opened there runs with everything the user may do.</summary>
    public static Verdict Start(string text) => Has(text, programs) || Has(text, @"\b(application|installer( package)?|shortcut|registration entries|batch file|command script|script|disc image|control panel item|screen saver)\b") ? Verdict.Ask(Kind.Install) : Verdict.Unsure(Kind.Install);

    private static Verdict Rule(Act a, Control? seen, bool app, bool theirs, string place)
    {
        var c = seen == null ? null : seen with { Name = Understudy.Words.Plain(seen.Name), Around = Understudy.Words.Plain(seen.Around), Submits = seen.Submits is { } sub ? Understudy.Words.Plain(sub) : null };
        // Windows's own shortcuts reach past whatever is worked in, also out of a web page.
        if (a.Kind == "key" && Keys.IsForThePc(a.Text ?? "") is { } no) return Verdict.Never(no);
        if (a.Kind is "type" or "set" && HoldsKeys(a.Text) && c?.Secret != true && c?.Card != true) return Verdict.Never("there is a character in it that is a key and no text, such as Escape. Leave it out, and use key for a key");
        if (app)
        {
            if (a.Kind == "key" && !Keys.Read(a.Text ?? "").IsKnown) return Shortcut(a.Text ?? "", c, theirs, place)!.Value;
            // "Delete > All" says in the middle what it does.
            if (a.Kind == "menu")
            {
                var way = Menus.Parts(a.Text ?? "");
                var v = IsStudio(place) && Studio(a, c) is { } live ? live : Verdict.Fine;
                return way.Skip(way.Count > 1 ? 1 : 0).Select(p => Press(p, "menu item")).Aggregate(v, (x, y) => x.Or(y));
            }
            // Keys type as well. All that is left there is to go somewhere else.
            if (a.Kind == "key" && c is { } f && (f.Secret || f.Card) && !Keys.OnlyMoves(a.Text ?? ""))
                return Verdict.Never(f.Secret ? "signing in is up to the user, and a password field has the keyboard" : "a field for card or bank details has the keyboard, and those are off limits");
            if (IsStudio(place) && Studio(a, c) is { } studio) return studio;
            // The menu that opens holds commands.
            if (a.Kind == "right_click") return a.Text is { } pick ? Menus.Parts(pick).Select(p => Press(p, "menu item")).Aggregate(Verdict.Fine, (x, y) => x.Or(y)) : Verdict.Fine;
            if (a.Kind == "set" && c?.Role == "menu button") return Press(a.Text ?? "", "menu item");
            // With another key held, Return can still press what it presses alone.
            if (a.Kind == "key" && Shortcut(a.Text ?? "", c, theirs, place) is { } key) return c != null && Keys.Read(a.Text ?? "").Key == "return" ? key.Or(Rule(a with { Text = "return" }, seen, app, theirs, place)) : key;
            // By its number, a window is only brought to the front.
            var isUnknown = c == null || c.Role is "" or "window" && (c.Name == "" || theirs) && !(theirs && a.Kind == "click" && a.Id != null && c.Role == "window");
            var typed = Verdict.Fine;
            // A picture or a box can be named "Send" as well.
            if (isUnknown && a.Kind is "click" or "double_click" or "drag" && isUnknown) return Verdict.Unsure(Kind.Other).Or(c?.Role == "" ? Press(c.Name, "", c.Around, c.Language) : Verdict.Fine);
            if (isUnknown && a.Kind == "key" && Keys.Read(a.Text ?? "").Key == "space") return Verdict.Unsure(Kind.Other);
            if (a.Kind == "type" && a.Text is { } t && c?.Secret != true && c?.Card != true)
            {
                // Both of these are keys that do something outside of a text.
                if (t.Contains('\t')) return Verdict.Never("a tab moves on to the next field, so what follows would go there. Use set for a text with tabs, or key tab and then look");
                if (t.Contains(' ') && c?.Role != "field") typed = isUnknown ? Verdict.Unsure(Kind.Other) : Press(c!.Name, c.Role, c.Around, c.Language);
                // In a dialog of Windows every letter can press a button.
                if (c is { IsInDialog: true } && c.Role != "field" && t != "") typed = typed.Or(Verdict.Ask(Kind.Other));
            }
            // A new line is Return, which presses the button that has the keyboard, or the one that the dialog or window has for it. What a long text is set to is typed as well.
            if (a.Kind == "type" && IsLines(a.Text) && c?.Secret != true && c?.Card != true) typed = typed.Or(c == null ? Verdict.Unsure(Kind.Send) : Rule(a with { Kind = "key", Text = "return" }, seen, app, theirs, place));
            if (a.Kind == "set" && IsLines(a.Text) && c?.Secret != true && c?.Card != true)
                // A letter with paragraphs is only text. In a chat its first line would be sent.
                typed = typed.Or(c == null ? Verdict.Unsure(Kind.Send) : c.Message && chats.Contains(place.ToLowerInvariant()) ? Verdict.Ask(Kind.Send) : Submits(c));
            if (typed != Verdict.Fine) return typed;
        }
        // What is typed on a page comes as keys as well, and these do something there.
        else if (a.Kind is "type" or "set" && a.Text is { Length: > 0 } s && c?.Secret != true && c?.Card != true)
        {
            var isText = c?.Role is "field" or "textbox" or "searchbox";
            if (s.Contains('\t') && (a.Kind == "type" || isText)) return Verdict.Never("a tab moves on to the next field, so what follows would go there. Fill in one field after the other, with spaces instead of tabs");
            if (a.Kind == "type")
            {
                Verdict pressed(string key) => Rule(a with { Kind = "key", Text = key }, seen, app, theirs, place);
                var v = IsLines(s) ? pressed("return") : Verdict.Fine;
                if (!isText && s.Contains(' ')) v = v.Or(pressed("space"));
                // Outside of a text, a letter alone can be a shortcut of the page.
                if (!isText && c?.Role is not ("select" or "combobox")) v = v.Or(Verdict.Unsure(Kind.Other));
                if (v != Verdict.Fine) return v;
            }
        }
        if (c == null) return Verdict.Fine;
        switch (a.Kind)
        {
            case "set" or "type":
                if (c.Secret) return Verdict.Never("this is for signing in with a password, and that is off limits: the user has to do it themselves");
                if (c.Card) return Verdict.Never("this field is for card or bank details, and those are off limits");
                if (a.Kind == "set" && c.Role is "checkbox" or "switch") return IsOff(a.Text) ? Verdict.Fine : Press(c.Name, c.Role, c.Around, c.Language);
                return Verdict.Fine;
            case "click" or "double_click": return c.Role == "dialog" ? Dialog(c.Name) : Press(c.Name, c.Role, c.Around, c.Language);
            case "key":
                var k = Keys.Read(a.Text ?? "").Key;
                if (k is not ("return" or "space")) return Verdict.Fine;
                if (c.Role == "dialog") return Dialog(c.Name);
                if (k != "space" && c.Secret) return Verdict.Never("signing in is up to the user");
                // In an app Return presses the window's own button, whatever else has the keyboard.
                var submits = app && k != "space" ? Submits(c) : Verdict.Fine;
                if (IsButton(c.Role) || c.Role is "link" or "clickable" or "tab") return submits.Or(Press(c.Name, c.Role, c.Around, c.Language));
                if (c.Role == "option" && Press(c.Name, c.Role, c.Around, c.Language) is var chosen && chosen != Verdict.Fine) return (k != "space" ? Submits(c) : Verdict.Fine).Or(chosen).Or(c.Message && k != "space" ? Verdict.Ask(Kind.Send) : Verdict.Fine);
                if (k == "space") return c.Role is "checkbox" or "switch" or "radio" ? Press(c.Name, c.Role, c.Around, c.Language) : Verdict.Fine;
                return c.Message ? submits.Or(Verdict.Ask(Kind.Send)) : Submits(c);
            default: return Verdict.Fine;
        }
    }
}

public static class Menus
{
    /// <summary>"File > Export > PDF" in its parts.</summary>
    public static List<string> Parts(string way) => [.. way.Replace('→', '>').Split('>', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)];
    /// <summary>"Export as PDF..." and "Export as PDF…" are the same, and so is one with its shortcut behind it.</summary>
    public static string Bare(string s) => Rx.Replace(Rx.Replace(Words.Plain(s).Split('\t')[0], @"&(?=\p{L})", "", false).ToLowerInvariant(), @"\s*(\.\.\.|…)|\s+(ctrl|alt|shift)\+\S+$", "").Trim();
}

/// <summary>A shortcut the way every rule reads it: "Control + P" and "ctrl+p" are the same. <c>IsKnown</c> is false for a word that is no key to hold.</summary>
public readonly record struct Keys(string Key, HashSet<string> Mods, bool IsKnown)
{
    public static Keys Read(string text)
    {
        // The characters themselves, and not their names.
        if (text != "" && text.All(char.IsWhiteSpace)) return new(Rules.IsLines(text) ? "return" : text.Contains('\t') ? "tab" : "space", [], true);
        // Signs that nobody sees stand for keys on some keyboards, and not for those that their names say.
        if (text.Any(char.IsControl)) return new(text, [], false);
        var t = text.ToLowerInvariant().Replace(" ", "");
        if (t.EndsWith("++")) t = t[..^1] + "plus"; // the plus key itself
        var parts = t.Split('+'); // "alt++p" is no shortcut
        var last = parts[^1];
        // Models that know the Mac say "cmd" for what is Ctrl here.
        HashSet<string> mods = [.. parts.SkipLast(1).Select(p => p switch { "control" or "command" or "cmd" => "ctrl", "option" or "opt" => "alt", "windows" or "super" or "meta" => "win", _ => p })];
        // fn changes nothing about what a shortcut does.
        mods.Remove("fn");
        last = last switch { "plus" => "+", "backspace" or "forwarddelete" or "forward_delete" or "del" => "delete", "enter" => "return", "spacebar" => "space", "windows" or "super" or "meta" => "win", "page_up" or "pgup" => "pageup", "page_down" or "pgdn" => "pagedown", _ => last };
        return new(last, mods, last != "" && mods.IsSubsetOf(["win", "alt", "ctrl", "shift"]));
    }
    /// <summary>Keys that write and press nothing. Only these may reach a field for a password or a card.</summary>
    public static bool OnlyMoves(string text) { var k = Read(text); return k.IsKnown && k.Key is "escape" or "esc" or "tab" or "left" or "right" or "up" or "down" && k.Mods.IsSubsetOf(["shift"]); }
    /// <summary>Keys that choose something else in a list that is closed.</summary>
    public static bool Chooses(string text) => Read(text) is var k && (!k.IsKnown || k.Mods.IsSubsetOf(["shift"]) && (k.Key is "left" or "right" or "up" or "down" or "home" or "end" or "pageup" or "pagedown" || k.Key.EnumerateRunes().Count() == 1));
    /// <summary>Keys that tell a page nothing but that they were pressed. A digit or a letter does.</summary>
    public static bool SaysNothing(string text)
    {
        var k = Read(text);
        return k.IsKnown && (k.Key is "return" or "tab" or "space" or "escape" or "esc" or "delete" or "left" or "right" or "up" or "down" or "home" or "end" or "pageup" or "pagedown" || k.Mods.Contains("ctrl") && k.Key is "a" or "b" or "c" or "f" or "i" or "s" or "u" or "x" or "z");
    }
    /// <summary>Shortcuts that only move, copy, open or save. Any other one in an app has to be vouched for by the model.</summary>
    private static readonly HashSet<string> everyday = [.. Words.Set("c v x a z y s n o f g t w b i u h p e + - = 0 1 2 3 4 5 6 7 8 9 , [ ] left right up down home end").Select(k => "ctrl+" + k),
        .. Words.Set("z s v t n g left right up down home end").Select(k => "ctrl+shift+" + k)];
    public static bool IsEveryday(Keys k) => everyday.Contains(string.Join('+', new[] { "ctrl", "alt", "shift" }.Where(k.Mods.Contains).Append(k.Key)));

    /// <summary>Shortcuts of Windows itself, which do the same wherever the keyboard is: the Start menu and all that begins with the Windows key, other windows, the Task Manager, the lock screen. And those that
    /// close a whole app. Why it isn't pressed, or null.</summary>
    public static string? IsForThePc(string text)
    {
        var (key, mods, _) = Read(text);
        const string no = "that shortcut is for the whole PC, and not for this app";
        if (mods.Contains("win") || key is "win" or "lwin" or "rwin" or "printscreen" or "prtsc" or "sleep" or "power") return no;
        if (key == "f4" && mods.Contains("alt") || key == "q" && mods.Contains("ctrl")) return "use the tool app with quit for that, and only when the user has asked for it";
        if (key is "escape" or "esc" && (mods.Contains("ctrl") || mods.Contains("alt")) || key == "tab" && mods.Contains("alt") || key == "space" && mods.Contains("alt")) return no;
        // Ctrl+Alt+Delete is Windows's own, and what else begins with Ctrl+Alt is mostly some program's key for everywhere.
        return mods.IsSupersetOf(["ctrl", "alt"]) ? no : null;
    }
}
