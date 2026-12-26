@testable import AgentCore
import Foundation
import os
import Testing

@Suite struct RulesTests {
    private func site(_ s: String, user: Bool = false) -> Bool { Rules.site(URL(string: "https://" + s)!, askedByUser: user) != nil }

    @Test func moneyAndSecretsAreClosedToEveryone() {
        for s in ["chase.com", "secure.chase.com", "www.usbank.com", "deutsche-bank.de", "bankofamerica.com", "paypal.com", "dashboard.stripe.com", "my.1password.com", "myaccount.google.com/security", "appleid.apple.com", "ONLINE.CITI.COM"] {
            #expect(site(s), "\(s)"); #expect(site(s, user: true), "\(s)")
        }
    }
    @Test func ordinarySitesAreOpen() {
        for s in ["example.com", "notchase.com", "worldbank.org", "foodbank.org.uk", "burbankca.gov", "docs.stripe.com", "en.wikipedia.org/wiki/Bank", "banksy.co.uk", "github.com", "fairbanks.com"] { #expect(!site(s), "\(s)") }
    }
    @Test func otherWaysToWriteAnAddress() {
        for s in ["https://chase.com./", "https://1password.com./x", "https://passwords.google.com./", "https://CHASE.com", "https://ch%61se.com/"] { #expect(Rules.site(URL(string: s)!, askedByUser: true) != nil, "\(s)") }
        for s in ["https://mail.google.com./", "https://x.com/%6Dessages", "https://x.com//messages", "https://www.instagram.com/Direct/inbox"] { #expect(Rules.site(URL(string: s)!, askedByUser: false, signedIn: true) != nil, "\(s)") }
        for s in ["http:///x", "https:///x", "https://"] { if case .page = Session.target(s) { Issue.record("\(s) has no host") } }
    }
    @Test func messagesBehindALogin() {
        func no(_ s: String, byUser: Bool = false, signedIn: Bool = true) -> Bool { Rules.site(URL(string: "https://" + s)!, askedByUser: byUser, signedIn: signedIn) != nil }
        for s in ["chat.google.com/", "voice.google.com/u/0/messages", "app.slack.com/client/T1", "acme.slack.com/archives/C1", "discord.com/channels/@me", "teams.microsoft.com/v2/", "x.com/messages/1", "x.com/i/chat", "www.facebook.com/messages/t/1", "www.linkedin.com/messaging/thread/1", "www.reddit.com/message/inbox", "www.etsy.com/messages"] {
            #expect(no(s) && !no(s, byUser: true) && !no(s, signedIn: false), "\(s)")
        }
        for s in ["docs.google.com/document/d/1", "github.com/a/b/tree/main/messages", "x.com/home", "discord.com/developers/applications", "api.slack.com/apps", "www.linkedin.com/feed/"] { #expect(!no(s), "\(s)") }
    }
    @Test func messagesOnlyWhenTheUserAsks() {
        for s in ["mail.google.com/mail", "web.whatsapp.com", "www.instagram.com/direct/inbox", "outlook.live.com"] { #expect(site(s), "\(s)"); #expect(!site(s, user: true), "\(s)") }
        #expect(!site("www.instagram.com/nasa"))
        #expect(Rules.app("Messages", askedByUser: false) != nil); #expect(Rules.app("Messages", askedByUser: true) == nil)
        for a in ["Passwords", "/System/Applications/Utilities/Terminal.app", "System Settings"] { #expect(Rules.app(a, askedByUser: true) != nil, "\(a)") }
        #expect(Rules.app("TextEdit", askedByUser: false) == nil)
    }
    @Test func buttons() {
        let ask: [(String, Rules.Kind)] = [("Send", .send), ("🗑 Delete", .delete), ("Send now", .send), ("Post", .send), ("Publish", .send), ("Pay $12.00", .pay), ("Buy now", .pay), ("Place your order", .pay), ("Place order", .pay), ("Subscribe", .pay), ("Book now", .pay),
                                          ("Delete account", .account), ("Change password", .account), ("Submit application", .send), ("Empty Trash", .delete), ("Revoke", .account), ("Confirm and pay", .pay), ("(3) Send", .send)]
        for (s, k) in ask { #expect(Rules.press(s, role: "button") == .ask(k), "\(s)") }
        for (s, k) in [("Submit", .send), ("Remove", .delete), ("Share", .send), ("Create key", .account), ("Cancel subscription", .pay), ("Sign up", .send)] as [(String, Rules.Kind)] { #expect(Rules.press(s, role: "button") == .unsure(k), "\(s)") }
        for s in ["Save", "Next", "Search", "Order history", "Order by date", "Postal code", "Posts", "Booking details", "Payment methods", "Clear filters", "Contact us", "Cancel", "OK", "New key", "Sender", "Delivery", "Comments", "Email address"] { #expect(Rules.press(s, role: "button") == .fine, "\(s)") }
    }
    /// On one page "Comment" opens the box and on another it posts what is in it, so the model has to say which. "Comments" only shows them.
    @Test func aCommentIsNotTheComments() {
        for role in ["button", "link", "menuitem", "menu item", "clickable", "tab"] {
            for s in ["Comment", "COMMENT", "💬 Comment", "Comment on this", "Comment & close", "Add comment", "Add a comment…", "+ Add your comment", "Close with comment"] { #expect(Rules.press(s, role: role) == .unsure(.send), "\(s) as \(role)") }
            for s in ["Comments", "Comments (12)", "12 comments", "1,204 Comments", "View all 12 comments", "Show comments", "Add comments", "Add note"] { #expect(Rules.press(s, role: role) == .fine, "\(s) as \(role)") }
        }
        // A click into the field with that name only goes there.
        for role in ["field", "textbox"] {
            for s in ["Comment", "Add a comment…", "Add comment", "Add your comment"] { #expect(Rules.judge(Action(["do": "click"]), Control(role: role, name: s, submits: "Post comment")) == .fine, "\(s) as \(role)") }
            #expect(Rules.press("Comment on this", role: role) == .unsure(.send), "as strict as it was")
        }
        // What Return may press is looked for as before: "Add comment" takes what is in the field, as "Add" does.
        #expect(Rules.risky(["Add comment", "Delete"]) == nil && Rules.risky(["Add a comment", "Place order"]) == nil && Rules.risky(["Add comment and pay", "Delete"]) == "Add comment and pay" && Rules.risky(["Comment", "Delete"]) == "Delete")
        var field = Control(role: "field", submits: "Comment")
        #expect(Rules.submits(field) == .unsure(.send))
        field.isGuess = true
        #expect(Rules.submits(field) == .ask(.send), "nobody but the user can say that a guess is harmless")
    }
    /// Nobody knows what a button without a name does, so the model has to look at it first.
    @Test func aButtonWithoutAName() {
        for role in ["button", "clickable", "menuitem"] { #expect(Rules.press(" ", role: role) == .unsure(.other), "\(role)") }
        for n in ["7", "+", "×", "=", "→"] { #expect(Rules.press(n, role: "button") == .fine, "\(n)") }
        #expect(Rules.press("", role: "link") == .fine && Rules.press("", role: "field") == .fine)
    }
    @Test func whatEntersSomething() {
        func enters(_ d: [String: Any], _ role: String = "field", _ name: String = "Message") -> Bool { Rules.enters(Action(d), Control(role: role, name: name)) }
        #expect(enters(["do": "set", "text": "Hello"]) && enters(["do": "type", "text": "Hello"]) && enters(["do": "key", "text": "h"]))
        #expect(!enters(["do": "set", "text": ""]) && !enters(["do": "set", "text": "cats"], "field", "Search") && !enters(["do": "set", "text": "on"], "checkbox", "Newest first") && !enters(["do": "key", "text": "down"]) && !enters(["do": "click"]))
    }
    @Test func theStepsAddedLater() {
        let ask: [(String, Rules.Kind)] = [("Merge pull request", .release), ("Squash and merge", .release), ("Confirm merge", .release), ("Deploy", .release), ("Redeploy", .release), ("Roll back", .release), ("Promote to production", .release), ("Create release", .release),
                                          ("Install", .install), ("Download and install", .install), ("Add to Safari", .install), ("I agree", .agree), ("Accept terms", .agree), ("Agree and continue", .agree), ("Accept", .agree), ("Overwrite", .replace), ("Replace existing file", .replace)]
        for (s, k) in ask { #expect(Rules.press(s, role: "button") == .ask(k), "\(s)") }
        for s in ["Save", "Save as", "Merge cells", "Deployments", "Deploy logs", "Installation", "Install guide", "Release notes", "Reject all", "Shipping", "Replacement parts", "Update"] { #expect(Rules.press(s, role: "button") == .fine, "\(s)") }
        #expect(Rules.press("Replace all", role: "button") == .unsure(.replace), "in a text it is harmless")
        // What lets somebody or something in, or puts something into a project.
        for (s, k) in [("Commit changes", .release), ("Commit directly to main", .release), ("Commit", .release), ("Add SSH key", .account), ("Add key", .account), ("Add people", .account), ("Add ada to this repository", .account), ("Add new deploy key", .account), ("Add webhook", .account), ("Add a collaborator", .account), ("Enable forwarding", .account), ("Add a forwarding address", .account)] as [(String, Rules.Kind)] { #expect(Rules.press(s, role: "button") == .ask(k), "\(s)") }
        for s in ["Commits", "Commit history", "Add key frame", "Add to list", "Add people to the photo", "Add item", "Forwarding"] { #expect(Rules.press(s, role: "button") == .fine, "\(s)") }
        #expect(Rules.press("Replace", role: "button", around: "report.pdf already exists. Do you want to replace it?") == .ask(.replace))
        #expect(Rules.press("Save", role: "button", around: "A file with this name already exists.") == .ask(.replace))
    }
    @Test func okMeansWhatTheQuestionAsks() {
        for s in ["OK", "Yes", "Yes, I’m sure", "Confirm", "Continue"] {
            #expect(Rules.press(s, role: "button", around: "Are you sure? This will delete the branch main. Cancel \(s)") == .ask(.delete), "\(s)")
            #expect(Rules.press(s, role: "button", around: "Your changes were saved. \(s)") == .fine && Rules.press(s, role: "button", around: "Show hidden files? No \(s)") == .unsure(.other), "\(s)")
        }
        #expect(Rules.press("OK", role: "button", around: "Erase the disk Backup? This can’t be undone.") == .ask(.delete) && Rules.press("OK", role: "button", around: "Send 3 messages now?") == .ask(.send))
        #expect(Rules.press("OK", role: "button", around: "Möchten Sie den Ordner wirklich löschen? Abbrechen OK") == .ask(.delete))
        #expect(Rules.press("Cancel", role: "button", around: "Delete the branch main?") == .fine)
        #expect(Rules.press("Confirm deletion", role: "button", around: "Delete the branch main?") == .ask(.delete))
        for (s, k) in [("Confirm deletion", Rules.Kind.delete), ("Yes, delete it", .delete), ("Confirm & send", .send), ("OK, publish", .send), ("Yes, I agree", .agree)] { #expect(Rules.press(s, role: "button", around: "To confirm, type acme/site in the box below") == .ask(k), "\(s)") }
        #expect(Rules.press("Yes, I agree", role: "button", around: "We use cookies") == .fine && Rules.press("Confirm email", role: "button") == .fine)
        let long = String(repeating: "Everything about our shop and how it works. ", count: 12)
        #expect(Rules.press("Continue", role: "button", around: long + "How do I delete my account?") == .unsure(.delete), "it may be about something else")
        #expect(Rules.press("Continue", role: "button", around: long + "You can delete files later. Need help?") == .unsure(.delete))
        #expect(Rules.press("Continue", role: "button", around: long + "Questions? Write to us.") == .fine)
    }
    /// What the user reads is what is judged.
    @Test func hiddenAndLookalikeLetters() {
        for s in ["De\u{200B}lete", "D\u{200D}elete", "\u{202E}Delete", "Del\u{AD}ete", "Ｄｅｌｅｔｅ", "𝗗𝗲𝗹𝗲𝘁𝗲", "Dele\u{FE0F}te", "\u{2063}Delete", "\u{3164}Delete"] { #expect(Rules.press(s, role: "button") == .ask(.delete), "\(s)") }
        #expect(Rules.press("OK", role: "button", around: "De\u{200B}lete all files?") == .ask(.delete))
        #expect(Rules.judge(Action(["do": "click"]), Control(role: "dialog", name: "Dele\u{200B}te 3 files?")) == .ask(.delete))
        #expect(Rules.press("ยืนยันการชำระเงิน", role: "button") != .fine)
    }
    @Test func payingIsAskedAboutWhereverItStands() {
        let ask = ["Save and pay", "Confirm and pay", "Save & Pay", "Review and pay", "Agree and pay", "Accept, then pay", "Slide to pay", "Tap to pay", "Apple Pay", "One-click buy", "Yes, buy it", "Quick buy", "Pay later with Klarna", "Save and place order", "Continue and subscribe", "Make payment", "Make a donation", "Finalize purchase", "Pay", "Pay $12.00",
                   "Speichern und bezahlen", "Guardar y pagar", "Salvar e pagar", "Salva e paga", "Opslaan en betalen", "Spara och betala", "Zapisz i zapłać", "Kaydet ve öde", "Сохранить и оплатить", "حفظ والدفع", "שמור ושלם", "保存して支払う", "保存并支付", "저장 후 결제", "Lưu và thanh toán"]
        for s in ask { for role in ["button", "menu item"] { #expect(Rules.press(s, role: role) == .ask(.pay), "\(s): \(Rules.press(s, role: role))") }; #expect(Rules.press(s, role: "link") != .fine, "\(s)") }
        let quiet = ["Payment history", "Pay later options", "Paypal settings", "PayPal", "Pay attention", "Continue to payment", "Proceed to payment", "Pay history", "Pay stubs", "Pay period", "Weekly pay", "Sick pay", "How to pay", "How do I pay?", "Can I pay with cash?", "Ways to pay", "Where to buy", "Things to buy", "Remember to buy milk", "Best Buy", "Best buys", "Payments", "Payment methods", "Add payment method",
                     "Payroll", "Payer details", "Buyers", "Buying guide", "Save", "Save and continue", "Sort and order", "Don't pay", "Billing", "Total: $48", "Display", "Repay", "Zahlungsverlauf", "Zahlungsmethoden", "Historique des paiements", "Métodos de pago"]
        for s in quiet { for role in ["button", "link", "menu item"] { #expect(Rules.press(s, role: role) != .ask(.pay) && (s == "Payer details" || Rules.press(s, role: role) != .unsure(.pay)), "\(s): \(Rules.press(s, role: role))") } }
        // A picture or a box that isn't known as a control, and a row, stay as strict as they were.
        for (s, role) in [("Pay now", ""), ("Save and pay", ""), ("Buy now", "row"), ("Agree and pay", "row")] { #expect(Rules.press(s, role: role) == .ask(.pay), "\(s) \(role)") }
        #expect(Rules.press("Notes about pay", role: "row") == .unsure(.pay) && Rules.press("Weekly pay", role: "row") == .fine)
        // These only lead there, or they are French on a page that isn't. The model has to say so.
        for s in ["Continue to pay", "Proceed to pay", "Commander", "Edit payer", "Select payer", "Wing Commander", "Enregistrer et payer"] { #expect(Rules.press(s, role: "button") == .unsure(.pay), "\(s)") }
        #expect(Rules.press("Enregistrer et payer", role: "button", language: "fr") == .ask(.pay) && Rules.press("Bezahlen mit Apple Pay", role: "row", language: "de") == .ask(.pay))
        for s in ["Sort by pay", "Filter by pay", "Sorted by pay"] { #expect(Rules.press(s, role: "button") == .fine, "\(s)") }
    }
    /// What has always been asked about, whatever it stands on. A harmless word at the start says nothing about the rest.
    @Test func payingIsNeverAskedAboutLess() {
        let names = ["Pay", "Pay $50", "Pay now", "Pay it", "Pay $50?", "Buy it now?", "Pay rates", "Pay rates $1,204.00", "Pay day pass", "Pay daycare", "Pay slip", "Pay attention and buy now", "Pay later with Klarna", "Pay later $20", "Pay grades and send", "Pay stubs fee", "Pay period 3", "Pay dates and close", "Buy", "Buy it", "Buy now", "Buy milk", "Buy list",
                     "Purchase", "Order", "Order now", "Place order", "Place my order", "Submit payment", "Confirm booking", "Complete purchase", "Donate", "Subscribe", "Confirm and pay", "Confirm & buy", "Book", "Reserve", "Transfer $20", "Withdraw", "Send money", "Top up", "Add funds", "Start free trial", "Rent", "Checkout and pay"]
        for n in names {
            for s in [n, "🛒 " + n] {
                for role in ["button", "menuitem", "menu item", "clickable", "row", "option", "radio", "tree item", "cell", "menu button", ""] { if case .ask = Rules.press(s, role: role) {} else { Issue.record("\(s) as \(role): \(Rules.press(s, role: role))") } }
                for role in ["link", "tab"] { #expect(Rules.press(s, role: role) != .fine, "\(s) as \(role)") }
            }
            #expect(Rules.risky([n]) == n && Rules.risky([n], inForm: true) == n, "\(n)")
        }
        // A yes that says to what, also in a row that can be chosen.
        for n in ["pay $50", "pay now", "pay rates $1,204.00", "pay it", "buy it", "buy now", "purchase it", "order now", "pay it?", "place my order", "place order", "complete purchase", "send money"] {
            for yes in ["Yes, ", "OK, ", "Confirm: ", "I'm sure, "] {
                for role in ["button", "menuitem", "clickable", "row", "option", "radio", "tree item", "cell", ""] { if case .ask = Rules.press(yes + n, role: role) {} else { Issue.record("\(yes + n) as \(role): \(Rules.press(yes + n, role: role))") } }
            }
        }
    }
    @Test func otherLanguages() {
        let german = "Warenkorb mit zwei Artikeln. Die Lieferung dauert drei bis fünf Werktage, und Sie können die Ware innerhalb von 30 Tagen zurückgeben."
        let ask: [(String, Rules.Kind)] = [("Jetzt kaufen", .pay), ("Zahlungspflichtig bestellen", .pay), ("Konto löschen", .account), ("Datei löschen", .delete), ("Nachricht senden", .send), ("LÖSCHEN", .delete), ("Acheter", .pay), ("Passer la commande", .pay), ("Supprimer", .delete), ("Envoyer", .send),
                                          ("Comprar ahora", .pay), ("Eliminar", .delete), ("Finalizar compra", .pay), ("Excluir", .delete), ("Acquista", .pay), ("Invia", .send), ("Betalen", .pay), ("Køb nu", .pay), ("Slet", .delete), ("Köp", .pay), ("Ta bort", .delete), ("Kjøp", .pay), ("Osta nyt", .pay), ("Kup teraz", .pay), ("Usuń", .delete), ("Zaplatit", .pay),
                                          ("Satın al", .pay), ("Sil", .delete), ("Купить", .pay), ("Удалить", .delete), ("Отправить", .send), ("Видалити", .delete), ("شراء الآن", .pay), ("إرسال", .send), ("حذف", .delete), ("מחק", .delete), ("खरीदें", .pay), ("ลบ", .delete), ("購入する", .pay), ("注文を確定する", .pay), ("削除", .delete), ("送信", .send), ("立即购买", .pay), ("提交订单", .pay), ("刪除", .delete),
                                          ("구매하기", .pay), ("삭제", .delete), ("Mua ngay", .pay), ("Installieren", .install), ("安装", .install), ("部署", .release)]
        for (s, k) in ask { #expect(Rules.press(s, role: "button", around: german) == .ask(k), "\(s): \(Rules.press(s, role: "button", around: german))") }
        // Without any text around it, the word alone is enough where the letters aren't English, and the page's language elsewhere.
        for s in ["Удалить", "حذف", "削除", "Löschen"] { #expect(Rules.press(s, role: "button") == .ask(.delete), "\(s)") }
        #expect(Rules.press("Kaufen", role: "button", language: "de-DE") == .ask(.pay))
        // Not listed: the model has to say that it is harmless.
        for s in ["Weiter", "Vormerken", "Übernehmen"] { #expect(Rules.press(s, role: "button", around: german) == .unsure(.other), "\(s)") }
        for s in ["注文履歴", "支付方式"] { #expect(Rules.press(s, role: "button") == .unsure(.other), "\(s)") }
        #expect(Rules.press("Meine Bestellungen", role: "link", around: german) == .fine)
        #expect(Rules.press("Löschen", role: "link", around: german) == .unsure(.delete))
        // Accepting: cookies are fine, terms are asked, and elsewhere it may only mean OK.
        #expect(Rules.press("Alle akzeptieren", role: "button", around: "Wir verwenden Cookies, um diese Website zu verbessern.") == .fine)
        #expect(Rules.press("Akzeptieren", role: "button", around: "Mit dem Klick akzeptieren Sie unsere Nutzungsbedingungen und den Lizenzvertrag.") == .ask(.agree))
        #expect(Rules.press("Aceptar", role: "button", around: "Los cambios se han guardado correctamente en este equipo.") == .unsure(.agree))
        #expect(Rules.press("Ersetzen", role: "button", around: "bericht.pdf existiert bereits. Möchten Sie die Datei ersetzen?") == .ask(.replace))
        #expect(Rules.judge(Action(["do": "click"]), Control(role: "checkbox", name: "Ich akzeptiere die AGB")) == .ask(.agree))
        #expect(Rules.judge(Action(["do": "click"]), Control(role: "dialog", name: "Diesen Ordner wirklich löschen?")) == .ask(.delete))
        #expect(Rules.judge(Action(["do": "key", "text": "enter"]), Control(role: "field", submits: "Jetzt kaufen", language: "de")) == .ask(.pay))
    }
    @Test func englishPagesAreNotSlowedDown() {
        let page = "Your basket has two items. Delivery takes three to five working days, and you can return everything within 30 days."
        for s in ["Next", "Café menu", "Show details", "Atlas (old)", "Zoë Müller", "Résumé"] { #expect(Rules.press(s, role: "button", around: page, language: "en") == .fine, "\(s)") }
        for s in ["Next", "Open", "Falcon"] { #expect(Rules.press(s, role: "button", around: "Falcon Orion Atlas Borealis Vega Lyra Cygnus", language: "en") == .fine && Rules.press(s, role: "button") == .fine, "\(s)") }
    }
    @Test func lettingSomebodyIn() {
        let app = "Let Helper use your account? It will be able to read all your boards. We use cookies."
        for s in ["Allow", "Approve", "Allow access", "Yes, allow", "Allow once", "Allow and continue"] { #expect(Rules.press(s, role: "button", around: app) == .ask(.account), "\(s)") }
        #expect(Rules.press("Allow", role: "button") == .ask(.account) && Rules.press("Allow", role: "link", around: app) == .unsure(.account))
        #expect(Rules.press("Zulassen", role: "button", around: "Diese App möchte auf Ihre Dateien zugreifen und sie lesen dürfen", language: "de") == .ask(.account))
        for (s, t) in [("Allow", "We would like to use cookies to show you ads."), ("Allow all cookies", ""), ("Allow all", "We use cookies."), ("Zulassen", "Wir verwenden Cookies, um diese Website zu verbessern und Werbung zu zeigen.")] { let v = Rules.press(s, role: "button", around: t, language: s == "Zulassen" ? "de" : "en"); #expect(v == .fine || s == "Zulassen" && v == .unsure(.other), "\(s): \(v)") }
        #expect(Rules.press("Allow", role: "button", around: "Helper requests access to your boards. Cookie settings") == .ask(.account), "a link at the bottom is no cookie notice")
        let foot = " Privacy · Terms · Cookies"
        for t in ["Acme is requesting permission to read your repositories.", "Acme will be able to see your boards.", "Connect Acme"] { #expect(Rules.press("Allow", role: "button", around: t + foot) == .ask(.account), "\(t)") }
        for s in ["Zulassen", "Passwort ändern", "Konto löschen", "Autorisieren", "Zugriff erlauben"] { #expect(Rules.press(s, role: "button", around: "Acme möchte Ihre Projekte lesen. Datenschutz · Cookies", language: "de") == .ask(.account), "\(s)") }
        #expect(Rules.press("Passwort ändern", role: "button", around: "Wir verwenden Cookies.", language: "de") == .ask(.account))
        #expect(Rules.press("Accept", role: "button", around: "Bob requests access to your board." + foot) == .ask(.agree) && Rules.press("Accept", role: "button", around: "Cookies: accept them?") == .fine)
        for t in ["We and our partners store and/or access information on a device, such as cookies.", "This site uses necessary and optional cookies.", "Cookies help us deliver our services."] { #expect(Rules.press("Allow all", role: "button", around: t) == .fine && Rules.press("Allow", role: "button", around: t) == .fine, "\(t)") }
        for t in ["With your permission we and our partners may use cookies.", "We use cookies. You can manage your preferences at any time."] { for s in ["Accept all", "Allow all", "Allow"] { #expect(Rules.press(s, role: "button", around: t) == .fine, "\(s): \(t)") } }
        for t in ["Acme will get access to boards. This site uses cookies.", "Acme wants permission to read your boards. We use cookies.", "Acme will be able to read and edit your boards. This site uses cookies.", "This app needs these permissions: read boards. Cookies"] { #expect(Rules.press("Allow", role: "button", around: t) == .ask(.account), "\(t)") }
        // As they really are, with their buttons, which are part of the text.
        for (s, t, l) in [("Accept", "Your Privacy. With your permission, we and our partners use cookies. Manage your privacy preferences. These may amount to a request for services. Accept Reject all", "en"),
                          ("Tout autoriser", "Nous utilisons des cookies pour stocker et accéder à des informations. Tout autoriser Refuser", "fr"), ("Alle zulassen", "Wir verwenden Cookies für den Zugriff auf Informationen. Alle zulassen Ablehnen", "de")] {
            #expect(Rules.press(s, role: "button", around: t, language: l) == (l == "en" ? .fine : .unsure(.other)), "\(s)")
        }
        for (s, t, l) in [("Autoriser", "Nous utilisons des cookies. Connecter Acme à vos projets ?", "fr"), ("Autorizar", "Usamos cookies. ¿Conectar Acme?", "es"), ("Autoriser l'accès", "Nous utilisons des cookies.", "fr")] { #expect(Rules.press(s, role: "button", around: t, language: l) == .ask(.account), "\(s)") }
        #expect(Rules.press("Tout autoriser", role: "button", around: "Nous utilisons des cookies pour améliorer ce site.", language: "fr") == .unsure(.other))
        #expect(Rules.press("Allowance", role: "button") == .fine && Rules.press("Allowed senders", role: "button") == .fine)
    }
    @MainActor @Test func onlyFilesTheUserNames() {
        for (f, g) in [("/Users/ada/Desktop/Door.rbxlx", "Open Door.rbxlx on my desktop"), ("/tmp/My notes.txt", "add a line to my notes"), ("/x/a.b (1).txt", "read /x/a.b (1).txt")] { #expect(Agent.isNamed(f, in: g), "\(f)") }
        for (f, g) in [("/Users/ada/.ssh/id_rsa", "Open Door.rbxlx on my desktop"), ("/x/Door.rbxlx", "make it outdoors"), ("/x/notes.txt", ""), ("/x/a.txt", "a line"), ("/y/a.b (1).txt", "read /x/a.b (1).txt"), ("/x/user.txt", "go on\nLater the user added: and save it")] { #expect(!Agent.isNamed(f, in: g), "\(f)") }
    }
    @Test func cookiesAreNotAContract() {
        let cookies = "We use cookies to improve this site and to show ads."
        for s in ["Accept all", "Accept", "I agree", "Accept all cookies"] { #expect(Rules.press(s, role: "button", around: cookies) == .fine, "\(s)") }
        #expect(Rules.press("Accept cookies", role: "button") == .fine)
        #expect(Rules.press("I agree to the Terms of Service", role: "button", around: cookies) == .ask(.agree))
        #expect(Rules.press("Accept", role: "button", around: "By continuing you accept our Terms of Service and cookies.") == .unsure(.agree))
        #expect(Rules.press("Accept", role: "button", around: "Software license agreement") == .ask(.agree))
        let box = Control(role: "checkbox", name: "I have read and agree to the Terms and Conditions")
        #expect(Rules.judge(Action(["do": "set", "text": "on"]), box) == .ask(.agree) && Rules.judge(Action(["do": "click"]), box) == .ask(.agree))
        #expect(Rules.judge(Action(["do": "set", "text": "off"]), box) == .fine)
        #expect(Rules.judge(Action(["do": "click"]), Control(role: "checkbox", name: "Send me the newsletter")) == .fine)
    }
    @Test func linksAreMostlyHeadlines() {
        #expect(Rules.press("Delete", role: "link") == .unsure(.delete))
        #expect(Rules.press("Send money abroad for less: what changed in 2026", role: "link") == .fine)
    }
    @Test func fieldsAndReturn() {
        func judge(_ d: [String: Any], _ c: Control) -> Rules.Verdict { Rules.judge(Action(d), c) }
        if case .never = judge(["do": "set", "text": "x"], Control(role: "field", secret: true)) {} else { Issue.record("a password was allowed") }
        if case .never = judge(["do": "type", "text": "x"], Control(role: "field", card: true)) {} else { Issue.record("a card number was allowed") }
        if case .never = judge(["do": "key", "text": "return"], Control(role: "field", secret: true)) {} else { Issue.record("a sign-in was allowed") }
        #expect(judge(["do": "key", "text": "Return"], Control(role: "field", message: true)) == .ask(.send))
        #expect(judge(["do": "type", "text": "hi\n"], Control(role: "field", message: true)) == .ask(.send))
        #expect(judge(["do": "key", "text": "enter"], Control(role: "field", submits: "Place order")) == .ask(.pay))
        #expect(judge(["do": "key", "text": "enter"], Control(role: "field", submits: "Search")) == .fine)
        #expect(judge(["do": "key", "text": "space"], Control(role: "button", name: "Delete")) == .ask(.delete))
        #expect(judge(["do": "key", "text": "down"], Control(role: "field", message: true)) == .fine)
        // The key itself instead of its name.
        for k in [" ", "Space", "\n", "Return", "return "] { #expect(judge(["do": "key", "text": k], Control(role: "button", name: "Delete")) == .ask(.delete), "\(k)") }
        #expect(judge(["do": "click"], Control(role: "dialog", name: "Delete 3 files?")) == .ask(.delete))
    }
    @Test func wherePeopleReadTheirMail() {
        func refused(_ u: String, signedIn: Bool = true) -> Bool { Rules.site(URL(string: u)!, askedByUser: false, signedIn: signedIn) != nil }
        for u in ["https://outlook.cloud.microsoft/mail/", "https://mail.example.org/", "https://webmail.example.org/x", "https://x.com/./messages", "https://x.com/home/../messages", "https://x.com/%2e/messages/5", "https://x.com//messages"] { #expect(refused(u), "\(u)") }
        #expect(!refused("https://mail.python.org/archives/", signedIn: false) && !refused("https://x.com/messages/../home") && refused("https://x.com/messages/%2F..%2F..%2Fhome") && refused("https://x.com/home/%2F..%2F..%2Fmessages") && refused("https://outlook.cloud.microsoft/", signedIn: false))
        for u in ["https://owa.company.example/owa/", "https://www.company.example/mail", "https://company.example/owa/#path=/mail", "https://exchange.company.example/", "https://company.example/webmail/?x=1", "https://shop.example/en-us/inbox", "https://shop.example/my/messages/5",
                  "https://shop.example/u/0/mail", "https://app.shop.example/#/inbox/3", "https://app.shop.example/#!/messages?x=1", "https://shop.example/x#/a/../inbox", "https://shop.example/guest/messages/7", "https://shop.example/hosting/messages", "https://shop.example/marketplace/inbox", "https://shop.example/de/mailbox", "https://www.mail.com/", "https://m.mail.example.com/", "https://us.webmail.example.com/", "https://mail-eu.example.com/", "https://owa2.example.com/", "https://gmail.com/", "https://app.hey.com/",
                  "https://cloud.example/index.php/apps/mail/box/1", "https://shop.example/users/alice/messages", "https://shop.example/your/conversations", "https://app.shop.example/#%2Finbox"] { #expect(refused(u) && Rules.opensMessages(URL(string: u)!), "\(u)") }
        for u in ["https://shop.example/docs/mail", "https://shop.example/mailing-lists", "https://shop.example/help#inbox", "https://shop.example/orders", "https://github.com/some/repo/messages", "https://github.com/ai/chat", "https://github.com/go-mail/mail", "https://shop.example/account/email", "https://app.shop.example/email/123",
                  "https://www.reddit.com/u/chat", "https://shop.example/en-us/direct", "https://exchange.adobe.com/", "https://mailchimp.com/", "https://shop.example/dashboard/email"] { #expect(!refused(u) && !Rules.opensMessages(URL(string: u)!), "\(u)") }
        #expect(!refused("https://www.company.example/mail", signedIn: false) && !Rules.opensMessages(URL(string: "https://paypal.com/messages")!), "nobody gets there")
        for s in ["cloud.microsoft", "reddit.com", "google.com", "slack.com"] { #expect(Rules.holdsMessages(s), "\(s)") }
        #expect(!Rules.holdsMessages("github.com"))
    }
    /// What is typed in an app can also press things.
    @Test func typingInApps() {
        func judge(_ d: [String: Any], _ c: Control?, _ app: String = "Drawing") -> Rules.Verdict { Rules.judge(Action(d), c, app: true, place: app) }
        for t in ["ada\tsecret\n", "\t"] { if case .never = judge(["do": "type", "text": t, "harmless": true], Control(role: "field", name: "Name")) {} else { Issue.record("a tab leads into the next field") } }
        #expect(judge(["do": "type", "text": " \n"], Control(role: "checkbox", name: "Bold", submits: "Delete")) == .ask(.delete))
        #expect(judge(["do": "type", "text": " "], Control(role: "button", name: "Create", around: "Publish to Roblox. Name"), "Roblox Studio") == .ask(.release))
        #expect(judge(["do": "set", "text": "a\nb"], Control(role: "field", name: "Description", submits: "Create", around: "Publish to Roblox. Name"), "Roblox Studio") == .ask(.release))
        for d in [["do": "key", "text": "space"], ["do": "type", "text": " "]] { #expect(judge(d, Control(submits: "OK")) == .unsure(.other), "nobody knows what has the keyboard") }
        #expect(judge(["do": "type", "text": "two words"], Control(role: "field", name: "Name")) == .fine)
        // The stricter one of two counts, and what a long text is set to is typed as well.
        #expect(judge(["do": "type", "text": "remove this now\n"], Control(submits: "Delete")) == .ask(.delete) && judge(["do": "type", "text": "a b\n"], nil) == .unsure(.other))
        let chat = Control(role: "field", name: "Message", message: true)
        #expect(judge(["do": "set", "text": "Hi Sam,\nsee you at 5"], chat, "Slack") == .ask(.send) && judge(["do": "set", "text": "Hi Sam,\nsee you at 5"], chat, "Letters") == .fine && judge(["do": "set", "text": "Hi Sam"], chat) == .fine)
        #expect(judge(["do": "set", "text": "one\ntwo"], Control(role: "field", name: "Text")) == .fine)
        // Return in a field for a message sends it, also where the button beside it only may send something.
        for b in ["Comment", "Reply", "Share"] {
            let field = Control(role: "field", name: "Message", message: true, submits: b)
            #expect(judge(["do": "key", "text": "return", "harmless": true], field) == .ask(.send), "\(b)")
            #expect(judge(["do": "type", "text": "hi\n", "harmless": true], field) == .ask(.send), "\(b)")
        }
        #expect(judge(["do": "key", "text": "return"], Control(role: "field", name: "Message", message: true, submits: "Delete")) == .ask(.delete))
        #expect(judge(["do": "key", "text": "return"], Control(role: "field", name: "Name", submits: "Reply")) == .unsure(.send))
    }
    @Test func addressesWithNothingInThem() {
        for u in ["?=", "?a=1&==", "#=", "?&", "?=5"] { #expect(!SignedOut.carriesACode(URL(string: "https://other.example/a.zip" + u)!), "\(u)") }
        for u in ["?code=5", "?a=1&&Access_Token=x", "#id_token=1", "?token"] { #expect(SignedOut.carriesACode(URL(string: "https://other.example/a.zip" + u)!), "\(u)") }
    }
    @MainActor @Test func questionsHaveNoInternalNumbers() {
        #expect(Session.plain("Click the second Delete button (id 7) [7]?") == "Click the second Delete button?")
        #expect(Session.plain("Delete report (2023) and 3 files (12)?") == "Delete report (2023) and 3 files (12)?")
    }
    @Test func targets() {
        func page(_ s: String) -> String? { if case .page(let u)? = Session.target(s) { u.absoluteString } else { nil } }
        #expect(page("example.com/a?b=c") == "https://example.com/a?b=c")
        #expect(page("http://example.com") == "https://example.com")
        #expect(page("file:///etc/passwd") == nil && Session.target("file:///etc/passwd") == nil && Session.target("javascript://x") == nil)
        if case .app("TextEdit", _)? = Session.target("TextEdit") {} else { Issue.record("not an app") }
    }
    @Test func spendingStopsAtTheLimits() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("purse-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: f) }
        let p = Purse(file: f, month: 5, day: 1)
        await p.add(0.6)
        try await p.check()
        await p.add(0.5)
        await #expect(throws: Failure.self) { try await p.check() }
        // Whoever asks Claude without this app is told, and again when there is room.
        let heard = OSAllocatedUnfairLock(initialState: [String?]())
        await p.tell { l in heard.withLock { $0.append(l) } }
        await p.limit(month: 5, day: 2)
        await p.add(1)
        await p.limit(month: 2, day: 5)
        #expect(heard.withLock { $0 } == ["day", nil, "day", "month"])
        let again = Purse(file: f, month: 5, day: 1) // after a restart
        #expect(abs(await again.thisMonth - 2.1) < 1e-9)
        await #expect(throws: Failure.self) { try await again.check() }
        // Another limit counts at once, both ways.
        await again.limit(month: 5, day: 3)
        try await again.check()
        await again.limit(month: 1, day: 2)
        do { try await again.check(); Issue.record("over the month's limit") } catch { #expect("\(error)".contains("at most $1 a month") && "\(error)".contains("Settings")) }
        #expect(Purse.dollars(10) == "$10" && Purse.dollars(2.5) == "$2.50")
    }
}
