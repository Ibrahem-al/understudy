using System.Text.Json;
using System.Text.Json.Nodes;

namespace Understudy;

/// <summary><c>understudy …</c> for agents and scripts. Talks to the running app.</summary>
public sealed class Cli(Client client, TextWriter text, TextWriter errors, TextReader input)
{
    public const string Help = """
        understudy: out of sight, what would otherwise need the user's screen and cursor.

        Agents: only for what you can't do in the background yourself. If files, commands, web fetch or another connection can do it, use those.

        First put your work in line. The user sees it in their list, with your name, and can move, pause or stop it. You do it yourself when it is your turn:
          queue "WHAT" --where web|app|studio|screen
                                     print its id and wait until it is your turn. Run it in the background and do something else
                                     meanwhile (--no-wait: only print the id)
          wait ID                    the same for one that is in line already. Ends with 0 when it is your turn
          finish "RESULT" [--failed] as soon as you are done: closes your windows and lets the next one in (--id N: another one)
          status [ID]                what you have in line
          stop ID                    take it out of the line
        A turn in which you do nothing for a few minutes ends.

        Web pages that need clicks, in a hidden browser that is signed in nowhere:
          open ADDRESS               open a page and print what it shows, with a number for every control
                                     (--keep: next to the page you have, not instead of it)
          act 'JSON'                 for example '[{"do":"set","id":4,"text":"hello"},{"do":"click","id":5}]'
                                     Windows PowerShell 5.1 loses the quotes in there. Write the JSON to a file and say @FILE instead, or - for
                                     standard input. That works wherever JSON is asked for
          look FILE.jpg              save a picture of the page
          ask "QUESTION" --id N      get the user's OK before you press N (sending, paying, deleting, installing, agreeing, merging…);
                                     --action 'JSON' instead of --id for a step that isn't a click
          close                      close the page

        The user's own screen and cursor, for what can't be done out of sight, such as any app. Needs their OK each time:
          screen "REASON" [--minutes N]   ask, wait for the answer, print the turn's id
          open APP [--file PATH]          in that turn: an app by its name or full path, on their screen. The rest is the same as for a page.
                                          More actions there: menu (text: the way to the command), right_click (text: the item to pick),
                                          drag (to_x, to_y). Roblox Studio needs one local place
          release ID                      give the screen back as soon as you are done

        When you can't go on without the user and they may not be looking at you:
          need "WHAT" [--link URL]        something only they can do, such as signing in; waits until they say it's done
          need "WHAT" --allow             their OK for a risky step that you take with your own tools

          mcp                        the same as tools for an agent (MCP over standard input and output)
          start                      start the app, if it isn't running
          ping                       say whether it is running, without starting it

        Options: --from NAME (shown to the user), --session NAME (for several pages at once), --window N
        """;
    private static readonly string[] flags = ["no-wait", "help", "keep", "account", "allow", "failed"], valued = ["from", "session", "window", "id", "minutes", "why", "file", "action", "link", "where"];

    /// <summary>What the program ends with: 0 when it worked.</summary>
    public async Task<int> Run(IReadOnlyList<string> a)
    {
        try { return await Perform(a); }
        catch (Exception e) when (e is Failure or IOException or UnauthorizedAccessException) { errors.WriteLine($"understudy: {e.Message}"); return 1; }
    }

    private string Json(string s) => s == "-" ? input.ReadToEnd() : s.StartsWith('@') ? File.ReadAllText(s[1..]) : s;
    private static JsonNode? Parse(string s) { try { return JsonNode.Parse(s); } catch (JsonException) { return null; } }

    private async Task<int> Perform(IReadOnlyList<string> all)
    {
        List<string> words = [];
        Dictionary<string, string> options = [];
        var files = new JsonArray();
        for (var i = 0; i < all.Count; i++)
        {
            var s = all[i];
            if (!s.StartsWith("--")) { words.Add(s); continue; }
            var k = s[2..];
            if (flags.Contains(k)) { options[k] = "1"; continue; }
            if (!valued.Contains(k)) throw new Failure($"unknown option {s} (see `understudy help`)");
            if (++i >= all.Count) throw new Failure($"{s} needs a value");
            if (k == "file") files.Add(System.IO.Path.GetFullPath(all[i])); else options[k] = all[i];
        }
        var command = words.Count == 0 ? "help" : words[0];
        if (words.Count > 0) words.RemoveAt(0);
        var me = client.Caller;
        var who = options.GetValueOrDefault("from", me.Name);
        string word(string what) => words.Count > 0 ? words[0] : throw new Failure($"{what} is missing (see `understudy help`)");
        bool has(string k) => options.ContainsKey(k);
        // What an agent started belongs to that agent, whichever of its shells asks. A name of its own for `--session` stays apart from another agent's.
        // One that isn't known here may start a new shell for every command, and then only that name is the same each time.
        var session = options.TryGetValue("session", out var own) ? me.IsKnown ? $"cli-{me.Id}-{own}" : $"cli-named-{own}" : $"cli-{me.Id}";
        Task<JsonObject> call(string c, JsonObject args) => client.Call(c, Client.With(args, ("session", session)), who);
        JsonObject exact(params (string, JsonNode?)[] more) => Client.With([], [("window", options.GetValueOrDefault("window")), .. more]);
        // Waits for its turn first, when need be: without a word about its work it is in line all the same. Null when it is off the list.
        async Task<JsonObject?> inTurn(string c, JsonObject a)
        {
            a = Client.With(a, ("wait", 0));
            var r = await call(c, a);
            while (r.Flag("waiting") == true && r["id"] is { } id)
            {
                errors.WriteLine(r.Text("text"));
                if (await WaitForTurn(id.ToString()) != 0) return null;
                r = await call(c, a);
            }
            return r;
        }
        int show(JsonObject r) { text.WriteLine(r.Text("text") ?? ""); return r.Flag("failed") == true ? 1 : 0; }

        switch (has("help") ? "help" : command)
        {
            case "help": text.WriteLine(Help); return 0;
            case "ping":
                if (!await client.IsThere()) { errors.WriteLine($"{Home.Name} isn't running"); return 1; }
                text.WriteLine($"{Home.Name} is running");
                return 0;
            case "start":
                if (!await client.IsThere()) await client.Call("ping", [], who);
                return 0;
            case "queue" or "do":
            {
                if (command == "do") errors.WriteLine("Understudy's own assistant works only for the user now, so this is in line for you to do yourself.");
                else if (Places.Read(options.GetValueOrDefault("where")) == null) throw new Failure("say where, with --where web, app, studio or screen");
                var r = await call("queue", new() { ["goal"] = word("what you will do"), ["where"] = options.GetValueOrDefault("where", ""), ["wait"] = 0 });
                var id = r["id"]?.ToString() ?? "0";
                text.WriteLine(id);
                text.Flush();
                return has("no-wait") ? 0 : await WaitForTurn(id);
            }
            case "wait": return await WaitForTurn(word("the task's id"));
            case "finish":
            {
                var r = await call("finish", Client.With([], ("result", words.FirstOrDefault() ?? ""), ("failed", has("failed")), ("id", options.GetValueOrDefault("id"))));
                if (r.Flag("failed") == true) return show(r);
                text.WriteLine(r["stopped_by_user"] == null ? "off the list" : "off the list: the user had stopped it. Don't start it again unless they ask");
                return 0;
            }
            case "status":
            {
                var r = await call("status", Client.With([], ("id", words.FirstOrDefault())));
                foreach (var t in r["tasks"] is JsonArray l ? l.OfType<JsonObject>() : [r])
                    text.WriteLine($"{t["id"]}  {t["state"]}  {t["goal"]}{((t["answer"] ?? t["note"]) is { } n ? $"\n    {n}" : "")}");
                return 0;
            }
            case "stop":
            {
                var r = await call("stop", new() { ["id"] = word("the task's id") });
                if (r.Flag("failed") == true) return show(r);
                text.WriteLine("off the list");
                return 0;
            }
            case "open":
                return await inTurn("open", exact(("address", word("the address")), ("files", files), ("keep", has("keep")), ("account", has("account")), ("why", options.GetValueOrDefault("why", "")))) is { } opened ? show(opened) : 1;
            case "act":
                if (Parse(Json(word("the actions"))) is not JsonArray list || !list.All(x => x is JsonObject)) throw new Failure("the actions must be a JSON list");
                return show(await call("act", exact(("actions", list))));
            case "look":
            {
                var file = word("the file");
                var r = await call("look", exact());
                if (r.Text("picture") is not { } p) return show(r);
                File.WriteAllBytes(file, Convert.FromBase64String(p));
                text.WriteLine(file);
                return 0;
            }
            case "ask":
            {
                List<(string, JsonNode?)> step = [("question", word("the question"))];
                if (options.TryGetValue("id", out var id)) step.Add(("id", id));
                if (options.TryGetValue("action", out var s)) step.Add(("action", Parse(Json(s)) as JsonObject ?? throw new Failure("--action must be a JSON object")));
                if (step.Count == 1) throw new Failure("say which control you will press, with --id, or what you will do, with --action");
                JsonObject r;
                do r = await call("ask_user", exact([.. step.Select(x => (x.Item1, x.Item2?.DeepClone()))])); while (r["waiting"] != null);
                show(r);
                return r.Text("state") == "yes" ? 0 : 1; // so that a script goes on only after a yes
            }
            case "need":
            {
                JsonObject r;
                do r = await call("need", new() { ["text"] = word("what you need"), ["kind"] = has("allow") ? "allow" : "do", ["link"] = options.GetValueOrDefault("link", ""), ["wait"] = 30 }); while (r.Text("state") == "waiting");
                var yes = r.Text("state") == "yes";
                text.WriteLine(yes ? has("allow") ? "allowed" : "done" : $"the user said {(has("allow") ? "no" : "not now")}");
                return yes ? 0 : 1;
            }
            case "close": return show(await call("close", exact()));
            case "screen":
            {
                if (await inTurn("screen", exact(("reason", word("the reason")), ("minutes", options.GetValueOrDefault("minutes", "2")))) is not { } r) return 1;
                while (r.Text("state") == "waiting") r = await call("screen_status", new() { ["id"] = r["id"]?.DeepClone(), ["wait"] = 30 });
                if (r.Text("state") != "granted") throw new Failure($"no screen: {r.Text("text") ?? r.Text("note")}");
                text.WriteLine(r["id"]);
                if (r.Text("text") is { } more) text.WriteLine(more);
                return 0;
            }
            case "release":
            {
                var r = await call("release_screen", new() { ["id"] = word("the turn's id") });
                return r["text"] == null ? 0 : show(r);
            }
            default: throw new Failure($"unknown command \"{command}\"\n\n{Help}");
        }
    }

    /// <summary>Costs nothing while it waits.</summary>
    private async Task<int> WaitForTurn(string id)
    {
        while (true)
        {
            var r = await client.Call("wait", new() { ["id"] = id, ["wait"] = 600 }, "An agent");
            if (Client.IsOver(r))
            {
                errors.WriteLine(r["stopped_by_user"] == null ? "off the list: it has ended. Put it in line again if it isn't done" : "the user has stopped it. Don't start it again unless they ask");
                return 1;
            }
            if (r.Flag("turn") == true && r.Text("state") != "paused") { text.WriteLine($"it is your turn ({id})"); return 0; }
        }
    }
}
