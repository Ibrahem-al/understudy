using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Understudy.Windows;
using Windows.Win32;

namespace Understudy.Tests;

/// <summary>Where something is in a picture is where it is clicked: in a window that is wider than the pictures for the model, where everything on the display is drawn larger, and in an app that knows nothing of that.</summary>
public class DisplayTests : Real
{
    [Fact] public void ClicksWhatThePictureShows() => Go(async () =>
    {
        using var d = new Display();
        Shots.Note($"the display has {d.Now}; 1920 x 1080: {d.Resolve(1920, 1080)}");
        var tried = 0;
        foreach (var (percent, isOld) in new[] { (100, false), (150, false), (150, true) })
        {
            if (!d.Enlarge(percent)) { Shots.Note($"this display can't show everything at {percent} %"); continue; }
            await Task.Delay(1500);
            await using var p = await Practice.Open(isOld: isOld);
            var h = Win.All().First(x => Win.Pid(x) == p.Real.Pid && Win.IsProper(x));
            PInvoke.SetWindowPos(h, default, 10, 10, 1800, 940, 0);
            Send.Go(2, 2);
            await Task.Delay(700);
            var s = new Session(false, (_, _) => Task.FromResult<ISurface>(p.App), (_, _) => Task.FromResult(false));
            Expect(await s.Open("Notepad") is { Failed: false }, "it isn't open");
            var r = await s.Look();
            var frame = Win.Frame(h);
            var how = $"{percent} %{(isOld ? ", drawn small" : "")}: window {frame}, {PInvoke.GetDpiForWindow(h)} dpi, {PInvoke.GetAwarenessFromDpiAwarenessContext(PInvoke.GetWindowDpiAwarenessContext(h))}";
            Shots.Keep($"display-{percent}{(isOld ? "-old" : "")}.jpg", r.Picture);
            Shots.Screen($"display-{percent}{(isOld ? "-old" : "")}.png", new(0, 0, 1900, 1000));
            Expect(r.Picture != null, $"{how}: {r.Text}");
            var (width, spot) = Gold(r.Picture!);
            Shots.Note($"{how}; picture {width} wide, the button at {spot}");
            Expect(width <= 1280 && spot != null, $"{how}: {width} {spot}");
            r = await s.Do([new Act("click", harmless: true) { X = (int)spot!.Value.X, Y = (int)spot.Value.Y }]);
            Expect(!r.Failed && await p.Says("pressed"), $"{how}: {r.Text}\n{p.Why()}");
            if (isOld) Expect(PInvoke.GetDpiForWindow(h) == 96, how);
            if (frame.Width > 1300) tried++;
        }
        Shots.Note($"tried in {tried} wide windows");
    });
    /// <summary>How wide a picture is, and the middle of the gold button in it.</summary>
    private static (int Width, Point? Spot) Gold(byte[] picture)
    {
        using var m = new MemoryStream(picture);
        var s = new FormatConvertedBitmap(BitmapDecoder.Create(m, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0], PixelFormats.Bgra32, null, 0);
        var (w, h) = (s.PixelWidth, s.PixelHeight);
        var p = new byte[w * h * 4];
        s.CopyPixels(p, w * 4, 0);
        List<int> xs = [], ys = [];
        for (var i = 0; i < w * h; i++) if (p[i * 4] < 70 && p[i * 4 + 1] is > 185 and < 240 && p[i * 4 + 2] > 225) { xs.Add(i % w); ys.Add(i / w); }
        if (xs.Count < 60) return (w, null);
        xs.Sort();
        ys.Sort();
        return (w, new(xs[xs.Count / 2], ys[ys.Count / 2]));
    }
}

/// <summary>The size of the main display, and how large everything is drawn on it. Both are as before at the end.</summary>
internal sealed class Display : IDisposable
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] private struct Mode
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
        public ushort Spec, Driver, Size, Extra; public uint Fields; public int X, Y; public uint Orientation, Fixed;
        public short Color, Duplex, Resolution, TrueType, Collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Form;
        public ushort LogPixels; public uint Bits, Width, Height, Flags, Frequency, Method, Intent, Media, Dither, Reserved1, Reserved2, PanningWidth, PanningHeight;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool EnumDisplaySettingsW(string? device, int which, ref Mode m);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int ChangeDisplaySettingsExW(string? device, ref Mode m, nint window, uint flags, nint more);
    [DllImport("user32.dll")] private static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")] private static extern int QueryDisplayConfig(uint flags, ref uint paths, [Out] byte[] path, ref uint modes, [Out] byte[] mode, nint topology);
    // Windows's own settings use these two kinds. They aren't written down anywhere, so only a test may need them.
    [StructLayout(LayoutKind.Sequential)] private struct Scaling { public int Kind; public int Size; public long Adapter; public uint Id; public int Least, Now, Most; }
    [DllImport("user32.dll")] private static extern int DisplayConfigGetDeviceInfo(ref Scaling s);
    [DllImport("user32.dll")] private static extern int DisplayConfigSetDeviceInfo(ref Scaling s);
    private static readonly int[] steps = [100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500];

    private readonly Mode before = Get();
    private readonly int? scale = Ask()?.Now;
    private static Mode Get() { var m = new Mode { Size = (ushort)Marshal.SizeOf<Mode>() }; EnumDisplaySettingsW(null, -1, ref m); return m; }
    public string Now => Get() is var m ? $"{m.Width} x {m.Height}{(Ask() is { } s ? $", steps {s.Least} to {s.Most}, now {s.Now}" : "")}" : "";
    private static int Set(Mode m) { m.Fields = 0x180000; return ChangeDisplaySettingsExW(null, ref m, 0, 0, 0); } // the width and the height
    public bool Resolve(uint width, uint height)
    {
        var m = Get();
        (m.Width, m.Height) = (width, height);
        return Set(m) == 0 && Get() is var now && (now.Width, now.Height) == (width, height);
    }
    /// <summary>Counted in steps from what Windows recommends for this display.</summary>
    private static Scaling? Ask()
    {
        if (GetDisplayConfigBufferSizes(2, out var paths, out var modes) != 0 || paths == 0) return null;
        byte[] path = new byte[paths * 72], mode = new byte[modes * 64];
        if (QueryDisplayConfig(2, ref paths, path, ref modes, mode, 0) != 0) return null;
        var s = new Scaling { Kind = -3, Size = 32, Adapter = BitConverter.ToInt64(path, 0), Id = BitConverter.ToUInt32(path, 8) };
        return DisplayConfigGetDeviceInfo(ref s) == 0 ? s : null;
    }
    private static bool Put(int step)
    {
        if (Ask() is not { } s) return false;
        if (s.Now == step) return true;
        if (step < s.Least || step > s.Most) return false;
        (s.Kind, s.Size, s.Least) = (-4, 24, step);
        return DisplayConfigSetDeviceInfo(ref s) == 0;
    }
    public bool Enlarge(int percent) => Ask() is { } s ? Put(Array.IndexOf(steps, percent) + s.Least) : percent == 100;
    public void Dispose() { if (scale is { } s) Put(s); Set(before); }
}
