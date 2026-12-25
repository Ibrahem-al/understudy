namespace Understudy;

/// <summary>A program on this PC, with everything it goes by.</summary>
/// <param name="Path">Its program file with links resolved, or "app:" and its identifier for one from the Store.</param>
/// <param name="Title">What the user calls it, as the Start menu does.</param>
/// <param name="Names">In small letters: the names of the file, of the shortcut, and those the program carries inside, which stay when it is copied or renamed.</param>
/// <param name="IsBrowser">Windows has it down as able to open web addresses.</param>
/// <param name="IsInstalled">It lies where programs are installed, and not where an agent builds its own.</param>
public sealed record AppFacts(string Path, string Title, IReadOnlySet<string> Names, bool IsBrowser = false, bool IsInstalled = true);

/// <summary>What Windows says about programs. The rules judge by this, so that no other way to write a name gets around one.</summary>
public interface IApps
{
    /// <summary>The program meant by a name, an identifier or a full path. Null when there is none.</summary>
    AppFacts? Find(string name);
    bool IsFile(string path);
}
internal sealed class NoApps : IApps { public AppFacts? Find(string name) => null; public bool IsFile(string path) => false; }

/// <summary>The programs on this PC by the names people use, because the file may be called something else: "Word" is WINWORD.EXE. Only a name that fits a single program counts.</summary>
public sealed class AppList(IEnumerable<AppFacts> all)
{
    private readonly (AppFacts App, HashSet<string> Titles, HashSet<string> Others)[] apps = [.. all.GroupBy(a => a.Path, StringComparer.OrdinalIgnoreCase).Select(g => g.First()).Select(a => (a, Known(Named.Names(a.Title)), Known(a.Names.SelectMany(Named.Names))))];
    private static string Bare(string s) => string.Concat(Letters.Runs(Letters.WithoutAccents(s.ToLowerInvariant())));
    private static HashSet<string> Known(IEnumerable<string> names) => [.. names.Select(Bare).Where(n => n != "")];
    public AppFacts? Find(string name)
    {
        var n = Bare(Rules.Title(name));
        if (n.Length < 2) return null;
        AppFacts? only(Func<(AppFacts App, HashSet<string> Titles, HashSet<string> Others), bool> fits) => apps.Where(fits).Take(2).ToArray() is [var one] ? one.App : null;
        // "Paint" is Paint also where there is a Paint 3D, and the whole name goes before a part of it.
        return only(a => Bare(a.App.Title) == n) ?? only(a => a.Titles.Contains(n)) ?? only(a => a.Titles.Contains(n) || a.Others.Contains(n));
    }
}
