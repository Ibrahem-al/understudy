namespace Understudy.Tests;

/// <summary>A page as text: what is on it, what is only ours, and what a yes goes by.</summary>
public sealed class ReadingTests : Checks
{
    private static int count;
    private static double y;
    private static Node N(int type, string name = "", params Node[] inside) => new Node { Key = $"k{++count}", Type = type, Name = name, Rect = new(10, y += 22, 120, 18), Can = type is Node.Button or Node.Link ? Can.Press : type == Node.Edit ? Can.Write : Can.None }.Add(inside);
    private static Node Part(string aria, params Node[] inside) => new Node { Key = $"k{++count}", Type = Node.Group, Aria = aria, Rect = new(0, y + 22, 1000, 22 * inside.Length) }.Add(inside);
    private static Node Doc(params Node[] inside) => new Node { Key = "doc", Type = Node.Document, Value = "https://a.example/", Rect = new(0, 0, 1000, 800) }.Add(inside);
    private static (Reading, View) Read(Node page) { var r = new Reading(true); r.Take([page]); return (r, r.Page(page, page.Rect)); }
    public ReadingTests() => y = 0;

    [Fact] public void WhatStandsThere()
    {
        var secret = new Node { Key = "secret", Type = Node.Edit, Name = "Password", Value = "hunter2", IsPassword = true, Rect = new(10, 400, 100, 18) };
        var (r, v) = Read(Doc(Part("heading", N(Node.Text, "Your order")), Part("paragraph", N(Node.Text, "Three pens")), new Node { Key = "c", Type = Node.CheckBox, Name = "Gift", IsOn = true, Can = Can.Toggle, Rect = new(10, 100, 50, 18) }, secret,
            new Node { Key = "s", Type = Node.ComboBox, Name = "Colour", Value = "Blue", Rect = new(10, 440, 100, 18) }.Add(new Node { Key = "o1", Type = Node.ListItem, Name = "Blue" }, new Node { Key = "o2", Type = Node.ListItem, Name = "Red" }),
            new Node { Key = "b", Type = Node.Button, Can = Can.Press, Rect = new(10, 480, 20, 20) }, new Node { Key = "far", Type = Node.Text, Name = "Far away", Rect = new(10, 3000, 100, 18) }));
        var t = v.Text;
        foreach (var line in new[] { "# Your order", "Three pens", "checkbox \"Gift\" (on)]", "field \"Password\" = \"•••\" (password)]", "select \"Colour\" = \"Blue\" options: Blue, Red]", "button (no label, at 20,490)]", "(more below: scroll down)" }) Expect(t.Contains(line), $"{line} in {t}");
        Expect(!t.Contains("hunter2") && !t.Contains("Far away"), t);
        // A number stays with its control, and one that has gone finds nothing.
        var gift = r.Of(1)!.Name;
        r.Take([Doc(secret)]);
        Expect(gift == "Gift" && r.Of(1) == null && r.Of(2)?.Key == "secret");
        // An open select ComboBox keeps its inner Edit reachable.
        foreach (var isPage in new[] { false, true })
        {
            var innerEdit = new Node { Key = "cb-edit", Type = Node.Edit, Name = "Filter", Can = Can.Write, Rect = new(10, 40, 120, 18) };
            var selectBox = new Node { Key = "cb-sel", Type = Node.ComboBox, Name = "Colour", Value = "Blue", Can = Can.Open, IsOpen = true, Rect = new(10, 40, 150, 18) }.Add(innerEdit, new Node { Key = "cb-o1", Type = Node.ListItem, Name = "Blue", Can = Can.Select, Rect = new(10, 60, 120, 18) });
            var win = new Node { Key = "w", Type = Node.Window, Name = "App", Rect = new(0, 0, 800, 600) }.Add(selectBox);
            var ra = new Reading(isPage);
            ra.Take([win]);
            var vt = ra.App([win], []).Text;
            Expect(vt.Contains("select \"Colour\" = \"Blue\"]") && vt.Contains("field \"Filter\" = \"\""), $"isPage={isPage}: {vt}");
        }
    }
    /// <summary>Numbers, kinds and states in brackets are ours and not the page's.</summary>
    [Fact] public void FindsOnlyWhatThePageSays()
    {
        var page = Doc(Part("paragraph", N(Node.Text, "Welcome, version 2.1 (current), lamp (off)")), Part("paragraph", N(Node.Button, "Save (on)")), new Node { Key = "p", Type = Node.Edit, Name = "Secret", IsPassword = true, Rect = new(10, 200, 100, 18) },
            new Node { Key = "a", Type = Node.CheckBox, Name = "Alerts", Can = Can.Toggle, Rect = new(10, 300, 100, 18) }, new Node { Key = "n", Type = Node.Button, Can = Can.Press, Rect = new(10, 400, 100, 18) }, new Node { Key = "far", Type = Node.Text, Name = "The end", Rect = new(10, 9000, 100, 18) });
        var (r, _) = Read(page);
        foreach (var no in new[] { "button", "password", "field", "no label", "[1", "checkbox", "" }) Expect(r.Find(page, page.Rect, no).Count == 0, $"{no}: {string.Join('|', r.Find(page, page.Rect, no).Lines)}");
        foreach (var yes in new[] { "2.1 (current)", "(off)", "save (on)", "alerts", "the end" }) Expect(r.Find(page, page.Rect, yes).Count == 1, yes);
    }
    /// <summary>The buttons of a row often have a box of their own, and look the same in every row.</summary>
    [Fact] public void ARowIsMoreThanItsButtons()
    {
        static Node row(string file) => Part("row", Part("cell", N(Node.Text, file)), Part("cell", N(Node.Text, "3 KB"), Part("generic", N(Node.Button, "Edit"), N(Node.Button, "Delete"))));
        var page = Doc(Part("table", row("a.txt"), row("b.txt")), Part("dialog", N(Node.Text, "Delete prod-app?"), N(Node.Text, "This takes a while."), Part("generic", N(Node.Button, "Cancel"), N(Node.Button, "Go on"))));
        var (r, v) = Read(page);
        var all = Rx.Make(@"\[(\d+) button ""(Delete|Go on)").Matches(v.Text).Select(m => int.Parse(m.Groups[1].Value)).ToList();
        string about(int k) => r.Row(new("click", id: all[k]));
        Expect(all.Count == 3 && about(0).Contains("a.txt") && !about(0).Contains("b.txt") && about(1).Contains("b.txt"), $"{about(0)} | {about(1)}");
        Expect(about(2).Contains("Delete prod-app?") && !about(2).Contains("a.txt"), about(2));
        Expect(r.About(new("click", id: all[2]), "", null) is { IsInDialog: true, Name: "Go on" });
    }
    /// <summary>A post or a card can often be pressed as a whole, and one reads it all the same.</summary>
    [Fact] public void WhatCanBePressedIsStillRead()
    {
        static Node card(string key, params Node[] inside) => new Node { Key = key, Type = Node.Group, Can = Can.Press, Rect = new(0, y + 22, 1000, 60) }.Add(inside);
        var (_, v) = Read(Doc(card("long", N(Node.Text, string.Join(' ', Enumerable.Repeat("The museum opens at nine.", 6))), N(Node.Text, "It closes at six.")), card("short", N(Node.Text, "Tickets"), N(Node.Text, "from 5 dollars"))));
        Expect(v.Text.Contains("[1 clickable]") && v.Text.Contains("It closes at six.") && v.Text.Contains("[2 clickable \"Tickets from 5 dollars\"]"), v.Text);
        // A choice that says in two ways that it is made.
        (_, v) = Read(Doc(new Node { Key = "r", Type = Node.Radio, Name = "Large", IsOn = true, IsSelected = true, Can = Can.Toggle | Can.Select, Rect = new(0, 20, 20, 20) }));
        Expect(v.Text.Contains("radio \"Large\" (on)]"), v.Text);
    }
    /// <summary>Only what is different is told again, as long as that is clear.</summary>
    [Fact] public void WhatHasChanged()
    {
        List<string> old = [.. Enumerable.Range(1, 40).Select(i => $"Row {i}")], now = [.. old];
        now[4] = "Row five";
        now.Insert(20, "[7 button \"New\"]");
        var c = Session.Changes(old, now);
        Expect(c != null && c.Contains("- Row 5\n") && c.Contains("+ Row five") && c.Contains("+ [7 button \"New\"]") && !c.Contains("Row 30"), c);
        Expect(Session.Changes(old, [.. Enumerable.Range(1, 40).Select(i => $"Line {i}")]) == null, "another page is told as a whole");
        Expect(Lines.Between(["a", "b", "c"], ["a", "c", "d"], 10) is ({ } gone, { } more) && gone.SequenceEqual(["b"]) && more.SequenceEqual(["d"]));
        Expect(Lines.Between(old, [], 5) == null, "too many");
    }
    /// <summary>In Notepad and File Explorer several things say that they have the keyboard, as Windows 11 tells it. The keys go to one of them.</summary>
    [Fact] public void OnlyOneHasTheKeyboard()
    {
        static Node at(string key, int type, string name = "", string kind = "", Can can = Can.None, bool claims = false, params Node[] inside) => new Node { Key = key, Type = type, Name = name, Class = kind, Can = can, HasKeyboard = claims, Rect = new(84, 88, 200, 32) }.Add(inside);
        static Node island(string key, params Node[] inside) => at(key + "s", Node.Pane, "", "Microsoft.UI.Content.DesktopChildSiteBridge", inside: at(key, Node.Pane, "", "InputSiteWindowClass", claims: true, inside: inside));
        var notepad = at("42.1", Node.Window, "Untitled - Notepad", "Notepad", inside:
        [
            at("42.2", Node.Pane, "", "NotepadTextBox", inside: at("42.3", Node.Document, "Text editor", "RichEditD2DPT", Can.Write | Can.Scroll, true)),
            island("42.4", at("42.4.1", Node.Tab, "Untitled. Unmodified.", "ListViewItem", Can.Select)),
            island("42.5", at("42.5.1", Node.MenuItem, "File", can: Can.Press | Can.Open), at("42.5.2", Node.Button, "Bold (Ctrl+B)", "ToggleButton", Can.Press | Can.Toggle)),
            island("42.6", at("42.6.1", Node.Text, "Line 1, Column 1")),
        ]);
        var explorer = at("7.1", Node.Window, "Home - File Explorer", "CabinetWClass", inside:
        [
            island("7.2", at("7.2.1", Node.List, "", "ListView", Can.Scroll, inside: at("7.2.2", Node.ListItem, "letter.txt", "GridViewItem", Can.Press | Can.Select, true))),
            island("7.3", at("7.3.1", Node.Edit, "Address Bar", "TextBox", Can.Write), at("7.3.2", Node.Button, "Delete", "AppBarButton", Can.Press)),
        ]);
        foreach (var (w, app, key, role, name) in new[] { (notepad, "Notepad", "42.3", "field", "Text editor"), (explorer, "File Explorer", "7.2.2", "row", "letter.txt") })
        {
            var r = new Reading(false);
            r.Take([w]);
            Expect(r.Focused?.Class == "InputSiteWindowClass", $"{app}: {r.Focused?.Name}");
            // Windows says nothing, and then nothing changes.
            Reading.GiveKeyboard([w], null);
            Expect(r.Focused?.Class == "InputSiteWindowClass");
            Reading.GiveKeyboard([w], key);
            Expect(r.Focused?.Key == key && w.All().Count(n => n.HasKeyboard) == 1);
            foreach (var a in new Act[] { new("type", "hello"), new("key", "ctrl+s"), new("key", "return"), new("key", "delete") }) Expect(r.About(a, app, null) is { } c && c.Role == role && c.Name == name, $"{app} {a.Described}: {r.About(a, app, null)}");
            // The keyboard is in another window, or in something that isn't shown to anybody.
            Reading.GiveKeyboard([w], "1.2.3");
            Expect(r.Focused == null);
        }
    }
    /// <summary>What is in a field for a card isn't told. What somebody writes about a card is.</summary>
    [Fact] public void WhatIsHiddenStaysHidden()
    {
        static Node field(string name, string value, string id = "") => new() { Key = $"k{++count}", Type = Node.Edit, Name = name, Id = id, Value = value, Can = Can.Write, Rect = new(10, y += 50, 200, 44) };
        var page = Doc(field("Card number", "4111 1111"), field("Code", "433", "cc-csc"), field("Empty card number", ""), field("Town", "Lisbon 1000"), field("Message, with your account number", "It is on the letter"));
        foreach (var isPage in new[] { true, false })
        {
            var r = new Reading(isPage);
            var window = new Node { Key = "w", Type = Node.Window, Name = "Notes", Rect = new(0, 0, 1000, 800) }.Add(page);
            r.Take([isPage ? page : window]);
            var t = isPage ? r.Page(page, page.Rect).Text : r.App([window], []).Text;
            Expect(!t.Contains("4111") && !t.Contains("433") && t.Split("= \"•••\"").Length == 3 && t.Contains("\"Empty card number\" = \"\"") && t.Contains("\"Town\" = \"Lisbon 1000\"") && t.Contains("= \"It is on the letter\""), t);
        }
    }
    /// <summary>Without a number the page is meant, and what is hidden in a list on it doesn't move the page.</summary>
    [Fact] public void WhatIsScrolled()
    {
        static Node at(string name, double top) => new() { Key = name, Type = Node.Text, Name = name, Rect = new(10, top, 100, 20) };
        var rows = Enumerable.Range(1, 40).Select(i => at($"row {i}", 100 + 30 * i)).ToArray();
        var list = new Node { Key = "list", Type = Node.Group, Rect = new(0, 120, 300, 180) }.Add(rows);
        var page = Doc([list, .. Enumerable.Range(1, 60).Select(i => at($"entry {i}", 320 + 30 * i))]);
        static bool isRow(Node n) => n.Name.StartsWith("row");
        var (all, view) = BrowserSurface.Part(null, page);
        Expect(view == page.Rect && all.Any(n => n.Name == "entry 60") && !all.Any(n => isRow(n) && n.Rect.Bottom > list.Rect.Bottom + 24));
        (all, view) = BrowserSurface.Part(rows[1], page);
        Expect(view == list.Rect && all.Count == 40 && all.All(isRow));
        // A page that is one box with everything in it, larger than the box says.
        page = Doc(new Node { Key = "box", Type = Node.Group, Rect = new(0, 0, 1000, 800) }.Add([.. Enumerable.Range(1, 60).Select(i => at($"entry {i}", 30 * i))]));
        Expect(BrowserSurface.Part(null, page) is { All.Count: 60 } whole && whole.View == page.Rect);
    }
    /// <summary>A form whose submit button stands outside of it (such as a button with form="f" in a dialog's footer) still counts for Return.</summary>
    [Fact] public void AButtonOutsideItsFormStillCounts()
    {
        static Node edit(string name) => new() { Key = $"k{++count}", Type = Node.Edit, Name = name, Can = Can.Write, Rect = new(10, y += 22, 120, 18) };
        static Node btn(string name) => new() { Key = $"k{++count}", Type = Node.Button, Name = name, Can = Can.Press, Rect = new(10, y += 22, 120, 18) };
        foreach (var (aria, inside) in new (string, string[])[] { ("form", []), ("form", ["Cancel"]), ("form", ["Help", "Cancel"]), ("form", ["Close", "Back"]), ("search", []) })
            foreach (var inDialog in new[] { true, false })
            {
                var field = edit("Title");
                var form = Part(aria, [field, .. inside.Select(btn)]);
                var footer = Part("generic", btn("Publish"));
                var page = inDialog ? Doc(new Node { Key = $"k{++count}", Type = Node.Group, Aria = "dialog", IsDialog = true, Rect = new(0, 0, 800, 600) }.Add(form, footer)) : Doc(form, footer);
                var (r, _) = Read(page);
                var c = r.About(new("key", "return", r.IdOf(field)), "", null);
                Expect(c?.Submits == "Publish" && Rules.Judge(new("key", "return", 1), c) == Verdict.Ask(Kind.Send), $"{aria} ({inside.Length}, {inDialog}): {c}");
                Expect(Rules.Judge(new("type", "hi\n", 1, true), c) == Verdict.Ask(Kind.Send), $"{aria} type ({inDialog}): {c}");
            }
        // In a dialog, a form with its own harmless button (like "Add a photo" or "Save draft") still counts a risky button in the footer.
        foreach (var inside in new string[][] { ["Add a photo"], ["Add a photo", "Cancel"], ["Save draft"] })
        {
            var field = edit("Headline");
            var form = Part("form", [field, .. inside.Select(btn)]);
            var footer = Part("generic", btn("Publish"));
            var dialog = new Node { Key = $"k{++count}", Type = Node.Group, Aria = "dialog", IsDialog = true, Rect = new(0, 0, 800, 600) }.Add(form, footer);
            var (r, _) = Read(Doc(dialog));
            var c = r.About(new("key", "return", r.IdOf(field)), "", null);
            Expect(c?.Submits == "Publish" && Rules.Judge(new("key", "return", 1), c) == Verdict.Ask(Kind.Send), $"{string.Join(", ", inside)}: {c}");
            Expect(Rules.Judge(new("type", "hi\n", 1, true), c) == Verdict.Ask(Kind.Send), $"{string.Join(", ", inside)} type: {c}");
        }
        // Everyday dialogs don't ask more than before: Save with Cancel/Close in the footer, a search field with Find on its line, or a risky button in another form.
        var saveField = edit("Title");
        var (rSave, _) = Read(Doc(new Node { Key = $"k{++count}", Type = Node.Group, Aria = "dialog", IsDialog = true, Rect = new(0, 0, 800, 600) }.Add(Part("form", saveField, btn("Save")), Part("generic", btn("Cancel"), btn("Close")))));
        var saveControl = rSave.About(new("key", "return", rSave.IdOf(saveField)), "", null);
        Expect(saveControl?.Submits == "Save" && Rules.Judge(new("key", "return", 1), saveControl) == Verdict.Fine, $"{saveControl}");
        var searchField = new Node { Key = $"k{++count}", Type = Node.Edit, Name = "Search", Can = Can.Write, Rect = new(10, 40, 120, 18) };
        var findBtn = new Node { Key = $"k{++count}", Type = Node.Button, Name = "Find", Can = Can.Press, Rect = new(140, 40, 60, 18) };
        var deleteFooter = new Node { Key = $"k{++count}", Type = Node.Button, Name = "Delete", Can = Can.Press, Rect = new(10, 160, 80, 18) };
        var (rSearch, _) = Read(Doc(new Node { Key = $"k{++count}", Type = Node.Group, Aria = "dialog", IsDialog = true, Rect = new(0, 0, 800, 600) }.Add(Part("form", searchField, findBtn), Part("generic", deleteFooter))));
        var searchControl = rSearch.About(new("key", "return", rSearch.IdOf(searchField)), "", null);
        Expect(searchControl?.Submits == "Find" && Rules.Judge(new("key", "return", 1), searchControl) == Verdict.Fine, $"{searchControl}");
        // In a dialog whose form has two equal maybe buttons (main.IsGuess == true), a search field with a risky same-line footer button keeps IsGuess true.
        var searchGuessField = new Node { Key = $"k{++count}", Type = Node.Edit, Name = "Search", Can = Can.Write, Rect = new(10, 40, 120, 18) };
        var submitSameLine = new Node { Key = $"k{++count}", Type = Node.Button, Name = "Submit", Can = Can.Press, Rect = new(150, 40, 80, 18) };
        var (rSearchGuess, _) = Read(Doc(new Node { Key = $"k{++count}", Type = Node.Group, Aria = "dialog", IsDialog = true, Rect = new(0, 0, 800, 600) }.Add(Part("form", searchGuessField, btn("Share"), btn("Sign up")), Part("generic", submitSameLine))));
        var cSearchGuess = rSearchGuess.About(new("key", "return", rSearchGuess.IdOf(searchGuessField)), "", null);
        Expect(cSearchGuess is { Submits: "Submit", IsGuess: true } && Rules.Judge(new("key", "return", 1), cSearchGuess) == Verdict.Ask(Kind.Send), $"{cSearchGuess}");
        // In a dialog whose form has no real button of its own, a search-like field ("Find item to remove") still sees "Delete" further down in the footer.
        foreach (var asideBtns in new string[][] { [], ["Cancel"] })
        {
            var findToDelete = new Node { Key = $"k{++count}", Type = Node.Edit, Name = "Find item to remove", Can = Can.Write, Rect = new(10, 40, 160, 18) };
            var delFooter = new Node { Key = $"k{++count}", Type = Node.Button, Name = "Delete", Can = Can.Press, Rect = new(10, 160, 80, 18) };
            var (rFindDel, _) = Read(Doc(new Node { Key = $"k{++count}", Type = Node.Group, Aria = "dialog", IsDialog = true, Rect = new(0, 0, 800, 600) }.Add(Part("form", [findToDelete, .. asideBtns.Select(btn)]), Part("generic", delFooter))));
            var cFindDel = rFindDel.About(new("key", "return", rFindDel.IdOf(findToDelete)), "", null);
            Expect(cFindDel?.Submits == "Delete" && Rules.Judge(new("key", "return", 1), cFindDel) == Verdict.Ask(Kind.Delete), $"{asideBtns.Length}: {cFindDel}");
        }
        var otherField = edit("Headline");
        var (rOther, _) = Read(Doc(new Node { Key = $"k{++count}", Type = Node.Group, Aria = "dialog", IsDialog = true, Rect = new(0, 0, 800, 600) }.Add(Part("form", otherField, btn("Add a photo")), Part("form", btn("Delete")), Part("generic", btn("Close")))));
        var otherControl = rOther.About(new("key", "return", rOther.IdOf(otherField)), "", null);
        Expect(otherControl?.Submits == "Add a photo" && Rules.Judge(new("key", "return", 1), otherControl) == Verdict.Fine, $"{otherControl}");
        // A form with its own button (like Find) keeps it, and a form without buttons does not take one from another form.
        var city = edit("City");
        var (r2, _) = Read(Doc(Part("form", edit("Name"), btn("Delete project")), Part("form", city, btn("Find")), Part("generic", btn("Buy now"))));
        var cityControl = r2.About(new("key", "return", r2.IdOf(city)), "", null);
        Expect(cityControl?.Submits == "Find" && Rules.Judge(new("key", "return", 1), cityControl) == Verdict.Fine, $"{cityControl}");
        // Forms laid out as lists or tables, and a side button like "Add a gift note" or "Save draft" before "Place order" or "Send".
        foreach (var (aside, main, kind) in new[] { ("Add a gift note", "Place order", Kind.Pay), ("Save draft", "Send", Kind.Send) })
        {
            var field = edit("Note");
            var row1 = new Node { Key = $"k{++count}", Type = Node.ListItem, Rect = new(0, y += 22, 400, 22) }.Add(field, btn(aside));
            var row2 = new Node { Key = $"k{++count}", Type = Node.ListItem, Rect = new(0, y += 22, 400, 22) }.Add(btn(main));
            var list = new Node { Key = $"k{++count}", Type = Node.List, Rect = new(0, 0, 400, 100) }.Add(row1, row2);
            var (r, _) = Read(Doc(Part("form", list)));
            var c = r.About(new("key", "return", r.IdOf(field)), "", null);
            Expect(c?.Submits == main && Rules.Judge(new("key", "return", 1), c) == Verdict.Ask(kind), $"{aside} / {main}: {c}");
        }
    }
}
