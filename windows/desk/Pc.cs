using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.System.Power;
using Windows.Win32.System.RemoteDesktop;
using Windows.Win32.UI.Shell;

namespace Understudy.Windows;

/// <summary>This PC, as the engine knows it. It belongs to a thread with windows, because the hidden pages do.</summary>
public sealed class Pc : IPlatform, IDisposable
{
    public Programs Programs { get; } = new();
    private readonly Hands hands;
    public IBrowser Browser { get; } = new Browsers();
    public IDesktop Desktop { get; }
    public IKnobs Knobs { get; } = new RealKnobs();
    public IHands Hands => hands;

    public Pc()
    {
        hands = new(SynchronizationContext.Current ?? throw new InvalidOperationException("needs a thread with windows"));
        Desktop = new Desktop(Programs);
        Rules.Apps = Programs;
        Session.Drawing = new Pictures();
    }
    public void Dispose() => hands.Dispose();

    public Task<string> Play(Media m) => Players.Run(m);
    public async Task<bool> IsSilent() => (await Players.Sounding()).Count == 0;
    public async Task<ISurface> Hidden(Uri u, bool askedByUser, CancellationToken stop) => await HiddenPage.Open(u, askedByUser, null, stop);
    public Task<bool> InBrowser(Uri u)
    {
        if (u.Scheme != "https" && !OnlyNamed.IsLocal(u)) return Task.FromResult(false);
        try { Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute = true })?.Dispose(); return Task.FromResult(true); }
        catch (Exception e) when (e is Win32Exception or InvalidOperationException) { return Task.FromResult(false); }
    }
    public string? Key() => Vault.Read();

    /// <summary>Also while somebody else is signed in at the screen.</summary>
    public unsafe bool IsLocked
    {
        get
        {
            if (!PInvoke.WTSQuerySessionInformation(default, uint.MaxValue, WTS_INFO_CLASS.WTSSessionInfoEx, out var b, out var n)) return false;
            try
            {
                if (n < sizeof(WTSINFOEXW) || ((WTSINFOEXW*)b.Value)->Level != 1) return false;
                var i = ((WTSINFOEXW*)b.Value)->Data.WTSInfoExLevel1;
                return i.SessionFlags == 0 || i.SessionState == WTS_CONNECTSTATE_CLASS.WTSDisconnected;
            }
            finally { PInvoke.WTSFreeMemory(b.Value); }
        }
    }
    public unsafe bool IsPlaying
    {
        get
        {
            if (PInvoke.SHQueryUserNotificationState(out var s).Succeeded && s is QUERY_USER_NOTIFICATION_STATE.QUNS_BUSY or QUERY_USER_NOTIFICATION_STATE.QUNS_RUNNING_D3D_FULL_SCREEN or QUERY_USER_NOTIFICATION_STATE.QUNS_PRESENTATION_MODE) return true;
            uint flags = 0;
            return PInvoke.CallNtPowerInformation(POWER_INFORMATION_LEVEL.SystemExecutionState, null, 0, &flags, sizeof(uint)).SeverityCode == NTSTATUS.Severity.Success && (flags & 2) != 0; // ES_DISPLAY_REQUIRED
        }
    }
    public void GetReady()
    {
        Programs.Read(60).Go();
        async Task warm() { try { await HiddenPage.Engine(); } catch (Exception e) when (e is COMException or Microsoft.Web.WebView2.Core.WebView2RuntimeNotFoundException) { } }
        warm().Go();
    }
}
