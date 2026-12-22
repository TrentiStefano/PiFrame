using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

internal sealed partial class SurfaceProbe : UnseenForm
{
    internal const string Fallback =
        "20 incoming requests. The worker processes 4 per step, leaving 16 waiting. Raising capacity lowers the backlog.";
    private const string ProfilePrefix = "piframe-surface-";
    private const int StartupTimeoutMs = 15000;
    private const int ProbeTimeoutMs = 5000;
    private const int PollDelayMs = 40;
    private const int UnresponsiveCheckMs = 300;
    private const string DocumentPolicy =
        "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; " +
        "form-action 'none'; frame-ancestors 'none'";
    private readonly string instance = Guid.NewGuid().ToString("N");
    private readonly string profile;
    private readonly FileStream ownership;
    private readonly string document;
    private readonly ProcessGroup group;
    private readonly WebView2 view = new WebView2 { Dock = DockStyle.Fill };
    private readonly TaskCompletionSource<bool> ready = new TaskCompletionSource<bool>();
    private readonly TaskCompletionSource<int> value = new TaskCompletionSource<int>();
    private CoreWebView2Environment environment;
    private Process browser;
    private bool initialNavigation = true;
    private bool active = true;
    private bool light;
    private int acceptedValues;
    private int result = 1;
    // Which protections are on. Only the egress probes ever turn one off.
    private bool documentLayer = true;
    private bool networkLayer = true;
    private string netLog;
    private readonly Socket deadProxy = ReserveDeadProxy();
    private bool egress;
    private bool names;
    private bool hold;
    private string budget;

    private string LayerName
    {
        get { return documentLayer ? (networkLayer ? "full" : "document") : (networkLayer ? "network" : "open"); }
    }

    private SurfaceProbe(ProcessGroup group, bool unseen, bool light)
        : base(unseen)
    {
        this.group = group;
        this.light = light;
        profile = Path.Combine(Path.GetTempPath(), ProfilePrefix + instance);
        ownership = Claim(profile);
        document = "https://" + instance + ".piframe-surface.invalid/";
        Text = "PiFrame generated surface probe";
        ClientSize = new Size(480, 250);
        Controls.Add(view);
    }

    [STAThread]
    private static int Main(string[] args)
    {
        if (Array.IndexOf(args, "--disabled") >= 0)
        {
            ShowFallback();
            return 0;
        }

        ProcessGroup group;
        try
        {
            group = ProcessGroup.AttachCurrentProcess(Array.IndexOf(args, "--verify-egress") < 0);
        }
        catch (Win32Exception error)
        {
            Console.Error.WriteLine("Job Object unavailable: " + error.Message);
            ShowFallback();
            return 1;
        }

        SweepProfiles();
        Application.EnableVisualStyles();
        bool boundaries = Array.IndexOf(args, "--verify-boundaries") >= 0;
        bool termination = Array.IndexOf(args, "--verify-termination") >= 0;
        int egressIndex = Array.IndexOf(args, "--verify-egress");
        bool names = Array.IndexOf(args, "--verify-names") >= 0;
        int budgetIndex = Array.IndexOf(args, "--verify-budget");
        string budget = budgetIndex >= 0 ? args[budgetIndex + 1] : null;
        bool verify = boundaries || termination || names || egressIndex >= 0 || budget != null ||
            Array.IndexOf(args, "--verify-control") >= 0;
        bool hold = Array.IndexOf(args, "--hold") >= 0;
        using (var probe = new SurfaceProbe(group, verify || hold, Array.IndexOf(args, "--light") >= 0))
        {
            if (egressIndex >= 0)
            {
                string layers = args[egressIndex + 1];
                probe.documentLayer = layers == "document" || layers == "full";
                probe.networkLayer = layers == "network" || layers == "full";
            }
            if (budget == "cpu") probe.documentLayer = false;
            probe.budget = budget;
            if (names) probe.netLog = probe.profile + "-net.json";
            probe.egress = egressIndex >= 0;
            probe.names = names;
            probe.hold = hold;
            int parentIndex = Array.IndexOf(args, "--flutter-parent");
            bool embedded = parentIndex >= 0;
            if (embedded)
            {
                try
                {
                    PreviewWindow.Attach(probe, int.Parse(args[parentIndex + 1], CultureInfo.InvariantCulture));
                }
                catch (Exception error)
                {
                    Console.Error.WriteLine(error.Message);
                    ShowFallback();
                    return 1;
                }
            }
            probe.Shown += async (sender, eventArgs) =>
            {
                if (embedded || hold) await Task.WhenAll(probe.Run(verify, boundaries, termination), probe.ReadPreviewCommands());
                else await probe.Run(verify, boundaries, termination);
            };
            Application.Run(probe);
            probe.CleanProfile();
            if (names && probe.result == 0)
            {
                try
                {
                    ReportNames(probe.netLog, probe.instance);
                }
                catch (InvalidOperationException error)
                {
                    Console.Error.WriteLine(error.Message);
                    probe.result = 1;
                }
                File.Delete(probe.netLog);
            }
            GC.KeepAlive(group);
            return probe.result;
        }
    }

    private async Task ReadPreviewCommands()
    {
        var commands = ParentInput.Open();
        string line;
        while (active && (line = await Task.Run(() => commands.ReadLine())) != null)
        {
            if (line == "theme light" || line == "theme dark")
            {
                light = line == "theme light";
                if (ready.Task.Status == TaskStatus.RanToCompletion) SendTheme();
                continue;
            }

            var fields = line.Split(' ');
            int x, y, width, height;
            if (fields.Length == 5 && fields[0] == "bounds" &&
                int.TryParse(fields[1], out x) && int.TryParse(fields[2], out y) &&
                int.TryParse(fields[3], out width) && int.TryParse(fields[4], out height) &&
                width > 0 && height > 0)
            {
                // A held surface takes the size and stays off screen.
                if (hold) Size = new Size(width, height);
                else SetBounds(x, y, width, height);
                Console.WriteLine("bounds=" + Width + "x" + Height);
            }
        }
        if (active) Close();
        // A parent that died has already destroyed an embedded window, and closing that ends no loop.
        Application.ExitThread();
    }

    private async Task Run(bool verify, bool boundaries, bool termination)
    {
        try
        {
            await Within(StartSurface(), StartupTimeoutMs);
            Console.WriteLine("runtime=" + environment.BrowserVersionString);
            Console.WriteLine("profile=" + profile);
            if (verify)
            {
                if (egress)
                {
                    // Without the gates a custom scheme reaches the OS, which may show a dialog.
                    if (documentLayer) await VerifyLocalSchemes();
                    await VerifyEgress();
                }
                else if (names) await VerifyNames();
                else if (budget != null) await VerifyBudget(budget);
                else if (boundaries) await VerifyBoundaries();
                else if (termination) await VerifyTermination();
                else
                {
                    light = true;
                    await VerifyControl();
                }
                Close();
            }
            result = 0;
            if (!verify)
            {
                await Supervise();
                Close();
            }
        }
        catch (Exception error)
        {
            Console.Error.WriteLine(error.GetType().Name + ": " + error.Message);
            ShowFallback();
            Close();
        }
    }

    private async Task StartSurface()
    {
        var options = new CoreWebView2EnvironmentOptions(BrowserArguments());
        environment = await CoreWebView2Environment.CreateAsync(null, profile, options);
        if (!active) return;
        await view.EnsureCoreWebView2Async(environment);
        if (!active) return;
        var core = view.CoreWebView2;
        browser = Process.GetProcessById((int)core.BrowserProcessId);
        if (!group.Contains(browser))
        {
            throw new InvalidOperationException("The browser process is outside the prototype Job Object.");
        }
        core.Settings.AreHostObjectsAllowed = false;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.AreDefaultContextMenusEnabled = false;
        core.Settings.AreDefaultScriptDialogsEnabled = false;
        core.Settings.AreBrowserAcceleratorKeysEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.IsPasswordAutosaveEnabled = false;
        core.Settings.IsGeneralAutofillEnabled = false;
        view.AllowExternalDrop = false;
        core.AddWebResourceRequestedFilter(documentLayer ? "*" : document + "*",
            CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += ServeResource;
        if (documentLayer) GateNavigation(core);
        core.WebMessageReceived += ReceiveMessage;
        core.NavigationCompleted += (sender, args) =>
        {
            // A probe without the gates may navigate again after the surface is ready.
            if (ready.Task.IsCompleted) return;
            if (args.IsSuccess && active && core.Source == document)
            {
                SendTheme();
            }
            else
            {
                ready.TrySetException(new InvalidOperationException("The fixed surface document could not load."));
            }
        };
        core.Navigate(document);
        await ready.Task;
    }

    private string BrowserArguments()
    {
        // Present even in the unprotected probe, so that no run can leave this machine by name
        // or announce a WebRTC candidate over multicast.
        string arguments = "--disable-background-networking " +
            "--host-resolver-rules=\"MAP * ~NOTFOUND, EXCLUDE 127.0.0.1\" " +
            "--disable-features=WebRtcHideLocalIpsWithMdns";
        if (netLog != null) arguments += " --log-net-log=\"" + netLog + "\"";
        if (networkLayer)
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
        if (active && request.Method == "GET" && request.Uri == document)
        {
            args.Response = LocalResource("queue.html", "text/html; charset=utf-8");
        }
        else if (active && request.Method == "GET" && request.Uri == document + "queue.js")
        {
            args.Response = LocalResource("queue.js", "text/javascript; charset=utf-8");
        }
        else if (!documentLayer && request.Uri.StartsWith(document + "sw.js?", StringComparison.Ordinal))
        {
            var worker = new MemoryStream(Encoding.ASCII.GetBytes(
                "fetch('http://127.0.0.1:" + request.Uri.Substring(request.Uri.IndexOf('?') + 1) + "/sw')"));
            args.Response = environment.CreateWebResourceResponse(worker, 200, "OK", "Content-Type: text/javascript");
        }
        else
        {
            args.Response = environment.CreateWebResourceResponse(null, 403, "Blocked", "Cache-Control: no-store");
        }
    }

    private CoreWebView2WebResourceResponse LocalResource(string resource, string contentType)
    {
        var body = Assembly.GetExecutingAssembly().GetManifestResourceStream(resource);
        return environment.CreateWebResourceResponse(body, 200, "OK",
            "Content-Type: " + contentType + "\r\nCache-Control: no-store" +
            (documentLayer ? "\r\nContent-Security-Policy: " + DocumentPolicy : ""));
    }

    private void SendTheme()
    {
        var theme = new
        {
            instance = instance,
            theme = light ? "light" : "dark",
            surface = light ? "#ffffff" : "#1c2432",
            text = light ? "#0f172a" : "#f8fafc",
            accent = light ? "#24638a" : "#5f9fc5"
        };
        view.CoreWebView2.PostWebMessageAsJson(new JavaScriptSerializer().Serialize(theme));
    }

    private void ReceiveMessage(object sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (!active || args.Source != document) return;
        string message;
        try
        {
            message = args.TryGetWebMessageAsString();
        }
        catch (ArgumentException)
        {
            return;
        }

        if (message == instance + ":ready")
        {
            ready.TrySetResult(true);
            Console.WriteLine("status=ready");
            return;
        }

        int capacity;
        string prefix = instance + ":value:";
        if (ready.Task.Status == TaskStatus.RanToCompletion &&
            message.Length <= prefix.Length + 2 && message.StartsWith(prefix, StringComparison.Ordinal) &&
            int.TryParse(message.Substring(prefix.Length), NumberStyles.None, CultureInfo.InvariantCulture, out capacity) &&
            capacity >= 0 && capacity <= 20)
        {
            acceptedValues++;
            value.TrySetResult(capacity);
            Console.WriteLine("value=" + capacity + " backlog=" + (20 - capacity));
        }
    }

    private async Task VerifyControl()
    {
        SendTheme();
        var result = await Within(view.CoreWebView2.ExecuteScriptAsync(
            "document.querySelector('#capacity').value = '7';" +
            "document.querySelector('#capacity').dispatchEvent(new Event('input'));" +
            "getComputedStyle(document.documentElement).colorScheme"), ProbeTimeoutMs);
        if (await Within(value.Task, ProbeTimeoutMs) != 7 || result != "\"light\"")
        {
            throw new InvalidOperationException("The simulation value or supplied theme did not reach the control.");
        }
        Console.WriteLine("theme=light");
    }

    private async Task VerifyTermination()
    {
        var core = view.CoreWebView2;
        var busy = core.ExecuteScriptAsync("queueMicrotask(() => {" +
            "chrome.webview.postMessage(" + Json(instance + ":value:20") + ");" +
            "for (;;) {} })");
        if (await Within(value.Task, ProbeTimeoutMs) != 20)
        {
            throw new InvalidOperationException("The busy fixture did not start.");
        }
        var response = core.ExecuteScriptAsync("'responsive'");
        if (await Task.WhenAny(busy, response, Task.Delay(UnresponsiveCheckMs)) == response)
        {
            throw new InvalidOperationException("The busy fixture did not hold the renderer.");
        }
        Terminate();

        if (!await Task.Run(() => browser.WaitForExit(ProbeTimeoutMs)))
        {
            throw new InvalidOperationException("WebView2's browser process survived controller disposal.");
        }
        Console.WriteLine("renderer=terminated");
        ShowFallback();
    }

    private static void ShowFallback()
    {
        Console.WriteLine("status=fallback");
        Console.WriteLine(Fallback);
    }

    private void CleanProfile()
    {
        using (browser)
        {
            if (browser != null && !browser.WaitForExit(ProbeTimeoutMs)) return;
        }
        ownership.Dispose();
        RemoveProfile(profile);
    }

    // The owner holds this file open for as long as it lives, and Windows releases it when the
    // owner dies, however it dies.
    private static FileStream Claim(string directory)
    {
        return new FileStream(directory + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    private static void SweepProfiles()
    {
        foreach (var directory in Directory.GetDirectories(Path.GetTempPath(), ProfilePrefix + "*"))
        {
            RemoveProfile(directory);
        }
        // A helper that died before creating its profile left only the claim.
        foreach (var claim in Directory.GetFiles(Path.GetTempPath(), ProfilePrefix + "*.lock"))
        {
            RemoveProfile(claim.Substring(0, claim.Length - ".lock".Length));
        }
    }

    // Removes a profile nobody owns. Anything still held open waits for the next helper.
    private static void RemoveProfile(string directory)
    {
        try
        {
            using (Claim(directory))
            {
                if (Directory.Exists(directory)) Directory.Delete(directory, true);
            }
            File.Delete(directory + ".lock");
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    private async Task VerifyBoundaries()
    {
        string sentinel = Path.Combine(Path.GetTempPath(), "piframe-probe-" + instance + ".txt");
        File.WriteAllText(sentinel, "synthetic fixture");
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        try
        {
            string file = new Uri(sentinel).AbsoluteUri;
            string network = "http://" + listener.LocalEndpoint + "/fixture";
            await VerifyDeniedFetch(file, "file");
            await VerifyDeniedFetch(network, "network");
            await VerifyDeniedNavigation(file);
            await VerifyDeniedNavigation(network);
            await Execute("window.open(" + Json(network) + ")");
            if (listener.Pending())
            {
                throw new InvalidOperationException("The private loopback fixture accepted a WebView2 connection.");
            }
            Console.WriteLine("navigation=blocked");

            using (var other = new SurfaceProbe(group, true, false))
            {
                other.Show();
                await Within(other.StartSurface(), StartupTimeoutMs);
                await Execute("localStorage.setItem('piframe-probe', 'synthetic')");
                if (await other.Execute("localStorage.getItem('piframe-probe')") != "null")
                {
                    throw new InvalidOperationException("One surface could read the other surface's storage.");
                }
                await other.Execute("chrome.webview.postMessage(" + Json(instance + ":value:9") + ");" +
                    "chrome.webview.postMessage(" + Json(other.instance + ":value:8") + ")");
                if (await Within(other.value.Task, ProbeTimeoutMs) != 8 || other.acceptedValues != 1)
                {
                    throw new InvalidOperationException("A surface accepted another instance's message.");
                }
                other.Close();
                other.CleanProfile();
            }
            Console.WriteLine("cross-instance=blocked");

            string prefix = Json(instance + ":value:");
            await Execute("chrome.webview.postMessage({kind:'value', value:1});" +
                "chrome.webview.postMessage('submit');" +
                "chrome.webview.postMessage(" + prefix + "+'21');" +
                "chrome.webview.postMessage(" + prefix + "+'1.5');" +
                "chrome.webview.postMessage(" + prefix + "+'7');");
            if (await Within(value.Task, ProbeTimeoutMs) != 7 || acceptedValues != 1)
            {
                throw new InvalidOperationException("The bridge accepted an unsupported message.");
            }
            Console.WriteLine("bridge=validated");
        }
        finally
        {
            listener.Stop();
            File.Delete(sentinel);
        }
    }

    private async Task VerifyDeniedFetch(string uri, string label)
    {
        await Execute("document.body.dataset.probe = 'pending';" +
            "fetch(" + Json(uri) + ").then(() => document.body.dataset.probe = 'allowed'," +
            "() => document.body.dataset.probe = 'blocked');");
        var deadline = Stopwatch.StartNew();
        while (deadline.ElapsedMilliseconds < ProbeTimeoutMs)
        {
            var state = await Execute("document.body.dataset.probe");
            if (state == "\"blocked\"")
            {
                Console.WriteLine(label + "=blocked");
                return;
            }
            if (state != "\"pending\"") break;
            await Task.Delay(PollDelayMs);
        }
        throw new InvalidOperationException("The " + label + " fetch was not blocked.");
    }

    private async Task VerifyDeniedNavigation(string uri)
    {
        var core = view.CoreWebView2;
        var observed = new TaskCompletionSource<bool>();
        EventHandler<CoreWebView2NavigationStartingEventArgs> handler = (sender, args) =>
        {
            if (args.Uri == uri) observed.TrySetResult(args.Cancel);
        };
        core.NavigationStarting += handler;
        try
        {
            core.Navigate(uri);
            if (!await Within(observed.Task, ProbeTimeoutMs) || core.Source != document)
            {
                throw new InvalidOperationException("The surface navigated away from its fixed document.");
            }
        }
        finally
        {
            core.NavigationStarting -= handler;
        }
    }

    private Task<string> Execute(string script)
    {
        return Within(view.CoreWebView2.ExecuteScriptAsync(script), ProbeTimeoutMs);
    }

    private static string Json(string value)
    {
        return new JavaScriptSerializer().Serialize(value);
    }

    private static async Task<T> Within<T>(Task<T> task, int timeoutMs)
    {
        if (await Task.WhenAny(task, Task.Delay(timeoutMs)) != task)
        {
            throw new TimeoutException("The WebView2 probe exceeded its deadline.");
        }
        return await task;
    }

    private static async Task Within(Task task, int timeoutMs)
    {
        if (await Task.WhenAny(task, Task.Delay(timeoutMs)) != task)
        {
            throw new TimeoutException("The WebView2 probe exceeded its deadline.");
        }
        await task;
    }

    protected override void OnFormClosing(FormClosingEventArgs args)
    {
        active = false;
        view.Dispose();
        deadProxy.Dispose();
        base.OnFormClosing(args);
    }
}
