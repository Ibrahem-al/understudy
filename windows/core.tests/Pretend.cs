namespace Understudy.Tests;

/// <summary>A window made of named buttons, which writes down what was pressed.</summary>
internal sealed class Fake(Dictionary<int, Control>? c = null) : ISurface
{
    public Dictionary<int, Control> Controls { get; set; } = c ?? [];
    public List<int> Pressed { get; set; } = [];
    public string At { get; set; } = "shop.example";
    public List<string> Shows { get; set; } = [];
    public Dictionary<int, string> Rows { get; } = [];
    public bool Waits { get; set; }
    public bool IsAsked { get; private set; }
    /// <summary>Another page each time one looks.</summary>
    public bool Churns { get; set; }
    public Action<string> Told { get; set; } = _ => { };
    public int Count { get; set; }
    public Control? Anywhere { get; set; }
    /// <summary>A picture that can't be hurried.</summary>
    public double Takes { get; set; }
    public string Address { get; set; } = "https://shop.example/";
    public Fake(params (int, string)[] buttons) : this(buttons.ToDictionary(b => b.Item1, b => new Control("button", b.Item2))) { }

    public Task<int> Loads() { if (Churns) Count++; return Task.FromResult(Count); }
    public Task<string> Row(Act a) => Task.FromResult(Rows.GetValueOrDefault(a.Id ?? 0, ""));
    public void Halt() => Told("halt");
    public Task<string> Place() => Task.FromResult(At);
    public Task<string?> Link() => Task.FromResult<string?>(Address);
    public Task<View> Read() => Task.FromResult(new View([$"pressed [{string.Join(", ", Pressed)}]", .. Shows], [.. Controls.Keys.Select(k => new Item(k, default, true))]));
    public async Task Settle() { while (Waits) { IsAsked = true; await Task.Delay(5); } }
    public Task<Control?> About(Act a) => Task.FromResult(a.Id is { } i && Controls.TryGetValue(i, out var c) ? c : Anywhere);
    /// <summary>What goes wrong with the next steps.</summary>
    public string? Wrong { get; set; }
    public Task<string?> Do(Act a) { if (Wrong != null) return Task.FromResult<string?>(Wrong); Pressed.Add(a.Id ?? 0); return Task.FromResult<string?>(null); }
    public Task<Box?> Spot(Act a) => Task.FromResult<Box?>(Takes > 0 ? new Box(10, 10, 50, 20) : null);
    public async Task<Picture> Shoot() { await Task.Delay(TimeSpan.FromSeconds(Takes)); throw new Failure("none"); }
    public Task Close() { Told("close"); return Task.CompletedTask; }
}

/// <summary>Pictures without a picture.</summary>
internal sealed class Drawn : IDrawing
{
    public byte[]? Marked(Picture p, IReadOnlyList<Item> items) => [1, (byte)items.Count];
    public byte[]? About(Box r, Picture p) => [2];
}
