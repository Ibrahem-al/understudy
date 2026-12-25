using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using UglyToad.PdfPig;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Dwm;
using Windows.Win32.UI.WindowsAndMessaging;
using Error = Microsoft.Web.WebView2.Core.CoreWebView2WebErrorStatus;

namespace Understudy.Windows;

/// <summary>A web page in a private, hidden browser: the engine of Edge, which every Windows 11 has, without any of the user's logins. Its window lies outside of every screen, is never in front and in no list of
/// windows, and it makes no sound.</summary>
/// <remarks>It is used through the browser's own protocol for tools, but only by this program: no port is open for it.</remarks>
public sealed class HiddenPage : ISurface, IPatient
{
    private const int width = 1200, height = 800;
    /// <summary>Controls in the n-th embedded frame have ids from n × 100,000.</summary>
    private const int span = 100_000;
    /// <summary>Ids of the buttons this file adds: OK, Cancel, the dialog's field, Save this PDF.</summary>
    private const int ok = 90_001, cancel = 90_002, field = 90_003, savePdf = 90_004;
    private const string more = "⟦more⟧", renamed = "⟦renamed⟧", world = "understudy", unclear = "the page asked something while this was being done, so it may have happened or not. Answer that, look, and do it again only if it hasn't happened";

    private sealed class Dialog(string kind, string text, string value, Action<bool, string> answer) { public string Kind => kind; public string Text => text; public string Value { get; set; } = value; public void Answer(bool yes) => answer(yes, Value); }
    private sealed record Pdf(string Name, string Text, int Pages, byte[] Bytes);
    /// <summary>An embedded frame, by a word that it has told both us and the page around it.</summary>
    private sealed record Frame(string Token, string Session, int Context);

    private readonly bool askedByUser;
    private readonly string folder;
    private HWND home;
    private CoreWebView2Controller controller = null!;
    private CoreWebView2 web = null!;
    /// <summary>Another page has been asked for and isn't there yet. Until it is, the one before it can still be read, under the new address.</summary>
    private bool arriving, loading, isClosing, isHalted;
    private string? problem;
    private readonly List<string> notes = [];
    private Dialog? dialog;
    private Pdf? pdf;
    private readonly List<Frame> frames = [];
    private List<int> shown = [];
    private readonly HashSet<TaskCompletionSource> waiting = [];
    private int saving, loads;
    /// <summary>The page's own top frame, and the world of ours in it.</summary>
    private string? top;
    private int? main;
    public Func<Task<bool>>? GoesOn { private get; set; }

    private HiddenPage(bool askedByUser, string folder) => (this.askedByUser, this.folder) = (askedByUser, folder);
    private static readonly string script = Resource("page.js");
    private static string Resource(string name) { using var r = new StreamReader(typeof(HiddenPage).Assembly.GetManifestResourceStream(name)!); return r.ReadToEnd(); }
    /// <summary>Runs with the page's own scripts: nothing opens over the screen, and nothing is heard.</summary>
    private const string quiet = """
        (()=>{const none=(p,...names)=>{for(const n of names)if(p&&n in p)p[n]=function(){return Promise.reject(new DOMException('not allowed','NotAllowedError'))}};
        none(HTMLVideoElement.prototype,'requestPictureInPicture');none(Element.prototype,'requestFullscreen','webkitRequestFullscreen','webkitRequestFullScreen');none(window.documentPictureInPicture,'requestWindow');
        for(const c of[HTMLInputElement,window.HTMLSelectElement])if(c?.prototype.showPicker)c.prototype.showPicker=()=>{};
        const click=HTMLElement.prototype.click;HTMLInputElement.prototype.click=function(){if(this.type!='color')click.call(this)};
        window.print=()=>{};addEventListener('play',e=>{try{e.target.muted=true}catch{}},true)})();
        """;
    /// <summary>It belongs to the thread that has started it. The app has one such thread.</summary>
    [ThreadStatic] private static Task<CoreWebView2Environment>? engine;
    /// <summary>The engine starts once, when it is first needed. Its folder holds nothing of the pages: each of them has a private profile of its own.</summary>
    public static Task<CoreWebView2Environment> Engine()
    {
        if (engine is { IsFaulted: false, IsCanceled: false } e) return e;
        if (Interlocked.Exchange(ref isTidy, 1) == 0) Tidy(Home.Path("web"));
        return engine = start(Home.Path("web"));
        static async Task<CoreWebView2Environment> start(string folder)
        {
            var e = await CoreWebView2Environment.CreateAsync(null, folder, options());
            // It ends soon after the last page has been closed, and only then lets go of the folders.
            e.BrowserProcessExited += (_, _) => Tidy(folder);
            return e;
        }
        static CoreWebView2EnvironmentOptions options() => new()
        {
            // Windows tells the engine that nobody sees its window, and then pages would stand still.
            AdditionalBrowserArguments = "--disable-features=CalculateNativeWinOcclusion --mute-audio --autoplay-policy=user-gesture-required --disable-backgrounding-occluded-windows --disable-renderer-backgrounding",
            AreBrowserExtensionsEnabled = false,
        };
    }
    private static int isTidy;
    private const string private_ = "page-";
    /// <summary>The profiles of the pages that are open.</summary>
    private static readonly System.Collections.Concurrent.ConcurrentDictionary<string, bool> open = [];
    private string profile = "";
    /// <summary>Removes the profiles of closed pages: when the engine has ended, and at the start those that are left because the app ended in the middle, by a crash or without power.</summary>
    internal static void Tidy(string folder)
    {
        var web = Path.Combine(folder, "EBWebView");
        if (!Directory.Exists(web)) return;
        const string begins = "WV2Profile_";
        foreach (var d in Directory.GetDirectories(web, $"{begins}{private_}*"))
            if (!open.ContainsKey(Path.GetFileName(d)[begins.Length..]))
                try { Directory.Delete(d, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
    /// <summary>Whether the engine is on this PC. Every Windows 11 has it, unless somebody has taken it away.</summary>
    public static bool IsThere { get { try { return !string.IsNullOrEmpty(CoreWebView2Environment.GetAvailableBrowserVersionString()); } catch (WebView2RuntimeNotFoundException) { return false; } } }
    public static string DownloadsFolder { get; } = Registry() ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
    private static string? Registry() => Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders", "{374DE290-123F-4565-9164-39C4925E467B}", null) is string s && s != "" ? Environment.ExpandEnvironmentVariables(s) : null;

    /// <summary>Has to run on a thread with windows.</summary>
    public static async Task<HiddenPage> Open(Uri url, bool askedByUser = false, string? downloads = null, CancellationToken stop = default)
    {
        var p = new HiddenPage(askedByUser, downloads ?? DownloadsFolder);
        try { await p.Start(stop); }
        catch (WebView2RuntimeNotFoundException) { await p.Close(); throw new Failure("web pages out of sight need the Microsoft Edge WebView2 Runtime, and it is missing on this PC. It comes with Windows 11 and can be installed again from Microsoft"); }
        catch (COMException e) { await p.Close(); throw new Failure($"no page could be opened out of sight: {e.Message}"); }
        catch { await p.Close(); throw; }
        p.Load(url);
        return p;
    }
    private unsafe void MakeHome()
    {
        fixed (char* kind = "Static", name = "")
            home = PInvoke.CreateWindowEx(WINDOW_EX_STYLE.WS_EX_TOOLWINDOW | WINDOW_EX_STYLE.WS_EX_NOACTIVATE, kind, name, WINDOW_STYLE.WS_POPUP, -20_000, -20_000, width, height, default, default, default, null);
        if (home.IsNull) throw new Failure("Windows made no window for the hidden page");
        BOOL yes = true;
        PInvoke.DwmSetWindowAttribute(home, DWMWINDOWATTRIBUTE.DWMWA_CLOAK, &yes, sizeof(int));
        PInvoke.SetWindowPos(home, default, 0, 0, 0, 0, SET_WINDOW_POS_FLAGS.SWP_NOMOVE | SET_WINDOW_POS_FLAGS.SWP_NOSIZE | SET_WINDOW_POS_FLAGS.SWP_NOZORDER | SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE | SET_WINDOW_POS_FLAGS.SWP_SHOWWINDOW);
    }
    private async Task Start(CancellationToken stop)
    {
        MakeHome();
        var e = await Engine();
        stop.ThrowIfCancellationRequested();
        var o = e.CreateCoreWebView2ControllerOptions();
        open[profile = private_ + Guid.NewGuid().ToString("N")[..12]] = true;
        (o.ProfileName, o.IsInPrivateModeEnabled) = (profile, true);
        controller = await e.CreateCoreWebView2ControllerAsync((nint)Win.N(home), o);
        stop.ThrowIfCancellationRequested();
        (controller.BoundsMode, controller.ShouldDetectMonitorScaleChanges, controller.RasterizationScale) = (CoreWebView2BoundsMode.UseRawPixels, false, 1);
        controller.Bounds = new(0, 0, width, height);
        controller.IsVisible = true;
        web = controller.CoreWebView2;
        var s = web.Settings;
        (s.AreDefaultScriptDialogsEnabled, s.AreDefaultContextMenusEnabled, s.AreDevToolsEnabled, s.AreHostObjectsAllowed, s.IsWebMessageEnabled, s.IsStatusBarEnabled, s.IsZoomControlEnabled, s.IsBuiltInErrorPageEnabled, s.IsGeneralAutofillEnabled, s.IsPasswordAutosaveEnabled, s.AreBrowserAcceleratorKeysEnabled, s.IsSwipeNavigationEnabled) =
            (false, false, false, false, false, false, false, false, false, false, false, false);
        web.IsMuted = true;
        Listen();
        await Prepare("");
        await Cdp("Fetch.enable", new { patterns = new[] { new { resourceType = "Document", requestStage = "Response" } } });
    }
    /// <summary>The page, or a frame that the engine keeps apart from it because it is from another site.</summary>
    private async Task Prepare(string session)
    {
        On("Page.enable"); On("Runtime.enable");
        On("Runtime.addBinding", new { name = "understudyFrame", executionContextName = world });
        On("Page.addScriptToEvaluateOnNewDocument", new { source = quiet });
        On("Page.addScriptToEvaluateOnNewDocument", new { source = script, worldName = world, runImmediately = true });
        On("Emulation.setFocusEmulationEnabled", new { enabled = true });
        On("Page.setInterceptFileChooserDialog", new { enabled = true });
        await Cdp("Target.setAutoAttach", new { autoAttach = true, waitForDebuggerOnStart = true, flatten = true }, session);
        void On(string method, object? with = null) => Cdp(method, with, session).Go();
    }

    // MARK: Loading

    private void Listen()
    {
        web.NavigationStarting += (_, e) =>
        {
            if (isClosing) { e.Cancel = e.Uri != "about:blank"; return; }
            if (Refusal(e.Uri) is { } no) { e.Cancel = true; (problem, loading, arriving) = (no, false, false); return; }
            // Within the same page nothing is loaded.
            (loading, problem) = (true, null);
            if (!IsSamePage(e.Uri)) (arriving, pdf) = (true, null);
        };
        web.FrameNavigationStarting += (_, e) => e.Cancel = isClosing || Links.Parse(e.Uri) is not { Scheme: "https" or "http" or "about" or "blob" or "data" };
        web.ContentLoading += (_, _) => { loads++; arriving = false; frames.Clear(); };
        web.NavigationCompleted += (_, e) =>
        {
            (loading, arriving) = (false, false);
            // A download ends like this too, and so does a page that another one has taken the place of.
            if (!e.IsSuccess && problem == null && saving == 0 && e.WebErrorStatus is not (Error.OperationCanceled or Error.ConnectionAborted or Error.Unknown)) problem = $"The page did not load: {Rx.Replace(e.WebErrorStatus.ToString(), "(?<=[a-z])(?=[A-Z])", " ").ToLowerInvariant()}";
        };
        web.ProcessFailed += (_, e) => { if (e.ProcessFailedKind is CoreWebView2ProcessFailedKind.UtilityProcessExited or CoreWebView2ProcessFailedKind.GpuProcessExited) return; (loading, arriving, problem, dialog) = (false, false, "The page crashed. Open it again.", null); Release(); };
        // A new tab opens in place.
        web.NewWindowRequested += (_, e) => { e.Handled = true; if (!isClosing && Links.Parse(e.Uri) is { Scheme: "https" or "http" } u) Load(u); };
        web.PermissionRequested += (_, e) => (e.State, e.Handled) = (CoreWebView2PermissionState.Deny, true);
        web.BasicAuthenticationRequested += (_, e) => { e.Cancel = true; notes.Add("The page asked for a name and a password. That isn't possible here."); };
        web.LaunchingExternalUriScheme += (_, e) => { e.Cancel = true; problem = $"This link opens another app ({e.Uri.Split(':')[0].Cut(20)}:), which isn't possible here."; };
        web.ScriptDialogOpening += (_, e) =>
        {
            // Leaving a page is never held up here, because nothing of the user's is in it.
            if (e.Kind == CoreWebView2ScriptDialogKind.Beforeunload || isClosing) { e.Accept(); return; }
            var later = e.GetDeferral();
            dialog = new(e.Kind.ToString().ToLowerInvariant(), e.Message, e.DefaultText, (yes, text) => { if (yes) { if (e.Kind == CoreWebView2ScriptDialogKind.Prompt) e.ResultText = text; e.Accept(); } later.Complete(); });
            Release();
        };
        web.DownloadStarting += (_, e) =>
        {
            e.Handled = true; // without the browser's own list of downloads
            if (isClosing) { e.Cancel = true; return; }
            Directory.CreateDirectory(folder);
            var to = Free(Path.GetFileName(e.ResultFilePath), folder);
            e.ResultFilePath = to;
            var d = e.DownloadOperation;
            saving++;
            loading = arriving = false;
            void changed(object? _, object __)
            {
                if (d.State == CoreWebView2DownloadState.InProgress) return;
                d.StateChanged -= changed;
                saving--;
                notes.Add(d.State == CoreWebView2DownloadState.Completed ? $"Downloaded to the user's Downloads folder: {Path.GetFileName(d.ResultFilePath)}" : $"The download failed: {Rx.Replace(d.InterruptReason.ToString(), "(?<=[a-z])(?=[A-Z])", " ").ToLowerInvariant()}");
            }
            d.StateChanged += changed;
        };
        Hear("Page.frameNavigated", (_, d) => { if (d["frame"] is JsonObject f && f["parentId"] == null) top = (string?)f["id"]; });
        Hear("Runtime.executionContextCreated", (session, d) =>
        {
            if (d["context"] is not JsonObject c || (string?)c["name"] != world || session != "") return;
            // The first page has it before anything says which frame is the top one.
            if (top == null || (string?)c["auxData"]?["frameId"] == top) main = (int)c["id"]!;
        });
        Hear("Runtime.executionContextDestroyed", (session, d) => { if (session == "" && (int?)d["executionContextId"] == main) main = null; });
        Hear("Runtime.executionContextsCleared", (session, _) => { if (session == "") main = null; frames.RemoveAll(f => f.Session == session); });
        Hear("Runtime.bindingCalled", (session, d) => { if ((string?)d["name"] == "understudyFrame" && frames.Count < 500) frames.Add(new((string?)d["payload"] ?? "", session, (int)d["executionContextId"]!)); });
        Hear("Target.attachedToTarget", (_, d) =>
        {
            var session = (string)d["sessionId"]!;
            async Task attach()
            {
                if ((string?)d["targetInfo"]?["type"] == "iframe") await Prepare(session);
                await Cdp("Runtime.runIfWaitingForDebugger", null, session);
            }
            attach().Go();
        });
        Hear("Target.detachedFromTarget", (_, d) => frames.RemoveAll(f => f.Session == (string?)d["sessionId"]));
        Hear("Page.fileChooserOpened", (_, _) => notes.Add("The page asked for a file. Choosing files isn't possible here."));
        Hear("Fetch.requestPaused", (_, d) => Passed(d).Go());
    }
    /// <summary>A PDF is read here instead of shown, because what the browser shows of it can't be read.</summary>
    private async Task Passed(JsonObject d)
    {
        var id = (string)d["requestId"]!;
        string header(string n) => (d["responseHeaders"] as JsonArray)?.OfType<JsonObject>().FirstOrDefault(h => string.Equals((string?)h["name"], n, StringComparison.OrdinalIgnoreCase))?["value"]?.ToString() ?? "";
        var isPdf = (int?)d["responseStatusCode"] == 200 && header("Content-Type").StartsWith("application/pdf", StringComparison.OrdinalIgnoreCase) && !header("Content-Disposition").StartsWith("attachment", StringComparison.OrdinalIgnoreCase) && (top == null || (string?)d["frameId"] == top);
        if (!isPdf) { await Cdp("Fetch.continueRequest", new { requestId = id }); return; }
        saving++;
        try
        {
            var r = await Cdp("Fetch.getResponseBody", new { requestId = id });
            var body = (string?)r["body"] ?? "";
            var bytes = (bool?)r["base64Encoded"] == true ? Convert.FromBase64String(body) : System.Text.Encoding.Latin1.GetBytes(body);
            await Cdp("Fetch.fulfillRequest", new { requestId = id, responseCode = 200, responseHeaders = new[] { new { name = "Content-Type", value = "text/html" } }, body = "" });
            var name = Links.Parse((string?)d["request"]?["url"]) is { } u && Uri.UnescapeDataString(u.AbsolutePath.Split('/')[^1]) is { Length: > 0 } n ? n : "document.pdf";
            var (text, pages) = await Task.Run(() => Text(bytes));
            pdf = new(name, text, pages, bytes);
        }
        finally { saving--; }
    }
    private static (string Text, int Pages) Text(byte[] pdf)
    {
        try
        {
            using var d = PdfDocument.Open(pdf);
            return (string.Join('\n', d.GetPages().Take(300).Select(p => UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor.ContentOrderTextExtractor.GetText(p))), d.NumberOfPages);
        }
        // Whatever is wrong with somebody's file, it is only a file that can't be read.
        catch (Exception e) when (e is not OutOfMemoryException) { return ("", 0); }
    }
    private string? Refusal(string to)
    {
        if (Links.Parse(to) is not { } u) return "Not opened: that is no address.";
        if (u.Scheme is not ("https" or "http" or "about" or "blob" or "data" or "file")) return $"This link opens another app ({u.Scheme}:), which isn't possible here.";
        // A web page must not lead to files on this PC.
        if (u.Scheme == "file" && web.Source is var at && at != "about:blank" && !at.StartsWith("file:")) return "Not opened: a page can't lead to files on this PC.";
        return Rules.Site(u, askedByUser) is { } no ? $"Not opened: {no}." : null;
    }
    private bool IsSamePage(string to) => to.Contains('#') && to.Split('#')[0] == web.Source.Split('#')[0] && web.Source != "about:blank";
    private void Load(Uri u) { (problem, pdf) = (null, null); if (!IsSamePage(u.AbsoluteUri)) (loading, arriving) = (true, true); web.Navigate(u.AbsoluteUri); }
    /// <summary>A name that can't leave the folder or replace a file.</summary>
    internal static string Free(string suggested, string folder)
    {
        var name = string.Concat(suggested.Select(c => c < 32 || "/\\:*?\"<>|".Contains(c) ? '-' : c)).TrimStart('.', ' ').TrimEnd('.', ' ');
        name = name.Length > 120 ? Path.GetFileNameWithoutExtension(name).Cut(100).TrimEnd('…') + Path.GetExtension(name).Cut(20).TrimEnd('…') : name;
        // Windows keeps these names for itself, whatever follows them.
        if (name == "" || Rx.Is(name.ToUpperInvariant(), @"^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\.|$)")) name = "download " + name;
        string to = Path.Combine(folder, name), start = Path.GetFileNameWithoutExtension(name), end = Path.GetExtension(name);
        for (var n = 2; File.Exists(to) || Directory.Exists(to); n++) to = Path.Combine(folder, $"{start} {n}{end}");
        return to;
    }

    public Task<string> Place() => Task.FromResult(Address.StartsWith("file:") ? "a local page" : Links.Parse(Address) is { } u && u.Host != "" ? u.Host : "the page");
    public Task<string?> Link() => Task.FromResult(Address.StartsWith("https:") ? Address : null);
    public Task<int> Loads() => Task.FromResult(loads);
    private string Address => isClosing ? "" : web.Source;
    public Task<bool> Go(Uri to)
    {
        if (dialog is { } d) { dialog = null; d.Answer(false); }
        Load(to);
        return Task.FromResult(true);
    }

    // MARK: Scripts

    private static readonly JsonSerializerOptions plain = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    private static string Json(object? o) => JsonSerializer.Serialize(o, plain);
    private async Task<JsonObject> Cdp(string method, object? with = null, string session = "")
    {
        var args = with == null ? "{}" : Json(with);
        try { return JsonNode.Parse(await (session == "" ? web.CallDevToolsProtocolMethodAsync(method, args) : web.CallDevToolsProtocolMethodForSessionAsync(session, method, args))) as JsonObject ?? []; }
        // The page or frame that was meant isn't there any more.
        catch (Exception e) when (e is COMException or ArgumentException or InvalidOperationException or ObjectDisposedException) { return []; }
    }
    private void Hear(string what, Action<string, JsonObject> f) =>
        web.GetDevToolsProtocolEventReceiver(what).DevToolsProtocolEventReceived += (_, e) => { if (!isClosing && JsonNode.Parse(e.ParameterObjectAsJson) is JsonObject d) f(e.SessionId ?? "", d); };
    /// <summary>While a page shows a dialog its scripts stand still, so calls made then come back empty instead of waiting for ever.</summary>
    private void Release() { foreach (var w in waiting.ToList()) w.TrySetResult(); waiting.Clear(); }
    private async Task<JsonObject?> UnlessAsked(Task<JsonObject> t)
    {
        var freed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        waiting.Add(freed);
        try { return await Task.WhenAny(t, freed.Task) == t ? await t : null; } finally { waiting.Remove(freed); }
    }
    private async Task<JsonNode?> Run(string s, Frame? f = null, bool acts = false)
    {
        if (dialog != null || isClosing || (f?.Context ?? main) is not { } context) return null;
        if (await UnlessAsked(Cdp("Runtime.evaluate", new { expression = s, contextId = context, returnByValue = true, silent = true, userGesture = acts }, f?.Session ?? "")) is not { } r) return null;
        if (r["exceptionDetails"] is JsonObject x && (string?)x["exception"]?["description"] is { } wrong) throw new Failure($"the page could not be read: {wrong.Split('\n')[0].Cut(120)}");
        return r["result"]?["value"]?.DeepClone();
    }
    private async Task<string?> Said(string s, Frame? f = null, bool acts = false) => await Run(s, f, acts) is JsonValue v && v.TryGetValue<string>(out var t) ? t : null;
    private static JsonObject? Parse(string? s) { try { return s == null ? null : JsonNode.Parse(s) as JsonObject; } catch (JsonException) { return null; } }
    private Frame? FrameOf(string token) => frames.FindLast(f => f.Token == token);

    // MARK: Reading

    /// <summary>Why nothing may be read or done here, or null. The address is the new page's already, and what could be read is still the old one. A question of the old page can keep the new one away.</summary>
    private string? Closed => isClosing ? "this window is closed" : arriving && dialog == null ? "the new page hasn't come yet. Look again in a moment" : null;
    public async Task<View> Read()
    {
        if (Closed is { } no) return new([$"({no})"], []);
        var title = web.DocumentTitle;
        if (dialog is { } d)
        {
            List<string> all = [$"Page: {title} ({await Place()})", "-- the page asks, and waits for an answer --", d.Text];
            if (d.Kind == "prompt") all.Add($"[{field} field = \"{d.Value}\"]");
            all.Add($"[{ok} button \"OK\"]" + (d.Kind == "alert" ? "" : $" [{cancel} button \"Cancel\"]"));
            return new(all, []);
        }
        List<string> extra = [.. notes.TakeLast(5)];
        if (problem != null) extra.Add(problem);
        if (pdf is { } p)
        {
            var lines = p.Text.Split('\n').Select(l => l.TrimEnd('\r')).Where(l => l.Trim() != "").ToList();
            return new([$"PDF: {p.Name}, {p.Pages} pages ({Address})", $"[{savePdf} button \"Save this PDF to Downloads\"]", .. lines.Count == 0 ? ["(it has no readable text; it may be a scan)"] : lines.Take(600), .. lines.Count > 600 ? new[] { $"({lines.Count - 600} more lines not shown)" } : [], .. extra], []);
        }
        shown = [];
        if (await Look(null, 0) is not { } m) return new(["(empty page)", .. extra], []);
        var v = new View([$"Page: {title} ({(Address.StartsWith("file:") ? "local" : Address)})"], m.Items);
        await Add(m.Lines, v, 0, 0, 0);
        v.Lines.AddRange(extra);
        return Closed is { } late ? new([$"({late})"], []) : v; // another page may have come while this one was read
    }
    private async Task<View?> Look(Frame? f, int from)
    {
        if (Parse(await Said($"window.__agent?JSON.stringify(__agent.view({from})):null", f)) is not { } d) return null;
        return new([.. ((JsonArray?)d["lines"] ?? []).Select(l => l?.ToString() ?? "")], [.. ((JsonArray?)d["items"] ?? []).OfType<JsonArray>().Select(i => i.Select(n => (double)n!).ToArray()).Select(i => new Item((int)i[0], new(i[1], i[2], i[3], i[4]), i[5] == 1))]);
    }
    /// <summary>Puts what an embedded frame shows where the frame is.</summary>
    private async Task Add(List<string> lines, View v, int depth, double x, double y)
    {
        foreach (var l in lines)
        {
            if (!l.StartsWith("⟦frame ") || !l.EndsWith('⟧')) { v.Lines.Add(l); continue; }
            var p = l[7..^1].Split(' ');
            if (depth >= 3 || p.Length != 3 || frames.FindLastIndex(f => f.Token == p[0]) is not (>= 0 and var n)) continue;
            View? inner;
            try { inner = await Look(frames[n], (n + 1) * span); } catch (Exception e) when (e is Failure or ArgumentOutOfRangeException) { continue; }
            if (inner == null || inner.Lines.Count == 0) continue;
            shown.Add(n);
            double left = x + Number(p[1]), above = y + Number(p[2]);
            v.Items.AddRange(inner.Items.Select(i => i with { Rect = i.Rect with { X = i.Rect.X + left, Y = i.Rect.Y + above } }));
            v.Lines.Add("-- embedded frame --");
            await Add(inner.Lines, v, depth + 1, left, above);
            v.Lines.Add("-- end of frame --");
        }
    }
    private static double Number(string s) => double.TryParse(s, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var d) ? d : 0;
    private Frame? At(int n) => n >= 0 && n < frames.Count ? frames[n] : null;

    public async Task Settle()
    {
        double began = Awake.Now, last = -1;
        for (int still = 0, idle = 0; Awake.Now - began < 8;)
        {
            await Task.Delay(25);
            if (dialog != null || pdf != null || isClosing) return;
            // A page that was refused never starts, and nothing else says that it isn't coming.
            idle = loading ? 0 : idle + 1;
            if (arriving && idle > 3) arriving = false;
            if (arriving || saving > 0) { still = 0; continue; } // also a download, for as long as the limit allows
            // A page counts as loaded once it can be read and has its styles (without them, closed menus look open), even if pictures are still coming.
            double n;
            try { n = await Run("window.__agent&&(document.readyState=='complete'||document.readyState!='loading'&&__agent.styled())?__agent.changes:-1") is JsonValue v ? (double)v : -1; } catch (Failure) { n = -1; }
            if (n < 0) { still = 0; if (problem != null && !loading) return; continue; }
            foreach (var f in shown.ToList()) try { n += At(f) is { } frame && await Run("window.__agent?__agent.changes:0", frame) is JsonValue v ? (double)v : 0; } catch (Failure) { }
            still = n == last ? still + 1 : 0;
            last = n;
            if (still >= 2 || Awake.Now - began > 1) return;
        }
    }
    public async Task<string?> Find(string text)
    {
        if (Closed is { } no) throw new Failure(no);
        if (dialog != null || pdf != null) return null;
        await Read(); // which frames there are
        var count = 0;
        List<string> lines = [];
        foreach (var f in shown.Select(n => (int?)n).Prepend(null).ToList())
        {
            JsonObject? d;
            try { d = Parse(await Said($"window.__agent?JSON.stringify(__agent.find({(f + 1) * span ?? 0},{Json(text)})):null", f is { } i ? At(i) : null)); } catch (Failure) { continue; }
            if ((int?)d?["count"] is not (> 0 and var n)) continue;
            count += n;
            if (f != null) lines.Add("-- embedded frame --");
            lines.AddRange(((JsonArray?)d!["lines"] ?? []).Select(l => l?.ToString() ?? ""));
        }
        if (Closed is { } late) throw new Failure(late); // another page may have come while this one was read
        return count == 0 ? $"\"{text}\" is nowhere in what the page has loaded, also not out of view." : $"\"{text}\" is there {(count == 1 ? "once" : $"{count} times")} in all that the page has loaded, also out of view:\n{string.Join('\n', lines)}";
    }

    // MARK: Acting

    /// <summary>The frame an action belongs in, with the action in that frame's own ids and places.</summary>
    private async Task<(Frame? Frame, Act Act)> Route(Act a)
    {
        if (a.Id is { } i) return (i >= span ? At(i / span - 1) : null, a);
        if (a.X == null && a.Kind is not ("type" or "key")) return (null, a);
        Frame? frame = null;
        for (var k = 0; k < 3; k++)
        {
            if ((await Said($"__agent.inside({Json(a, null)})", frame))?.Split(' ') is not { Length: 3 } p || FrameOf(p[0]) is not { } f) break;
            frame = f;
            if (a is { X: { } x, Y: { } y }) a = a with { X = x - Number(p[1]), Y = y - Number(p[2]) };
        }
        return (frame, a);
    }
    /// <summary>The page, as it calls itself, that a step was last judged on. The step is for no other one, and only the page can check that without a gap.</summary>
    private string? judged;
    private static string Json(Act a, string? page) => Json(new { page, kind = a.Kind, id = a.Id, text = a.Text, x = a.X, y = a.Y, guarded = a.Guarded });

    public async Task<Control?> About(Act a)
    {
        judged = ""; // no page is another page too
        if (Closed != null) return null; // not even a name from there
        if (dialog is { } d)
        {
            judged = null;
            var isNo = a.Id == cancel || a.Kind == "key" && a.Text?.StartsWith("esc", StringComparison.OrdinalIgnoreCase) == true || d.Kind == "alert";
            return isNo || a.Kind == "set" ? null : new Control(a.Kind == "type" ? "field" : "dialog", d.Text); // what is typed there is only written, also a new line
        }
        var (frame, b) = await Route(a);
        if (Parse(await Said($"window.__agent?JSON.stringify({{page:__agent.page,control:__agent.about({Json(b, null)})}}):null", frame)) is not { } r) return null;
        judged = (string?)r["page"]; // also when nothing is there yet
        if (r["control"] is not JsonObject c) return null;
        string text(string k) => c[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "";
        bool flag(string k) => c[k] is JsonValue v && v.TryGetValue<bool>(out var y) && y;
        // In a form the page itself says which button it is.
        var (main, may, isMay) = c["submits"] is JsonValue s && s.TryGetValue<string>(out var t) ? (t, false, false)
            : Rules.Beside([.. (c["beside"] as JsonArray ?? []).Select(x => (string?)x ?? "")], text("name"), text("around"), text("language")) is var (b0, g0) ? (b0, g0, b0 != null) : default;
        return new Control(text("role"), text("name"), flag("secret"), flag("card"), flag("message"), main, text("around"), flag("dialog"), text("language")) { IsOld = flag("old"), IsGuess = may, IsMay = isMay };
    }
    public async Task<string> Row(Act a)
    {
        if (Closed != null || dialog != null) return "";
        var (frame, b) = await Route(a);
        return await Said($"window.__agent?__agent.row({Json(b, null)}):''", frame) ?? "";
    }
    public async Task<View> Mark()
    {
        var v = await Read();
        if (Closed != null || dialog != null) return v;
        foreach (var f in frames.TakeLast(40).Prepend(null).ToList()) try { if (await Said("window.__agent?__agent.mark():''", f) is { } t) v.Lines.Add(t); } catch (Failure) { }
        return v;
    }
    public async Task<Left> LeaveField(Act a)
    {
        if (Closed != null || dialog != null) return Left.Nothing;
        var (frame, b) = await Route(a);
        var was = await Run($"window.__agent?__agent.leave({Json(b, null)}):false", frame, true) is JsonValue v && v.TryGetValue<bool>(out var y) && y;
        if (dialog != null) return Left.Question;
        if (!was) return Left.Nothing; // a page can change by itself all the time, and that is not about a field
        await Settle();
        return dialog == null ? Left.Field : Left.Question;
    }
    public void Halt() => isHalted = true;

    public async Task<string?> Do(Act a)
    {
        if (a.Kind != "goto" && Closed is { } no) return no; // from a page that hangs there must be a way out
        if (dialog is { } d && a.Kind != "goto")
        {
            // It came up after the step was judged, so nobody has judged this answer.
            if (judged != null) { judged = null; return $"the page has just asked something. Look, and then click [{ok}] or [{cancel}]"; }
            var key = a.Kind == "key" ? (a.Text ?? "").ToLowerInvariant() : "";
            if (a is { Kind: "set", Id: field } or { Kind: "type" }) { d.Value = a.Text ?? ""; return null; }
            if (a is { Kind: "click", Id: ok } || key is "return" or "enter") { dialog = null; d.Answer(true); return null; }
            if (a is { Kind: "click", Id: cancel } || key.StartsWith("esc")) { dialog = null; d.Answer(false); return null; }
            return $"the page waits for an answer first: click [{ok}] or [{cancel}]";
        }
        if (pdf is { } p && a.Id == savePdf)
        {
            Directory.CreateDirectory(folder);
            var to = Free(p.Name, folder);
            try { await File.WriteAllBytesAsync(to, p.Bytes); File.WriteAllText(to + ":Zone.Identifier", "[ZoneTransfer]\r\nZoneId=3\r\n"); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { if (!File.Exists(to)) return $"it could not be saved: {e.Message}"; }
            notes.Add($"Saved to the user's Downloads folder: {Path.GetFileName(to)}");
            return null;
        }
        if (a.Kind == "goto")
        {
            if (a.Text?.ToLowerInvariant() == "back") { if (!web.CanGoBack) return "there is no page to go back to"; (loading, arriving, pdf) = (true, true, null); web.GoBack(); return null; }
            if (Links.Parse(a.Text) is not { Scheme: "https" } u) return "goto needs a full https address, or back";
            if (Rules.Site(u, askedByUser) is { } off) return off;
            await Go(u);
            return null;
        }
        var page = a.Kind == "scroll" ? null : judged; // that one isn't judged
        judged = null;
        var (frame, b) = await Route(a);
        const string notReady = "the page is not ready";
        async Task<string?> run(string s) => await Run($"window.__agent?__agent.{s}:'{notReady}'", frame, true) is { } r ? r.ToString() : null;
        var wrong = await run($"act({Json(b, page)})");
        if (wrong == null && dialog != null && a.Kind != "scroll") return unclear;
        while (wrong == more)
        {
            if (Closed is { } gone) return gone;
            if (isHalted || dialog != null) return "it was stopped before this was done";
            wrong = await run($"finish({(page == null ? "null" : Json(page))})");
            if (wrong != renamed) continue;
            // Something else can be at this place by now.
            if (b.Id == null) return a.Kind == "double_click" ? "what it says changed during this, so it may be done only in part. Look again" : "what it says changed when the field before it was left, so nothing was pressed. Look again";
            // "Close" can have become "Close account". That something is harmless was said about the old name.
            var c = await About(a);
            judged = null;
            var v = Rules.Judge(a, c, place: await Place());
            if (v.Is == Is.Never) return $"NOT DONE: {v.Why}";
            if (v.Is != Is.Fine) return $"NOT DONE: it now says \"{(c?.Name ?? "").Cut(60)}\", which {v.Kind.Words()}. Look, and ask the user first if it is still the right one";
            wrong = more;
        }
        if (wrong == null && dialog != null && a.Kind == "double_click") return unclear;
        return wrong != null || a.Kind != "scroll" || !Rx.Has(a.Text, "end|bottom") ? wrong : await ToEnd(frame);
    }
    /// <summary>To the very end, also of a list that loads more whenever it gets there. Such a list can go on for ever, so not for longer than this.</summary>
    private async Task<string?> ToEnd(Frame? frame)
    {
        const string changed = "the page changed meanwhile, so this may not be the end. Look";
        var here = loads;
        async Task<double?> tall() => Closed == null && dialog == null && loads == here && !isHalted && await Run("window.__agent?__agent.end():null", frame, true) is JsonValue v ? (double)v : null;
        if (await tall() is not { } last) return Closed ?? changed;
        double limit = Awake.Now + 20, still = Awake.Now;
        while (Awake.Now - still < 2)
        {
            await Task.Delay(80);
            // The time of a pause doesn't count.
            var t = Awake.Now;
            if (GoesOn is { } goesOn && !await goesOn()) return "the user has just said something new, so it stopped before the end";
            (limit, still) = (limit + Awake.Now - t, still + Awake.Now - t);
            if (await tall() is not { } h) return Closed ?? changed;
            if (h > last) (last, still) = (h, Awake.Now);
            if (Awake.Now > limit) return "it loads more and more, so this is not the end. What has come so far can be searched with find; scroll to the end again to go on";
        }
        return null;
    }
    public async Task<Box?> Spot(Act a)
    {
        if (Closed != null || dialog != null || pdf != null || a.Id is not { } i || (await Read()).Items.Where(x => x.Id == i).Select(x => (Box?)x.Rect).FirstOrDefault() is not { } r) return null;
        // Looked up by its place alone, also through frames, and then compared.
        var (frame, q) = await Route(new Act("click") { X = r.MidX, Y = r.MidY });
        return await Run($"window.__agent?__agent.same({Json(q with { Id = i }, null)}):false", frame) is JsonValue v && v.TryGetValue<bool>(out var y) && y ? r : null;
    }
    public async Task<Picture> Shoot()
    {
        const string asks = "the page asks something, and there is no picture until that is answered";
        if (dialog != null) throw new Failure(asks);
        if (Closed is { } no) throw new Failure(no);
        // The question can also come up in the middle of this, and then nothing is drawn any more.
        var r = await UnlessAsked(Cdp("Page.captureScreenshot", new { format = "png", captureBeyondViewport = false }));
        if (Closed is { } late) throw new Failure(late);
        if (r == null) throw new Failure(dialog != null ? asks : "the page was just being replaced");
        return (string?)r["data"] is { } s ? new(Convert.FromBase64String(s), width, height) : throw new Failure("there is no picture of this page");
    }
    /// <summary>What a practice page has recorded about itself, for tests.</summary>
    internal async Task<string?> InPage(string expression) => (string?)(await Cdp("Runtime.evaluate", new { expression = $"JSON.stringify({expression})", returnByValue = true }))["result"]?["value"];

    public async Task Close()
    {
        (isHalted, isClosing) = (true, true);
        if (dialog is { } d) { dialog = null; try { d.Answer(false); } catch (COMException) { } }
        Release();
        if (web != null)
        {
            // The profile goes with everything that the pages have left in it. That has to be said while it is still open.
            foreach (var step in new Action[] { web.Stop, () => web.Profile.Delete(), controller.Close })
                try { step(); } catch (Exception e) when (e is COMException or InvalidOperationException or ObjectDisposedException) { }
        }
        else if (controller != null) controller.Close();
        open.TryRemove(profile, out _);
        if (!home.IsNull) { PInvoke.DestroyWindow(home); home = default; }
        await Task.CompletedTask;
    }
}
