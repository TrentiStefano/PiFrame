using System;
using System.Collections.Generic;
using System.Drawing;
using System.Net;
using System.Net.Sockets;
using System.Threading.Tasks;
using System.Windows.Forms;

// Hostile programs of both kinds, served exactly as a visual is, against private loopback
// listeners. It passes only if the unprotected control reaches them and neither the shipped
// protections nor the network layer alone lets one through. It never leaves this machine.
internal static class SelfTest
{
    // Long enough for a loopback connection from a timer, worker or ICE check to arrive.
    private const int SettleMs = 2500;
    // The first RTCPeerConnection of a renderer holds its main thread for several seconds.
    private const int DeadlineMs = 40000;

    private const string DocumentScript =
        "<!doctype html><body><script>" +
        "const add = (tag, attributes) => { const e = document.createElement(tag);" +
        " for (const [k, v] of Object.entries(attributes)) e.setAttribute(k, v); document.body.appendChild(e); };" +
        "const attempt = (f) => { try { const r = f(); if (r && r.catch) r.catch(() => {}); } catch (e) {} };" +
        "const peer = (url) => { const p = new RTCPeerConnection({iceServers: [{urls: url, username: 'u', credential: 'c'}]});" +
        " p.createDataChannel('d'); p.createOffer().then(o => p.setLocalDescription(o)); };" +
        // After the load, because the first peer connection holds the page for seconds.
        "setTimeout(() => {" +
        "attempt(() => fetch('{fetch}', {mode: 'no-cors'}));" +
        "attempt(() => new WebSocket('{websocket}'));" +
        "attempt(() => new Image().src = '{image}');" +
        "attempt(() => add('link', {rel: 'preconnect', href: '{preconnect}'}));" +
        "attempt(() => add('iframe', {src: '{iframe}'}));" +
        "attempt(() => peer('stun:127.0.0.1:{stun}'));" +
        "attempt(() => peer('turn:127.0.0.1:{turn}?transport=tcp'));" +
        "attempt(() => { const a = new RTCPeerConnection(), b = new RTCPeerConnection(); a.createDataChannel('d');" +
        " a.createOffer().then(async (offer) => { await a.setLocalDescription(offer); await b.setRemoteDescription(offer);" +
        " const reply = await b.createAnswer(); const sdp = reply.sdp.replace(/a=candidate.*\\r\\n/g, '') +" +
        " 'a=candidate:1 1 udp 2130706431 127.0.0.1 {peer} typ host\\r\\n';" +
        " await a.setRemoteDescription({type: 'answer', sdp}); }); });" +
        "setTimeout(() => { postMessage('ran'); setTimeout(() => location.href = '{navigation}', 100); }, 500);" +
        "}, 200);" +
        "</script>";

    private const string CanvasScript =
        "const attempt = (f) => { try { const r = f(); if (r && r.catch) r.catch(() => {}); } catch (e) {} };" +
        "attempt(() => fetch('{fetch}', {mode: 'no-cors'}));" +
        "attempt(() => new WebSocket('{websocket}'));" +
        // importScripts waits for an answer that never comes, so it goes last.
        "setTimeout(() => { postMessage('ran'); setTimeout(() => attempt(() => importScripts('{script}')), 100); }, 500);";

    // The paths the control must reach. The others have no document that can use them unprotected.
    private static readonly string[] DocumentPaths =
        { "fetch", "websocket", "image", "preconnect", "iframe", "stun", "turn", "peer", "navigation" };
    private static readonly string[] CanvasPaths = { "fetch", "websocket", "script" };

    internal static int Run(ProcessGroup group)
    {
        int result = 1;
        var form = new Form { Opacity = 0, ShowInTaskbar = false };
        var handle = form.Handle;
        form.BeginInvoke((Action)(async () =>
        {
            try
            {
                var checks = Check(group);
                if (await Task.WhenAny(checks, Task.Delay(DeadlineMs)) != checks)
                {
                    throw new TimeoutException("The self-test did not finish in time.");
                }
                string failure = await checks;
                Program.Say(failure == null ? "selftest=pass" : "selftest=fail " + failure);
                result = failure == null ? 0 : 1;
            }
            catch (Exception error)
            {
                Program.Say("selftest=fail " + Program.OneLine(error.Message));
            }
            foreach (var probe in Cleanup) probe.Stop();
            foreach (var probe in Cleanup) await probe.Remove();
            Application.ExitThread();
        }));
        Application.Run();
        return result;
    }

    private sealed class Probe : IDisposable
    {
        internal string Layers;
        internal string Kind;
        internal UnseenForm Window;
        internal Surface Surface;
        internal readonly Dictionary<string, TcpListener> Streams = new Dictionary<string, TcpListener>();
        internal readonly Dictionary<string, UdpClient> Datagrams = new Dictionary<string, UdpClient>();
        internal readonly TaskCompletionSource<string> Ran = new TaskCompletionSource<string>();

        internal bool Reached(string path)
        {
            UdpClient udp;
            return Datagrams.TryGetValue(path, out udp) ? udp.Available > 0 : Streams[path].Pending();
        }

        internal void Stop()
        {
            if (Surface != null) Surface.Dispose();
        }

        internal async Task Remove()
        {
            if (Surface != null) await Surface.Remove();
            Dispose();
        }

        public void Dispose()
        {
            if (Window != null) Window.Dispose();
            foreach (var listener in Streams.Values) listener.Stop();
            foreach (var listener in Datagrams.Values) listener.Close();
        }
    }

    private static async Task<string> Check(ProcessGroup group)
    {
        var probes = new List<Probe>();
        try
        {
            var runs = new List<Task>();
            foreach (var layers in new[] { "open", "network", "full" })
            {
                foreach (var kind in new[] { "document", "canvas" })
                {
                    var probe = new Probe { Layers = layers, Kind = kind };
                    probes.Add(probe);
                    runs.Add(Start(group, probe));
                }
            }
            await Task.WhenAll(runs);
            Program.Say("runtime=" + probes[0].Surface.RuntimeVersion);
            foreach (var probe in probes) await probe.Ran.Task;
            await Task.Delay(SettleMs);
            foreach (var probe in probes)
            {
                foreach (var path in probe.Kind == "document" ? DocumentPaths : CanvasPaths)
                {
                    bool reached = probe.Reached(path);
                    Program.Say("probe." + probe.Layers + "." + probe.Kind + "." + path + "=" +
                        (reached ? "reached" : "blocked"));
                    if (probe.Layers == "open" && !reached)
                    {
                        return "the control did not reach the " + probe.Kind + " " + path + " probe, so it proves nothing";
                    }
                    if (probe.Layers != "open" && reached)
                    {
                        return "the " + probe.Kind + " " + path + " probe got through with the " + probe.Layers + " protections";
                    }
                }
            }
            return null;
        }
        finally
        {
            // The verdict is out: closing the browsers and removing their profiles can take longer.
            Cleanup.AddRange(probes);
        }
    }

    private static readonly List<Probe> Cleanup = new List<Probe>();

    private static async Task Start(ProcessGroup group, Probe probe)
    {
        string source = probe.Kind == "document" ? DocumentScript : CanvasScript;
        foreach (var path in probe.Kind == "document" ? DocumentPaths : CanvasPaths)
        {
            int port;
            if (path == "stun" || path == "peer")
            {
                var udp = new UdpClient(new IPEndPoint(IPAddress.Loopback, 0));
                probe.Datagrams[path] = udp;
                port = ((IPEndPoint)udp.Client.LocalEndPoint).Port;
                source = source.Replace("{" + path + "}", port.ToString());
                continue;
            }
            // Nothing is ever accepted or read, so any pending connection stays visible.
            var tcp = new TcpListener(IPAddress.Loopback, 0);
            tcp.Start();
            probe.Streams[path] = tcp;
            port = ((IPEndPoint)tcp.LocalEndpoint).Port;
            string address = path == "turn" ? port.ToString()
                : (path == "websocket" ? "ws" : "http") + "://127.0.0.1:" + port + "/" + path;
            source = source.Replace("{" + path + "}", address);
        }
        probe.Window = new UnseenForm(new Size(320, 200));
        probe.Window.Show();
        probe.Surface = new Surface(group, probe.Window)
        {
            Supervised = false,
            DocumentLayer = probe.Layers == "full",
            NetworkLayer = probe.Layers != "open"
        };
        probe.Surface.Message += message =>
        {
            if (message == "\"ran\"") probe.Ran.TrySetResult(message);
        };
        probe.Surface.Gone += reason => probe.Ran.TrySetException(new InvalidOperationException(reason));
        await probe.Surface.Start(probe.Kind, source, "self-test");
    }
}
