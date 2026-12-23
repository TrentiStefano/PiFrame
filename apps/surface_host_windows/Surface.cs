using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;

// One visual in one WebView2 browser with a profile of its own, inside a window the caller owns.
// The payload is model-written and hostile: it is served from a synthetic origin under the
// strictest policy that lets it run, and all traffic goes to a port nobody listens on.
internal sealed class Surface : IDisposable
{
    internal const int MaxMessageLength = 16 * 1024;
    // Above the client's own limit, so that the client names the failure; past it the surface stops itself.
    private const int FloodMessagesPerSecond = 40;
    private const int FloodWindowMs = 1000;
    private const int SupervisePollMs = 250;
    // Well above the longest legitimate stall seen, the first WebRTC object of a renderer.
    private const int UnresponsiveLimitMs = 10000;
    // Close enough to the limit that the surface can no longer allocate anything useful.
    private const long MemoryStopBytes = ProcessGroup.MemoryLimitBytes / 10 * 9;
    private const int BrowserExitMs = 5000;
    private const int VirtualKeyEscape = 0x1B;

    // No script at all: the canvas page's own script is injected by the host, and the model's runs
    // in a worker that inherits this.
    private const string CanvasPolicy =
        "default-src 'none'; style-src 'unsafe-inline'; worker-src blob:; base-uri 'none'; " +
        "form-action 'none'; frame-ancestors 'none'; sandbox allow-scripts";
    // A self-contained document needs its inline script and style, and nothing else: no eval, no
    // loaded script, image, font, frame or worker. The sandbox gives it an opaque origin without
    // storage, popups, forms, dialogs, printing or top navigation.
    private const string DocumentPolicy =
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'; " +
        "form-action 'none'; frame-ancestors 'none'; sandbox allow-scripts";
    private const string DeniedFeatures =
        "accelerometer=(), ambient-light-sensor=(), autoplay=(), bluetooth=(), camera=(), clipboard-read=(), " +
        "clipboard-write=(), display-capture=(), encrypted-media=(), fullscreen=(), gamepad=(), geolocation=(), " +
        "gyroscope=(), hid=(), idle-detection=(), local-fonts=(), magnetometer=(), microphone=(), midi=(), " +
        "otp-credentials=(), payment=(), publickey-credentials-get=(), screen-wake-lock=(), serial=(), " +
        "storage-access=(), usb=(), window-management=(), xr-spatial-tracking=()";

    private readonly ProcessGroup group;
    private readonly Control window;
    private readonly string profile;
    private readonly FileStream ownership;
    private readonly string document;
    private readonly Socket deadProxy = ReserveDeadProxy();
    private readonly Stopwatch messageWindow = new Stopwatch();
    private CoreWebView2Environment environment;
    private CoreWebView2Controller controller;
    private Process browser;
    private string kind;
    private string source;
    private string[] libraries;
    private string title;
    private readonly TaskCompletionSource<bool> loaded = new TaskCompletionSource<bool>();
    private bool initialNavigation = true;
    private bool active = true;
    private bool processFailed;
    private ClipboardGuard clipboard;
    private bool focusRequested;
    private int messages;

    // Which protections are on. Only the self-test's control and the probe build turn one off.
    // The self-test sets none: its peer connections hold a page longer, and it has its own deadline.
    internal bool Supervised = true;
    internal bool DocumentLayer = true;
    internal bool NetworkLayer = true;
#if PROBE
    internal string NetLog;
#endif
    // Text from the untrusted visual, at most MaxMessageLength + 1 characters.
    internal event Action<string> Message;
    // Events of the host itself: focus, wheel. The visual cannot produce them, except wheel.
    internal event Action<string> Notice;
    internal event Action<string> Gone;

    internal Surface(ProcessGroup group, Control window)
    {
        this.group = group;
        this.window = window;
        profile = Profile.NewPath();
        ownership = Profile.Claim(profile);
        document = "https://" + Guid.NewGuid().ToString("N") + ".piframe-surface.invalid/";
    }

    internal CoreWebView2 Core { get { return controller.CoreWebView2; } }

    internal CoreWebView2Controller Controller { get { return controller; } }

    internal string RuntimeVersion { get { return environment.BrowserVersionString; } }

    // The WebView2 Runtime the self-test passed on, or null to accept any (probes and the self-test).
    internal string ExpectedRuntime;

    // The window the focus returns to when it leaves the visual.
    internal IntPtr FocusOwner;

    // Returns once the visual's program is running and can be sent its start message.
    // The libraries are PiFrame's own script text, sent by the client: nothing is fetched and no policy
    // allows any of it from anywhere. They run before the visual's program.
    internal async Task Start(string kind, string source, string title, string[] libraries = null)
    {
        if (kind != "canvas" && kind != "document") throw new InvalidOperationException("Unknown visual kind.");
        this.kind = kind;
        this.source = source;
        this.title = title;
        this.libraries = libraries ?? new string[0];
        var options = new CoreWebView2EnvironmentOptions(BrowserArguments());
        environment = await CoreWebView2Environment.CreateAsync(null, profile, options);
        CheckActive();
        // The Runtime may have updated since that self-test: nothing of the visual's loads on another one.
        if (ExpectedRuntime != null && RuntimeVersion != ExpectedRuntime)
        {
            throw new InvalidOperationException("runtime-changed");
        }
        controller = await environment.CreateCoreWebView2ControllerAsync(window.Handle);
        CheckActive();
        var core = controller.CoreWebView2;
        browser = Process.GetProcessById((int)core.BrowserProcessId);
        if (!group.Contains(browser))
        {
            throw new InvalidOperationException("The browser process is outside the helper's Job Object.");
        }
        Restrict(core);
        clipboard = new ClipboardGuard(group, () => Fail("clipboard"));
        core.AddWebResourceRequestedFilter(DocumentLayer ? "*" : document + "*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += ServeResource;
        if (DocumentLayer) GateNavigation(core);
        core.WebMessageReceived += ReceiveMessage;
        core.ProcessFailed += (sender, args) => processFailed = true;
        await core.AddScriptToExecuteOnDocumentCreatedAsync(Resource(kind + ".js"));
        // After the page's own script, which has taken what it relies on. A canvas gets them in its worker.
        if (kind == "document")
        {
            foreach (var library in this.libraries) await core.AddScriptToExecuteOnDocumentCreatedAsync(library);
        }
        // The document's scripts have run by then; resources it asks for in vain may still be pending.
        core.DOMContentLoaded += (sender, args) => loaded.TrySetResult(true);
        core.NavigationCompleted += (sender, args) =>
        {
            if (!args.IsSuccess) loaded.TrySetException(new InvalidOperationException("The visual's page could not load."));
        };
        Fit();
        window.SizeChanged += (sender, args) => Fit();
        core.Navigate(document);
        if (Supervised) { var supervisor = Supervise(); }
        await loaded.Task;
        CheckActive();
        // The file picker would hand a local file to the script. It takes a gesture, and the client
        // shows no visual before this call has returned.
        await core.CallDevToolsProtocolMethodAsync("Page.enable", "{}");
        await core.CallDevToolsProtocolMethodAsync("Page.setInterceptFileChooserDialog", "{\"enabled\":true}");
        if (kind == "canvas")
        {
            core.PostWebMessageAsJson(Json(new Dictionary<string, object>
                { { "type", "load-worker" }, { "source", source }, { "libraries", this.libraries } }));
        }
    }

    // One JSON message of the client to the visual.
    internal void Post(string json)
    {
        if (!active || controller == null) return;
        var message = new JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(json)
            as Dictionary<string, object>;
        object theme, background;
        if (message != null && message.TryGetValue("theme", out theme) && theme is Dictionary<string, object> &&
            ((Dictionary<string, object>)theme).TryGetValue("background", out background) && background is string)
        {
            controller.DefaultBackgroundColor = Parse((string)background);
        }
        Core.PostWebMessageAsJson(json);
    }

    internal void SetScale(double scale)
    {
        if (controller == null) return;
        controller.ShouldDetectMonitorScaleChanges = false;
        controller.RasterizationScale = scale;
    }

    internal void Moved()
    {
        if (controller != null && active) controller.NotifyParentWindowPositionChanged();
    }

    internal void Focus(bool backwards)
    {
        if (controller == null || !active) return;
        focusRequested = true;
        controller.MoveFocus(backwards ? CoreWebView2MoveFocusReason.Previous : CoreWebView2MoveFocusReason.Next);
    }

    internal async Task<string> Snapshot()
    {
        using (var stream = new MemoryStream())
        {
            await Core.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, stream);
            return Convert.ToBase64String(stream.ToArray());
        }
    }

    private static Color Parse(string css)
    {
        int rgb;
        if (css.Length != 7 || css[0] != '#' ||
            !int.TryParse(css.Substring(1), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out rgb))
        {
            return Color.White;
        }
        return Color.FromArgb(255, Color.FromArgb(rgb));
    }

    private void Fit()
    {
        if (controller != null && active) controller.Bounds = new Rectangle(Point.Empty, window.ClientSize);
    }

    private void CheckActive()
    {
        if (!active) throw new OperationCanceledException("The surface was stopped.");
    }

    private void Restrict(CoreWebView2 core)
    {
        core.Settings.AreHostObjectsAllowed = false;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.AreDefaultContextMenusEnabled = false;
        core.Settings.AreDefaultScriptDialogsEnabled = false;
        core.Settings.AreBrowserAcceleratorKeysEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.IsPasswordAutosaveEnabled = false;
        core.Settings.IsGeneralAutofillEnabled = false;
        core.Settings.IsZoomControlEnabled = false;
        core.Settings.IsPinchZoomEnabled = false;
        core.Settings.IsSwipeNavigationEnabled = false;
        core.IsMuted = true;
        controller.AllowExternalDrop = false;
        controller.GotFocus += (sender, args) =>
        {
            // A script must not take the keyboard from PiFrame: only Tab or a pressed button may.
            if (!focusRequested && !ButtonDown()) ReturnFocus();
            focusRequested = false;
        };
        controller.MoveFocusRequested += (sender, args) =>
        {
            args.Handled = true;
            ReturnFocus();
            Tell(args.Reason == CoreWebView2MoveFocusReason.Previous ? "focus=previous" : "focus=next");
        };
        controller.AcceleratorKeyPressed += (sender, args) =>
        {
            // Nothing is copied out of a visual, so that any clipboard write is its script's (ClipboardGuard).
            if (IsCopy(args.VirtualKey))
            {
                args.Handled = true;
                return;
            }
            if (args.VirtualKey != VirtualKeyEscape || args.KeyEventKind != CoreWebView2KeyEventKind.KeyDown) return;
            args.Handled = true;
            ReturnFocus();
            Tell("focus=escape");
        };
    }

    // Ctrl+C, Ctrl+X, Ctrl+Insert and Shift+Delete.
    private static bool IsCopy(uint key)
    {
        bool control = (GetKeyState(0x11) & 0x8000) != 0, shift = (GetKeyState(0x10) & 0x8000) != 0;
        return control && (key == 'C' || key == 'X' || key == 0x2D) || shift && key == 0x2E;
    }

    private void ReturnFocus()
    {
        if (FocusOwner != IntPtr.Zero) SetFocus(FocusOwner);
    }

    private static bool ButtonDown()
    {
        return (GetKeyState(1) & 0x8000) != 0 || (GetKeyState(2) & 0x8000) != 0;
    }

    private void Tell(string notice)
    {
        var handler = Notice;
        if (handler != null && active) handler(notice);
    }

    private string BrowserArguments()
    {
        // Present even without the network layer, so that no run can leave this machine by name
        // or announce a WebRTC candidate over multicast.
        string arguments = "--disable-background-networking " +
            "--host-resolver-rules=\"MAP * ~NOTFOUND, EXCLUDE 127.0.0.1\" " +
            "--disable-features=WebRtcHideLocalIpsWithMdns,msSmartScreenProtection";
#if PROBE
        if (NetLog != null) arguments += " --log-net-log=\"" + NetLog + "\"";
#endif
        if (NetworkLayer)
        {
            arguments += " --proxy-server=http://" + deadProxy.LocalEndPoint + " --proxy-bypass-list=<-loopback> " +
                "--webrtc-ip-handling-policy=disable_non_proxied_udp";
        }
        return arguments;
    }

    // A port that is bound and never listens: every connection is refused, and no other program
    // can take the port and become the proxy.
    private static Socket ReserveDeadProxy()
    {
        var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        socket.ExclusiveAddressUse = true;
        socket.Bind(new IPEndPoint(IPAddress.Loopback, 0));
        return socket;
    }

    private void GateNavigation(CoreWebView2 core)
    {
        core.NavigationStarting += (sender, args) =>
        {
            args.Cancel = !initialNavigation || args.Uri != document;
            initialNavigation = false;
        };
        core.FrameNavigationStarting += (sender, args) => args.Cancel = true;
        core.NewWindowRequested += (sender, args) => args.Handled = true;
        core.DownloadStarting += (sender, args) => args.Cancel = true;
        core.PermissionRequested += (sender, args) => args.State = CoreWebView2PermissionState.Deny;
    }

    private void ServeResource(object sender, CoreWebView2WebResourceRequestedEventArgs args)
    {
        var request = args.Request;
        if (!active || request.Method != "GET" || request.Uri != document)
        {
            args.Response = environment.CreateWebResourceResponse(null, 403, "Blocked", "Cache-Control: no-store");
            return;
        }
        string body = kind == "document"
            ? source
            : Resource("canvas.html").Replace("<title></title>", "<title>" + WebUtility.HtmlEncode(title) + "</title>");
        string headers = "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n" +
            "X-DNS-Prefetch-Control: off\r\nPermissions-Policy: " + DeniedFeatures;
        if (DocumentLayer)
        {
            headers += "\r\nContent-Security-Policy: " + (kind == "document" ? DocumentPolicy : CanvasPolicy);
        }
        args.Response = environment.CreateWebResourceResponse(
            new MemoryStream(Encoding.UTF8.GetBytes(body)), 200, "OK", headers);
    }

    private static string Resource(string name)
    {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (var reader = new StreamReader(stream, Encoding.UTF8))
        {
            return reader.ReadToEnd();
        }
    }

    private void ReceiveMessage(object sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (!active) return;
        string message;
        try
        {
            message = args.TryGetWebMessageAsString() ?? "";
        }
        catch (ArgumentException)
        {
            // Not a string: the client refuses the empty text.
            message = "";
        }

        if (!messageWindow.IsRunning || messageWindow.ElapsedMilliseconds >= FloodWindowMs)
        {
            messageWindow.Restart();
            messages = 0;
        }
        if (++messages > FloodMessagesPerSecond)
        {
            Fail("flood");
            return;
        }

        int delta;
        if (message.StartsWith("wheel:", StringComparison.Ordinal))
        {
            // A script can forge this, so it only counts while the pointer is over the visual.
            messages--;
            if (PointerOver() && int.TryParse(message.Substring(6), NumberStyles.AllowLeadingSign,
                    CultureInfo.InvariantCulture, out delta) && delta != 0)
            {
                Tell("wheel=" + Math.Max(-MaxWheel, Math.Min(MaxWheel, delta)).ToString(CultureInfo.InvariantCulture));
            }
            return;
        }

        var handler = Message;
        if (handler == null) return;
        handler(message.Length > MaxMessageLength ? message.Substring(0, MaxMessageLength + 1) : message);
    }

    private const int MaxWheel = 1000;

    private bool PointerOver()
    {
        return window.IsHandleCreated && window.RectangleToScreen(window.ClientRectangle).Contains(Cursor.Position);
    }

    // The job's hard limits bound what a surface can take. This stops the surface when it stops
    // answering, fails or runs into the memory limit.
    private async Task Supervise()
    {
        Task<string> ping = null;
        var waiting = new Stopwatch();
        // A canvas visual runs in a worker, which the page asks on the host's behalf.
        string question = kind == "canvas" ? "window.piframeSilence ? window.piframeSilence() : 0" : "0";
        while (active)
        {
            double silence = 0;
            if (ping != null && ping.IsCompleted && ping.Status == TaskStatus.RanToCompletion)
            {
                double.TryParse(ping.Result, NumberStyles.Float, CultureInfo.InvariantCulture, out silence);
            }
            if (ping == null || ping.IsCompleted)
            {
                ping = Core.ExecuteScriptAsync(question);
                waiting.Restart();
            }
            await Task.Delay(SupervisePollMs);
            if (!active) return;
            string reason = group.PeakMemoryBytes >= MemoryStopBytes && group.Budgeted ? "memory"
                : processFailed ? "process-failed"
                : silence >= UnresponsiveLimitMs ||
                    !ping.IsCompleted && waiting.ElapsedMilliseconds >= UnresponsiveLimitMs ? "unresponsive"
                : null;
            if (reason != null)
            {
                Fail(reason);
                return;
            }
        }
    }

    private void Fail(string reason)
    {
        if (!active) return;
        // The reason is told first: stopping also ends a start that is still waiting.
        var handler = Gone;
        if (handler != null) handler(reason);
        Dispose();
    }

    // Stops the script at once. The profile goes with Remove, after the browser let go of it.
    public void Dispose()
    {
        if (!active) return;
        active = false;
        loaded.TrySetException(new OperationCanceledException("The surface was stopped."));
        if (controller != null) controller.Close();
        if (clipboard != null) clipboard.Dispose();
        deadProxy.Dispose();
    }

    // The window thread keeps running meanwhile: the browser only closes while messages are pumped.
    internal async Task Remove()
    {
        Dispose();
        using (browser)
        {
            if (browser != null && !await Task.Run(() => browser.WaitForExit(BrowserExitMs))) return;
        }
        ownership.Dispose();
        Profile.Remove(profile);
    }

    internal static string Json(object value)
    {
        return new JavaScriptSerializer { MaxJsonLength = int.MaxValue }.Serialize(value);
    }

    [DllImport("user32.dll")]
    private static extern IntPtr SetFocus(IntPtr window);

    [DllImport("user32.dll")]
    private static extern short GetKeyState(int key);
}
