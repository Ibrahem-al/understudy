using System.Runtime.InteropServices;
using System.Text;
using Windows.Win32;
using Windows.Win32.Security.Credentials;

namespace Understudy.Windows;

/// <summary>The user's key for Claude, in the Windows Credential Manager. Windows keeps it encrypted with their password. It is in no file of ours, no log, no argument and no environment.</summary>
public static class Vault
{
    public const string Name = "Understudy: Anthropic API key";
    /// <summary>A test copy never gets the real key, and with a stand-in for Claude it has one that is worth nothing.</summary>
    private static readonly string? test = Home.Test == null ? null : Environment.GetEnvironmentVariable("UNDERSTUDY_TEST_API") is { Length: > 0 } ? "a-test" : "";
    public static unsafe string? Read(string name = Name)
    {
        if (test != null && name == Name) return test == "" ? null : test;
        if (!PInvoke.CredRead(name, CRED_TYPE.CRED_TYPE_GENERIC, out var c)) return null;
        using (c)
        {
            var it = *(CREDENTIALW*)c.DangerousGetHandle();
            var s = Encoding.Unicode.GetString(it.CredentialBlob, (int)it.CredentialBlobSize).Trim();
            return s == "" ? null : s;
        }
    }
    public static unsafe bool Write(string? key, string name = Name)
    {
        if (test != null && name == Name) return false;
        if (string.IsNullOrWhiteSpace(key)) return PInvoke.CredDelete(name, CRED_TYPE.CRED_TYPE_GENERIC) || Marshal.GetLastPInvokeError() == 1168; // there was none
        var b = Encoding.Unicode.GetBytes(key.Trim());
        try
        {
            fixed (byte* p = b)
            fixed (char* n = name, u = "Understudy")
            {
                // Local machine: it stays on this PC and doesn't move with them to others.
                var c = new CREDENTIALW { Type = CRED_TYPE.CRED_TYPE_GENERIC, TargetName = n, UserName = u, CredentialBlob = p, CredentialBlobSize = (uint)b.Length, Persist = CRED_PERSIST.CRED_PERSIST_LOCAL_MACHINE };
                return PInvoke.CredWrite(c, 0);
            }
        }
        finally { Array.Clear(b); }
    }
}
