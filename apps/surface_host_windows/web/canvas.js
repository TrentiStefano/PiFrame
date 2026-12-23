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
  let ready = false;
  // Only the first ready counts: whether the wheel over a focused canvas is the visual's.
  let wantsWheel = false;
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
        else {
          if (!ready && message && message.type === 'ready') {
            ready = true;
            wantsWheel = message.wheel === true;
          }
          report(message);
        }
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

  // Input of the canvas goes to the worker as small messages of PiFrame's own making, with coordinates inside it.
  // Nothing comes back: the host never acts on them.
  const tell = (message) => {
    if (worker && ready) worker.postMessage(message);
  };
  const within = (value, size) => Math.round(Math.min(Math.max(value, 0), size));
  const at = (event) => {
    const box = document.querySelector('canvas').getBoundingClientRect();
    return { x: within(event.clientX - box.left, box.width), y: within(event.clientY - box.top, box.height) };
  };
  // Moves are sent once a frame, the newest one, and before whatever follows them.
  let move = null;
  const flush = () => {
    if (move) tell(move);
    move = null;
  };
  const pointer = (phase) => (event) => {
    if (!event.isPrimary || !document.querySelector('canvas')) return;
    const message = { type: 'pointer', phase, ...at(event), button: Math.max(event.button, 0), buttons: event.buttons & 7 };
    if (phase === 'move') {
      if (!move) requestAnimationFrame(flush);
      move = message;
      return;
    }
    flush();
    // A press keeps its release, also when it ends outside.
    if (phase === 'down' && event.pointerId !== undefined) {
      try {
        document.documentElement.setPointerCapture(event.pointerId);
      } catch (error) {
        // No pointer to capture.
      }
    }
    tell(message);
  };
  for (const phase of ['down', 'move', 'up', 'cancel']) window.addEventListener('pointer' + phase, pointer(phase));
  // Esc and Tab stay PiFrame's, and so do shortcuts.
  const key = (phase) => (event) => {
    const name = event.key;
    if (name === 'Tab' || name === 'Escape' || event.ctrlKey || event.metaKey || !name || name.length > 16) return;
    event.preventDefault();
    tell({ type: 'key', phase, key: name, shift: event.shiftKey, alt: event.altKey, repeat: event.repeat });
  };
  window.addEventListener('keydown', key('down'));
  window.addEventListener('keyup', key('up'));
  window.addEventListener('wheel', (event) => {
    if (event.ctrlKey) return;
    // The wheel is the visual's only if it asked at the start and the user put the focus in it.
    if (wantsWheel && document.hasFocus() && document.querySelector('canvas')) {
      event.preventDefault();
      const limit = (value) => Math.max(-1000, Math.min(1000, Math.round(value)));
      tell({ type: 'wheel', ...at(event), deltaX: limit(event.deltaX), deltaY: limit(event.deltaY) });
      return;
    }
    host.postMessage('wheel:' + Math.round(event.deltaY));
  }, { passive: false });
})();
