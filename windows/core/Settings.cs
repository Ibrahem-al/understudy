using System.Text.Json;
using System.Text.Json.Nodes;

namespace Understudy;

/// <summary>What the user can change, kept in settings.json. The Anthropic key isn't in there.</summary>
public sealed record Settings
{
    public string Shortcut { get; init; } = "ctrl+alt+space";
    public bool AgentsMayUse { get; init; } = true;
    /// <summary>An agent that waits for the user's screen gets it once they have been away for five minutes.</summary>
    public bool WhileAway { get; init; } = true;
    /// <summary>Dollars. They stop a task that runs away long before the month's limit is reached.</summary>
    public double MonthLimit { get; init; } = 150;
    public double DayLimit { get; init; } = 10;
    /// <summary>The user's own tasks are done in front of them, in their browser and apps, unless they say "in the background".</summary>
    public bool Front { get; init; } = true;
    /// <summary>What the user calls some places. Only by hand, in the file.</summary>
    public IReadOnlyDictionary<string, string[]> Names { get; init; } = new Dictionary<string, string[]>();

    public static string File => Home.Path("settings.json");
    private static JsonObject Read(string file) { try { return JsonNode.Parse(System.IO.File.ReadAllText(file)) as JsonObject ?? []; } catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return []; } }
    /// <summary>Missing or misspelled settings keep their usual value.</summary>
    public static Settings Load(string file) => From(Read(file));
    internal static Settings From(JsonObject o)
    {
        var s = new Settings();
        static double limit(double? d, double usual) => d is { } x && double.IsFinite(x) && x >= 0 ? x : usual;
        return s with
        {
            Shortcut = o.Text("shortcut") ?? s.Shortcut, AgentsMayUse = o.Flag("agentsMayUse") ?? s.AgentsMayUse, WhileAway = o.Flag("whileAway") ?? s.WhileAway, Front = o.Flag("front") ?? s.Front,
            MonthLimit = limit(o.Real("monthLimit"), s.MonthLimit), DayLimit = limit(o.Real("dayLimit"), s.DayLimit),
            Names = o.Object("names") is { } n ? n.ToDictionary(x => x.Key.ToLowerInvariant(), x => n.Texts(x.Key).Where(t => t.Trim() != "").ToArray()) : s.Names,
        };
    }
    /// <summary>What else stands in the file stays there.</summary>
    public void Save(string file)
    {
        var o = Read(file);
        (o["shortcut"], o["agentsMayUse"], o["whileAway"], o["front"], o["monthLimit"], o["dayLimit"]) = (Shortcut, AgentsMayUse, WhileAway, Front, MonthLimit, DayLimit);
        Home.Write(file, o.ToJsonString(new JsonSerializerOptions(JsonParts.Plain) { WriteIndented = true }));
    }
}
