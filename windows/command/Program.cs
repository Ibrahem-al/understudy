using System.Diagnostics;
using System.Text;
using Understudy;
using Understudy.Windows;

// The command, and with `mcp` the same as tools for agents. The app itself is UnderstudyApp.exe beside it.

Door.Install();
var client = new Client((command, a, who) => Wire.Call(command, a, who), Launch, Door.Caller(), Environment.ProcessPath ?? "understudy");
var plain = new UTF8Encoding(false);
// A pipe gets UTF-8 and nothing around it, whatever language the PC is in. A console is written to in its own way.
TextWriter to(Stream s, bool isRedirected, TextWriter console) => isRedirected ? new StreamWriter(s, plain) { NewLine = "\n", AutoFlush = true } : console;
if (!Console.IsOutputRedirected || !Console.IsErrorRedirected) try { Console.OutputEncoding = Encoding.Unicode; } catch (IOException) { }
var input = new StreamReader(Console.OpenStandardInput(), plain);
var output = to(Console.OpenStandardOutput(), Console.IsOutputRedirected, Console.Out);
var errors = to(Console.OpenStandardError(), Console.IsErrorRedirected, Console.Error);
switch (args)
{
    case ["mcp"]:
        await new Mcp(client, input, output).Run();
        return 0;
    // From here on for setup.ps1. This fails while anybody's work is going on.
    case ["idle"]:
        if (await Wire.Call("ping", [], client.Caller.Name) is { } r && r["busy"]?.GetValue<int>() is > 0 and var n) { errors.WriteLine($"{n} tasks, windows or questions are open"); return 1; }
        return 0;
    case ["quit"]: return Setup.Quit() ? 0 : 1;
    case ["shortcut"]: Setup.MakeShortcut(); return 0;
    case ["has-key"]: return Vault.Read() != null ? 0 : 1;
    case ["forget-key"]: return Vault.Write(null) ? 0 : 1;
    case ["agents", .. var more]:
    {
        var skills = Array.IndexOf(more, "--skills") is >= 0 and var i && i + 1 < more.Length ? Path.GetFullPath(more[i + 1]) : null;
        var c = new Connections(Setup.Here, Environment.ProcessPath!, skills, output);
        if (more.Contains("--check")) { c.Check(); return 0; }
        return (more.Contains("--remove") ? c.Disconnect() : c.Connect()) ? 0 : 1;
    }
    default: return await new Cli(client, output, errors, input).Run(args);
}

// The app outlives the agent that has started it. Some agents end everything that they or their children have started, and some run as administrator. So Windows's own shell starts it, as with a click in the Start menu.
static void Launch()
{
    if (!File.Exists(Door.App)) throw new Failure($"the {Home.Name} app isn’t beside this command. Run windows\\setup.ps1 again");
    var shell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe");
    var isAsked = Home.Test == null && Process.GetProcessesByName("explorer").Length > 0;
    using var p = Process.Start(isAsked ? new ProcessStartInfo(shell, $"\"{Door.App}\"") { UseShellExecute = false } : new ProcessStartInfo(Door.App) { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(Door.App) });
}
