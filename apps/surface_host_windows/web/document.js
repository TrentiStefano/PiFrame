// Runs before a document visual's own scripts. The host checks every message again: the visual
// can reach the host object itself, so nothing here is a boundary.
(() => {
  'use strict';
  if (window !== window.top) return;
  const host = window.chrome.webview;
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
    const root = document.documentElement;
    if (data.type === 'start' || data.type === 'theme') {
      root.style.colorScheme = data.theme.dark ? 'dark' : 'light';
      root.style.color = data.theme.text;
      root.style.background = data.theme.background;
    }
    window.dispatchEvent(new MessageEvent('message', { data }));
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
