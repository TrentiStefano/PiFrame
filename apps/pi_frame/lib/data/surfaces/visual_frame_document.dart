/// The whole document of the sandboxed frame of a web visual (#324). It is a constant: nothing of a visual is ever put
/// into its markup. The script of the model runs only in a worker the frame creates; the frame holds only the relay
/// below, which never evaluates anything the worker sends (docs/prototypes/generated-surface-web/README.md). Its page is
/// `web_visual_sandbox_html.dart`, over a message port only the two hold.
///
/// Port messages are JSON objects with a kind `k`. Page to frame: `start`, `msg` (a bridge message), `ping`. Frame to
/// page: `hello`, `msg` (text of the worker), `pong`, and `flood`, `oversize` or `bad`, after which the worker is gone.
const visualFrameDocument = r'''
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' blob:; style-src 'unsafe-inline'; worker-src blob:; connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'">
<meta name="referrer" content="no-referrer">
<style>
html, body { margin: 0; width: 100%; height: 100%; overflow: hidden; }
canvas { display: block; width: 100%; height: 100%; object-fit: contain; }
</style>
</head>
<body>
<canvas></canvas>
<script>
'use strict';
(() => {
  const maxText = 16 * 1024;
  const maxMessagesPerSecond = 30;
  const maxErrorLength = 500;

  // Runs first in the worker, before the script of the model, and keeps the only real postMessage: the script can send
  // nothing but text, so it cannot answer for the frame's pings or hand the page a large object. Nested workers would
  // let a script keep a processor busy while it still answers, so there are none.
  const prelude = `(() => {
    const send = self.postMessage.bind(self);
    const stringify = JSON.stringify;
    self.postMessage = (message) => {
      let text;
      try {
        text = stringify(message);
      } catch {}
      if (typeof text !== 'string') send({ pfBad: true });
      else send(text.length > ${maxText} ? { pfOversize: true } : text);
    };
    self.addEventListener('message', (event) => {
      if (event.data && typeof event.data.pfPing === 'number') {
        event.stopImmediatePropagation();
        send({ pfPong: event.data.pfPing });
      }
    });
    self.Worker = undefined;
    self.SharedWorker = undefined;
  })();
`;

  let port;
  let worker;
  let started = false;
  let waiting = null;
  let count = 0;
  let windowStart = 0;

  const tell = (message) => port.postMessage(JSON.stringify(message));

  const end = (report) => {
    if (!worker) return;
    worker.terminate();
    worker = null;
    if (report) tell(report);
  };

  const paint = (theme) => {
    const color = theme && theme.background;
    if (typeof color === 'string' && /^#[0-9a-f]{6}$/i.test(color)) document.body.style.background = color;
  };

  const hear = (data) => {
    if (!worker) return;
    if (data && typeof data === 'object' && 'pfPong' in data && data.pfPong === waiting) {
      waiting = null;
      return tell({ k: 'pong', n: data.pfPong });
    }
    const now = performance.now();
    if (now - windowStart >= 1000) {
      windowStart = now;
      count = 0;
    }
    if (++count > maxMessagesPerSecond) return end({ k: 'flood' });
    if (typeof data === 'string' && data.length <= maxText) return tell({ k: 'msg', data });
    end({ k: typeof data === 'string' || (data && data.pfOversize === true) ? 'oversize' : 'bad' });
  };

  const start = ({ source, libraries = [], data, theme, width, height }) => {
    started = true;
    paint(theme);
    const canvas = document.querySelector('canvas');
    canvas.width = Math.round(width);
    canvas.height = Math.round(height);
    const offscreen = canvas.transferControlToOffscreen();
    // The libraries the visual named, then its script: each its own script, after the prelude has kept postMessage.
    const scripts = [...libraries, source].map((text) => URL.createObjectURL(new Blob([text], { type: 'text/javascript' })));
    const bootstrap = prelude + 'importScripts(' + scripts.map((url) => JSON.stringify(url)).join(',') + ');';
    worker = new Worker(URL.createObjectURL(new Blob([bootstrap], { type: 'text/javascript' })));
    worker.onmessage = (event) => hear(event.data);
    worker.onerror = (event) => {
      event.preventDefault();
      const message = String(event.message).slice(0, maxErrorLength);
      tell({ k: 'msg', data: JSON.stringify({ type: 'error', message }) });
      end();
    };
    worker.postMessage(
      { type: 'start', width, height, theme, data: JSON.parse(data), pixelRatio: devicePixelRatio, canvas: offscreen },
      [offscreen]
    );
  };

  const receive = (message) => {
    if (message.k === 'start') {
      if (!started) start(message);
    } else if (!worker) {
      return;
    } else if (message.k === 'ping') {
      waiting = message.n;
      worker.postMessage({ pfPing: message.n });
    } else if (message.k === 'msg') {
      const bridge = JSON.parse(message.data);
      if (bridge.type === 'theme') paint(bridge.theme);
      if (bridge.type === 'resize') bridge.pixelRatio = devicePixelRatio;
      worker.postMessage(bridge);
    }
  };

  const connect = (event) => {
    if (event.source !== parent || !event.ports || !event.ports[0]) return;
    removeEventListener('message', connect);
    port = event.ports[0];
    port.onmessage = ({ data }) => receive(JSON.parse(data));
    tell({ k: 'hello' });
  };
  addEventListener('message', connect);
})();
</script>
</body>
</html>
''';
