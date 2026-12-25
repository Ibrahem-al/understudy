using System.Text;
using System.Text.Json.Nodes;

namespace Understudy;

/// <summary>What the connections need of a PC. Tests bring a folder of their own and made-up commands.</summary>
public sealed class Neighbours
{
    public required string Home { get; init; }
    /// <summary>Where programs keep settings that move with the user, on Windows <c>AppData\Roaming</c>.</summary>
    public required string AppData { get; init; }
    /// <summary>The full path of an agent's own command, or null.</summary>
    public Func<string, string?> Tool { get; init; } = _ => null;
    /// <summary>Runs it and gives back the last line of what it says. It never waits for ever.</summary>
    public Func<string, string[], string> Run { get; init; } = (_, _) => "";
    /// <summary>Makes a folder show up in a second place.</summary>
    public Action<string, string> Link { get; init; } = (at, to) => Directory.CreateSymbolicLink(at, to);
}

/// <summary>Puts Understudy into the settings of the agents on this PC, and takes it out again. Agents that aren't here are left out.</summary>
/// <remarks>
/// Each agent's own command does it where there is one. Otherwise one entry is written into its settings file, and a copy of the file is kept beside it.
/// An entry that is there already stays, unless the program it names is gone.
/// </remarks>
public sealed class Connections(Neighbours pc, string program, string? skills, TextWriter text)
{
    private sealed record Agent(string Name, bool IsHere, string? Tool, string[] Add, string[] Remove, string File, string? Skills = null)
    {
        public bool NeedsTool { get; init; }
        public bool IsCodex { get; init; }
        public string[] Keys { get; init; } = ["mcpServers", "understudy"];
        public JsonObject? Entry { get; init; }
        public string? Backup { get; set; }
    }
    private static readonly string[] skillNames = ["understudy", "understudy-setup"];
    private bool isMissing;

    private string In(params string[] parts) => Path.Combine([pc.Home, .. parts]);
    private JsonObject Plain => new() { ["command"] = program, ["args"] = new JsonArray("mcp") };
    private IEnumerable<Agent> All()
    {
        string? claude = pc.Tool("claude"), codex = pc.Tool("codex"), gemini = pc.Tool("gemini"), agy = pc.Tool("agy"), opencode = pc.Tool("opencode");
        yield return new("Claude Code", claude != null || Directory.Exists(In(".claude")), claude, ["mcp", "add", "--scope", "user", "understudy", "--", program, "mcp"], ["mcp", "remove", "--scope", "user", "understudy"], In(".claude.json"), In(".claude", "skills")) { NeedsTool = true };
        yield return new("Codex", codex != null || Directory.Exists(In(".codex")), codex, ["mcp", "add", "understudy", "--", program, "mcp"], ["mcp", "remove", "understudy"], In(".codex", "config.toml"), In(".agents", "skills")) { IsCodex = true };
        yield return new("Gemini CLI", gemini != null, gemini, ["mcp", "add", "-s", "user", "understudy", program, "mcp"], ["mcp", "remove", "-s", "user", "understudy"], In(".gemini", "settings.json")) { NeedsTool = true };
        yield return new("Antigravity", agy != null || Directory.Exists(In(".gemini", "config")), agy, ["mcp", "add", "understudy", "--", program, "mcp"], ["mcp", "remove", "understudy"], In(".gemini", "config", "mcp_config.json"));
        Agent edited(string name, string file, bool? isHere = null) => new(name, isHere ?? Directory.Exists(Path.GetDirectoryName(file)), null, [], [], file);
        yield return edited("Cursor", In(".cursor", "mcp.json"));
        yield return edited("VS Code", Path.Combine(pc.AppData, "Code", "User", "mcp.json")) with { Keys = ["servers", "understudy"], Entry = new() { ["type"] = "stdio", ["command"] = program, ["args"] = new JsonArray("mcp") } };
        yield return edited("Windsurf", In(".codeium", "windsurf", "mcp_config.json"));
        yield return edited("Devin Desktop", Path.Combine(pc.AppData, "devin", "mcp_config.json"));
        var file = In(".config", "opencode", "opencode.json");
        if (File.Exists(file + "c") || new FileInfo(file + "c").LinkTarget != null) file += "c";
        var isNew = false;
        // Its second version keeps the entries one step deeper.
        try { isNew = opencode != null ? Rx.Make(@"(\d+)\.\d").Match(pc.Run(opencode, ["--version"])) is { Success: true } v && int.Parse(v.Groups[1].Value) >= 2 : File.Exists(file) && Entries.HasObject(Read(file)!, "mcp", "servers"); }
        catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException or OverflowException) { }
        yield return edited("OpenCode", file, opencode != null || Directory.Exists(In(".config", "opencode"))) with { Keys = isNew ? ["mcp", "servers", "understudy"] : ["mcp", "understudy"], Entry = new() { ["type"] = "local", ["command"] = new JsonArray(program, "mcp"), ["enabled"] = true } };
    }

    // MARK: Files

    private static readonly UTF8Encoding strict = new(false, true);
    private static string? Read(string file)
    {
        if (!File.Exists(file)) return null;
        try { return strict.GetString(File.ReadAllBytes(file)); } catch (DecoderFallbackException) { throw new Failure("it isn't UTF-8"); }
    }
    private static bool LeadsNowhere(string file) => new FileInfo(file).LinkTarget != null && File.ResolveLinkTarget(file, true) is not { Exists: true };
    private static string Real(string file) => new FileInfo(file).LinkTarget != null ? File.ResolveLinkTarget(file, true)!.FullName : file;
    private static bool IsReadOnly(string file) => File.Exists(file) && new FileInfo(Real(file)).IsReadOnly;
    private static bool AreSame(string a, string b) => File.Exists(a) && File.Exists(b) && File.ReadAllBytes(a).AsSpan().SequenceEqual(File.ReadAllBytes(b));
    private static IEnumerable<string> Backups(string file) => Path.GetDirectoryName(file) is { } d && Directory.Exists(d) ? Directory.EnumerateFiles(d, Path.GetFileName(file) + ".before-understudy*") : [];
    private static string? KeepCopy(string file)
    {
        if (!File.Exists(file)) return null;
        var to = file + ".before-understudy";
        if (File.Exists(to)) to += $"-{DateTime.Now:yyyyMMdd-HHmmss}";
        File.Copy(file, to);
        return to;
    }
    /// <summary>The whole new text or nothing, in the real place when it is a link, with the rights it had. Not when somebody has changed the file since it was read.</summary>
    internal static void Rewrite(string file, string fresh, string? before)
    {
        var changed = new Failure("the file changed while it was being edited");
        var to = before == null ? file : Real(file);
        Directory.CreateDirectory(Path.GetDirectoryName(to)!);
        var part = Path.Combine(Path.GetDirectoryName(to)!, $".understudy.{Guid.NewGuid():N}");
        try
        {
            using (var f = new FileStream(part, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { f.Write(strict.GetBytes(fresh)); f.Flush(true); }
            if (before == null)
            {
                if (File.Exists(file)) throw changed;
                File.Move(part, file);
                return;
            }
            if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(part, File.GetUnixFileMode(to));
            if (Read(file) != before || Real(file) != to) throw changed;
            File.Replace(part, to, null, true);
        }
        finally { File.Delete(part); }
    }

    // MARK: One agent

    private static string? Now(Agent a) => Read(a.File) is not { } s ? null : a.IsCodex ? CodexFile.Program(s) : Entries.Program(s, a.Keys);
    /// <summary>A name without a path is somebody's own way, and stays.</summary>
    private static bool Works(string p) => !Path.IsPathRooted(p) || File.Exists(p) || File.Exists(p + ".exe");
    private bool IsUs(string? p) => p != null && Path.IsPathRooted(p) && string.Equals(Path.GetFullPath(p), Path.GetFullPath(program), StringComparison.OrdinalIgnoreCase);
    private void Edit(Agent a, bool isPut)
    {
        var before = Read(a.File);
        if (a.IsCodex && before != null && !CodexFile.IsPlain(before)) throw new Failure("it writes mcp_servers in another form");
        if (!isPut && before == null) return;
        var fresh = isPut ? a.IsCodex ? CodexFile.Put(before ?? "", program) : Entries.Put(before ?? "", a.Entry ?? Plain, a.Keys) : a.IsCodex ? CodexFile.Remove(before!) : Entries.Remove(before!, a.Keys);
        if (fresh == before) return;
        // Nothing but our entry was in it, and there was no file before: then there is none again.
        if (!isPut && new FileInfo(a.File).LinkTarget == null && !Backups(a.File).Any() && Rx.Is(Rx.Replace(fresh, @"\s", ""), @"^(\{(""[a-zA-Z]+"":\{(""servers"":\{\})?\})?\})?$"))
        {
            if (Read(a.File) != before) throw new Failure("the file changed while it was being edited");
            File.Delete(a.File);
        }
        else Rewrite(a.File, fresh, before);
    }
    /// <summary>What went wrong, or "". What counts is what then stands in the file.</summary>
    private string Try(Agent a, bool isPut)
    {
        try
        {
            if (a.Tool != null) return pc.Run(a.Tool, isPut ? a.Add : a.Remove);
            if (a.NeedsTool) return "its command isn't there";
            Edit(a, isPut);
            return "";
        }
        catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException) { return e.Message; }
    }
    private string Short(string path) => path.StartsWith(pc.Home, StringComparison.OrdinalIgnoreCase) ? "~" + path[pc.Home.Length..] : path;
    private string ByHand(Agent a) => $"Add it yourself: the command is \"{program}\" with the one argument \"mcp\", in {Short(a.File)}";
    private void Line(string state, string name, string words) { text.WriteLine($"{state,-8} {name,-18} {words}"); isMissing |= state == "missing"; }

    // MARK: Skills

    private static bool IsOurLink(string at) => new DirectoryInfo(at).LinkTarget is { } to && to.Replace('\\', '/').TrimEnd('/').EndsWith("/skills/" + Path.GetFileName(at), StringComparison.OrdinalIgnoreCase);
    private static bool IsThere(string at) => new DirectoryInfo(at) is var d && (d.LinkTarget != null || d.Exists) || File.Exists(at);
    private static string Target(string at) => Path.GetFullPath(new DirectoryInfo(at).LinkTarget!, Path.GetDirectoryName(at)!);
    private void LinkSkills(Agent a)
    {
        if (a.Skills == null || skills == null) return;
        foreach (var s in skillNames)
        {
            var (at, to) = (Path.Combine(a.Skills, s), Path.Combine(skills, s));
            try
            {
                if (IsOurLink(at) && !Directory.Exists(Target(at))) Directory.Delete(at); // what it led to has gone
                if (IsThere(at) || !Directory.Exists(to)) continue;
                Directory.CreateDirectory(a.Skills);
                pc.Link(at, to);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or Failure) { Line("later", a.Name, $"the skill {s} couldn't be put into {Short(a.Skills)}: {e.Message}"); }
        }
    }
    /// <summary>Only links, and only ours.</summary>
    private void UnlinkSkills(Agent a)
    {
        if (a.Skills == null) return;
        foreach (var s in skillNames)
        {
            var at = Path.Combine(a.Skills, s);
            try
            {
                if (!IsOurLink(at) || Directory.Exists(Target(at)) && (skills == null || !Path.GetFullPath(Path.Combine(skills, s)).Equals(Target(at), StringComparison.OrdinalIgnoreCase))) continue;
                Directory.Delete(at);
                if (!Directory.EnumerateFileSystemEntries(a.Skills).Any()) Directory.Delete(a.Skills);
                if (a.IsCodex && Path.GetDirectoryName(a.Skills) is { } around && Directory.Exists(around) && !Directory.EnumerateFileSystemEntries(around).Any()) Directory.Delete(around);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Line("later", a.Name, $"the link {Short(at)} couldn't be taken away: {e.Message}"); }
        }
    }

    // MARK: All of them

    /// <summary>False when something is left for the user.</summary>
    public bool Connect()
    {
        List<string> none = [];
        var any = false;
        foreach (var a in All())
        {
            if (!a.IsHere) { none.Add(a.Name); continue; }
            any = true;
            string? was;
            try
            {
                if (LeadsNowhere(a.File)) { Line("missing", a.Name, $"{Short(a.File)} is a link that leads nowhere, so it was left alone. {ByHand(a)}"); continue; }
                was = Now(a);
            }
            catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException) { Line("missing", a.Name, $"{Short(a.File)} can't be read, so it was left alone. {ByHand(a)}"); continue; }
            if (was != null && Works(was)) { LinkSkills(a); Line("ok", a.Name, "was connected already"); continue; }
            if (IsReadOnly(a.File)) { Line("missing", a.Name, $"{Short(a.File)} is read-only, so it was left alone. {ByHand(a)}"); continue; }
            if (a.NeedsTool && a.Tool == null) { Line("missing", a.Name, $"its command isn't there. {ByHand(a)}"); continue; }
            if (a.IsCodex && a.Tool == null && Read(a.File) is { } toml && !CodexFile.IsPlain(toml))
            {
                Line("missing", a.Name, $"{Short(a.File)} writes mcp_servers in another form, so it was left alone. Add this to it yourself:");
                foreach (var l in CodexFile.Table(program)) text.WriteLine("  " + l);
                continue;
            }
            try { a.Backup = KeepCopy(a.File); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Line("missing", a.Name, $"{Short(a.File)} can't be copied, so it was left alone. {ByHand(a)}"); continue; }
            if (was != null) Try(a, false);
            var wrong = Try(a, true);
            string? now;
            try { now = Now(a); } catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException) { (now, wrong) = (null, e.Message); }
            if (IsUs(now)) { LinkSkills(a); Line("ok", a.Name, "connected" + (was == null ? "" : $", instead of {was}, which is gone") + (a.Backup == null ? "" : $". The settings from before: {Short(a.Backup)}")); continue; }
            if (a.Backup != null && AreSame(a.Backup, a.File)) { File.Delete(a.Backup); a.Backup = null; }
            Line("missing", a.Name, $"that didn't work: {wrong.Cut(200)}. {(a.Backup == null ? "" : $"The settings from before: {Short(a.Backup)}. ")}{ByHand(a)}");
        }
        if (none.Count > 0) text.WriteLine($"Not on this PC: {string.Join(", ", none)}.");
        if (any) text.WriteLine("Agents that are open now see it after a restart.");
        return !isMissing;
    }
    public bool Disconnect()
    {
        foreach (var a in All().Where(a => a.IsHere))
        {
            UnlinkSkills(a);
            string? was;
            try
            {
                if (LeadsNowhere(a.File)) { Line("missing", a.Name, $"{Short(a.File)} is a link that leads nowhere, so it was left alone"); continue; }
                was = Now(a);
            }
            catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException) { Line("missing", a.Name, $"{Short(a.File)} can't be read, so it was left alone"); continue; }
            if (was == null) continue;
            // One that somebody set up differently is theirs.
            if (!IsUs(was) && Works(was)) { Line("ok", a.Name, $"its entry starts something else ({was}), so it stays"); continue; }
            if (IsReadOnly(a.File)) { Line("missing", a.Name, $"{Short(a.File)} is read-only, so it was left alone"); continue; }
            var wrong = Try(a, false);
            try { if (Now(a) != null) { Line("missing", a.Name, $"that didn't work: {wrong.Cut(200)}. Take \"understudy\" out of {Short(a.File)} yourself"); continue; } }
            catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException) { Line("missing", a.Name, $"{Short(a.File)} can't be read any more: {e.Message}"); continue; }
            List<string> kept = [];
            foreach (var b in Backups(a.File).ToList()) if (AreSame(b, a.File)) File.Delete(b); else kept.Add(Short(b));
            Line("ok", a.Name, "taken out" + (kept.Count == 0 ? "" : $". Kept copy that differs: {string.Join(", ", kept)}"));
        }
        return !isMissing;
    }
    /// <summary>Changes nothing.</summary>
    public void Check()
    {
        bool isIn(Agent a) { try { return Now(a) is { } p && Works(p); } catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException) { return false; } }
        var all = All().Where(a => a.IsHere).ToLookup(isIn, a => a.Name);
        if (all[true].Any()) Line("ok", "Agents", string.Join(", ", all[true]));
        if (all[false].Any()) Line("later", "Agents", $"not connected: {string.Join(", ", all[false])}. Run: windows\\setup.ps1 -Agents");
    }
}
