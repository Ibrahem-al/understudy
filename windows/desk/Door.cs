using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Security;
using Windows.Win32.System.Threading;

namespace Understudy.Windows;

/// <summary>Who may talk to the app, and who is at the other end.</summary>
/// <remarks>
/// What this keeps out: other people on this PC, other computers, programs in a sandbox (apps from the Store, the insides of a browser) and those with fewer rights. It also keeps another program from standing in for
/// the app: the first one makes sure that the name of the pipe was free, and the command looks at which program answers.
/// What it can't keep out: a program that runs as this user with the usual rights. Windows doesn't separate those from each other. Any of them can start <c>understudy.exe</c> itself, or use the mouse. So nothing that
/// comes through the pipe can approve a step, answer a question or change a setting, and what a caller says about its name is only for show.
/// </remarks>
public static class Door
{
    public static void Install()
    {
        Wire.Listen = Listen;
        Wire.IsOurs = p => PInvoke.GetNamedPipeClientProcessId(p.SafePipeHandle, out var pid) && IsOneOfUs((int)pid);
        Wire.IsApp = p => PInvoke.GetNamedPipeServerProcessId(p.SafePipeHandle, out var pid) && IsOneOfUs((int)pid) && Win.File((int)pid) is { } f && f.Equals(App, StringComparison.OrdinalIgnoreCase);
    }
    /// <summary>The app that belongs to this program. Installed, the command has its folder to itself, so that it can stand in the PATH, and the app lies in one inside. A build has both in one place.</summary>
    public static string App { get; } = Beside("app/UnderstudyApp.exe", "UnderstudyApp.exe");
    /// <summary>The command that belongs to this app.</summary>
    public static string Command { get; } = Beside("../understudy.exe", "understudy.exe");
    private static string Beside(params string[] places) => places.Select(p => Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, p))) is var all && (all.Select(Programs.Real).FirstOrDefault(p => p != null) ?? all.Last()) is var found ? found : "";

    private static NamedPipeServerStream Listen(string name, bool isFirst)
    {
        using var me = WindowsIdentity.GetCurrent();
        var s = new PipeSecurity();
        // The one that Windows names as the owner of everything this program makes, and that the other side looks for.
        s.SetOwner(me.Owner!);
        s.SetAccessRuleProtection(true, false);
        s.AddAccessRule(new(new SecurityIdentifier(WellKnownSidType.NetworkSid, null), PipeAccessRights.FullControl, AccessControlType.Deny));
        s.AddAccessRule(new(me.User!, PipeAccessRights.ReadWrite | PipeAccessRights.CreateNewInstance, AccessControlType.Allow));
        return NamedPipeServerStreamAcl.Create(name, PipeDirection.InOut, NamedPipeServerStream.MaxAllowedServerInstances, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | (isFirst ? PipeOptions.FirstPipeInstance : 0), 0, 0, s);
    }
    private static HANDLE Open(int pid) => PInvoke.OpenProcess(PROCESS_ACCESS_RIGHTS.PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)pid);
    /// <summary>Whether this program runs as this user, with at least the usual rights and in no sandbox.</summary>
    internal static unsafe bool IsOneOfUs(int pid)
    {
        var p = Open(pid);
        if (p.IsNull) return false;
        try
        {
            HANDLE t;
            if (!PInvoke.OpenProcessToken(p, TOKEN_ACCESS_MASK.TOKEN_QUERY, &t)) return false;
            try
            {
                using var me = WindowsIdentity.GetCurrent();
                using var it = new WindowsIdentity((nint)t.Value);
                uint isBoxed = 1, n = 0;
                return it.User == me.User && PInvoke.GetTokenInformation(t, TOKEN_INFORMATION_CLASS.TokenIsAppContainer, &isBoxed, sizeof(uint), &n) && isBoxed == 0 && Win.Trust(p) is >= 0x2000;
            }
            finally { PInvoke.CloseHandle(t); }
        }
        finally { PInvoke.CloseHandle(p); }
    }

    /// <summary>Whether Windows has given this program the rights of an administrator that the user otherwise doesn't have. The app has the usual ones, so it can't look at who this is, and lets it in no more than a stranger.</summary>
    public static unsafe bool IsRaised()
    {
        HANDLE t;
        if (!PInvoke.OpenProcessToken(PInvoke.GetCurrentProcess(), TOKEN_ACCESS_MASK.TOKEN_QUERY, &t)) return false;
        uint kind = 0, n = 0;
        try { return PInvoke.GetTokenInformation(t, TOKEN_INFORMATION_CLASS.TokenElevationType, &kind, sizeof(uint), &n) && kind == 2; } // TokenElevationTypeFull. An administrator without a second kind of rights has 1
        finally { PInvoke.CloseHandle(t); }
    }

    // MARK: Who calls

    [StructLayout(LayoutKind.Sequential)] private struct Basic { public nint Status, Peb, Affinity, Priority, Id, Parent; }
    [DllImport("ntdll.dll")] private static extern unsafe int NtQueryInformationProcess(nint process, int what, void* to, int size, out int needed);
    /// <summary>The program that has started this one, unless its number belongs to a newer one by now.</summary>
    private static unsafe int? Parent(int pid)
    {
        var p = Open(pid);
        if (p.IsNull) return null;
        try
        {
            Basic b;
            if (NtQueryInformationProcess((nint)p.Value, 0, &b, sizeof(Basic), out _) != 0 || b.Parent == 0) return null;
            return Began((int)b.Parent) is { } was && Began(pid) is { } now && was <= now ? (int)b.Parent : null;
        }
        finally { PInvoke.CloseHandle(p); }
    }
    private static DateTime? Began(int pid) { try { using var p = Process.GetProcessById(pid); return p.StartTime.ToUniversalTime(); } catch (Exception e) when (e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception) { return null; } }
    /// <summary>With what it was started. Many agents are scripts, and only this says which.</summary>
    private static unsafe string? Line(int pid)
    {
        var p = Open(pid);
        if (p.IsNull) return null;
        try
        {
            _ = NtQueryInformationProcess((nint)p.Value, 60, null, 0, out var n);
            if (n is <= 0 or > 100_000) return null;
            var b = new byte[n];
            fixed (byte* d = b)
            {
                if (NtQueryInformationProcess((nint)p.Value, 60, d, n, out _) != 0) return null;
                return Marshal.PtrToStringUni(*(nint*)(d + sizeof(nint)), *(ushort*)d / 2);
            }
        }
        finally { PInvoke.CloseHandle(p); }
    }
    /// <summary>The agent that has started this command, by its name. Only to show it, and to tell two of them apart.</summary>
    public static Caller Caller()
    {
        // Somebody's own folder can have any name, also that of an agent.
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string? shell = null, first = null;
        for (var (pid, k) = (Parent(Environment.ProcessId), 0); pid is { } p && k < 16; (pid, k) = (Parent(p), k + 1))
        {
            var file = Path.GetFileName(Win.File(p) ?? "").ToLowerInvariant();
            var id = $"{p}-{Began(p)?.Ticks}";
            first ??= id;
            if (file is "explorer.exe" or "svchost.exe" or "services.exe") break;
            var isScript = file is "node.exe" or "bun.exe" or "deno.exe" or "python.exe" or "pythonw.exe";
            if (Understudy.Caller.Agent(isScript ? (Line(p) ?? "").Replace(home, "", StringComparison.OrdinalIgnoreCase) : file) is { } name) return new(name, id, true);
            if (file is "cmd.exe" or "powershell.exe" or "pwsh.exe" or "bash.exe" or "wsl.exe") shell ??= id;
        }
        return new("An agent", shell ?? first ?? $"{Environment.ProcessId}", false);
    }
}
