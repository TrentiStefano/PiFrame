using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

internal sealed class SurfaceProbe : Form
{
    internal const string Fallback =
        "20 incoming requests. The worker processes 4 per step, leaving 16 waiting. Raising capacity lowers the backlog.";
    private const int StartupTimeoutMs = 15000;
    private const int ProbeTimeoutMs = 5000;
    private const int PollDelayMs = 40;
    private const int UnresponsiveCheckMs = 300;
    private const string DocumentPolicy =
        "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; " +
        "form-action 'none'; frame-ancestors 'none'";
    private readonly string instance = Guid.NewGuid().ToString("N");
    private readonly string profile;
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

    private SurfaceProbe(ProcessGroup group, bool verify, bool light)
    {
        this.group = group;
        this.light = light;
        profile = Path.Combine(Path.GetTempPath(), "piframe-surface-" + instance);
        document = "https://" + instance + ".piframe-surface.invalid/";
        Text = "PiFrame generated surface probe";
        ClientSize = new Size(480, 250);
        Controls.Add(view);
        if (verify)
        {
            ShowInTaskbar = false;
            Opacity = 0;
        }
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
            group = ProcessGroup.AttachCurrentProcess();
        }
        catch (Win32Exception error)
        {
            Console.Error.WriteLine("Job Object unavailable: " + error.Message);
            ShowFallback();
            return 1;
        }

        Application.EnableVisualStyles();
        bool boundaries = Array.IndexOf(args, "--verify-boundaries") >= 0;
        bool termination = Array.IndexOf(args, "--verify-termination") >= 0;
        bool verify = boundaries || termination || Array.IndexOf(args, "--verify-control") >= 0;
        using (var probe = new SurfaceProbe(group, verify, Array.IndexOf(args, "--light") >= 0))
        {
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
                if (embedded) await Task.WhenAll(probe.Run(verify, boundaries, termination), probe.ReadPreviewCommands());
                else await probe.Run(verify, boundaries, termination);
            };
            Application.Run(probe);
            probe.CleanProfile();
            GC.KeepAlive(group);
            return probe.result;
        }
    }

    private async Task ReadPreviewCommands()
    {
        string line;
        while (active && (line = await Task.Run(() => Console.ReadLine())) != null)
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
                SetBounds(x, y, width, height);
            }
        }
        if (active) Close();
    }

    private async Task Run(bool verify, bool boundaries, bool termination)
    {
        try
        {
            await Within(StartSurface(), StartupTimeoutMs);
            Console.WriteLine("runtime=" + environment.BrowserVersionString);
            if (verify)
            {
                if (boundaries) await VerifyBoundaries();
                else if (termination) await VerifyTermination();
                else
                {
                    light = true;
                    await VerifyControl();
                }
                Close();
            }
            result = 0;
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
        var options = new CoreWebView2EnvironmentOptions(
            "--disable-background-networking --proxy-server=http://127.0.0.1:9 " +
            "--proxy-bypass-list=<-loopback> --force-webrtc-ip-handling-policy=disable_non_proxied_udp");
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
        core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += ServeResource;
        core.NavigationStarting += (sender, args) =>
        {
            args.Cancel = !initialNavigation || args.Uri != document;
            initialNavigation = false;
        };
        core.FrameNavigationStarting += (sender, args) => args.Cancel = true;
        core.NewWindowRequested += (sender, args) => args.Handled = true;
        core.DownloadStarting += (sender, args) => args.Cancel = true;
        core.PermissionRequested += (sender, args) => args.State = CoreWebView2PermissionState.Deny;
        core.WebMessageReceived += ReceiveMessage;
        core.NavigationCompleted += (sender, args) =>
        {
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
        else
        {
            args.Response = environment.CreateWebResourceResponse(null, 403, "Blocked", "Cache-Control: no-store");
        }
    }

    private CoreWebView2WebResourceResponse LocalResource(string resource, string contentType)
    {
        var body = Assembly.GetExecutingAssembly().GetManifestResourceStream(resource);
        return environment.CreateWebResourceResponse(body, 200, "OK",
            "Content-Type: " + contentType + "\r\nCache-Control: no-store\r\nContent-Security-Policy: " + DocumentPolicy);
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
        active = false;
        view.Dispose();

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
        if (Directory.Exists(profile))
        {
            Directory.Delete(profile, true);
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
        base.OnFormClosing(args);
    }
}
