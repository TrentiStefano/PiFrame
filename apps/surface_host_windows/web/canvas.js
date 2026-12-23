// The page of a canvas visual. It holds no model script: that runs in a worker from a Blob,
// which inherits this page's policy.
(() => {
  'use strict';
  if (window !== window.top) return;
  const host = window.chrome.webview;
  // Answers the host's liveness check before the visual's own handlers can see it.
  const prelude =
    "addEventListener('message',(e)=>{if(e.data&&e.data.__piframePing!==undefined){" +
    "e.stopImmediatePropagation();postMessage({__piframePong:e.data.__piframePing});}});\n";
  let worker = null;
  let sent = 0;
  let answered = 0;
  const report = (value) => {
    let text = '';
    try {
      text = String(JSON.stringify(value));
    } catch (error) {
      // Not a JSON value: the empty text is refused by the client.
    }
    host.postMessage(text);
  };
  // Read by the host: milliseconds the oldest unanswered check has waited.
  let asked = 0;
  window.piframeSilence = () => {
    if (!worker) return 0;
    if (answered === sent) {
      asked = performance.now();
      worker.postMessage({ __piframePing: ++sent });
      return 0;
    }
    return performance.now() - asked;
  };
  host.addEventListener('message', ({ data }) => {
    if (data.type === 'load-worker') {
      // One script, as the policy lets the worker load nothing: the libraries the visual named, then its own.
      const parts = [prelude, ...data.libraries.map((library) => library + '\n;\n'), data.source];
      worker = new Worker(URL.createObjectURL(new Blob(parts, { type: 'text/javascript' })));
      worker.onmessage = ({ data: message }) => {
        if (message && message.__piframePong !== undefined) answered = message.__piframePong;
        else report(message);
      };
      worker.onerror = (event) => {
        event.preventDefault();
        report({ type: 'error', message: String(event.message || 'worker failed').slice(0, 500) });
      };
      return;
    }
    if (!worker) return;
    if (data.type === 'start') {
      const canvas = document.createElement('canvas');
      canvas.width = Math.round(data.width);
      canvas.height = Math.round(data.height);
      canvas.setAttribute('role', 'img');
      canvas.setAttribute('aria-label', document.title);
      document.body.appendChild(canvas);
      const offscreen = canvas.transferControlToOffscreen();
      worker.postMessage({ ...data, pixelRatio: devicePixelRatio, canvas: offscreen }, [offscreen]);
    } else {
      worker.postMessage(data.type === 'resize' ? { ...data, pixelRatio: devicePixelRatio } : data);
    }
  });
  window.addEventListener('wheel', (event) => {
    if (!event.ctrlKey) host.postMessage('wheel:' + Math.round(event.deltaY));
  }, { passive: true });
})();
