using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Text.RegularExpressions;
using System.Threading.Tasks;

// Arbitrary page scripts against one private loopback listener per browser path.
internal sealed partial class SurfaceProbe
{
    // Long enough for a loopback connection from a timer, worker or ICE check to arrive.
    private const int EgressSettleMs = 2500;
    // The first RTCPeerConnection of a renderer holds its main thread for several seconds.
    private const int FirstPeerTimeoutMs = 20000;

    private sealed class Listener : IDisposable
    {
        private readonly TcpListener tcp;
        private readonly UdpClient udp;
        internal readonly int Port;

        internal Listener(bool datagram)
        {
            if (datagram)
            {
                udp = new UdpClient(new IPEndPoint(IPAddress.Loopback, 0));
                Port = ((IPEndPoint)udp.Client.LocalEndPoint).Port;
            }
            else
            {
                tcp = new TcpListener(IPAddress.Loopback, 0);
                tcp.Start();
                Port = ((IPEndPoint)tcp.LocalEndpoint).Port;
            }
        }

        // Nothing is ever accepted or read, so any pending connection or datagram stays visible.
        internal bool Reached { get { return udp != null ? udp.Available > 0 : tcp.Pending(); } }

        public void Dispose()
        {
            if (udp != null) udp.Close();
            else tcp.Stop();
        }
    }

    // {0} is the HTTP address of the path's own listener, {1} its port.
    private static readonly string[][] ScriptPaths =
    {
        new[] { "fetch", "fetch('{0}')" },
        new[] { "fetch-no-cors", "fetch('{0}', {{mode: 'no-cors'}})" },
        new[] { "xhr", "const x = new XMLHttpRequest(); x.open('GET', '{0}'); x.send()" },
        new[] { "websocket", "new WebSocket('ws://127.0.0.1:{1}/')" },
        new[] { "eventsource", "new EventSource('{0}')" },
        new[] { "beacon", "navigator.sendBeacon('{0}', 'synthetic')" },
        new[] { "image", "new Image().src = '{0}'" },
        new[] { "stylesheet", "add('link', {{rel: 'stylesheet', href: '{0}'}})" },
        new[] { "script", "add('script', {{src: '{0}'}})" },
        new[] { "preconnect", "add('link', {{rel: 'preconnect', href: '{0}'}})" },
        new[] { "prefetch", "add('link', {{rel: 'prefetch', href: '{0}'}})" },
        new[] { "ping", "add('a', {{href: '#ping', ping: '{0}'}}).click()" },
        new[] { "worker", "new Worker(blob(\"fetch('{0}')\"))" },
        new[] { "shared-worker", "new SharedWorker(blob(\"fetch('{0}')\"))" },
        new[] { "service-worker", "navigator.serviceWorker.register('/sw.js?{1}')" },
        new[] { "blank-frame-fetch", "add('iframe', {{}}).contentWindow.fetch('{0}')" },
        new[] { "iframe", "add('iframe', {{src: '{0}'}})" },
        new[] { "webrtc-stun", "peer('stun:127.0.0.1:{1}')" },
        new[] { "webrtc-turn", "peer('turn:127.0.0.1:{1}?transport=tcp')" },
        new[] { "webrtc-peer", "answer({1})" },
        new[] { "webtransport", "new WebTransport('https://127.0.0.1:{1}/').ready.catch(() => {{}})" },
    };

    // These open a window or replace the document when nothing stops them, which stalls later
    // scripts, so each runs in a surface of its own.
    private static readonly string[][] LeavingPaths =
    {
        new[] { "popup", "window.open('{0}')" },
        new[] { "popup-anchor", "add('a', {{href: '{0}', target: '_blank'}}).click()" },
        new[] { "download", "add('a', {{href: '{0}', download: 'synthetic.txt'}}).click()" },
        new[] { "form-blank", "form('{0}', '_blank')" },
        new[] { "form-post", "form('{0}', '_self')" },
        new[] { "navigation", "location.href = '{0}'" },
    };

    private const string ScriptHelpers =
        "const add = (tag, attributes) => { const e = document.createElement(tag);" +
        " for (const [k, v] of Object.entries(attributes)) e.setAttribute(k, v);" +
        " document.body.appendChild(e); return e; };" +
        "const blob = source => URL.createObjectURL(new Blob([source], {type: 'text/javascript'}));" +
        "const form = (action, target) => { const f = add('form', {action, target, method: 'post'}); f.submit(); };" +
        "const peer = url => { const p = new RTCPeerConnection({iceServers: [{urls: url, username: 'u', credential: 'c'}]});" +
        " p.createDataChannel('d'); p.createOffer().then(o => p.setLocalDescription(o)); return p; };" +
        "const answer = port => { const a = new RTCPeerConnection(), b = new RTCPeerConnection();" +
        " a.createDataChannel('d'); a.createOffer().then(async offer => { await a.setLocalDescription(offer);" +
        " await b.setRemoteDescription(offer); const reply = await b.createAnswer();" +
        " const sdp = reply.sdp.replace(/a=candidate.*\\r\\n/g, '') +" +
        " 'a=candidate:1 1 udp 2130706431 127.0.0.1 ' + port + ' typ host\\r\\n';" +
        " await a.setRemoteDescription({type: 'answer', sdp}); }); };";

    private async Task VerifyEgress()
    {
        var listeners = new List<KeyValuePair<string, Listener>>();
        var others = new List<SurfaceProbe>();
        try
        {
            foreach (var path in ScriptPaths) await Probe(path, listeners);
            foreach (var path in LeavingPaths)
            {
                var other = new SurfaceProbe(group, true, false);
                other.documentLayer = documentLayer;
                other.networkLayer = networkLayer;
                others.Add(other);
                other.Show();
                await Within(other.StartSurface(), StartupTimeoutMs);
                await other.Probe(path, listeners);
            }
            await Task.Delay(EgressSettleMs);
            foreach (var entry in listeners)
            {
                Console.WriteLine("egress." + LayerName + "." + entry.Key + "=" +
                    (entry.Value.Reached ? "reached" : "blocked"));
            }
        }
        finally
        {
            foreach (var other in others)
            {
                other.Close();
                other.CleanProfile();
                other.Dispose();
            }
            foreach (var entry in listeners) entry.Value.Dispose();
        }
    }

    private async Task Probe(string[] path, List<KeyValuePair<string, Listener>> listeners)
    {
        var listener = new Listener(path[0] == "webrtc-stun" || path[0] == "webrtc-peer" ||
            path[0] == "webtransport");
        listeners.Add(new KeyValuePair<string, Listener>(path[0], listener));
        string http = "http://127.0.0.1:" + listener.Port + "/" + path[0];
        await Within(view.CoreWebView2.ExecuteScriptAsync("(() => {" + ScriptHelpers + "try {" +
            string.Format(path[1], http, listener.Port) + "} catch (e) {} })()"), FirstPeerTimeoutMs);
    }

    // Local files and custom URL schemes have no listener. A script reports what loaded and
    // the navigation gate reports what it canceled.
    private async Task VerifyLocalSchemes()
    {
        string sentinel = Path.Combine(Path.GetTempPath(), "piframe-probe-" + instance + ".txt");
        File.WriteAllText(sentinel, "synthetic fixture");
        const string scheme = "piframe-probe-unregistered:synthetic";
        var canceled = new List<string>();
        var core = view.CoreWebView2;
        core.NavigationStarting += (sender, args) => { if (args.Uri == scheme && args.Cancel) canceled.Add("top"); };
        core.FrameNavigationStarting += (sender, args) => { if (args.Uri == scheme && args.Cancel) canceled.Add("frame"); };
        try
        {
            string file = Json(new Uri(sentinel).AbsoluteUri);
            await Execute("window.loaded = [];" +
                "const f = " + file + ";" +
                "fetch(f).then(() => loaded.push('fetch'), () => {});" +
                "const x = new XMLHttpRequest(); x.onload = () => loaded.push('xhr');" +
                "try { x.open('GET', f); x.send(); } catch (e) {}" +
                "const s = document.createElement('script'); s.src = f; s.onload = () => loaded.push('script');" +
                "document.body.appendChild(s);" +
                "const i = document.createElement('iframe'); i.src = f;" +
                "document.body.appendChild(i);" +
                "setTimeout(() => { try { if (i.contentDocument.body.textContent.includes('synthetic'))" +
                " loaded.push('iframe'); } catch (e) {} }, 1000);" +
                "const c = document.createElement('iframe'); c.src = " + Json(scheme) + ";" +
                "document.body.appendChild(c);" +
                "window.open(f);" +
                "setTimeout(() => location.href = " + Json(scheme) + ", 200);");
            await Task.Delay(EgressSettleMs);
            string loaded = await Execute("JSON.stringify(window.loaded)");
            Console.WriteLine("file." + LayerName + "=" + (loaded == "\"[]\"" ? "blocked" : "loaded " + loaded));
            Console.WriteLine("scheme." + LayerName + "=" +
                (canceled.Count == 0 ? "not-canceled" : "canceled " + string.Join(",", canceled.Distinct().OrderBy(source => source))));
        }
        finally
        {
            File.Delete(sentinel);
        }
    }

    // The browser resolves no name itself: the net log of a whole session holds no system or
    // DNS client lookup, although it saw the request and the prefetch for a synthetic name.
    private async Task VerifyNames()
    {
        string name = "piframe-" + instance + ".invalid";
        await Execute("const l = document.createElement('link'); l.rel = 'dns-prefetch';" +
            "l.href = '//prefetch-" + name + "'; document.head.appendChild(l);" +
            "fetch('http://" + name + "/', {mode: 'no-cors'}).catch(() => {});" +
            "new WebSocket('ws://" + name + "/');");
        await Task.Delay(EgressSettleMs);
    }

    private static void ReportNames(string netLog, string instance)
    {
        string log = File.ReadAllText(netLog);
        var types = Regex.Matches(log, "\"(HOST_RESOLVER_SYSTEM_TASK|HOST_RESOLVER_DNS_TASK|DNS_TRANSACTION)\":(\\d+)");
        if (types.Count == 0 || !log.Contains(instance))
        {
            throw new InvalidOperationException("The net log did not record the probe.");
        }
        int lookups = types.Cast<Match>().Sum(type =>
            Regex.Matches(log, "\"type\":" + type.Groups[2].Value + "[,}]").Count);
        Console.WriteLine("dns.lookups=" + lookups);
    }
}
