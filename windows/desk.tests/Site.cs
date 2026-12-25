using System.Net;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;

namespace Understudy.Tests;

/// <summary>https://practice.example, on this machine and nowhere else: the practice pages, and a few that behave in a certain way. See site.ps1.</summary>
internal static class Site
{
    private static readonly X509Certificate2? certificate = Certificate();
    private static X509Certificate2? Certificate()
    {
        if (!OperatingSystem.IsWindows()) return null;
        using var s = new X509Store(StoreName.My, StoreLocation.LocalMachine);
        s.Open(OpenFlags.ReadOnly);
        return s.Certificates.FirstOrDefault(c => c.FriendlyName == "Understudy practice site");
    }
    public static bool IsThere => certificate != null;
    internal static string? Missing => IsThere ? null : "the practice site isn't set up on this machine (site.ps1)";
    private static readonly Lazy<Task> running = new(Start);
    /// <summary>The same without encryption, as somebody has it who builds a site: http://localhost.</summary>
    public const int Own = 8321;
    public static Task Run() => running.Value;
    /// <summary>What was asked for, without pictures.</summary>
    public static List<string> Asked { get; } = [];
    private static TaskCompletionSource held = new();
    public static void Hold() => held = new();
    public static void LetGo() => held.TrySetResult();
    private static readonly string folder = Path.Combine(AppContext.BaseDirectory);
    private static Task Start()
    {
        var b = WebApplication.CreateSlimBuilder();
        b.Logging.ClearProviders();
        b.WebHost.UseKestrelCore().UseKestrelHttpsConfiguration().ConfigureKestrel(k => { k.Listen(IPAddress.Loopback, 443, l => l.UseHttps(certificate!)); k.Listen(IPAddress.Loopback, Own); });
        var app = b.Build();
        app.Run(Answer);
        return app.StartAsync();
    }
    private static async Task Answer(HttpContext c)
    {
        var path = c.Request.Path.Value ?? "/";
        lock (Asked) Asked.Add(c.Request.Host + path);
        var r = c.Response;
        async Task html(string s) { r.ContentType = "text/html; charset=utf-8"; await r.WriteAsync("<!DOCTYPE html><html lang=en><meta charset=utf-8>" + s); }
        switch (path)
        {
            case "/page.html" or "/page2.html": r.ContentType = "text/html; charset=utf-8"; r.Headers.CacheControl = "no-store"; await r.SendFileAsync(Path.Combine(folder, path[1..])); return;
            case "/slow":
                r.ContentType = "text/html; charset=utf-8";
                await r.WriteAsync("<!DOCTYPE html><html lang=en><title>Slow page</title><h1>First half</h1>" + new string(' ', 4000));
                await r.Body.FlushAsync();
                await Task.Delay(2500);
                await r.WriteAsync("<p>Second half</p>");
                return;
            // The second half only comes once the test has seen that something is missing.
            case "/held":
                r.ContentType = "text/html; charset=utf-8";
                await r.WriteAsync("<!DOCTYPE html><html lang=en><title>Held page</title><h1>First half</h1>" + new string(' ', 4000));
                await r.Body.FlushAsync();
                await Task.WhenAny(held.Task, Task.Delay(30_000));
                await r.WriteAsync("<p>Second half</p>");
                return;
            case "/late": await html("<title>Late page</title><h1>Late</h1><div id=a></div><script>setTimeout(()=>{document.getElementById('a').innerHTML='<p>Here it is at last, a text that came after the page.</p><button>Late button</button>'},900)</script>"); return;
            case "/away": r.Redirect("https://other.example/there"); return;
            case "/there": await html("<title>There</title><h1>Somebody else's page</h1><p>secret of the other site</p>"); return;
            case "/signin": await html("<title>Sign in</title><h1>Sign in</h1><form><label>Email <input type=email name=email></label><label>Password <input type=password name=password></label><button>Sign in</button></form>"); return;
            case "/links": await html("<title>Links</title><h1>Links</h1><a href=/file.txt download=notes.txt>Get the notes</a> <a href=/paper.pdf>Read the paper</a> <a href=/away>Go away</a> <a href=mailto:a@practice.example>Write</a> <a href=/page2.html target=_blank>New tab</a>"
                + "<button onclick=\"document.title='asked';prompt('What is it called?','a name')\">Name it</button><iframe title=Other src=https://other.example/there width=400 height=120></iframe>"); return;
            case "/file.txt": r.ContentType = "text/plain"; r.Headers.ContentDisposition = "attachment; filename=notes.txt"; await r.WriteAsync("notes"); return;
            case "/paper.pdf": r.ContentType = "application/pdf"; await r.Body.WriteAsync(Paper("The paper says forty two")); return;
            // It says itself how far it and the list in it are scrolled.
            case "/long": await html("<title>Long page</title><p id=at role=status style='position:fixed;top:0;right:8px;margin:0;background:#fff'>page at 0, list at 0</p><h1>Long page</h1><div id=l style='height:180px;width:300px;overflow:auto;border:1px solid'>"
                + string.Concat(Enumerable.Range(1, 100).Select(n => $"<div style=height:30px><button>Row {n}</button></div>")) + "</div>" + string.Concat(Enumerable.Range(1, 120).Select(n => $"<p style=height:30px>Entry {n}</p>"))
                + "<p>The end of the page</p><script>const at=document.getElementById('at'),l=document.getElementById('l'),say=()=>{at.textContent=`page at ${Math.round(scrollY)}, list at ${Math.round(l.scrollTop)}`};addEventListener('scroll',say);l.addEventListener('scroll',say)</script>"); return;
            // Forms with buttons that need a yes. The last field passes the keyboard on when it is full.
            case "/message": await html("<title>Chat</title><h1>Chat with Ada</h1>" + r.HttpContext.Request.Query["k"].ToString() switch { "own" => "<div contenteditable role=textbox aria-label='Type a message'><br></div>", "bare" => "<div contenteditable aria-label=Reply><p>\uFEFF</p></div>", _ => "<textarea aria-label=Message></textarea>" } + "<button onclick='this.dataset.n=1'>Send</button>"); return;
            case "/kept": await html("<title>Kept</title><input role=textbox aria-label='Card number' value=4111><input aria-label='Card number' value=4222><input autocomplete=cc-csc aria-label=Code value=4333><input type=password role=textbox aria-label=Word value=4444>"
                + "<input style='-webkit-text-security:disc' aria-label=Pin value=4555><input role=textbox style='-webkit-text-security:disc' aria-label=Pin value=4666><div contenteditable role=textbox style='-webkit-text-security:disc'>4777</div>"
                + "<div contenteditable style='-webkit-text-security:square'>4888</div><div role=textbox style='-webkit-text-security:disc'>4999</div><input aria-label='Empty card number'><input role=textbox aria-label=Town value=Lisbon>"
                + "<div contenteditable>My account number is on the letter</div><textarea aria-label='Message, with your account number'>It is on the letter</textarea>"); return;
            case "/cart": await html("<title>Cart</title><h1>Cart</h1><p id=said role=status>Nothing yet</p><form data-does=ordered><label>Coupon <input></label> <button>Place order</button></form><form data-does=deleted><label>Name again <input></label> <button>Delete project</button></form>"
                + "<form data-does='signed in'><label>Username <input></label> <label>Password <input type=password></label> <button>Continue</button></form><form data-does=found><label>City <input id=city></label> <button id=find>Find</button></form>"
                + "<div role=dialog aria-label=Draft><form id=outside aria-label=Draft data-does=published><label>Headline <input></label> <button type=button>Add a photo</button> <button type=button>Cancel</button></form><footer><button form=outside>Publish</button></footer></div>"
                + "<div><label>Voucher <input id=loose></label> <button type=button id=buy>Buy now</button></div><p>" + string.Concat(Enumerable.Repeat("A long page is none where people sign in. ", 90)) + "</p>"
                + "<script>let n=0;const $=i=>document.getElementById(i),say=s=>{$('said').textContent=`${++n}: ${s}`};for(const f of document.forms)f.addEventListener('submit',e=>{e.preventDefault();say(f.dataset.does+' '+f.elements[0].value)});"
                + "$('city').addEventListener('input',e=>{if(e.target.value.length==4)$('find').focus()});$('loose').addEventListener('keydown',e=>{if(e.key=='Enter')say('bought')});$('buy').addEventListener('click',()=>say('bought'))</script>"); return;
            // Buttons that stay down, a list that does something at once, and fields beside two buttons, with a form around them and without one.
            case "/switches":
                var k = 0;
                await html("<title>Switches</title><style>body{font:12px sans-serif;margin:4px}h1{font-size:14px;margin:0}input{width:60px;height:12px}small{display:block;font-size:1px;line-height:1px}</style><h1>Switches</h1><div id=said role=status>Nothing yet</div>"
                    + "<button aria-pressed=false>Subscribe</button> <button aria-pressed=false>Newest first</button> <label>Actions <select id=acts><option>Choose<option>Rename<option>Delete everything</select></label> <form style=display:inline><input type=submit value='Order now' style=width:80px></form>" + Apart
                    + string.Concat(from p in Pairs from isFirst in new[] { false, true } from tag in new[] { "form", "div" }
                        let harmless = $"<button type=button>{p.Harmless}</button>" let risky = $"<button{(tag == "form" ? "" : " type=button")}>{p.Risky}</button>"
                        select $"<{tag} lang={p.Language}><label>{p.Field} {++k:00} <input></label> {(isFirst ? risky + " " + harmless : harmless + " " + risky)}</{tag}>{Apart}")
                    + "<div><label>Reason <input oninput=\"document.getElementById('late').disabled=!this.value\"></label> <button id=late disabled>Delete it</button></div>" + Apart
                    + "<script>let n=0;const say=s=>{document.getElementById('said').textContent=`${++n}: ${s}`};for(const b of document.querySelectorAll('[aria-pressed]'))b.addEventListener('click',()=>{const on=b.getAttribute('aria-pressed')!='true';b.setAttribute('aria-pressed',on);say(b.textContent+' '+on)});"
                    + "document.getElementById('acts').addEventListener('change',e=>say('chose '+e.target.value));for(const f of document.forms)f.addEventListener('submit',e=>{e.preventDefault();say('sent')});for(const b of document.querySelectorAll('div>button'))b.addEventListener('click',()=>say('pressed '+b.textContent))</script>");
                return;
            case "/endless": await html("<title>Endless</title><h1>Endless</h1><div id=l></div><script>let n=0;const l=document.getElementById('l'),more=()=>{for(let i=0;i<30&&n<150;i++)l.insertAdjacentHTML('beforeend',`<p style=height:40px>Entry ${++n}</p>`)};more();addEventListener('scroll',()=>{if(innerHeight+scrollY>document.body.scrollHeight-50)setTimeout(more,200)})</script>"); return;
            default: r.StatusCode = 404; await html("<title>Not found</title><h1>Not found</h1>"); return;
        }
    }
    /// <summary>So much text that what comes after it belongs to nothing before it.</summary>
    private static readonly string Apart = string.Concat(Enumerable.Repeat($"<small>{string.Concat(Enumerable.Repeat("Many words stand between the two of them. ", 22))}</small>", 3));
    /// <summary>A field with two buttons beside it, of which one needs a yes.</summary>
    public static readonly (string Language, string Field, string Harmless, string Risky)[] Pairs = [("en", "Quantity", "Back", "Place order"), ("en", "Quantity", "Back", "Submit"), ("de", "Menge", "Zurück", "Kaufen"), ("de", "Menge", "Zurück", "Senden"), ("fr", "Nombre", "Retour", "Envoyer")];
    /// <summary>A PDF with one line.</summary>
    internal static byte[] Paper(string text)
    {
        var page = $"BT /F1 24 Tf 72 700 Td ({text}) Tj ET";
        string[] parts = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>", $"<< /Length {page.Length} >>\nstream\n{page}\nendstream", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"];
        var s = new StringBuilder("%PDF-1.4\n");
        List<int> at = [];
        for (var i = 0; i < parts.Length; i++) { at.Add(s.Length); s.Append($"{i + 1} 0 obj\n{parts[i]}\nendobj\n"); }
        var start = s.Length;
        s.Append($"xref\n0 {parts.Length + 1}\n0000000000 65535 f \n");
        foreach (var a in at) s.Append($"{a:D10} 00000 n \n");
        s.Append($"trailer\n<< /Size {parts.Length + 1} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n");
        return Encoding.ASCII.GetBytes(s.ToString());
    }
}

/// <summary>Only where the practice site can be reached.</summary>
public sealed class WebFactAttribute : FactAttribute { public WebFactAttribute() => Skip = No ?? Site.Missing; }
public sealed class WebTheoryAttribute : TheoryAttribute { public WebTheoryAttribute() => Skip = FactAttribute.No ?? Site.Missing; }

/// <summary>A web page as a task sees it.</summary>
internal sealed class Web(ISurface s)
{
    public ISurface Surface => s;
    public async Task<string> Text() => (await s.Read()).Text;
    public async Task<int> Id(string name, string role = "[a-z ]+")
    {
        var text = await Text();
        var n = System.Text.RegularExpressions.Regex.Escape(name);
        // Hidden pages have the words where the page has them, before a field and behind a checkbox.
        var m = new[] { $@"\[(\d+) {role} ""{n}", $@"{n}:? \[(\d+) {role}\b", $@"\[(\d+) {role} \(o(?:n|ff)\)\] {n}" }.Select(p => Rx.Make(p).Match(text)).FirstOrDefault(m => m.Success, System.Text.RegularExpressions.Match.Empty);
        return m.Success ? int.Parse(m.Groups[1].Value) : throw new Failure($"no {role} {name} in\n{text}");
    }
    public async Task<string?> Do(params object[] act)
    {
        var a = Make.A(act);
        await s.About(a);
        return await s.Do(a);
    }
    public Task<string?> Click(string name, string role = "[a-z ]+") => On("click", name, role);
    public async Task<string?> On(string action, string name, string role = "[a-z ]+", string? text = null) { var id = await Id(name, role); return text == null ? await Do("do", action, "id", id) : await Do("do", action, "id", id, "text", text); }
    /// <summary>Whether the page says so within this time. On a slow PC, Firefox shows screen readers what has changed only many seconds later when it has just been started.</summary>
    public async Task<bool> Says(string what, double limit = 20) { for (var end = Awake.Now + limit; ; await Task.Delay(40)) { var from = Awake.Now; if ((await Text()).Contains(what)) return true; if (from > end) return false; } }
}
