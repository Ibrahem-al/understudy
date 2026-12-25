using System.Globalization;
using System.Text.Json;

namespace Understudy;

/// <summary>One thing the model asked for.</summary>
public sealed record Act
{
    public string Kind { get; init; } = "";
    public string? Text { get; init; }
    public bool Harmless { get; init; }
    public int? Id { get; init; }
    public double? X { get; init; }
    public double? Y { get; init; }
    /// <summary>The user has agreed to this step, so what stands around it may not change any more.</summary>
    public bool Guarded { get; init; }
    /// <summary>Where a drag ends, with which button, and how long a key is held.</summary>
    public double? ToX { get; init; }
    public double? ToY { get; init; }
    public bool Right { get; init; }
    public double? Seconds { get; init; }

    public Act() { }
    public Act(string kind, string? text = null, int? id = null, bool harmless = false) => (Kind, Text, Id, Harmless) = (kind, text, id, harmless);
    public static Act From(JsonElement d)
    {
        if (d.ValueKind != JsonValueKind.Object) return new Act();
        JsonElement? at(string k) => d.TryGetProperty(k, out var v) ? v : null;
        double? number(string k)
        {
            var v = at(k);
            double? n = v is { ValueKind: JsonValueKind.Number } a && a.TryGetDouble(out var x) ? x : v is { ValueKind: JsonValueKind.String } b && double.TryParse(b.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var y) ? y : null;
            return n is { } z && double.IsFinite(z) && Math.Abs(z) < 1e9 ? z : null;
        }
        var id = number("id");
        var kind = at("do") is { ValueKind: JsonValueKind.String } k ? k.GetString()! : "";
        // Numbers begin at 1, and a 0 is meant as none, where a step can do without.
        if (id == 0 && kind is "scroll" or "find" or "wait" or "goto" or "key" or "type") id = null;
        return new Act
        {
            Kind = kind, Id = id is { } i && i == Math.Floor(i) ? (int)i : null,
            Text = at("text") is { } t ? t.ValueKind switch { JsonValueKind.String => t.GetString(), JsonValueKind.Number => t.GetRawText(), JsonValueKind.True => "true", JsonValueKind.False => "false", _ => null } : null,
            X = number("x"), Y = number("y"), ToX = number("to_x"), ToY = number("to_y"), Right = at("button") is { ValueKind: JsonValueKind.String } r && r.GetString() == "right", Seconds = number("seconds"),
            Harmless = at("harmless") is { ValueKind: JsonValueKind.True },
        };
    }
    public string Described => string.Join(' ', new[] { Kind, Id is { } i ? $"[{i}]" : null, Text is { } t ? $"\"{t.Cut(60)}\"" : null, X is { } x ? $"{(int)x},{(int)(Y ?? 0)}" : null }.Where(s => s != null));
}

/// <summary>What an action would press or fill in.</summary>
public sealed record Control
{
    public string Role { get; init; } = "";
    public string Name { get; init; } = "";
    public bool Secret { get; init; }
    public bool Card { get; init; }
    public bool Message { get; init; }
    /// <summary>The button that Return would press here.</summary>
    public string? Submits { get; init; }
    /// <summary>Nobody says which button that is, and this is the one that it may be.</summary>
    public bool IsGuess { get; init; }
    /// <summary>Return only may press <see cref="Submits"/>, without turning an unsure button into one that always asks.</summary>
    public bool IsMay { get; init; }
    internal bool MaySubmit => IsGuess || IsMay;
    /// <summary>The text of the box or dialog it is in. "Accept" alone doesn't tell cookies from a contract.</summary>
    public string Around { get; init; } = "";
    /// <summary>Whether that is a dialog.</summary>
    public bool IsInDialog { get; init; }
    /// <summary>Whether it was on show when the window was last marked, so that the step after that hasn't brought it up.</summary>
    public bool IsOld { get; init; }
    /// <summary>What the page says its language is, such as "de".</summary>
    public string Language { get; init; } = "";
    public Control() { }
    public Control(string role = "", string name = "", bool secret = false, bool card = false, bool message = false, string? submits = null, string around = "", bool isInDialog = false, string language = "") =>
        (Role, Name, Secret, Card, Message, Submits, Around, IsInDialog, Language) = (role, name, secret, card, message, submits, around, isInDialog, language);
}

/// <summary>A place on a picture or on the screen, in its own pixels.</summary>
public readonly record struct Box(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
    public double MidX => X + Width / 2;
    public double MidY => Y + Height / 2;
    public bool Has(double x, double y) => x >= X && y >= Y && x < Right && y < Bottom;
    public bool Meets(Box o) => X < o.Right && o.X < Right && Y < o.Bottom && o.Y < Bottom;
    public Box And(Box o) { double l = Math.Max(X, o.X), t = Math.Max(Y, o.Y), r = Math.Min(Right, o.Right), b = Math.Min(Bottom, o.Bottom); return r <= l || b <= t ? default : new(l, t, r - l, b - t); }
    public bool IsEmpty => Width <= 0 || Height <= 0;
}
public readonly record struct Item(int Id, Box Rect, bool Named);
public sealed record View(List<string> Lines, List<Item> Items) { public View() : this([], []) { } public string Text => string.Join('\n', Lines);
    /// <summary>How much there is to read, besides the address.</summary>
    public int Letters => Lines.Skip(1).Sum(l => l.Length); }

/// <summary>What became of the field that had the keyboard: there was none to leave, it was left, or that brought up a question of the page.</summary>
public enum Left { Nothing, Field, Question }

/// <summary>A picture of a window, as the bytes of a PNG or JPEG.</summary>
public sealed record Picture(byte[] Bytes, int Width, int Height)
{
    /// <summary>How much smaller the model gets a picture of this size. More costs more and shows no more, and what is still bigger is made smaller on its way, after which a place in it would be another one.</summary>
    public static double ScaleOf(double width, double height) => width <= 0 || height <= 0 ? 1 : new[] { 1, 1280 / width, 1568 / height, Math.Sqrt(1_150_000 / (width * height)) }.Min();
    public double Scale => ScaleOf(Width, Height);
}

/// <summary>A web page or a window that can be read as text and acted on.</summary>
public interface ISurface
{
    /// <summary>The site or app, in words the user knows.</summary>
    Task<string> Place();
    /// <summary>The address, for a page the user could open too.</summary>
    Task<string?> Link() => Task.FromResult<string?>(null);
    Task<View> Read();
    /// <summary>Returns once the content has stopped changing, or after a short limit.</summary>
    Task Settle();
    Task<Control?> About(Act a);
    /// <summary>The text of the smallest box around it that says more than the control itself, such as the row of a list. A list that is drawn anew can use
    /// the same button for another row, and then only this tells.</summary>
    Task<string> Row(Act a) => Task.FromResult("");
    /// <summary>In the user's own app: what a drag ends on, or what the thing is that a step opens in File Explorer.</summary>
    Task<(bool IsDrop, string Text)?> Under(Act a) => Task.FromResult<(bool, string)?>(null);
    /// <summary>Remembers what is on show, for <see cref="Control.IsOld"/>, and gives all of its text, also what one has to scroll to.</summary>
    Task<View> Mark() => Read();
    /// <summary>Nothing more is pressed from here on, also not by an action that is under way. Comes before <see cref="Close"/>, which can take a while.</summary>
    void Halt() { }
    /// <summary>A step with its places in the window's own pixels. The model names them as they are in the picture it has seen, and that can be a smaller one. It comes before anything else, so that what is judged, what the user is asked about and what is pressed are the same place.</summary>
    Act InPixels(Act a) => a;
    /// <summary>Null when it worked, otherwise what went wrong, in words the model can use.</summary>
    Task<string?> Do(Act a);
    /// <summary>The field that has the keyboard is left, as it will be when <paramref name="a"/> is done, so that the user is asked about what will really be there.</summary>
    Task<Left> LeaveField(Act a) => Task.FromResult(Left.Nothing);
    /// <summary>Where a text is in all of it, also out of view, or null when this can't be told here.</summary>
    Task<string?> Find(string text) => Task.FromResult<string?>(null);
    Task<Picture> Shoot();
    /// <summary>Where in the picture the control with this number is, or null when it isn't what one sees at that place: scrolled out of sight, or behind something.</summary>
    Task<Box?> Spot(Act a) => Task.FromResult<Box?>(null);
    Task Close();
    /// <summary>Shows another page in the same window. False when this can't, such as for an app.</summary>
    Task<bool> Go(Uri to) => Task.FromResult(false);
    /// <summary>How many pages this has shown. The numbers of controls start anew with each.</summary>
    Task<int> Loads() => Task.FromResult(0);
    /// <summary>A Windows app, where shortcuts do things and not everything can be recognized.</summary>
    bool IsApp => false;
    /// <summary>The user's own app, in front of them.</summary>
    bool IsTheirApp => false;
    /// <summary>What an agent should know that has just opened this.</summary>
    string Hint => "";
}
