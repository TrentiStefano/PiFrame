// The page of a canvas visual. It holds no model script: that runs in a worker from a Blob,
// which inherits this page's policy.
(() => {
  'use strict';
  if (window !== window.top) return;
  const host = window.chrome.webview;
  // clock: the same text in canvas.js, document.js and visual_frame_document.dart (visualFrame.test.ts compares them).
  // Runs before a program and gives it timers, frames and a clock that PiFrame can hold. A frame asked for before the
  // pause is still drawn, so a visual that starts paused shows its first picture. Not a boundary: ending the renderer is.
  const clock = (scope) => {
    const now = scope.performance.now.bind(scope.performance);
    const later = scope.setTimeout.bind(scope);
    const every = scope.setInterval.bind(scope);
    const cancel = scope.clearTimeout.bind(scope);
    const frame = scope.requestAnimationFrame && scope.requestAnimationFrame.bind(scope);
    const cancelFrame = frame && scope.cancelAnimationFrame.bind(scope);
    let paused = false;
    let since = 0;
    let lost = 0;
    let last = 0;
    const timers = new Map();
    const frames = new Map();
    const add = (table, entry) => {
      table.set(++last, entry);
      return last;
    };
    scope.performance.now = () => (paused ? since : now()) - lost;
    scope.setTimeout = (callback, delay, ...values) => {
      const entry = { held: false };
      const id = add(timers, entry);
      entry.start = () => {
        if (paused) {
          entry.held = true;
          return;
        }
        timers.delete(id);
        if (typeof callback === 'function') callback(...values);
      };
      entry.real = later(entry.start, delay);
      return id;
    };
    scope.setInterval = (callback, delay, ...values) =>
      add(timers, {
        real: every(() => {
          if (!paused && typeof callback === 'function') callback(...values);
        }, delay)
      });
    scope.clearTimeout = scope.clearInterval = (id) => {
      const entry = timers.get(id);
      if (entry) cancel(entry.real);
      timers.delete(id);
    };
    if (frame) {
      scope.requestAnimationFrame = (callback) => {
        const entry = { held: paused };
        const id = add(frames, entry);
        entry.start = (time) => {
          frames.delete(id);
          callback((paused ? Math.min(time, since) : time) - lost);
        };
        if (!paused) entry.real = frame(entry.start);
        return id;
      };
      scope.cancelAnimationFrame = (id) => {
        const entry = frames.get(id);
        if (entry && !entry.held) cancelFrame(entry.real);
        frames.delete(id);
      };
    }
    const release = (table, start) => {
      for (const entry of table.values()) {
        if (!entry.held) continue;
        entry.held = false;
        entry.real = start(entry);
      }
    };
    const releaseFrames = () => release(frames, (entry) => frame(entry.start));
    const hold = (next) => {
      if (next === paused) return;
      paused = next;
      if (paused) {
        since = now();
        return;
      }
      lost += now() - since;
      release(timers, (entry) => later(entry.start, 0));
      releaseFrames();
    };
    // New colors or another size need a new picture: once the program heard of them, the frames it waits for are drawn.
    hold.redraw = () => {
      if (paused) later(() => paused && releaseFrames(), 0);
    };
    return hold;
  };
  // clock end
  // Answers the host's liveness check before the visual's own handlers can see it.
  const prelude =
    '{const hold=(' + clock + ')(self);' +
    "addEventListener('message',(e)=>{if(e.data&&e.data.__piframePing!==undefined){" +
    'e.stopImmediatePropagation();postMessage({__piframePong:e.data.__piframePing});}' +
    'else if(e.data&&e.data.__piframePaused!==undefined){' +
    'e.stopImmediatePropagation();hold(e.data.__piframePaused);}' +
    "else if(e.data&&(e.data.type==='theme'||e.data.type==='resize'))hold.redraw();});}\n";
  // A paused visual gets no input either.
  let paused = false;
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
    } else if (data.type === 'pause' || data.type === 'resume') {
      paused = data.type === 'pause';
      worker.postMessage({ __piframePaused: paused });
    } else {
      worker.postMessage(data.type === 'resize' ? { ...data, pixelRatio: devicePixelRatio } : data);
    }
  });

  // Input of the canvas goes to the worker as small messages of PiFrame's own making, with coordinates inside it.
  // Nothing comes back: the host never acts on them.
  const tell = (message) => {
    if (worker && ready && !paused) worker.postMessage(message);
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
