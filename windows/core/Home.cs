namespace Understudy;

/// <summary>The app's name and files in one place.</summary>
public static class Home
{
    public const string Name = "Understudy";
    /// <summary>The whole line, in the folder of the repo. Alone, Windows starts no script.</summary>
    public const string Setup = @"powershell -ExecutionPolicy Bypass -File windows\setup.ps1";
    /// <summary>A test copy gets its own folder, so it never touches the real one's tasks or settings. It has a pipe of its own too, and never the user's key.</summary>
    public static readonly string? Test = Environment.GetEnvironmentVariable("UNDERSTUDY_HOME") is { Length: > 0 } t ? System.IO.Path.GetFullPath(t) : null;
    /// <summary>In the user's own part of the disk, which only they can read. Not in the part that moves with them to other PCs.</summary>
    public static string Folder { get; } = Test ?? System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Name);
    public static string Path(string file) { Directory.CreateDirectory(Folder); return System.IO.Path.Combine(Folder, file); }
    /// <summary>The whole file or nothing, also when the PC loses its power.</summary>
    public static void Write(string file, string text)
    {
        try
        {
            if (System.IO.Path.GetDirectoryName(file) is { Length: > 0 } d) Directory.CreateDirectory(d);
            var fresh = file + "." + Environment.CurrentManagedThreadId + ".new";
            using (var f = new FileStream(fresh, FileMode.Create, FileAccess.Write, FileShare.None)) { f.Write(System.Text.Encoding.UTF8.GetBytes(text)); f.Flush(true); }
            File.Move(fresh, file, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
