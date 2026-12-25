using System.Runtime.InteropServices;
using Microsoft.CSharp.RuntimeBinder;
using Microsoft.Win32;
using Windows.Media.Control;
using Windows.Win32;
using Windows.Win32.Media.Audio;
using Windows.Win32.Media.Audio.Endpoints;
using Windows.Win32.System.Com;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Understudy.Windows;

/// <summary>Volume, brightness and dark mode, where Windows itself keeps them.</summary>
public sealed class RealKnobs : IKnobs
{
    private static unsafe T? Sound<T>(Func<IAudioEndpointVolume, T> f) where T : struct
    {
        try
        {
            ((IMMDeviceEnumerator)new MMDeviceEnumerator()).GetDefaultAudioEndpoint(EDataFlow.eRender, ERole.eMultimedia, out var device);
            var id = typeof(IAudioEndpointVolume).GUID;
            device.Activate(&id, CLSCTX.CLSCTX_ALL, null, out var o);
            return f((IAudioEndpointVolume)o);
        }
        catch (Exception e) when (e is COMException or FileNotFoundException or InvalidCastException) { return null; } // no loudspeaker
    }
    public (double Level, bool IsMuted)? Volume => Sound(v => { v.GetMasterVolumeLevelScalar(out var l); v.GetMute(out var m); return ((double)l, (bool)m); });
    public unsafe bool SetVolume(double? level, bool? isMuted) => Sound(v =>
    {
        if (level is { } l) v.SetMasterVolumeLevelScalar((float)Math.Clamp(l, 0, 1), null);
        if (isMuted is { } m) v.SetMute(m, null);
        return true;
    }) == true;

    /// <summary>Only the screen of a laptop or tablet tells Windows about its brightness.</summary>
    private static T? Light<T>(string of, Func<dynamic, T> f) where T : struct
    {
        try
        {
            dynamic at = ((dynamic)Activator.CreateInstance(Type.GetTypeFromProgID("WbemScripting.SWbemLocator")!)!).ConnectServer(".", @"root\wmi");
            foreach (dynamic one in at.ExecQuery($"SELECT * FROM {of} WHERE Active=TRUE")) return f(one);
        }
        catch (Exception e) when (e is COMException or RuntimeBinderException or ArgumentException or UnauthorizedAccessException) { }
        return null;
    }
    public double? Brightness => Light("WmiMonitorBrightness", m => (double)m.CurrentBrightness / 100);
    public bool SetBrightness(double level)
    {
        var to = (int)Math.Round(Math.Clamp(level, 0, 1) * 100);
        if (Light("WmiMonitorBrightnessMethods", m => { m.WmiSetBrightness(0, to); return true; }) != true) return false;
        // It goes there in small steps.
        for (var i = 0; i < 20; i++) { if (Brightness is { } now && Math.Abs(now * 100 - to) < 1.5) return true; Thread.Sleep(25); }
        return true;
    }

    private const string themes = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
    public bool IsDark => Registry.GetValue(themes, "AppsUseLightTheme", 1) is 0;
    public unsafe bool SetDark(bool on)
    {
        foreach (var n in new[] { "AppsUseLightTheme", "SystemUsesLightTheme" }) Registry.SetValue(themes, n, on ? 0 : 1, RegistryValueKind.DWord);
        // So that every window hears of it now.
        fixed (char* what = "ImmersiveColorSet") PInvoke.SendNotifyMessage(new((nint)0xFFFF), PInvoke.WM_SETTINGCHANGE, 0, (nint)what);
        return IsDark == on;
    }
}

/// <summary>What is playing, in any program that tells Windows about it, as the browsers and all the big players do.</summary>
internal static class Players
{
    private static async Task<List<GlobalSystemMediaTransportControlsSession>> All() { try { return [.. (await GlobalSystemMediaTransportControlsSessionManager.RequestAsync()).GetSessions()]; } catch (COMException) { return []; } }
    private static bool Plays(GlobalSystemMediaTransportControlsSession s) { try { return s.GetPlaybackInfo()?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing; } catch (COMException) { return false; } }
    public static async Task<HashSet<string>> Sounding() => [.. (await All()).Where(Plays).Select(s => s.SourceAppUserModelId)];
    private static async Task Press(Media m)
    {
        var all = await All();
        GlobalSystemMediaTransportControlsSession? now = null;
        try { now = (await GlobalSystemMediaTransportControlsSessionManager.RequestAsync()).GetCurrentSession(); } catch (COMException) { }
        // More than one can be playing, and "pause" means that it is quiet then.
        if (m == Media.Pause) { foreach (var s in all.Where(Plays)) await s.TryPauseAsync(); return; }
        now = m == Media.Play ? now : all.FirstOrDefault(Plays) ?? now;
        if (now == null) return;
        if (m == Media.Play) await now.TryPlayAsync(); else if (m == Media.Next) await now.TrySkipNextAsync(); else await now.TrySkipPreviousAsync();
    }
    public static Task<string> Run(Media m) => Player.Run(m, Sounding, Press);
}
