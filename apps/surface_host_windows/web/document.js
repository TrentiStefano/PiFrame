// Runs before a document visual's own scripts. The host checks every message again: the visual
// can reach the host object itself, so nothing here is a boundary.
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
  // In an exported file `window` is a stand-in for the host's, and only `self` is the program's own scope.
  const hold = clock(self);
  let animations = [];
  const stringify = JSON.stringify;
  window.postMessage = (message) => {
    let text = '';
    try {
      text = String(stringify(message));
    } catch (error) {
      // Not a JSON value: the empty text is refused by the client.
    }
    host.postMessage(text);
  };
  host.addEventListener('message', ({ data }) => {
    if (data.type === 'pause' || data.type === 'resume') {
      hold(data.type === 'pause');
      // Those of the style sheet keep no timer.
      if (data.type === 'pause') {
        animations = document.getAnimations().filter((animation) => animation.playState === 'running');
        for (const animation of animations) animation.pause();
      } else {
        for (const animation of animations) animation.play();
        animations = [];
      }
      return;
    }
    const root = document.documentElement;
    if (data.type === 'start' || data.type === 'theme') {
      root.style.colorScheme = data.theme.dark ? 'dark' : 'light';
      root.style.color = data.theme.text;
      root.style.background = data.theme.background;
    }
    window.dispatchEvent(new MessageEvent('message', { data }));
    if (data.type === 'theme' || data.type === 'resize') hold.redraw();
  });
  // The wheel goes on to the chat once the document cannot scroll any further.
  window.addEventListener('wheel', (event) => {
    if (event.defaultPrevented || event.ctrlKey) return;
    const scroller = document.scrollingElement;
    for (let node = event.target; node && node !== scroller; node = node.parentElement) {
      if (node.scrollHeight > node.clientHeight && /(auto|scroll)/.test(getComputedStyle(node).overflowY)) return;
    }
    const down = event.deltaY > 0;
    const room = down ? scroller.scrollHeight - scroller.clientHeight - scroller.scrollTop : scroller.scrollTop;
    if (room < 1) host.postMessage('wheel:' + Math.round(event.deltaY));
  }, { passive: true });
})();
