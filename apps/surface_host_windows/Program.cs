using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;

// One helper process runs one visual. The PiFrame app drives it over standard input and output,
// one command or event per line; the model's program only ever travels over that pipe.
internal static class Program
{
    // Long enough to close the browser and remove the profile; after that the job ends everything.
    private const int ExitGraceMs = 8000;
    private static readonly object Output = new object();
    private static TextWriter output;

    internal static void Say(string line)
    {
        lock (Output)
        {
            try
            {
                output.WriteLine(line);
                output.Flush();
            }
            catch (IOException)
            {
                // The app is gone; the end of the command stream ends this process.
            }
        }
    }

    [STAThread]
    private static int Main(string[] args)
    {
        output = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false));
        SetProcessDpiAwarenessContext(PerMonitorAwareV2);
        try
        {
            Profile.Sweep();
            if (Has(args, "--identity"))
            {
                Say("runtime=" + CoreWebView2Environment.GetAvailableBrowserVersionString());
                Say("build=" + Build());
                return 0;
            }
            bool selfTest = Has(args, "--self-test");
            bool budgeted = !selfTest;
#if PROBE
            budgeted = budgeted && !Has(args, "--probe-headless-unbudgeted");
#endif
            var group = ProcessGroup.AttachCurrentProcess(budgeted);
            Application.EnableVisualStyles();
            int code = selfTest ? SelfTest.Run(group) : Serve(group, args);
            GC.KeepAlive(group);
            return code;
        }
        catch (Exception error)
        {
            // Includes a missing Runtime: the app shows the fallback with this reason.
            Say("gone=" + OneLine(error.Message));
            return 1;
        }
    }

    internal static string OneLine(string text)
    {
        return text.Replace('\r', ' ').Replace('\n', ' ');
    }

    private static bool Has(string[] args, string name)
    {
        return Array.IndexOf(args, name) >= 0;
    }

    private static string Value(string[] args, string name)
    {
        int index = Array.IndexOf(args, name);
        return index >= 0 && index + 1 < args.Length ? args[index + 1] : null;
    }

    // The files that make up this helper, so that a passed self-test never carries over to another build.
    private static string Build()
    {
        string folder = AppDomain.CurrentDomain.BaseDirectory;
        using (var hash = SHA256.Create())
        using (var all = new MemoryStream())
        {
            foreach (var name in new[] { Path.GetFileName(System.Reflection.Assembly.GetExecutingAssembly().Location),
                "Microsoft.Web.WebView2.Core.dll", "WebView2Loader.dll" })
            {
                byte[] bytes = File.ReadAllBytes(Path.Combine(folder, name));
                all.Write(bytes, 0, bytes.Length);
            }
            return BitConverter.ToString(hash.ComputeHash(all.ToArray())).Replace("-", "").ToLowerInvariant();
        }
    }

    private static int Serve(ProcessGroup group, string[] args)
    {
        Form window;
        IntPtr focusOwner = IntPtr.Zero;
        ParentWindow embedded = null;
        string parent = Value(args, "--flutter-parent");
#if PROBE
        if (parent == null)
        {
            window = new UnseenForm(new Size(480, 320));
        }
        else
#endif
        {
            embedded = ParentWindow.Attach(int.Parse(parent, CultureInfo.InvariantCulture));
            window = embedded;
            focusOwner = embedded.View;
        }
        window.Show();

        var surface = new Surface(group, window)
        {
            FocusOwner = focusOwner,
            ExpectedRuntime = Value(args, "--expect-runtime")
        };
#if PROBE
        string layers = Value(args, "--probe-layers") ?? "full";
        surface.DocumentLayer = layers == "document" || layers == "full";
        surface.NetworkLayer = layers == "network" || layers == "full";
        surface.Supervised = !Has(args, "--probe-unsupervised");
        surface.NetLog = Value(args, "--probe-net-log");
#endif
        int result = 0;
        surface.Message += message => Say("message " + Surface.Json(message));
        surface.Notice += Say;
        // Ends the visual, removes its profile and then the helper.
        var closing = false;
        Action close = async () =>
        {
            if (closing) return;
            closing = true;
            await surface.Remove();
            Application.ExitThread();
        };
        surface.Gone += reason =>
        {
            Say("gone=" + reason);
            close();
        };

        Action<string> execute = async line =>
        {
            try
            {
                int space = line.IndexOf(' ');
                string command = space < 0 ? line : line.Substring(0, space);
                string value = space < 0 ? "" : line.Substring(space + 1);
                if (command == "load")
                {
                    var load = (Dictionary<string, object>)new JavaScriptSerializer { MaxJsonLength = int.MaxValue }
                        .DeserializeObject(value);
                    object libraries;
                    await surface.Start((string)load["kind"], (string)load["source"], (string)load["title"],
                        load.TryGetValue("libraries", out libraries)
                            ? Array.ConvertAll((object[])libraries, text => (string)text)
                            : null);
                    Say("runtime=" + surface.RuntimeVersion);
                    Say("loaded");
                }
                else if (command == "post") surface.Post(value);
                else if (command == "bounds")
                {
                    var fields = value.Split(' ');
                    var bounds = new Rectangle(Number(fields[0]), Number(fields[1]), Number(fields[2]), Number(fields[3]));
                    if (embedded != null) embedded.Place(bounds);
                    else window.ClientSize = bounds.Size;
                    surface.SetScale(double.Parse(fields[4], CultureInfo.InvariantCulture));
                    surface.Moved();
                    Say("placed=" + bounds.Width + "x" + bounds.Height);
                }
                else if (command == "hide")
                {
                    if (embedded != null) embedded.Park();
                }
                else if (command == "focus") surface.Focus(value == "previous");
                else if (command == "snapshot") Say("snapshot=" + await surface.Snapshot());
#if PROBE
                else if (command == "evaluate") Say("evaluated=" + await surface.Core.ExecuteScriptAsync(value));
                // Only meaningful on a window station of its own (test/private-desktop.ps1 -OwnClipboard).
                else if (command == "clipboard-set") Clipboard.SetText(value);
                else if (command == "clipboard-get") Say("clipboard=" + OneLine(Clipboard.ContainsText() ? Clipboard.GetText() : ""));
                else if (command == "activate")
                {
                    window.Activate();
                    surface.Focus(false);
                }
                else if (command == "dialogs") Say("dialogs=" + Dialogs(group));
                else if (command == "devtools")
                {
                    // Input as the browser itself receives it, such as a drag of the mouse.
                    int split = value.IndexOf(' ');
                    Say("evaluated=" + await surface.Core.CallDevToolsProtocolMethodAsync(
                        value.Substring(0, split), value.Substring(split + 1)));
                }
                else if (command == "gesture")
                {
                    Say("evaluated=" + await surface.Core.CallDevToolsProtocolMethodAsync("Runtime.evaluate",
                        Surface.Json(new Dictionary<string, object> { { "expression", value }, { "userGesture", true },
                            { "awaitPromise", true }, { "returnByValue", true } })));
                }
#endif
            }
            catch (Exception error)
            {
                Say("gone=" + OneLine(error.Message));
                result = 1;
                close();
            }
        };

        // A thread of its own, so that the end of the stream is seen even while the window thread hangs.
        var handle = window.Handle;
        var reader = new Thread(() =>
        {
            try
            {
                var commands = ParentInput.Open();
                string line;
                while ((line = commands.ReadLine()) != null)
                {
                    string next = line;
                    window.BeginInvoke(execute, next);
                }
            }
            catch (Exception)
            {
                // A broken stream ends the helper like a closed one.
            }
            try
            {
                window.BeginInvoke(close);
            }
            catch (InvalidOperationException)
            {
                // The window went with the app's.
            }
            Thread.Sleep(ExitGraceMs);
            Process.GetCurrentProcess().Kill();
        }) { IsBackground = true };
        reader.Start();

        Application.Run();
        return result;
    }

#if PROBE
    // Dialog windows of the surface's browser on this desktop, such as a file picker.
    private static int Dialogs(ProcessGroup group)
    {
        int count = 0;
        var name = new StringBuilder(64);
        EnumWindows((window, data) =>
        {
            uint pid;
            GetWindowThreadProcessId(window, out pid);
            GetClassName(window, name, name.Capacity);
            if (name.ToString() == "#32770" && IsWindowVisible(window))
            {
                using (var owner = Process.GetProcessById((int)pid))
                {
                    if (group.Contains(owner)) count++;
                }
            }
            return true;
        }, IntPtr.Zero);
        return count;
    }

    private delegate bool Visit(IntPtr window, IntPtr data);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(Visit visit, IntPtr data);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr window, StringBuilder name, int length);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr window);
#endif

    private static int Number(string value)
    {
        return int.Parse(value, CultureInfo.InvariantCulture);
    }

    private static readonly IntPtr PerMonitorAwareV2 = new IntPtr(-4);

    [DllImport("user32.dll")]
    private static extern bool SetProcessDpiAwarenessContext(IntPtr context);
}
