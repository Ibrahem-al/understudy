using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace Practice;

/// <summary>A small app with one of each kind of control. What is done in it is written at the bottom, so that a test can read there whether it really happened.
/// <c>Practice [--title "…"] [--slow] [file]</c>: with <c>--slow</c> a button hangs it for a while.</summary>
internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        var title = Array.IndexOf(args, "--title") is >= 0 and var i && i + 1 < args.Length ? args[i + 1] : "Practice";
        var file = args.LastOrDefault(a => File.Exists(a));
        new Application().Run(new Main(title, file));
    }
}

internal sealed class Main : Window
{
    private readonly TextBlock said = new() { Text = "Nothing yet", TextWrapping = TextWrapping.Wrap };
    private readonly ListBox list = new() { Height = 120 };
    private readonly TextBox notes = new() { AcceptsReturn = true, Height = 60, TextWrapping = TextWrapping.Wrap, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly string? file;
    private int count;
    private void Say(string s) => said.Text = $"{++count}: {s}";
    private static T Named<T>(T e, string name, string? id = null) where T : FrameworkElement { AutomationProperties.SetName(e, name); if (id != null) AutomationProperties.SetAutomationId(e, id); return e; }

    public Main(string title, string? file)
    {
        this.file = file;
        (Title, Width, Height, Left, Top, WindowStartupLocation) = (file == null ? title : $"{Path.GetFileName(file)} - {title}", 640, 700, 40, 20, WindowStartupLocation.Manual);
        var all = new StackPanel { Margin = new(12) };
        var root = new DockPanel();
        var menu = new Menu();
        DockPanel.SetDock(menu, Dock.Top);
        root.Children.Add(menu);
        MenuItem item(string h, string say, string? key = null) { var m = new MenuItem { Header = h, InputGestureText = key ?? "" }; m.Click += (_, _) => Say(say); return m; }
        var fileMenu = new MenuItem { Header = "_File" };
        var export = new MenuItem { Header = "_Export" };
        export.Items.Add(item("As _text", "exported as text"));
        export.Items.Add(item("As _picture", "exported as picture"));
        var save = new MenuItem { Header = "_Save", InputGestureText = "Ctrl+S" };
        save.Click += (_, _) => Save();
        var exit = new MenuItem { Header = "E_xit" };
        exit.Click += (_, _) => Close();
        foreach (var m in new object[] { item("_New", "new"), save, export, new MenuItem { Header = "Greyed", IsEnabled = false }, new Separator(), exit }) fileMenu.Items.Add(m);
        menu.Items.Add(fileMenu);
        menu.Items.Add(new MenuItem { Header = "_Help", Items = { item("About", "about") } });
        root.Children.Add(new ScrollViewer { Content = all, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });

        var name = Named(new TextBox(), "Name", "name");
        name.TextChanged += (_, _) => Say($"name is {name.Text}");
        name.KeyDown += (_, e) => { if (e.Key == Key.Return) Say($"sent {name.Text}"); };
        var password = Named(new PasswordBox(), "Password", "password");
        var agree = new CheckBox { Content = "Agree" };
        // Not Click: pressed through UI Automation, a checkbox of WPF changes without one.
        agree.Checked += (_, _) => Say($"agree {agree.IsChecked}");
        agree.Unchecked += (_, _) => Say($"agree {agree.IsChecked}");
        var colour = Named(new ComboBox(), "Colour", "colour");
        foreach (var c in new[] { "Red", "Green", "Blue" }) colour.Items.Add(c);
        colour.SelectedIndex = 0;
        colour.SelectionChanged += (_, _) => Say($"colour {colour.SelectedItem}");
        var action = Named(new ComboBox { IsEditable = true }, "Action", "action");
        foreach (var a in new[] { "Consolas", "50%", "Delete everything" }) action.Items.Add(a);
        action.SelectedIndex = 0;
        action.SelectionChanged += (_, _) => { if (action.SelectedItem != null) Say($"action chose {action.SelectedItem}"); };
        action.AddHandler(TextBoxBase.TextChangedEvent, new TextChangedEventHandler((_, _) => { if (!action.Items.Contains(action.Text)) Say($"action text {action.Text}"); }));
        var sizes = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var s in new[] { "Small", "Large" }) { var r = new RadioButton { Content = s, Margin = new(0, 0, 12, 0) }; r.Checked += (_, _) => Say($"size {s}"); sizes.Children.Add(r); }
        // In a colour of its own, so that a test can find it in a picture.
        var press = new Button { Content = "Press me", Background = System.Windows.Media.Brushes.Gold };
        press.Click += (_, _) => Say("pressed");
        var ask = new Button { Content = "Ask first" };
        ask.Click += (_, _) => Say(MessageBox.Show(this, "Throw everything away?", "Are you sure?", MessageBoxButton.YesNo) == MessageBoxResult.Yes ? "thrown away" : "kept");
        var off = new Button { Content = "Not now", IsEnabled = false };
        var slow = new Button { Content = "Hang" };
        slow.Click += (_, _) => { Thread.Sleep(12_000); Say("back again"); };
        var buttons = new WrapPanel();
        foreach (var b in new[] { press, ask, off, slow }) { b.Margin = new(0, 0, 8, 0); b.Padding = new(8, 2, 8, 2); buttons.Children.Add(b); }

        Named(list, "Letters", "letters");
        for (var i = 1; i <= 40; i++)
        {
            var n = i;
            var remove = new Button { Content = "Remove" };
            var row = new StackPanel { Orientation = Orientation.Horizontal, Children = { new TextBlock { Text = $"Letter {n}", Width = 200 }, remove } };
            var entry = Named(new ListBoxItem { Content = row }, $"Letter {n}");
            remove.Click += (_, _) => { list.Items.Remove(entry); Say($"removed letter {n}"); };
            entry.MouseDoubleClick += (_, _) => Say($"opened letter {n}");
            var more = new ContextMenu { Items = { item("Rename", $"renamed letter {n}"), item("Copy", $"copied letter {n}") } };
            more.PlacementTarget = entry;
            entry.ContextMenu = more;
            list.Items.Add(entry);
        }
        var volume = Named(new Slider { Maximum = 100, Width = 200, HorizontalAlignment = HorizontalAlignment.Left }, "Loudness", "loudness");
        volume.ValueChanged += (_, _) => Say($"loudness {(int)volume.Value}");
        Named(notes, "Notes", "notes");
        if (file != null) notes.Text = File.ReadAllText(file);
        var place = new Border { Height = 40, Background = System.Windows.Media.Brushes.LightSteelBlue, Child = new TextBlock { Text = "Drop here" } };
        Named(place, "Drop here", "drop");
        AutomationProperties.SetAutomationId(said, "said");

        foreach (var (label, c) in new (string, UIElement)[] { ("Name", name), ("Password", password), ("", agree), ("Colour", colour), ("Action", action), ("Size", sizes), ("", buttons), ("Letters", list), ("Loudness", volume), ("Notes", notes), ("", place), ("What happened", said) })
        {
            if (label != "") all.Children.Add(new TextBlock { Text = label, Margin = new(0, 6, 0, 2) });
            all.Children.Add(c);
        }
        Content = root;
        InputBindings.Add(new KeyBinding(new Do(Save), Key.S, ModifierKeys.Control));
        InputBindings.Add(new KeyBinding(new Do(() => { new Window { Title = "Second", Owner = null, Width = 300, Height = 200, Content = new TextBlock { Text = "The second window" } }.Show(); Say("second window"); }), Key.N, ModifierKeys.Control | ModifierKeys.Shift));
    }
    private void Save() { if (file != null) File.WriteAllText(file, notes.Text); Say("saved"); }
    private sealed class Do(Action f) : ICommand { public event EventHandler? CanExecuteChanged { add { } remove { } } public bool CanExecute(object? p) => true; public void Execute(object? p) => f(); }
}
