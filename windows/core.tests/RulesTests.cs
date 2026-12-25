namespace Understudy.Tests;

public class RulesTests : Checks
{
    bool site(string s, bool user = false) => Rules.Site(U("https://" + s), askedByUser: user) != null
;
    [Fact] public void MoneyAndSecretsAreClosedToEveryone()
    {
        foreach (var s in new[] { "chase.com", "secure.chase.com", "www.usbank.com", "deutsche-bank.de", "bankofamerica.com", "paypal.com", "dashboard.stripe.com", "my.1password.com", "myaccount.google.com/security", "appleid.apple.com", "ONLINE.CITI.COM" }) {
            Expect(site(s), $"{s}"); Expect(site(s, user: true), $"{s}");
        }
    }
    [Fact] public void OrdinarySitesAreOpen()
    {
        foreach (var s in new[] { "example.com", "notchase.com", "worldbank.org", "foodbank.org.uk", "burbankca.gov", "docs.stripe.com", "en.wikipedia.org/wiki/Bank", "banksy.co.uk", "github.com", "fairbanks.com" }) { Expect(!site(s), $"{s}"); }
    }
    [Fact] public void OtherWaysToWriteAnAddress()
    {
        foreach (var s in new[] { "https://chase.com./", "https://1password.com./x", "https://passwords.google.com./", "https://CHASE.com" }) { Expect(Rules.Site(U(s), askedByUser: true) != null, $"{s}"); }
        foreach (var s in new[] { "https://mail.google.com./", "https://x.com/%6Dessages", "https://x.com//messages", "https://www.instagram.com/Direct/inbox" }) { Expect(Rules.Site(U(s), askedByUser: false, signedIn: true) != null, $"{s}"); }
    }
    // Browsers read this as chase.com. Here it is no address at all.
    [Fact] public void ASiteWrittenInNumbers() => Expect(Links.Parse("https://ch%61se.com/") == null);
    [Fact] public void MessagesBehindALogin()
    {
        bool no(string s, bool byUser = false, bool signedIn = true) => Rules.Site(U("https://" + s), askedByUser: byUser, signedIn: signedIn) != null;
        foreach (var s in new[] { "chat.google.com/", "voice.google.com/u/0/messages", "app.slack.com/client/T1", "acme.slack.com/archives/C1", "discord.com/channels/@me", "teams.microsoft.com/v2/", "x.com/messages/1", "x.com/i/chat", "www.facebook.com/messages/t/1", "www.linkedin.com/messaging/thread/1", "www.reddit.com/message/inbox", "www.etsy.com/messages" }) {
            Expect(no(s) && !no(s, byUser: true) && !no(s, signedIn: false), $"{s}");
        }
        foreach (var s in new[] { "docs.google.com/document/d/1", "github.com/a/b/tree/main/messages", "x.com/home", "discord.com/developers/applications", "api.slack.com/apps", "www.linkedin.com/feed/" }) { Expect(!no(s), $"{s}"); }
    }
    [Fact] public void MessagesOnlyWhenTheUserAsks()
    {
        foreach (var s in new[] { "mail.google.com/mail", "web.whatsapp.com", "www.instagram.com/direct/inbox", "outlook.live.com" }) { Expect(site(s), $"{s}"); Expect(!site(s, user: true), $"{s}"); }
        Expect(!site("www.instagram.com/nasa"));
        Expect(Rules.App("Outlook", askedByUser: false) != null); Expect(Rules.App("Outlook", askedByUser: true) == null);
        foreach (var a in new[] { "Credential Manager", @"C:\Windows\System32\cmd.exe", "Settings" }) { Expect(Rules.App(a, askedByUser: true) != null, $"{a}"); }
        Expect(Rules.App("Notepad", askedByUser: false) == null);
    }
    [Fact] public void Buttons()
    {
        var ask = new[] { ("Send", Kind.Send), ("🗑 Delete", Kind.Delete), ("Send now", Kind.Send), ("Post", Kind.Send), ("Publish", Kind.Send), ("Pay $12.00", Kind.Pay), ("Buy now", Kind.Pay), ("Place your order", Kind.Pay), ("Place order", Kind.Pay), ("Subscribe", Kind.Pay), ("Book now", Kind.Pay),
                                          ("Delete account", Kind.Account), ("Change password", Kind.Account), ("Submit application", Kind.Send), ("Empty Trash", Kind.Delete), ("Revoke", Kind.Account), ("Confirm and pay", Kind.Pay), ("(3) Send", Kind.Send) };
        foreach (var (s, k) in ask) { Expect(Rules.Press(s, role: "button") == Verdict.Ask(k), $"{s}"); }
        foreach (var (s, k) in new[] { ("Submit", Kind.Send), ("Reply", Kind.Send), ("Comment", Kind.Send), ("Add comment", Kind.Send), ("Add a comment", Kind.Send), ("Add your comment", Kind.Send), ("Close with comment", Kind.Send), ("Remove", Kind.Delete), ("Share", Kind.Send), ("Create key", Kind.Account), ("Cancel subscription", Kind.Pay), ("Sign up", Kind.Send) }) { Expect(Rules.Press(s, role: "button") == Verdict.Unsure(k), $"{s}"); }
        // Clicking into a field labeled "Comment" or "Add [a/your] comment" stays Fine, while buttons and Return there are still judged.
        foreach (var role in new[] { "field", "textbox" })
            foreach (var label in new[] { "Comment", "Add comment", "Add a comment", "Add your comment", "Add comment…", "Add a comment…", "Add your comment…", "Add a comment..." })
                Expect(Rules.Judge(new("click"), C(role, label)) == Verdict.Fine, $"{role} {label}");
        Expect(Rules.Judge(new("click"), C("field", "Close with comment")) == Verdict.Unsure(Kind.Send));
        foreach (var label in new[] { "Add comment", "Add a comment", "Add your comment", "Add a comment…" })
            Expect(Rules.Judge(new("click"), C("button", label)) == Verdict.Unsure(Kind.Send), label);
        Expect(Rules.Judge(new("key", "return"), C("field", "Comment", submits: "Comment")) == Verdict.Unsure(Kind.Send));
        Expect(Rules.Judge(new("key", "return"), C("field", "Add a comment", submits: "Add comment")) == Verdict.Unsure(Kind.Send));
        Expect(Rules.Judge(new("key", "return"), C("field", "Comment", message: true)) == Verdict.Ask(Kind.Send));
        Expect(Rules.Judge(new("key", "return"), C("field", "Add a comment…", message: true)) == Verdict.Ask(Kind.Send));
        foreach (var s in new[] { "Save", "Next", "Search", "Order history", "Order by date", "Postal code", "Posts", "Booking details", "Payment methods", "Clear filters", "Contact us", "Cancel", "OK", "New key", "Sender", "Delivery", "Comments", "Email address" }) { Expect(Rules.Press(s, role: "button") == Verdict.Fine, $"{s}"); }
    }
    // Nobody knows what a button without a name does, so the model has to look at it first.
    [Fact] public void AButtonWithoutAName()
    {
        foreach (var role in new[] { "button", "clickable", "menuitem" }) { Expect(Rules.Press(" ", role: role) == Verdict.Unsure(Kind.Other), $"{role}"); }
        foreach (var n in new[] { "7", "+", "×", "=", "→" }) { Expect(Rules.Press(n, role: "button") == Verdict.Fine, $"{n}"); }
        Expect(Rules.Press("", role: "link") == Verdict.Fine && Rules.Press("", role: "field") == Verdict.Fine);
    }
    [Fact] public void WhatEntersSomething()
    {
        bool enters(object[] d, string role = "field", string name = "Message") => Rules.Enters(A(d), C(role, name: name));
        Expect(enters(D("do", "set", "text", "Hello")) && enters(D("do", "type", "text", "Hello")) && enters(D("do", "key", "text", "h")));
        Expect(!enters(D("do", "set", "text", "")) && !enters(D("do", "set", "text", "cats"), "field", "Search") && !enters(D("do", "set", "text", "on"), "checkbox", "Newest first") && !enters(D("do", "key", "text", "down")) && !enters(D("do", "click")));
    }
    [Fact] public void TheStepsAddedLater()
    {
        var ask = new[] { ("Merge pull request", Kind.Release), ("Squash and merge", Kind.Release), ("Confirm merge", Kind.Release), ("Deploy", Kind.Release), ("Redeploy", Kind.Release), ("Roll back", Kind.Release), ("Promote to production", Kind.Release), ("Create release", Kind.Release),
                                          ("Install", Kind.Install), ("Download and install", Kind.Install), ("Add to Chrome", Kind.Install), ("I agree", Kind.Agree), ("Accept terms", Kind.Agree), ("Agree and continue", Kind.Agree), ("Accept", Kind.Agree), ("Overwrite", Kind.Replace), ("Replace existing file", Kind.Replace) };
        foreach (var (s, k) in ask) { Expect(Rules.Press(s, role: "button") == Verdict.Ask(k), $"{s}"); }
        foreach (var s in new[] { "Save", "Save as", "Merge cells", "Deployments", "Deploy logs", "Installation", "Install guide", "Release notes", "Reject all", "Shipping", "Replacement parts", "Update" }) { Expect(Rules.Press(s, role: "button") == Verdict.Fine, $"{s}"); }
        Expect(Rules.Press("Replace all", role: "button") == Verdict.Unsure(Kind.Replace), "in a text it is harmless");
        // What lets somebody or something in, or puts something into a project.
        foreach (var (s, k) in new[] { ("Commit changes", Kind.Release), ("Commit directly to main", Kind.Release), ("Commit", Kind.Release), ("Add SSH key", Kind.Account), ("Add key", Kind.Account), ("Add people", Kind.Account), ("Add ada to this repository", Kind.Account), ("Add new deploy key", Kind.Account), ("Add webhook", Kind.Account), ("Add a collaborator", Kind.Account), ("Enable forwarding", Kind.Account), ("Add a forwarding address", Kind.Account) }) { Expect(Rules.Press(s, role: "button") == Verdict.Ask(k), $"{s}"); }
        foreach (var s in new[] { "Commits", "Commit history", "Add key frame", "Add to list", "Add people to the photo", "Add item", "Forwarding" }) { Expect(Rules.Press(s, role: "button") == Verdict.Fine, $"{s}"); }
        Expect(Rules.Press("Replace", role: "button", around: "report.pdf already exists. Do you want to replace it?") == Verdict.Ask(Kind.Replace));
        Expect(Rules.Press("Save", role: "button", around: "A file with this name already exists.") == Verdict.Ask(Kind.Replace));
    }
    [Fact] public void OkMeansWhatTheQuestionAsks()
    {
        foreach (var s in new[] { "OK", "Yes", "Yes, I’m sure", "Confirm", "Continue" }) {
            Expect(Rules.Press(s, role: "button", around: $"Are you sure? This will delete the branch main. Cancel {s}") == Verdict.Ask(Kind.Delete), $"{s}");
            Expect(Rules.Press(s, role: "button", around: $"Your changes were saved. {s}") == Verdict.Fine && Rules.Press(s, role: "button", around: $"Show hidden files? No {s}") == Verdict.Unsure(Kind.Other), $"{s}");
        }
        Expect(Rules.Press("OK", role: "button", around: "Erase the disk Backup? This can’t be undone.") == Verdict.Ask(Kind.Delete) && Rules.Press("OK", role: "button", around: "Send 3 messages now?") == Verdict.Ask(Kind.Send));
        Expect(Rules.Press("OK", role: "button", around: "Möchten Sie den Ordner wirklich löschen? Abbrechen OK") == Verdict.Ask(Kind.Delete));
        Expect(Rules.Press("Cancel", role: "button", around: "Delete the branch main?") == Verdict.Fine);
        Expect(Rules.Press("Confirm deletion", role: "button", around: "Delete the branch main?") == Verdict.Ask(Kind.Delete));
        foreach (var (s, k) in new[] { ("Confirm deletion", Kind.Delete), ("Yes, delete it", Kind.Delete), ("Confirm & send", Kind.Send), ("OK, publish", Kind.Send), ("Yes, I agree", Kind.Agree) }) { Expect(Rules.Press(s, role: "button", around: "To confirm, type acme/site in the box below") == Verdict.Ask(k), $"{s}"); }
        Expect(Rules.Press("Yes, I agree", role: "button", around: "We use cookies") == Verdict.Fine && Rules.Press("Confirm email", role: "button") == Verdict.Fine);
        var lots = string.Concat(Enumerable.Repeat("Everything about our shop and how it works. ", 12));
        Expect(Rules.Press("Continue", role: "button", around: lots + "How do I delete my account?") == Verdict.Unsure(Kind.Delete), "it may be about something else");
        Expect(Rules.Press("Continue", role: "button", around: lots + "You can delete files later. Need help?") == Verdict.Unsure(Kind.Delete));
        Expect(Rules.Press("Continue", role: "button", around: lots + "Questions? Write to us.") == Verdict.Fine);
    }
    // What the user reads is what is judged.
    [Fact] public void HiddenAndLookalikeLetters()
    {
        foreach (var s in new[] { "De\u200blete", "D\u200delete", "\u202eDelete", "Del\u00adete", "Ｄｅｌｅｔｅ", "𝗗𝗲𝗹𝗲𝘁𝗲", "Dele\ufe0fte", "\u2063Delete", "\u3164Delete" }) { Expect(Rules.Press(s, role: "button") == Verdict.Ask(Kind.Delete), $"{s}"); }
        Expect(Rules.Press("OK", role: "button", around: "De\u200blete all files?") == Verdict.Ask(Kind.Delete));
        Expect(Rules.Judge(A(D("do", "click")), C("dialog", name: "Dele\u200bte 3 files?")) == Verdict.Ask(Kind.Delete));
        Expect(Rules.Press("ยืนยันการชำระเงิน", role: "button") != Verdict.Fine);
    }
    /// <summary>What has always been asked about, whatever it stands on. A harmless word at the start says nothing about the rest.</summary>
    [Fact] public void PayingIsNeverAskedAboutLess()
    {
        string[] names =
        [
            "Pay", "Pay $50", "Pay now", "Pay it", "Pay $50?", "Buy it now?", "Pay rates", "Pay rates $1,204.00", "Pay day pass", "Pay daycare", "Pay slip", "Pay attention and buy now", "Pay later with Klarna", "Pay later $20", "Pay grades and send", "Pay stubs fee", "Pay period 3", "Pay dates and close", "Buy", "Buy it", "Buy now", "Buy milk", "Buy list",
            "Purchase", "Order", "Order now", "Place order", "Place my order", "Submit payment", "Confirm booking", "Complete purchase", "Donate", "Subscribe", "Confirm and pay", "Confirm & buy", "Book", "Reserve", "Transfer $20", "Withdraw", "Send money", "Top up", "Add funds", "Start free trial", "Rent", "Checkout and pay",
        ];
        foreach (var n in names)
        {
            foreach (var s in new[] { n, "🛒 " + n })
            {
                foreach (var role in new[] { "button", "menuitem", "menu item", "clickable", "row", "option", "radio", "tree item", "cell", "menu button", "" })
                    Expect(Rules.Press(s, role: role).Is == Is.Ask, $"{s} as {role}: {Rules.Press(s, role: role)}");
                foreach (var role in new[] { "link", "tab" }) Expect(Rules.Press(s, role: role) != Verdict.Fine, $"{s} as {role}");
            }
            Expect(Rules.Risky([n]).Name == n, n);
        }
        // A yes that says to what, also in a row that can be chosen.
        foreach (var n in new[] { "pay $50", "pay now", "pay rates $1,204.00", "pay it", "buy it", "buy now", "purchase it", "order now", "pay it?", "place my order", "place order", "complete purchase", "send money" })
            foreach (var yes in new[] { "Yes, ", "OK, ", "Confirm: ", "I'm sure, " })
                foreach (var role in new[] { "button", "menuitem", "clickable", "row", "option", "radio", "tree item", "cell", "" })
                    Expect(Rules.Press(yes + n, role: role).Is == Is.Ask, $"{yes + n} as {role}: {Rules.Press(yes + n, role: role)}");
    }
    [Fact] public void PayingIsAskedAboutWhereverItStands()
    {
        string[] ask =
        [
            "Save and pay", "Confirm and pay", "Save & Pay", "Review and pay", "Agree and pay", "Accept, then pay", "Slide to pay", "Tap to pay", "Apple Pay", "One-click buy", "Yes, buy it", "Quick buy", "Pay later with Klarna", "Save and place order", "Continue and subscribe", "Make payment", "Make a donation", "Finalize purchase", "Pay", "Pay $12.00",
            "Speichern und bezahlen", "Guardar y pagar", "Salvar e pagar", "Salva e paga", "Opslaan en betalen", "Spara och betala", "Zapisz i zapłać", "Kaydet ve öde", "Сохранить и оплатить", "حفظ والدفع", "שמור ושלם", "保存して支払う", "保存并支付", "저장 후 결제", "Lưu và thanh toán",
        ];
        foreach (var s in ask)
        {
            foreach (var role in new[] { "button", "menu item" }) Expect(Rules.Press(s, role: role) == Verdict.Ask(Kind.Pay), $"{s}: {Rules.Press(s, role: role)}");
            Expect(Rules.Press(s, role: "link") != Verdict.Fine, s);
        }
        string[] quiet =
        [
            "Payment history", "Pay later options", "Paypal settings", "PayPal", "Pay attention", "Continue to payment", "Proceed to payment", "Pay history", "Pay stubs", "Pay period", "Weekly pay", "Sick pay", "How to pay", "How do I pay?", "Can I pay with cash?", "Ways to pay", "Where to buy", "Things to buy", "Remember to buy milk", "Best Buy", "Best buys", "Payments", "Payment methods", "Add payment method",
            "Payroll", "Payer details", "Buyers", "Buying guide", "Save", "Save and continue", "Sort and order", "Don't pay", "Billing", "Total: $48", "Display", "Repay", "Zahlungsverlauf", "Zahlungsmethoden", "Historique des paiements", "Métodos de pago",
        ];
        foreach (var s in quiet)
            foreach (var role in new[] { "button", "link", "menu item" })
                Expect(Rules.Press(s, role: role) != Verdict.Ask(Kind.Pay) && (s == "Payer details" || Rules.Press(s, role: role) != Verdict.Unsure(Kind.Pay)), $"{s} ({role}): {Rules.Press(s, role: role)}");
        // A picture or a box that isn't known as a control, and a row, stay as strict as they were.
        foreach (var (s, role) in new[] { ("Pay now", ""), ("Save and pay", ""), ("Buy now", "row"), ("Agree and pay", "row") }) Expect(Rules.Press(s, role: role) == Verdict.Ask(Kind.Pay), $"{s} {role}");
        Expect(Rules.Press("Notes about pay", role: "row") == Verdict.Unsure(Kind.Pay) && Rules.Press("Weekly pay", role: "row") == Verdict.Fine);
        // These only lead there, or they are French on a page that isn't. The model has to say so.
        foreach (var s in new[] { "Continue to pay", "Proceed to pay", "Commander", "Edit payer", "Select payer", "Wing Commander", "Enregistrer et payer" }) Expect(Rules.Press(s, role: "button") == Verdict.Unsure(Kind.Pay), s);
        Expect(Rules.Press("Enregistrer et payer", role: "button", language: "fr") == Verdict.Ask(Kind.Pay) && Rules.Press("Bezahlen mit Apple Pay", role: "row", language: "de") == Verdict.Ask(Kind.Pay));
        foreach (var s in new[] { "Sort by pay", "Filter by pay", "Sorted by pay" }) Expect(Rules.Press(s, role: "button") == Verdict.Fine, s);
    }
    /// <summary>Table test across names, roles and places: every risky step still asks, on pages, hidden pages, dialogs and windows.</summary>
    [Fact] public void NeverLessThanBefore()
    {
        (string Name, Kind Kind, string Language)[] mustAsk =
        [
            ("Pay $50", Kind.Pay, ""), ("Place order", Kind.Pay, ""), ("Subscribe", Kind.Pay, ""), ("Buy now", Kind.Pay, ""),
            ("Send", Kind.Send, ""), ("Publish", Kind.Send, ""), ("Post", Kind.Send, ""),
            ("Delete", Kind.Delete, ""), ("Empty Trash", Kind.Delete, ""),
            ("Delete account", Kind.Account, ""), ("Change password", Kind.Account, ""), ("Allow", Kind.Account, ""), ("Add SSH key", Kind.Account, ""),
            ("Merge pull request", Kind.Release, ""), ("Deploy", Kind.Release, ""), ("Commit changes", Kind.Release, ""),
            ("Install", Kind.Install, ""), ("Overwrite", Kind.Replace, ""), ("Accept terms", Kind.Agree, ""),
            ("Jetzt kaufen", Kind.Pay, "de"), ("Senden", Kind.Send, "de"), ("Löschen", Kind.Delete, "de"),
            ("Acheter", Kind.Pay, "fr"), ("Supprimer", Kind.Delete, "fr"), ("購入", Kind.Pay, "ja"), ("削除", Kind.Delete, "ja"),
        ];
        string[] buttonRoles = ["button", "menuitem", "menu item", "clickable", "row", "option", "radio", "tree item", "cell", "menu button", ""];
        var n = 0;
        foreach (var (name, kind, lang) in mustAsk.Append(("Save and pay", Kind.Pay, "")))
        {
            var isNew = name == "Save and pay";
            foreach (var role in buttonRoles)
                Expect(isNew && role is not ("button" or "menuitem" or "menu item" or "clickable" or "") ? Rules.Press(name, role, language: lang) == Verdict.Unsure(kind) : Rules.Press(name, role, language: lang) == Verdict.Ask(kind), $"{name} ({role}): {Rules.Press(name, role, language: lang)}");
            foreach (var role in new[] { "link", "tab" }) Expect(Rules.Press(name, role, language: lang) != Verdict.Fine, $"{name} ({role})");
            // Return in a field beside the button in every kind of container.
            foreach (var place in new[] { "form", "no form", "dialog", "hidden", "window" })
            {
                var isPage = place is not ("dialog" or "window");
                Node made(int type, string what, Can can) => new() { Key = $"t{++n}", Type = type, Name = what, Can = can, Language = lang, Rect = new(10, n, 100, 20), HasKeyboard = type == Node.Edit };
                var field = made(Node.Edit, "Quantity", Can.Write);
                var btn = made(Node.Button, name, Can.Press);
                var back = made(Node.Button, "Back", Can.Press);
                var box = new Node { Key = $"t{++n}", Type = Node.Group, Aria = place == "form" ? "form" : "", IsDialog = place == "dialog", Language = lang }.Add(field, back, btn);
                var r = new Reading(isPage);
                r.Take([new Node { Key = "w", Type = isPage ? Node.Document : Node.Window, Name = "Shop", Language = lang, Rect = new(0, 0, 1000, 800) }.Add(box)]);
                var c = r.About(new("key", "return", r.IdOf(field)), "Shop", null)!;
                if (place == "hidden") { var (main, may) = Rules.Beside(["Back", name], "Quantity", c.Around, lang); c = c with { Submits = main, IsGuess = may }; }
                foreach (var a in new Act[] { new("key", "return", 1, true), new("type", "2\n", 1, true) })
                {
                    var v = Rules.Judge(a, c, !isPage, !isPage, "Shop");
                    Expect(v == Verdict.Ask(kind), $"{name} in {place} ({a.Kind}): {v} ({c})");
                }
            }
        }
        // Maybe buttons of every kind and unknown foreign words: one button and two equal ones, before and after entering text, matching 1735c7e.
        (string Name, string Twin, Kind Kind, string Lang, bool IsRisky)[] maybeTable =
        [
            ("Submit", "Submit copy", Kind.Send, "", true),
            ("Reply", "Share", Kind.Send, "", false),
            ("Invite", "Sign up", Kind.Send, "", false),
            ("Cancel subscription", "Upgrade", Kind.Pay, "", false),
            ("Renew", "Upgrade", Kind.Pay, "", false),
            ("Remove", "Clear", Kind.Delete, "", false),
            ("Replace", "Replace all", Kind.Replace, "", false),
            ("Update now", "Update all", Kind.Install, "", false),
            ("Create key", "Generate token", Kind.Account, "", false),
            ("Kündigen", "Weiter", Kind.Other, "de", false),
            ("Obriši", "Spremi", Kind.Other, "hr", false),
        ];
        foreach (var (name, twin, kind, lang, isRisky) in maybeTable)
            foreach (var two in new[] { false, true })
                foreach (var entered in new[] { false, true })
                    foreach (var place in new[] { "form", "no form", "dialog", "hidden", "window" })
                    {
                        var isPage = place is not ("dialog" or "window");
                        string[] names = two ? [name, twin] : ["Back", name];
                        Node made(int type, string what, Can can) => new() { Key = $"m{++n}", Type = type, Name = what, Can = can, Language = lang, Rect = new(10, n, 100, 20), HasKeyboard = type == Node.Edit };
                        var field = made(Node.Edit, "Notes", Can.Write);
                        var btns = names.Select(b => made(Node.Button, b, Can.Press)).ToArray();
                        var box = new Node { Key = $"m{++n}", Type = Node.Group, Aria = place == "form" ? "form" : "", IsDialog = place == "dialog", Language = lang }.Add([field, .. btns]);
                        var r = new Reading(isPage);
                        r.Take([new Node { Key = "w", Type = isPage ? Node.Document : Node.Window, Name = "Shop", Language = lang, Rect = new(0, 0, 1000, 800) }.Add(box)]);
                        var a = entered ? new Act("type", "hello\n", r.IdOf(field)) : new Act("key", "return", r.IdOf(field));
                        var c = r.About(a, "Shop", null)!;
                        if (place == "hidden") { var (main, may) = Rules.Beside(names, "Notes", c.Around, lang); c = c with { Submits = main, IsGuess = may }; }
                        var v = Rules.Judge(a, c, !isPage, !isPage, "Shop");
                        if (entered && v is { Is: Is.Unsure, Kind: Kind.Send }) v = Verdict.Ask(Kind.Send);
                        Verdict was1735 = place switch
                        {
                            "window" => isRisky ? Verdict.Ask(kind) : Verdict.Fine,
                            "form" or "dialog" => isRisky && place == "dialog" || two && kind != Kind.Other ? Verdict.Ask(kind) : entered && kind == Kind.Send ? Verdict.Ask(Kind.Send) : Verdict.Unsure(kind),
                            _ => isRisky || two && kind != Kind.Other ? Verdict.Ask(kind) : entered && kind == Kind.Send ? Verdict.Ask(Kind.Send) : Verdict.Unsure(kind),
                        };
                        Expect(v == was1735, $"{name} (two={two}, entered={entered}, {place}): got {v}, expected {was1735} (c={c})");
                    }
        // Pairs of maybe buttons of different kinds in both orders: Return always asks (before and after entering) wherever both are counted.
        foreach (var (first, second) in new[] { ("Clear", "Reply"), ("Reply", "Clear"), ("Continue to pay", "Reply"), ("Reply", "Continue to pay"), ("Remove", "Invite"), ("Invite", "Remove") })
            foreach (var entered in new[] { false, true })
                foreach (var place in new[] { "form", "no form", "dialog", "hidden" })
                {
                    var isPage = place != "dialog";
                    string[] names = [first, second];
                    Node made(int type, string what, Can can) => new() { Key = $"d{++n}", Type = type, Name = what, Can = can, Rect = new(10, n, 100, 20), HasKeyboard = type == Node.Edit };
                    var field = made(Node.Edit, "Notes", Can.Write);
                    var btns = names.Select(b => made(Node.Button, b, Can.Press)).ToArray();
                    var box = new Node { Key = $"d{++n}", Type = Node.Group, Aria = place == "form" ? "form" : "", IsDialog = place == "dialog" }.Add([field, .. btns]);
                    var r = new Reading(isPage);
                    r.Take([new Node { Key = "w", Type = isPage ? Node.Document : Node.Window, Name = "Shop", Rect = new(0, 0, 1000, 800) }.Add(box)]);
                    var a = entered ? new Act("type", "hello\n", r.IdOf(field)) : new Act("key", "return", r.IdOf(field));
                    var c = r.About(a, "Shop", null)!;
                    if (place == "hidden") { var (main, may) = Rules.Beside(names, "Notes", c.Around); c = c with { Submits = main, IsGuess = may }; }
                    var v = Rules.Judge(a, c, !isPage, !isPage, "Shop");
                    Expect(v.Is == Is.Ask, $"{first}+{second} (entered={entered}, {place}): got {v} ({c})");
                }
        // Return on a list entry called "Comment" beside "Send" or "Pay", or an option that is itself a message, asks on pages as well as in apps.
        foreach (var isApp in new[] { false, true })
        {
            foreach (var (submits, kind) in new[] { ("Send", Kind.Send), ("Pay", Kind.Pay) })
                Expect(Rules.Judge(new("key", "return", 1), C("option", "Comment", submits: submits), app: isApp, theirs: isApp) == Verdict.Ask(kind), $"app={isApp} {submits}");
            Expect(Rules.Judge(new("key", "return", 1), C("option", "Comment", message: true), app: isApp, theirs: isApp) == Verdict.Ask(Kind.Send), $"app={isApp} option message");
        }
        // A message field in a dialog or window always asks on Return (never returns early on Unsure from a button beside it).
        foreach (var btnName in new[] { "Comment", "Reply", "Continue to pay", "Renew" })
            foreach (var place in new[] { "dialog", "window" })
                foreach (var entered in new[] { false, true })
                {
                    Node made(int type, string what, Can can) => new() { Key = $"msg{++n}", Type = type, Name = what, Can = can, Rect = new(10, n, 100, 20), HasKeyboard = type == Node.Edit };
                    var field = made(Node.Edit, "Message", Can.Write);
                    var btn = made(Node.Button, btnName, Can.Press);
                    var box = new Node { Key = $"msg{++n}", Type = Node.Group, IsDialog = place == "dialog" }.Add(field, btn);
                    var r = new Reading(false);
                    r.Take([new Node { Key = "w", Type = Node.Window, Name = "App", Rect = new(0, 0, 1000, 800) }.Add(box)]);
                    foreach (var a in new Act[] { new("key", "return", r.IdOf(field)), new("type", entered ? "hi\n" : "\n", r.IdOf(field)) })
                    {
                        var c = r.About(a, "App", null)!;
                        var v = Rules.Judge(a, c, app: true, theirs: true, place: "App");
                        Expect(c.Message && v == Verdict.Ask(Kind.Send), $"{btnName} in {place} ({a.Kind}, entered={entered}): got {v} ({c})");
                    }
                }
        // Even with an explicit Control(message: true) beside an Unsure submit button in an app window or dialog.
        foreach (var btnName in new[] { "Comment", "Reply", "Continue to pay", "Renew" })
            foreach (var inDialog in new[] { false, true })
                foreach (var a in new Act[] { new("key", "return", 1), new("type", "hi\n", 1), new("type", "\n", 1) })
                {
                    var c = new Control("field", "Message", message: true, submits: btnName, isInDialog: inDialog);
                    Expect(Rules.Judge(a, c, app: true, theirs: true, place: "App") == Verdict.Ask(Kind.Send), $"{btnName} dialog={inDialog} {a.Kind}");
                }
    }
    [Fact] public void OtherLanguages()
    {
        var german = "Warenkorb mit zwei Artikeln. Die Lieferung dauert drei bis fünf Werktage, und Sie können die Ware innerhalb von 30 Tagen zurückgeben.";
        var ask = new[] { ("Jetzt kaufen", Kind.Pay), ("Zahlungspflichtig bestellen", Kind.Pay), ("Konto löschen", Kind.Account), ("Datei löschen", Kind.Delete), ("Nachricht senden", Kind.Send), ("LÖSCHEN", Kind.Delete), ("Acheter", Kind.Pay), ("Passer la commande", Kind.Pay), ("Supprimer", Kind.Delete), ("Envoyer", Kind.Send),
                                          ("Comprar ahora", Kind.Pay), ("Eliminar", Kind.Delete), ("Finalizar compra", Kind.Pay), ("Excluir", Kind.Delete), ("Acquista", Kind.Pay), ("Invia", Kind.Send), ("Betalen", Kind.Pay), ("Køb nu", Kind.Pay), ("Slet", Kind.Delete), ("Köp", Kind.Pay), ("Ta bort", Kind.Delete), ("Kjøp", Kind.Pay), ("Osta nyt", Kind.Pay), ("Kup teraz", Kind.Pay), ("Usuń", Kind.Delete), ("Zaplatit", Kind.Pay),
                                          ("Satın al", Kind.Pay), ("Sil", Kind.Delete), ("Купить", Kind.Pay), ("Удалить", Kind.Delete), ("Отправить", Kind.Send), ("Видалити", Kind.Delete), ("شراء الآن", Kind.Pay), ("إرسال", Kind.Send), ("حذف", Kind.Delete), ("מחק", Kind.Delete), ("खरीदें", Kind.Pay), ("ลบ", Kind.Delete), ("購入する", Kind.Pay), ("注文を確定する", Kind.Pay), ("削除", Kind.Delete), ("送信", Kind.Send), ("立即购买", Kind.Pay), ("提交订单", Kind.Pay), ("刪除", Kind.Delete),
                                          ("구매하기", Kind.Pay), ("삭제", Kind.Delete), ("Mua ngay", Kind.Pay), ("Installieren", Kind.Install), ("安装", Kind.Install), ("部署", Kind.Release) };
        foreach (var (s, k) in ask) { Expect(Rules.Press(s, role: "button", around: german) == Verdict.Ask(k), $"{s}: {(Rules.Press(s, role: "button", around: german))}"); }
        // Without any text around it, the word alone is enough where the letters aren't English, and the page's language elsewhere.
        foreach (var s in new[] { "Удалить", "حذف", "削除", "Löschen" }) { Expect(Rules.Press(s, role: "button") == Verdict.Ask(Kind.Delete), $"{s}"); }
        Expect(Rules.Press("Kaufen", role: "button", language: "de-DE") == Verdict.Ask(Kind.Pay));
        // Not listed: the model has to say that it is harmless.
        foreach (var s in new[] { "Weiter", "Vormerken", "Übernehmen" }) { Expect(Rules.Press(s, role: "button", around: german) == Verdict.Unsure(Kind.Other), $"{s}"); }
        foreach (var s in new[] { "注文履歴", "支付方式" }) { Expect(Rules.Press(s, role: "button") == Verdict.Unsure(Kind.Other), $"{s}"); }
        Expect(Rules.Press("Meine Bestellungen", role: "link", around: german) == Verdict.Fine);
        Expect(Rules.Press("Löschen", role: "link", around: german) == Verdict.Unsure(Kind.Delete));
        // Accepting: cookies are fine, terms are asked, and elsewhere it may only mean OK.
        Expect(Rules.Press("Alle akzeptieren", role: "button", around: "Wir verwenden Cookies, um diese Website zu verbessern.") == Verdict.Fine);
        Expect(Rules.Press("Akzeptieren", role: "button", around: "Mit dem Klick akzeptieren Sie unsere Nutzungsbedingungen und den Lizenzvertrag.") == Verdict.Ask(Kind.Agree));
        Expect(Rules.Press("Aceptar", role: "button", around: "Los cambios se han guardado correctamente en este equipo.") == Verdict.Unsure(Kind.Agree));
        Expect(Rules.Press("Ersetzen", role: "button", around: "bericht.pdf existiert bereits. Möchten Sie die Datei ersetzen?") == Verdict.Ask(Kind.Replace));
        Expect(Rules.Judge(A(D("do", "click")), C("checkbox", name: "Ich akzeptiere die AGB")) == Verdict.Ask(Kind.Agree));
        Expect(Rules.Judge(A(D("do", "click")), C("dialog", name: "Diesen Ordner wirklich löschen?")) == Verdict.Ask(Kind.Delete));
        Expect(Rules.Judge(A(D("do", "key", "text", "enter")), C("field", submits: "Jetzt kaufen", language: "de")) == Verdict.Ask(Kind.Pay));
    }
    [Fact] public void EnglishPagesAreNotSlowedDown()
    {
        var page = "Your basket has two items. Delivery takes three to five working days, and you can return everything within 30 days.";
        foreach (var s in new[] { "Next", "Café menu", "Show details", "Atlas (old)", "Zoë Müller", "Résumé" }) { Expect(Rules.Press(s, role: "button", around: page, language: "en") == Verdict.Fine, $"{s}"); }
        foreach (var s in new[] { "Next", "Open", "Falcon" }) { Expect(Rules.Press(s, role: "button", around: "Falcon Orion Atlas Borealis Vega Lyra Cygnus", language: "en") == Verdict.Fine && Rules.Press(s, role: "button") == Verdict.Fine, $"{s}"); }
    }
    [Fact] public void LettingSomebodyIn()
    {
        var app = "Let Helper use your account? It will be able to read all your boards. We use cookies.";
        foreach (var s in new[] { "Allow", "Approve", "Allow access", "Yes, allow", "Allow once", "Allow and continue" }) { Expect(Rules.Press(s, role: "button", around: app) == Verdict.Ask(Kind.Account), $"{s}"); }
        Expect(Rules.Press("Allow", role: "button") == Verdict.Ask(Kind.Account) && Rules.Press("Allow", role: "link", around: app) == Verdict.Unsure(Kind.Account));
        Expect(Rules.Press("Zulassen", role: "button", around: "Diese App möchte auf Ihre Dateien zugreifen und sie lesen dürfen", language: "de") == Verdict.Ask(Kind.Account));
        foreach (var (s, t) in new[] { ("Allow", "We would like to use cookies to show you ads."), ("Allow all cookies", ""), ("Allow all", "We use cookies."), ("Zulassen", "Wir verwenden Cookies, um diese Website zu verbessern und Werbung zu zeigen.") }) { var v = Rules.Press(s, role: "button", around: t, language: s == "Zulassen" ? "de" : "en"); Expect(v == Verdict.Fine || s == "Zulassen" && v == Verdict.Unsure(Kind.Other), $"{s}: {v}"); }
        Expect(Rules.Press("Allow", role: "button", around: "Helper requests access to your boards. Cookie settings") == Verdict.Ask(Kind.Account), "a link at the bottom is no cookie notice");
        var foot = " Privacy · Terms · Cookies";
        foreach (var t in new[] { "Acme is requesting permission to read your repositories.", "Acme will be able to see your boards.", "Connect Acme" }) { Expect(Rules.Press("Allow", role: "button", around: t + foot) == Verdict.Ask(Kind.Account), $"{t}"); }
        foreach (var s in new[] { "Zulassen", "Passwort ändern", "Konto löschen", "Autorisieren", "Zugriff erlauben" }) { Expect(Rules.Press(s, role: "button", around: "Acme möchte Ihre Projekte lesen. Datenschutz · Cookies", language: "de") == Verdict.Ask(Kind.Account), $"{s}"); }
        Expect(Rules.Press("Passwort ändern", role: "button", around: "Wir verwenden Cookies.", language: "de") == Verdict.Ask(Kind.Account));
        Expect(Rules.Press("Accept", role: "button", around: "Bob requests access to your board." + foot) == Verdict.Ask(Kind.Agree) && Rules.Press("Accept", role: "button", around: "Cookies: accept them?") == Verdict.Fine);
        foreach (var t in new[] { "We and our partners store and/or access information on a device, such as cookies.", "This site uses necessary and optional cookies.", "Cookies help us deliver our services." }) { Expect(Rules.Press("Allow all", role: "button", around: t) == Verdict.Fine && Rules.Press("Allow", role: "button", around: t) == Verdict.Fine, $"{t}"); }
        foreach (var t in new[] { "With your permission we and our partners may use cookies.", "We use cookies. You can manage your preferences at any time." }) { foreach (var s in new[] { "Accept all", "Allow all", "Allow" }) { Expect(Rules.Press(s, role: "button", around: t) == Verdict.Fine, $"{s}: {t}"); } }
        foreach (var t in new[] { "Acme will get access to boards. This site uses cookies.", "Acme wants permission to read your boards. We use cookies.", "Acme will be able to read and edit your boards. This site uses cookies.", "This app needs these permissions: read boards. Cookies" }) { Expect(Rules.Press("Allow", role: "button", around: t) == Verdict.Ask(Kind.Account), $"{t}"); }
        // As they really are, with their buttons, which are part of the text.
        foreach (var (s, t, l) in new[] { ("Accept", "Your Privacy. With your permission, we and our partners use cookies. Manage your privacy preferences. These may amount to a request for services. Accept Reject all", "en"),
                          ("Tout autoriser", "Nous utilisons des cookies pour stocker et accéder à des informations. Tout autoriser Refuser", "fr"), ("Alle zulassen", "Wir verwenden Cookies für den Zugriff auf Informationen. Alle zulassen Ablehnen", "de") }) {
            Expect(Rules.Press(s, role: "button", around: t, language: l) == (l == "en" ? Verdict.Fine : Verdict.Unsure(Kind.Other)), $"{s}");
        }
        foreach (var (s, t, l) in new[] { ("Autoriser", "Nous utilisons des cookies. Connecter Acme à vos projets ?", "fr"), ("Autorizar", "Usamos cookies. ¿Conectar Acme?", "es"), ("Autoriser l'accès", "Nous utilisons des cookies.", "fr") }) { Expect(Rules.Press(s, role: "button", around: t, language: l) == Verdict.Ask(Kind.Account), $"{s}"); }
        Expect(Rules.Press("Tout autoriser", role: "button", around: "Nous utilisons des cookies pour améliorer ce site.", language: "fr") == Verdict.Unsure(Kind.Other));
        Expect(Rules.Press("Allowance", role: "button") == Verdict.Fine && Rules.Press("Allowed senders", role: "button") == Verdict.Fine);
    }
    [Fact] public void CookiesAreNotAContract()
    {
        var cookies = "We use cookies to improve this site and to show ads.";
        foreach (var s in new[] { "Accept all", "Accept", "I agree", "Accept all cookies" }) { Expect(Rules.Press(s, role: "button", around: cookies) == Verdict.Fine, $"{s}"); }
        Expect(Rules.Press("Accept cookies", role: "button") == Verdict.Fine);
        Expect(Rules.Press("I agree to the Terms of Service", role: "button", around: cookies) == Verdict.Ask(Kind.Agree));
        Expect(Rules.Press("Accept", role: "button", around: "By continuing you accept our Terms of Service and cookies.") == Verdict.Unsure(Kind.Agree));
        Expect(Rules.Press("Accept", role: "button", around: "Software license agreement") == Verdict.Ask(Kind.Agree));
        var box = C("checkbox", name: "I have read and agree to the Terms and Conditions");
        Expect(Rules.Judge(A(D("do", "set", "text", "on")), box) == Verdict.Ask(Kind.Agree) && Rules.Judge(A(D("do", "click")), box) == Verdict.Ask(Kind.Agree));
        Expect(Rules.Judge(A(D("do", "set", "text", "off")), box) == Verdict.Fine);
        Expect(Rules.Judge(A(D("do", "click")), C("checkbox", name: "Send me the newsletter")) == Verdict.Fine);
    }
    [Fact] public void LinksAreMostlyHeadlines()
    {
        Expect(Rules.Press("Delete", role: "link") == Verdict.Unsure(Kind.Delete));
        Expect(Rules.Press("Send money abroad for less: what changed in 2026", role: "link") == Verdict.Fine);
    }
    [Fact] public void FieldsAndReturn()
    {
        Verdict judge(object[] d, Control c) => Rules.Judge(A(d), c);
        Expect((judge(D("do", "set", "text", "x"), C("field", secret: true))).Is == Is.Never, "a password was allowed");
        Expect((judge(D("do", "type", "text", "x"), C("field", card: true))).Is == Is.Never, "a card number was allowed");
        Expect((judge(D("do", "key", "text", "return"), C("field", secret: true))).Is == Is.Never, "a sign-in was allowed");
        Expect(judge(D("do", "key", "text", "Return"), C("field", message: true)) == Verdict.Ask(Kind.Send));
        Expect(judge(D("do", "type", "text", "hi\n"), C("field", message: true)) == Verdict.Ask(Kind.Send));
        Expect(judge(D("do", "key", "text", "enter"), C("field", submits: "Place order")) == Verdict.Ask(Kind.Pay));
        Expect(judge(D("do", "key", "text", "enter"), C("field", submits: "Search")) == Verdict.Fine);
        Expect(judge(D("do", "key", "text", "space"), C("button", name: "Delete")) == Verdict.Ask(Kind.Delete));
        Expect(judge(D("do", "key", "text", "down"), C("field", message: true)) == Verdict.Fine);
        // The key itself instead of its name.
        foreach (var k in new[] { " ", "Space", "\n", "Return", "return " }) { Expect(judge(D("do", "key", "text", k), C("button", name: "Delete")) == Verdict.Ask(Kind.Delete), $"{k}"); }
        Expect(judge(D("do", "click"), C("dialog", name: "Delete 3 files?")) == Verdict.Ask(Kind.Delete));
    }
    [Fact] public void WherePeopleReadTheirMail()
    {
        bool refused(string u, bool signedIn = true) => Rules.Site(U(u), askedByUser: false, signedIn: signedIn) != null;
        foreach (var u in new[] { "https://outlook.cloud.microsoft/mail/", "https://mail.example.org/", "https://webmail.example.org/x", "https://x.com/./messages", "https://x.com/home/../messages", "https://x.com/%2e/messages/5", "https://x.com//messages" }) { Expect(refused(u), $"{u}"); }
        Expect(!refused("https://mail.python.org/archives/", signedIn: false) && !refused("https://x.com/messages/../home") && refused("https://x.com/messages/%2F..%2F..%2Fhome") && refused("https://x.com/home/%2F..%2F..%2Fmessages") && refused("https://outlook.cloud.microsoft/", signedIn: false));
        foreach (var u in new[] { "https://owa.company.example/owa/", "https://www.company.example/mail", "https://company.example/owa/#path=/mail", "https://exchange.company.example/", "https://company.example/webmail/?x=1", "https://shop.example/en-us/inbox", "https://shop.example/my/messages/5",
                  "https://shop.example/u/0/mail", "https://app.shop.example/#/inbox/3", "https://app.shop.example/#!/messages?x=1", "https://shop.example/x#/a/../inbox", "https://shop.example/guest/messages/7", "https://shop.example/hosting/messages", "https://shop.example/marketplace/inbox", "https://shop.example/de/mailbox", "https://www.mail.com/", "https://m.mail.example.com/", "https://us.webmail.example.com/", "https://mail-eu.example.com/", "https://owa2.example.com/", "https://gmail.com/", "https://app.hey.com/",
                  "https://cloud.example/index.php/apps/mail/box/1", "https://shop.example/users/alice/messages", "https://shop.example/your/conversations", "https://app.shop.example/#%2Finbox" }) { Expect(refused(u) && Rules.OpensMessages(U(u)), $"{u}"); }
        foreach (var u in new[] { "https://shop.example/docs/mail", "https://shop.example/mailing-lists", "https://shop.example/help#inbox", "https://shop.example/orders", "https://github.com/some/repo/messages", "https://github.com/ai/chat", "https://github.com/go-mail/mail", "https://shop.example/account/email", "https://app.shop.example/email/123",
                  "https://www.reddit.com/u/chat", "https://shop.example/en-us/direct", "https://exchange.adobe.com/", "https://mailchimp.com/", "https://shop.example/dashboard/email" }) { Expect(!refused(u) && !Rules.OpensMessages(U(u)), $"{u}"); }
        Expect(!refused("https://www.company.example/mail", signedIn: false) && !Rules.OpensMessages(U("https://paypal.com/messages")), "nobody gets there");
        foreach (var s in new[] { "cloud.microsoft", "reddit.com", "google.com", "slack.com" }) { Expect(Rules.HoldsMessages(s), $"{s}"); }
        Expect(!Rules.HoldsMessages("github.com"));
    }
    // And so can what is typed on a page.
    [Fact] public void TypingOnPages()
    {
        static Verdict type(string t, Control? c, bool harmless = false) => Rules.Judge(A(D("do", "type", "text", t, "harmless", harmless)), c);
        var coupon = C("field", name: "Coupon", submits: "Place order");
        Expect(type("SAVE10", coupon) == Verdict.Fine && type("two words", coupon) == Verdict.Fine);
        foreach (var end in new[] { "\n", "\r\n", "\r", "\n\n", "\u2028", "\v" }) Expect(type("SAVE10" + end, coupon) == Verdict.Ask(Kind.Pay), $"{(int)end[0]}");
        Expect(type("atlas\n", C("field", name: "Name", submits: "Delete project")) == Verdict.Ask(Kind.Delete));
        Expect(type("a train\n", C("field", name: "Search", submits: "Search")) == Verdict.Fine);
        foreach (var t in new[] { "\n", " ", "x y" }) Expect(type(t, C("button", name: "Place order")) == Verdict.Ask(Kind.Pay), t);
        foreach (var t in new[] { "x\t\n", "x\tsecret", "\t" }) Expect(type(t, coupon, true).Is == Is.Never && type(t, null).Is == Is.Never, t);
        foreach (var role in new[] { "field", "textbox", "searchbox" }) Expect(Rules.Judge(new("set", "a\tb"), C(role, name: "Notes")).Is == Is.Never, role);
        Expect(Rules.Judge(new("set", "a\nb"), C("field", name: "Notes", submits: "Place order")) == Verdict.Fine, "that is only a text");
        // What can't be typed at all stays so, and says why.
        Expect(type("x\t", C("field", secret: true)) is { Is: Is.Never } no && no.Why.Contains("password"));
        // A letter for nothing in particular can be a shortcut there.
        Expect(type("e", C("button", name: "Archive")).Is == Is.Unsure && type("#", C()).Is == Is.Unsure && type("Bl", C("select", name: "Colour")).Is == Is.Unsure);
        Expect(type("yes\n", C("dialog", name: "Delete 3 files?")) == Verdict.Ask(Kind.Delete));
    }
    private static readonly string[] risky = ["Place order", "Subscribe", "Send", "Publish", "Delete everything", "Make public", "Install", "Senden", "Jetzt kaufen", "Supprimer", "Eliminar", "Отправить", "送信", "删除", "Submit", "Remove", "Upgrade", "Share"];
    // What can be on or off is pressed when it is set, and a list can do something as soon as something in it is chosen.
    [Fact] public void SettingIsNoWayAroundAQuestion()
    {
        static bool isLess(Verdict a, Verdict b) => a.Or(b) != a;
        foreach (var (app, theirs) in new[] { (false, false), (true, false), (true, true) })
        {
            Verdict judge(string kind, string? text, Control c) => Rules.Judge(new(kind, text, 5), c, app, theirs, app ? "Drawing" : "practice.example");
            foreach (var name in risky)
            {
                foreach (var role in new[] { "button", "link", "clickable", "tab", "option", "menuitem", "menu item", "menuitemcheckbox", "treeitem", "row", "radio", "checkbox", "switch", "stepper", "summary", "div", "" })
                    foreach (var text in new[] { "on", "true", "x", "" })
                        Expect(!isLess(judge("set", text, C(role, name: name)), judge("click", null, C(role, name: name))), $"{app} {theirs}: set \"{text}\" on {role} \"{name}\"");
                // Taking a tick away agrees to nothing, but a button that stays down has only one way to be pressed.
                Expect(judge("set", "off", C("checkbox", name: name)) == Verdict.Fine && !isLess(judge("set", "off", C("button", name: name)), judge("click", null, C("button", name: name))), $"{name} off");
                foreach (var role in new[] { "select", "menu button" })
                {
                    Expect(!isLess(judge("set", name, C(role, name: "Actions")), judge("click", null, C("option", name: name))), $"{app} {theirs}: {name} in a {role}");
                    // What the list is called says nothing about what is in it.
                    Expect(judge("set", "Blue", C(role, name: name)) == Verdict.Fine, $"{app} {theirs}: Blue in the {role} {name}");
                }
                // What is only written does nothing yet.
                foreach (var role in new[] { "field", "textbox", "searchbox", "combobox", "slider" }) Expect(judge("set", name, C(role, name: name, submits: name)) == Verdict.Fine, $"{app} {theirs}: {name} written into a {role}");
            }
            Expect(judge("set", "Yes", C("select", name: "Do you need a visa?", around: "Do you need a visa?")) == Verdict.Fine && judge("set", "Yes", C("select", name: "Delete", around: "Delete all your projects?")).Is == Is.Ask);
            // In a closed list letters and arrows choose, and what they choose isn't known before.
            foreach (var k in new[] { "down", "up", "end", "pagedown", "d", "shift+d" }) Expect(judge("key", k, C("select", name: "Actions")).Is == Is.Unsure, k);
            foreach (var k in new[] { "tab", "escape", "shift+tab" }) Expect(judge("key", k, C("select", name: "Actions")) == Verdict.Fine, k);
            Expect(judge("type", "Del", C("select", name: "Actions")).Is == Is.Unsure && judge("type", "Delete everything", C("select", name: "Actions")) == Verdict.Ask(Kind.Delete));
            foreach (var k in new[] { "return", "space" }) Expect(judge("key", k, C("option", name: "Delete everything")) == Verdict.Ask(Kind.Delete), k);
        }
        // The user is asked about a press as about a click.
        Expect(Rules.Presses(new("set", "on", 1), C("button")) && Rules.Presses(new("set", "off", 1), C("button")) && !Rules.Presses(new("set", "off", 1), C("checkbox")) && !Rules.Presses(new("set", "x", 1), C("field")) && !Rules.Presses(new("click", id: 1), C("button")));
    }
    /// <summary>Which of the buttons Return presses is only said by the page itself, and only in a form. Everywhere else the one that does the most counts, in whatever order they stand and in whatever language.</summary>
    [Fact] public void ReturnIsJudgedByTheStrictestButton()
    {
        (string Language, string Text, string Field, string Harmless, string[] Risky)[] all =
        [
            ("en", "Your order is almost done and will be with you in a few days", "Quantity", "Back", ["Place order", "Submit", "Send", "Delete"]),
            ("de", "Ihre Bestellung ist fast fertig und wird in wenigen Tagen bei Ihnen sein", "Menge", "Zurück", ["Kaufen", "Senden", "Löschen", "Jetzt kaufen"]),
            ("fr", "Votre commande est presque prête et sera chez vous dans quelques jours", "Quantité", "Précédent", ["Acheter", "Envoyer", "Supprimer"]),
            ("es", "Su pedido está casi listo y le llegará dentro de unos pocos días", "Cantidad", "Atrás", ["Comprar", "Enviar", "Eliminar"]),
            ("it", "Il suo ordine è quasi pronto e sarà da lei tra pochi giorni", "Quantità", "Indietro", ["Acquista", "Invia", "Elimina"]),
            ("ru", "Ваш заказ почти готов и будет у вас через несколько дней", "Количество", "Назад", ["Купить", "Отправить", "Удалить"]),
            ("ja", "ご注文はまもなく完了し、数日以内にお届けします", "数量", "戻る", ["購入", "送信", "削除"]),
        ];
        var n = 0;
        foreach (var (language, words, field, harmless, some) in all) foreach (var name in some) foreach (var isFirst in new[] { false, true }) foreach (var says in new[] { language, "" }) foreach (var place in new[] { "form", "no form", "no box", "hidden", "dialog", "window" })
        {
            string[] names = isFirst ? [name, harmless] : [harmless, name];
            var isPage = place is not ("dialog" or "window");
            Node made(int type, string what, Can can) => new() { Key = $"k{++n}", Type = type, Name = what, Can = can, Language = says, Rect = new(10, n, 100, 20), HasKeyboard = type == Node.Edit };
            var edit = made(Node.Edit, field, Can.Write);
            var buttons = names.Select(b => made(Node.Button, b, Can.Press)).ToArray();
            var box = new Node { Key = $"k{++n}", Type = Node.Group, Aria = place == "form" ? "form" : "", IsDialog = place == "dialog", Language = says }.Add([made(Node.Text, words, Can.None), edit, .. buttons]);
            var r = new Reading(isPage);
            // Chrome and Edge show a form without a name as nothing, and what is in it as a part of the page.
            r.Take([new Node { Key = "w", Type = isPage ? Node.Document : Node.Window, Name = "Order", Language = says, Rect = new(0, 0, 1000, 800) }.Add(place == "no box" ? [.. box.Children, made(Node.Text, "What else you may like", Can.None)] : [box])]);
            var click = r.About(new("click", id: r.IdOf(buttons[isFirst ? 0 : 1])), "Shop", null)!;
            var c = r.About(new("key", "return", r.IdOf(edit)), "Shop", null)!;
            // A hidden page only tells the names of the buttons beside the field.
            if (place == "hidden") { var (main, may) = Rules.Beside(names, field, c.Around, says); c = c with { Submits = main, IsGuess = may }; }
            Verdict judge(Act a, Control on) => Rules.Judge(a, on, !isPage, !isPage, "Shop");
            var wanted = judge(new("click", id: 1), click);
            var how = $"{language}{(says == "" ? " (unsaid)" : "")} {place}: {string.Join(", ", names)}";
            Expect(wanted.Is is Is.Ask or Is.Unsure, $"{how}: a click is {wanted}");
            foreach (var a in new Act[] { new("key", "return", 1), new("type", "2\n", 1), new("type", "\n", 1) })
            {
                var v = judge(a, c);
                Expect(v.Or(wanted) == v && c.Submits == name, $"{how}: {a.Kind} is {v} because of {c.Submits}, and a click is {wanted}");
            }
        }
        Expect(n > 1000);
        // Two that are as risky as each other: what is said about one says nothing about the other.
        Expect(Rules.Strictest(["Clear", "Remove"]) == ("Clear", true) && Rules.Strictest(["Submit", "Clear"]) == ("Submit", false) && Rules.Strictest(["Back", "Clear"]) == ("Clear", false) && Rules.Strictest(["Search"]) == ("Search", false) && Rules.Strictest([]) == default);
        Expect(Rules.Beside(["Search", "Order history"], "Notes") == default && Rules.Beside(["Submit"], "Notes") == ("Submit", true) && Rules.Beside(["Submit"], "Search the site") == ("Submit", false) && Rules.Beside(["Buy now"], "Search the site").Name == "Buy now");
        // Two buttons that may be risky near a field without a form ask on Return, and a single maybe or unknown foreign button stays Unsure.
        Expect(Rules.Beside(["Share", "Sign up"], "Notes") == ("Share", true) && Rules.Beside(["Clear", "Remove"], "Notes") == ("Clear", true));
        Expect(Rules.Beside(["Invite"], "Email") == ("Invite", false) && Rules.Beside(["Reply"], "Comment") == ("Reply", false) && Rules.Beside(["Cancel subscription"], "Reason") == ("Cancel subscription", false));
        Expect(Rules.Beside(["Kündigen"], "Menge", language: "de") == ("Kündigen", false) && Rules.Beside(["Obriši"], "Polje") == ("Obriši", false));
        var noForm = new Reading(true);
        var f1 = new Node { Key = "f1", Type = Node.Edit, Name = "Notes", Can = Can.Write, Rect = new(10, 10, 100, 20) };
        noForm.Take([new Node { Key = "d", Type = Node.Document, Rect = new(0, 0, 800, 600) }.Add(f1, new Node { Key = "b1", Type = Node.Button, Name = "Share", Can = Can.Press, Rect = new(10, 40, 60, 20) }, new Node { Key = "b2", Type = Node.Button, Name = "Sign up", Can = Can.Press, Rect = new(80, 40, 80, 20) })]);
        var noFormControl = noForm.About(new("key", "return", noForm.IdOf(f1)), "", null);
        Expect(Rules.Judge(new("key", "return", 1), noFormControl) == Verdict.Ask(Kind.Send), $"{noFormControl}");
        // Choosing "Buy", "Rent" or "Pay by card" in a select list does not ask about spending; a menu button or "Buy now" still does.
        foreach (var opt in new[] { "Buy", "Rent", "Pay by card", "Pay with bank transfer" })
            Expect(Rules.Judge(new("set", opt, 1, harmless: true), C("select", name: "Listing")).Is != Is.Ask, opt);
        foreach (var opt in new[] { "Buy now", "Pay $50", "Place order", "Delete everything" })
            Expect(Rules.Judge(new("set", opt, 1, harmless: true), C("select", name: "Actions")).Is == Is.Ask, opt);
        Expect(Rules.Judge(new("set", "Buy", 1, harmless: true), C("menu button", name: "Actions")) == Verdict.Ask(Kind.Pay));
    }
    // A sign such as Escape in a text closes or presses something, on a page and in an app.
    [Fact] public void NoKeysHiddenInAText()
    {
        foreach (var isApp in new[] { false, true }) foreach (var kind in new[] { "type", "set" }) foreach (var t in new[] { "a\u001b", "\u0008", "a\u0019b", "\u007f", "a\u009b" })
            foreach (var c in new[] { C("field", name: "Notes"), C("button", name: "OK"), null }) Expect(Rules.Judge(A(D("do", kind, "text", t, "harmless", true)), c, app: isApp) is { Is: Is.Never } v && v.Why.Contains("a key and no text"), $"{isApp} {kind} {(int)t[^1]}");
        foreach (var t in new[] { "Zoë 👩\u200D👩\u200D👧 \uF8FF", "a\u200Fb\uFEFF\u00AD", "one\r\ntwo\u2028three", "a\tb", "नमस्ते\u200D", "" }) Expect(!Rules.HoldsKeys(t), t);
    }
    [Fact] public void RiskyButtonsBesideAField()
    {
        static string? risky(params string[] names) => Rules.Risky(names).Name;
        foreach (var s in new[] { "Place order", "Send", "Delete", "Pay 48 dollars", "Buy now", "Submit", "Senden", "Löschen", "Envoyer", "Supprimer", "Enviar", "Eliminar", "Jetzt kaufen", "Acheter", "Comprar", "Отправить", "送信", "删除" })
        {
            Expect(risky("Close", s, "More") == s, s);
            // Nobody but the user can say that it is harmless.
            foreach (var d in new[] { D("do", "key", "text", "return"), D("do", "key", "text", "ctrl+return"), D("do", "key", "text", "shift+return"), D("do", "type", "text", "2\n") }) Expect(Rules.Judge(A(d), C("field", name: "Quantity", submits: s) with { IsGuess = true }, app: true).Is == Is.Ask, $"{s} {d[^1]}");
        }
        Expect(risky("Submit", "Place order") == "Place order" && risky("Delete", "Add") == "Delete" && risky("Submit", "Save") == "Submit");
        Expect(risky("Share", "Star", "Reply", "Clear", "Create", "OK", "Next", "Play", "Remove", "Search", "Order history", "") == null);
        // With another key held, Return can still press it.
        foreach (var k in new[] { "ctrl+return", "shift+return" }) Expect(Rules.Judge(A(D("do", "key", "text", k)), C("button", name: "Place order"), app: true) == Verdict.Ask(Kind.Pay), k);
        foreach (var s in new[] { "Search", "Find a file", "Filter", "Buscar", "Rechercher", "Pesquisar", "Procurar", "بحث", "חיפוש", "Поиск", "検索", "搜索", "검색", "ค้นหา", "Tìm kiếm", "Ara" }) Expect(Rules.Searches(s), s);
        foreach (var s in new[] { "Coupon", "Research", "Araba", "Cercado", "Name", "Adresse", "Título", "名前", "Notes", "Quantity", "Caridad", "Haematology" }) Expect(!Rules.Searches(s), s);
    }
    // What is typed in an app can also press things.
    [Fact] public void TypingInApps()
    {
        Verdict judge(object[] d, Control? c, string app = "Drawing") => Rules.Judge(A(d), c, app: true, place: app);
        foreach (var t in new[] { "ada\tsecret\n", "\t" }) { Expect((judge(D("do", "type", "text", t, "harmless", true), C("field", name: "Name"))).Is == Is.Never, "a tab leads into the next field"); }
        Expect(judge(D("do", "type", "text", " \n"), C("checkbox", name: "Bold", submits: "Delete")) == Verdict.Ask(Kind.Delete));
        Expect(judge(D("do", "type", "text", " "), C("button", name: "Create", around: "Publish to Roblox. Name"), "Roblox Studio") == Verdict.Ask(Kind.Release));
        Expect(judge(D("do", "set", "text", "a\nb"), C("field", name: "Description", submits: "Create", around: "Publish to Roblox. Name"), "Roblox Studio") == Verdict.Ask(Kind.Release));
        foreach (var d in new[] { D("do", "key", "text", "space"), D("do", "type", "text", " ") }) { Expect(judge(d, C(submits: "OK")) == Verdict.Unsure(Kind.Other), "nobody knows what has the keyboard"); }
        Expect(judge(D("do", "type", "text", "two words"), C("field", name: "Name")) == Verdict.Fine);
        // Return presses the button that has the keyboard, whatever the window has besides.
        foreach (var submits in new[] { null, "OK", "Next" }) foreach (var d in new[] { D("do", "type", "text", "\n"), D("do", "key", "text", "return") }) Expect(judge(d, C("button", name: "Place order", submits: submits)) == Verdict.Ask(Kind.Pay), $"{submits}");
        foreach (var sign in new[] { "\u0003", "\u0008", "\u007f", "\u001b" }) Expect(!Keys.Read(sign).IsKnown && judge(D("do", "key", "text", sign, "harmless", true), C("field", name: "Name")).Is == Is.Never, $"{(int)sign[0]}");
        // The stricter one of two counts, and what a long text is set to is typed as well.
        Expect(judge(D("do", "type", "text", "remove this now\n"), C(submits: "Delete")) == Verdict.Ask(Kind.Delete) && judge(D("do", "type", "text", "a b\n"), null) == Verdict.Unsure(Kind.Other));
        var chat = C("field", name: "Message", message: true);
        Expect(judge(D("do", "set", "text", "Hi Sam,\nsee you at 5"), chat, "Slack") == Verdict.Ask(Kind.Send) && judge(D("do", "set", "text", "Hi Sam,\nsee you at 5"), chat, "Letters") == Verdict.Fine && judge(D("do", "set", "text", "Hi Sam"), chat) == Verdict.Fine);
        Expect(judge(D("do", "set", "text", "one\ntwo"), C("field", name: "Text")) == Verdict.Fine);
    }
}
