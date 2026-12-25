using System.Text.Json.Nodes;

namespace Understudy.Tests;

/// <summary>What is written into the settings of agents, and that nothing else in them changes.</summary>
public sealed class ConnectionTests : Checks
{
    private readonly string folder = Directory.CreateDirectory(System.IO.Path.Combine(System.IO.Path.GetTempPath(), $"us connections é {Guid.NewGuid():N}")).FullName;
    private readonly Dictionary<string, Func<string[], string>> tools = [];
    private string Home => System.IO.Path.Combine(folder, "home");
    private string AppData => System.IO.Path.Combine(Home, "AppData", "Roaming");
    private string Program => System.IO.Path.Combine(folder, "Programs", "Understudy", "understudy.exe");
    private string Skills => System.IO.Path.Combine(folder, "repo", "skills");
    public ConnectionTests()
    {
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Program)!);
        File.WriteAllText(Program, "");
        foreach (var s in new[] { "understudy", "understudy-setup", "understudy-develop" }) Directory.CreateDirectory(System.IO.Path.Combine(Skills, s));
        Directory.CreateDirectory(Home);
    }
    public override void Dispose() { Directory.Delete(folder, true); base.Dispose(); }
    private string At(params string[] parts) => System.IO.Path.Combine([Home, .. parts]);
    private string Make(string text, params string[] parts) { var f = At(parts); Directory.CreateDirectory(System.IO.Path.GetDirectoryName(f)!); File.WriteAllText(f, text); return f; }
    private string Say(Action<Connections> what)
    {
        var w = new StringWriter { NewLine = "\n" };
        what(new(new() { Home = Home, AppData = AppData, Tool = n => tools.ContainsKey(n) ? $"/tools/{n}" : null, Run = (t, a) => tools[t[7..]](a) }, Program, Skills, w));
        return w.ToString();
    }
    private string Connect() => Say(c => c.Connect());
    private string Disconnect() => Say(c => c.Disconnect());
    private static bool Has(string text, string pattern) => Rx.Make("(?m)" + pattern).IsMatch(text);

    [Fact] public void OneEntryInAFileWithComments()
    {
        var one = new JsonObject { ["command"] = @"C:\Programs\Under study\understudy.exe", ["args"] = new JsonArray("mcp") };
        foreach (var (text, wanted) in new[]
        {
            ("", "{\n  \"mcpServers\": {\n    \"understudy\": {\n      \"command\": \"C:\\\\Programs\\\\Under study\\\\understudy.exe\",\n      \"args\": [\n        \"mcp\"\n      ]\n    }\n  }\n}\n"),
            ("{\"mcpServers\":{}}\n", null), ("{ }", null), ("{\n\t// mine\n}\n", null),
            ("{\n\t// mine\n\t\"mcpServers\": {\n\t\t\"other\": { \"url\": \"https://example.com//x\" } // keep\n\t}\n}\n", null),
            ("{\r\n    \"a\": 1,\r\n    \"mcpServers\": {\r\n        \"other\": { \"command\": \"y\", },\r\n    },\r\n}\r\n", null),
            ("{ \"theme\": \"x\", \"mcpServers\": { \"other\": { \"type\": \"remote\" } } }", null),
            ("\uFEFF{\n  \"größe\": \"\\u00e9 \\\"{ /* no comment */\", /* one */ \"n\": [1, -2.5e3, null, true]\n}\n", null),
            ("{ \"mcpServers\": { /* nothing yet */ } }", null),
        })
        {
            var put = Entries.Put(text, one, "mcpServers", "understudy");
            Expect(wanted == null || put == wanted, put);
            Expect(Entries.Program(put, "mcpServers", "understudy") == @"C:\Programs\Under study\understudy.exe", put);
            Expect(put.Contains("\r\n") == text.Contains("\r\n") && (!text.Contains("\r\n") || !Rx.Is(put, @"[^\r]\n")), put);
            var gone = Entries.Remove(put, "mcpServers", "understudy");
            Expect(!gone.Contains("understudy"), gone);
            // To the letter, when there was something around it before.
            if (text.Contains("other")) Expect(gone == text, $"{gone}\ninstead of\n{text}");
        }
        foreach (var bad in new[] { "[]", "{", "{\"a\" 1}", "{\"a\": 1} x", "{\"a\": tru}", "{\"a\": \"x}", "/* {}", "{\"mcpServers\": []}", "{\"mcpServers\": {\"understudy\": {}}}", new string('[', 100_000) })
        {
            string? why = null;
            try { Entries.Put(bad, one, "mcpServers", "understudy"); } catch (Failure e) { why = e.Message; }
            Expect(why != null, bad.Cut(40));
        }
        Expect(Entries.Program("{\"mcpServers\": {\"understudy\": {\"command\": [\"x\", \"mcp\"]}}}", "mcpServers", "understudy") == "x");
        Expect(Entries.Program("{\"mcpServers\": {\"understudy\": {\"url\": \"y\"}}}", "mcpServers", "understudy") == Entries.Something && Entries.Program("{}", "mcpServers", "understudy") == null);
    }
    [Fact] public void ItsCommentsStay()
    {
        var text = "{\n  \"servers\": {\n    \"other\": { \"url\": \"https://example.com\" }, // keep inline\n    // keep before\n    \"understudy\": { \"command\": \"x\", \"args\": [\"mcp\"] }\n  }\n}\n";
        var gone = Entries.Remove(text, "servers", "understudy");
        Expect(gone.Contains("// keep inline") && gone.Contains("// keep before") && !gone.Contains("understudy"), gone);
        Expect(Entries.Remove("{\"a\": {\"understudy\": 1, \"b\": 2}}", "a", "understudy") == "{\"a\": {\"b\": 2}}");
        Expect(Entries.Remove("{\"a\": {\"b\": 2, \"understudy\": 1}}", "a", "understudy") == "{\"a\": {\"b\": 2}}");
        // Something else in the same line, and an editor's mark at the beginning.
        foreach (var (with, without) in new[]
        {
            ("{\n  \"a\": {\n    // above\n    \"understudy\": { \"command\": \"x\" }, \"b\": 2\n  }\n}\n", "{\n  \"a\": {\n    // above\n    \"b\": 2\n  }\n}\n"),
            ("{\n  \"a\": {\n    \"understudy\": 1, // ours\n    \"b\": 2\n  }\n}\n", "{\n  \"a\": { // ours\n    \"b\": 2\n  }\n}\n"),
            ("\uFEFF{\n  \"a\": {\n    \"b\": 2,\n    \"understudy\": 1,\n  }\n}\n", "\uFEFF{\n  \"a\": {\n    \"b\": 2,\n  }\n}\n"),
        }) Expect(Entries.Remove(with, "a", "understudy") == without, Entries.Remove(with, "a", "understudy"));
        Expect(Entries.Remove("{\"a\": {}}", "a", "understudy") == "{\"a\": {}}" && Entries.Remove("{}", "a", "understudy") == "{}");
    }
    [Fact] public void TheTablesOfCodex()
    {
        const string us = @"D:\Ünal O\understudy.exe";
        foreach (var text in new[] { "model = \"x\"\n\n[mcp_servers.other]\ncommand = \"y\"\n", "# mcp_servers = {}\r\nmodel = \"x\"\r\n\r\n[mcp_servers.other]\r\ncommand = \"y\"\r\n", "[a]\nb = \"mcp # no comment\"\n\n\n", "x = 1\n" })
        {
            Expect(CodexFile.IsPlain(text) && CodexFile.Program(text) == null, text);
            var put = CodexFile.Put(text, us);
            Expect(put.StartsWith(text) && CodexFile.Program(put) == us && CodexFile.IsPlain(put), put);
            Expect(CodexFile.Remove(put) == text, CodexFile.Remove(put));
        }
        foreach (var text in new[] { "mcp_servers = { other = { command = \"y\" } }\n", "[mcp_servers]\nunderstudy = { command = \"y\" }\n", "[[mcp_servers.x]]\n", "a = 1\n[ mcp_servers.understudy ]\n" }) Expect(!CodexFile.IsPlain(text), text);
        Expect(CodexFile.IsPlain("a = 1 # mcp_servers = {}\n[mcp_servers.\"x y\"] # other\n"));
        // Its own command writes the path in the other quotes.
        Expect(CodexFile.Program("[mcp_servers.understudy]\ncommand = \"C:\\\\a b\\\\understudy.exe\" # here\nargs = [\"mcp\"]\n") == @"C:\a b\understudy.exe");
        Expect(CodexFile.Program("[mcp_servers.understudy]\nurl = \"x\"\n") == Entries.Something && CodexFile.Program("[mcp_servers.other]\ncommand = \"z\"\n") == null);
        Expect(CodexFile.Program(CodexFile.Put("", @"D:\O'Neil\understudy.exe")) == @"D:\O'Neil\understudy.exe");
        // Tables that belong to ours go too, and what stands above the next one stays.
        var mixed = "model = \"x\"\n\n[mcp_servers.understudy]\ncommand = \"q\"\nargs = [\"mcp\"]\n\n[mcp_servers.understudy.env]\nA = \"1\"\n\n# keep this\n[mcp_servers.other]\ncommand = \"y\"\n";
        Expect(CodexFile.Remove(mixed) == "model = \"x\"\n\n# keep this\n[mcp_servers.other]\ncommand = \"y\"\n", CodexFile.Remove(mixed));
        // Brackets in lists and in names.
        Expect(CodexFile.Remove("a = 1\n\n[mcp_servers.understudy]\ncommand = \"q[\"\nargs = [\n  [\"mcp\"], # [\n]\n\n# keep this\n[mcp_servers.other]\ncommand = \"y\"\n") == "a = 1\n\n# keep this\n[mcp_servers.other]\ncommand = \"y\"\n");
        const string slug = "[projects.\"/work/app/[slug]\"] # a name with brackets\ntrust_level = \"trusted\"\n";
        Expect(CodexFile.Remove("[mcp_servers.understudy]\ncommand = \"q\"\nargs = [\"mcp\"]\n\n" + slug) == slug);
        Expect(CodexFile.Remove("\uFEFF[mcp_servers.other]\nurl = \"x\"\n\n[mcp_servers.understudy]\ncommand = \"q\"\n") == "\uFEFF[mcp_servers.other]\nurl = \"x\"\n" && CodexFile.Program("\uFEFF[mcp_servers.understudy]\ncommand = \"q\"\n") == "q");
        string? why = null;
        try { CodexFile.Remove("[mcp_servers.understudy]\ncommand = \"q\"\nnote = \"\"\"\n[ x\n\"\"\"\n\n[b]\n"); } catch (Failure e) { why = e.Message; }
        Expect(why?.Contains("long text") == true, why);
        Expect(CodexFile.Remove("[mcp_servers.understudy]\ncommand = \"q\"\n") == "" && CodexFile.Remove("[mcp_servers.understudy]\ncommand = \"q\"\n\n[b]\n") == "[b]\n");
    }

    [Fact] public void ThereAndBack()
    {
        var files = new Dictionary<string, string>
        {
            [Make("model = \"x\"\n\n[mcp_servers.other]\ncommand = \"y\"\n", ".codex", "config.toml")] = "Codex",
            [Make("{\n\t// mine\n\t\"servers\": {\n\t\t\"other\": { \"url\": \"https://example.com//x\" } // keep\n\t}\n}\n", "AppData", "Roaming", "Code", "User", "mcp.json")] = "VS Code",
            [Make("{ \"theme\": \"x\", \"mcp\": { \"other\": { \"type\": \"remote\", \"url\": \"https://example.com\" } } }\n", ".config", "opencode", "opencode.json")] = "OpenCode",
        };
        foreach (var d in new[] { ".cursor", ".gemini/config", ".codeium/windsurf", "AppData/Roaming/devin" }) Directory.CreateDirectory(At(d));
        var before = files.Keys.ToDictionary(f => f, File.ReadAllText);
        Expect(Has(Say(c => c.Check()), "^later +Agents +not connected: Codex, Antigravity, Cursor"));
        var said = Connect();
        foreach (var n in files.Values.Concat(["Antigravity", "Cursor", "Windsurf", "Devin Desktop"])) Expect(Has(said, $"^ok +{n} +connected"), said);
        Expect(said.Contains("Not on this PC: Claude Code, Gemini CLI.") && said.Contains("after a restart"), said);
        Expect(File.ReadAllText(files.Keys.First()).Contains($"command = '{Program}'"));
        Expect(Entries.Program(File.ReadAllText(At(".cursor", "mcp.json")), "mcpServers", "understudy") == Program);
        Expect(JsonNode.Parse(File.ReadAllText(At(".config", "opencode", "opencode.json")))!["mcp"]!["understudy"]!.ToJsonString().Contains("\"enabled\":true"));
        Expect(new DirectoryInfo(At(".agents", "skills", "understudy")).LinkTarget == System.IO.Path.Combine(Skills, "understudy") && !Directory.Exists(At(".agents", "skills", "understudy-develop")));
        said = Connect();
        Expect(Has(said, "^ok +Cursor +was connected already") && !said.Contains("  connected"), said);
        Expect(Has(Say(c => c.Check()), "^ok +Agents +.*Codex.*OpenCode"));
        said = Disconnect();
        foreach (var n in files.Values) Expect(Has(said, $"^ok +{n} +taken out$"), said);
        foreach (var (f, text) in before) Expect(File.ReadAllText(f) == text, File.ReadAllText(f));
        // Nothing of ours is left, also no file, no copy and no empty folder that wasn't there.
        Expect(!Directory.EnumerateFileSystemEntries(Home, "*", SearchOption.AllDirectories).Any(f => f.Contains("understudy", StringComparison.OrdinalIgnoreCase) && !f.Contains(".understudy.")) && !Directory.Exists(At(".agents")) && !File.Exists(At(".cursor", "mcp.json")) && !File.Exists(At(".gemini", "config", "mcp_config.json")), string.Join('\n', Directory.EnumerateFileSystemEntries(Home, "*", SearchOption.AllDirectories)));
    }
    [Fact] public void TheirOwnCommands()
    {
        List<string> asked = [];
        Directory.CreateDirectory(At(".claude"));
        var agy = Make("{\n  // a comment\n  \"mcpServers\": {}\n}\n", ".gemini", "config", "mcp_config.json");
        tools["claude"] = a =>
        {
            asked.Add(string.Join('|', a));
            File.WriteAllText(At(".claude.json"), a[1] == "add" ? new JsonObject { ["mcpServers"] = new JsonObject { ["understudy"] = new JsonObject { ["command"] = a[^2], ["args"] = new JsonArray("mcp") } } }.ToJsonString() : "{\"mcpServers\":{}}");
            return "done";
        };
        // One that writes the whole file anew, without its comments.
        tools["agy"] = a => { File.WriteAllText(agy, a[1] == "add" ? new JsonObject { ["mcpServers"] = new JsonObject { ["understudy"] = new JsonObject { ["command"] = a[^2] } } }.ToJsonString() : "{\"mcpServers\":{}}\n"); return ""; };
        tools["gemini"] = _ => "Error: something is wrong with the settings";
        var said = Connect();
        Expect(asked is [var add] && add == $"mcp|add|--scope|user|understudy|--|{Program}|mcp" && Has(said, "^ok +Claude Code +connected$"), said);
        Expect(Has(said, @"^missing +Gemini CLI +that didn't work: Error: something is wrong with the settings\. Add it yourself: the command is "), said);
        Expect(File.ReadAllText(agy + ".before-understudy").Contains("// a comment") && said.Contains("mcp_config.json.before-understudy"), said);
        Expect(Directory.Exists(At(".claude", "skills", "understudy-setup")));
        said = Disconnect();
        Expect(asked[^1] == "mcp|remove|--scope|user|understudy" && !Directory.Exists(At(".claude", "skills")) && Directory.Exists(At(".claude")), said);
        // The copy says more than what the command has left, so it stays.
        Expect(File.Exists(agy + ".before-understudy") && Has(said, "^ok +Antigravity +taken out. Kept copy that differs: "), said);
    }
    [Fact] public void WhatCanNotBeReadStays()
    {
        var codex = Make("mcp_servers = { other = { command = \"y\" } }\n", ".codex", "config.toml");
        var cursor = Make("{ \"mcpServers\": ", ".cursor", "mcp.json");
        File.WriteAllBytes(Make("", ".codeium", "windsurf", "mcp_config.json"), [0x7B, 0xFF, 0xFE, 0x7D]);
        Directory.CreateDirectory(At(".claude"));
        var claude = Make("{\"other\": true}\n", ".claude.json");
        var said = Connect();
        Expect(Has(said, "^missing +Codex +.*in another form") && said.Contains("[mcp_servers.understudy]"), said);
        Expect(Has(said, "^missing +Cursor +.*can't be read") && Has(said, "^missing +Windsurf +.*can't be read") && Has(said, "^missing +Claude Code +its command isn't there"), said);
        Expect(File.ReadAllText(codex).StartsWith("mcp_servers = {") && File.ReadAllText(cursor) == "{ \"mcpServers\": " && File.ReadAllText(claude) == "{\"other\": true}\n");
        Expect(!Directory.EnumerateFiles(Home, "*before-understudy*", SearchOption.AllDirectories).Any());
        // Somebody's own entry stays, and one whose program has gone is made anew.
        File.WriteAllText(cursor, "{\"mcpServers\":{\"understudy\":{\"command\":\"my-understudy\"}}}");
        Expect(Has(Connect(), "^ok +Cursor +was connected already") && Has(Disconnect(), "^ok +Cursor +its entry starts something else") && File.ReadAllText(cursor).Contains("my-understudy"));
        var gone = System.IO.Path.Combine(folder, "old", "understudy.exe");
        File.WriteAllText(cursor, new JsonObject { ["mcpServers"] = new JsonObject { ["understudy"] = new JsonObject { ["command"] = gone } } }.ToJsonString());
        said = Connect();
        Expect(Has(said, "^ok +Cursor +connected, instead of .*, which is gone") && Entries.Program(File.ReadAllText(cursor), "mcpServers", "understudy") == Program, said);
    }
    [Fact] public void LinksAndSomebodyElsesChanges()
    {
        if (OperatingSystem.IsWindows()) return; // making a link to a file needs special rights there
        var real = Make("{\"mcpServers\":{}}\n", "dotfiles", "cursor.json");
        File.SetUnixFileMode(real, UnixFileMode.UserRead | UnixFileMode.UserWrite);
        Directory.CreateDirectory(At(".cursor"));
        File.CreateSymbolicLink(At(".cursor", "mcp.json"), real);
        Expect(Has(Connect(), "^ok +Cursor +connected") && new FileInfo(At(".cursor", "mcp.json")).LinkTarget == real && File.ReadAllText(real).Contains("understudy"));
        Expect(File.GetUnixFileMode(real) == (UnixFileMode.UserRead | UnixFileMode.UserWrite));
        Expect(Has(Disconnect(), "^ok +Cursor +taken out") && new FileInfo(At(".cursor", "mcp.json")).LinkTarget == real && File.Exists(real));
        File.Delete(real);
        foreach (var said in new[] { Connect(), Disconnect() }) Expect(Has(said, "^missing +Cursor +.*leads nowhere") && !File.Exists(real), said);
        // Changed since it was read.
        var file = Make("{\"a\":2}\n", "race.json");
        string? why = null;
        try { Connections.Rewrite(file, "{\"a\":1,\"b\":2}\n", "{\"a\":1}\n"); } catch (Failure e) { why = e.Message; }
        Expect(why != null && File.ReadAllText(file) == "{\"a\":2}\n" && Directory.EnumerateFiles(Home).Count() == 1, why);
    }
    [Fact] public void WhatIsReadOnlyStays()
    {
        var file = Make("{\"mcpServers\":{\"other\":{\"command\":\"x\"}}}\n", ".cursor", "mcp.json");
        File.SetAttributes(file, FileAttributes.ReadOnly);
        try
        {
            var said = Connect();
            Expect(Has(said, "^missing +Cursor +.*read-only.*Add it yourself") && !File.ReadAllText(file).Contains("understudy") && Directory.EnumerateFiles(At(".cursor")).Count() == 1, said);
            File.SetAttributes(file, FileAttributes.Normal);
            Expect(Has(Connect(), "^ok +Cursor +connected"));
            File.SetAttributes(file, FileAttributes.ReadOnly);
            said = Disconnect();
            Expect(Has(said, "^missing +Cursor +.*read-only") && File.ReadAllText(file).Contains("understudy"), said);
        }
        finally { File.SetAttributes(file, FileAttributes.Normal); }
        // A command that fails after it has changed something: the copy stays, and it is said where it is.
        var agy = Make("{\"mcpServers\":{\"other\":{\"command\":\"x\"}}}\n", ".gemini", "config", "mcp_config.json");
        tools["agy"] = _ => { File.WriteAllText(agy, "{\"mcpServers\":{\"broken\":true}}"); return "it failed"; };
        Expect(Connect() is var x && Has(x, @"^missing +Antigravity +that didn't work: it failed\. The settings from before: .*mcp_config\.json\.before-understudy\.") && File.Exists(agy + ".before-understudy"), x);
    }
    [Fact] public void WhatWasEmptyIsEmptyAgain()
    {
        var file = Make("", ".codex", "config.toml");
        Connect();
        Expect(File.ReadAllText(file) != "");
        Disconnect();
        Expect(File.Exists(file) && File.ReadAllText(file) == "" && !File.Exists(file + ".before-understudy"));
        File.Delete(file);
        Connect();
        Expect(File.Exists(file));
        var copy = file + ".before-understudy-20260101-000000";
        File.WriteAllText(copy, "old = 1\n");
        Disconnect();
        Expect(File.Exists(file) && File.ReadAllText(file) == "" && File.Exists(copy));
        File.Delete(copy);
        File.Delete(file);
        Connect();
        Disconnect();
        Expect(!File.Exists(file));
    }
    [Fact] public void BothKindsOfOpenCode()
    {
        var file = Make("{ \"note\": \"\\\"servers\\\"\", \"mcp\": { \"other\": { \"type\": \"remote\" } } }\n", ".config", "opencode", "opencode.json");
        Connect();
        Expect(Entries.Program(File.ReadAllText(file), "mcp", "understudy") == Program);
        File.WriteAllText(file, "{ \"mcp\": { \"servers\": { \"other\": { \"type\": \"remote\" } } } }\n");
        Connect();
        Expect(Entries.Program(File.ReadAllText(file), "mcp", "servers", "understudy") == Program);
        Disconnect();
        Expect(!File.ReadAllText(file).Contains("understudy"));
        File.Delete(file);
        tools["opencode"] = a => a is ["--version"] ? "opencode 2.3.1" : "";
        Connect();
        Expect(Entries.Program(File.ReadAllText(file), "mcp", "servers", "understudy") == Program);
    }
}
