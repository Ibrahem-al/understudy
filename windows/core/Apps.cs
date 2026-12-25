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
