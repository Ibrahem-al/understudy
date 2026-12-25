using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.Storage.Xps;
using Windows.Win32.UI.HiDpi;

namespace Understudy.Windows;

/// <summary>Pictures of windows, also of one that lies behind another, and the numbers and frames that are drawn on them.</summary>
public sealed class Pictures : IDrawing
{
    /// <summary>The window as it draws itself, whatever lies over it.</summary>
    internal static Task<Picture> Window(HWND h) => Task.Run(() =>
    {
        if (Win.IsMinimised(h)) throw new Failure("the window is minimised, so there is no picture of it");
        if (!PInvoke.GetWindowRect(h, out var r) || r.right <= r.left || r.bottom <= r.top) throw new Failure("there is no picture of this window");
        int w = r.right - r.left, t = r.bottom - r.top;
        var k = Own(h, w, t);
        int its = (int)Math.Round(w * k), high = (int)Math.Round(t * k);
        BitmapSource all = BitmapSource.Create(its, high, 96, 96, PixelFormats.Bgr32, null, Draw(its, high, dc => PInvoke.PrintWindow(h, dc, (PRINT_WINDOW_FLAGS)2)), its * 4); // 2: also what the graphics card draws
        if (k < 1) all = new TransformedBitmap(all, new ScaleTransform((double)w / its, (double)t / high));
        (w, t) = (Math.Min(w, all.PixelWidth), Math.Min(t, all.PixelHeight));
        // Windows draws an edge around it that one doesn't see.
        var f = Win.Frame(h);
        var cut = new Int32Rect(Math.Clamp((int)f.X - r.left, 0, w - 1), Math.Clamp((int)f.Y - r.top, 0, t - 1), 0, 0);
        (cut.Width, cut.Height) = (Math.Clamp((int)f.Width, 1, w - cut.X), Math.Clamp((int)f.Height, 1, t - cut.Y));
        return new Picture(Png(new CroppedBitmap(all, cut)), cut.Width, cut.Height);
    });
    /// <summary>How large a window draws itself, compared with how large it is seen. An app that knows nothing of displays where everything is larger draws itself small, and Windows makes that larger for the eye.</summary>
    private static unsafe double Own(HWND h, int width, int height)
    {
        if (PInvoke.GetAwarenessFromDpiAwarenessContext(PInvoke.GetWindowDpiAwarenessContext(h)) is not (DPI_AWARENESS.DPI_AWARENESS_UNAWARE or DPI_AWARENESS.DPI_AWARENESS_SYSTEM_AWARE)) return 1;
        var dc = PInvoke.GetWindowDC(h);
        if (dc.IsNull) return 1;
        try
        {
            BITMAP b;
            if (PInvoke.GetObject(PInvoke.GetCurrentObject(dc, OBJ_TYPE.OBJ_BITMAP), sizeof(BITMAP), &b) == 0) return 1;
            double x = (double)b.bmWidth / width, y = (double)b.bmHeight / height;
            return x is > 0.2 and < 0.99 && Math.Abs(x - y) < 0.02 ? x : 1;
        }
        finally { _ = PInvoke.ReleaseDC(h, dc); }
    }
    /// <summary>A part of the main display, with everything that lies there. Only the tests use it: the model sees windows, and never what else the user has on the screen.</summary>
    internal static BitmapSource Screen(Box b)
    {
        int w = (int)b.Width, t = (int)b.Height;
        return BitmapSource.Create(w, t, 96, 96, PixelFormats.Bgr32, null, Draw(w, t, dc =>
        {
            var screen = PInvoke.GetDC(default);
            try { return PInvoke.BitBlt(dc, 0, 0, w, t, screen, (int)b.X, (int)b.Y, ROP_CODE.SRCCOPY); } finally { _ = PInvoke.ReleaseDC(default, screen); }
        }), w * 4);
    }
    private static unsafe byte[] Draw(int w, int h, Func<HDC, BOOL> draw)
    {
        var screen = PInvoke.GetDC(default);
        var dc = PInvoke.CreateCompatibleDC(screen);
        var map = PInvoke.CreateCompatibleBitmap(screen, w, h);
        var was = PInvoke.SelectObject(dc, map);
        try
        {
            if (!draw(dc)) throw new Failure("Windows gives no picture of this window");
            PInvoke.SelectObject(dc, was);
            var i = new BITMAPINFO { bmiHeader = new() { biSize = (uint)sizeof(BITMAPINFOHEADER), biWidth = w, biHeight = -h, biPlanes = 1, biBitCount = 32 } };
            var bits = new byte[w * h * 4];
            fixed (byte* b = bits) if (PInvoke.GetDIBits(dc, map, 0, (uint)h, b, &i, DIB_USAGE.DIB_RGB_COLORS) == 0) throw new Failure("Windows gives no picture of this window");
            return bits;
        }
        finally { PInvoke.DeleteObject(map); PInvoke.DeleteDC(dc); _ = PInvoke.ReleaseDC(default, screen); }
    }
    internal static byte[] Png(BitmapSource s) => Encode(new PngBitmapEncoder(), s);
    private static byte[] Encode(BitmapEncoder e, BitmapSource s) { e.Frames.Add(BitmapFrame.Create(s)); using var m = new MemoryStream(); e.Save(m); return m.ToArray(); }
    private static BitmapSource Read(byte[] b) { using var m = new MemoryStream(b); return BitmapDecoder.Create(m, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0]; }

    private static byte[] Jpeg(int w, int h, double scale, Action<DrawingContext> draw)
    {
        var v = new DrawingVisual();
        using (var c = v.RenderOpen()) { c.PushTransform(new ScaleTransform(scale, scale)); draw(c); c.Pop(); }
        var t = new RenderTargetBitmap(Math.Max(1, (int)(w * scale)), Math.Max(1, (int)(h * scale)), 96, 96, PixelFormats.Pbgra32);
        t.Render(v);
        return Encode(new JpegBitmapEncoder { QualityLevel = 80 }, t);
    }
    /// <summary>WPF draws only on a thread of the kind that windows have.</summary>
    private static T? OnADrawingThread<T>(Func<T> f) where T : class
    {
        if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA) return f();
        T? r = null;
        var t = new Thread(() => { try { r = f(); } catch (Exception e) { Later.Trouble(e); } }) { IsBackground = true, Name = "draws" };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        t.Join();
        return r;
    }
    public byte[]? Marked(Picture p, IReadOnlyList<Item> items) => OnADrawingThread(() =>
    {
        var s = Read(p.Bytes);
        var scale = p.Scale;
        return Jpeg(p.Width, p.Height, scale, c =>
        {
            c.DrawImage(s, new(0, 0, p.Width, p.Height));
            var edge = new Pen(new SolidColorBrush(Color.FromArgb(0xD0, 0xD0, 0x30, 0x30)), 1.5 / scale);
            var back = new SolidColorBrush(Color.FromArgb(0xE0, 0xD0, 0x30, 0x30));
            foreach (var i in items)
            {
                var r = new Rect(i.Rect.X, i.Rect.Y, Math.Max(0, i.Rect.Width), Math.Max(0, i.Rect.Height));
                c.DrawRectangle(null, edge, r);
                var text = new FormattedText(i.Id.ToString(System.Globalization.CultureInfo.InvariantCulture), System.Globalization.CultureInfo.InvariantCulture, FlowDirection.LeftToRight, new("Segoe UI"), 11 / scale, Brushes.White, 1);
                c.DrawRectangle(back, null, new(r.X, r.Y, text.Width + 4 / scale, text.Height));
                c.DrawText(text, new(r.X + 2 / scale, r.Y));
            }
        });
    });
    public byte[]? About(Box r, Picture p) => OnADrawingThread(() =>
    {
        var s = Read(p.Bytes);
        double w = Math.Min(p.Width, Math.Max(r.Width + 240, 640)), h = Math.Min(p.Height, Math.Max(r.Height + 160, 320)), x = Math.Clamp(r.MidX - w / 2, 0, p.Width - w), y = Math.Clamp(r.MidY - h / 2, 0, p.Height - h);
        return Jpeg((int)w, (int)h, Math.Min(1, 900 / w), c =>
        {
            c.PushTransform(new TranslateTransform(-x, -y));
            c.DrawImage(s, new(0, 0, p.Width, p.Height));
            c.DrawRoundedRectangle(null, new(new SolidColorBrush(Color.FromRgb(0xE0, 0x40, 0x30)), 3), new(r.X - 4, r.Y - 4, r.Width + 8, r.Height + 8), 5, 5);
            c.Pop();
        });
    });
}
