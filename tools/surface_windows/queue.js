'use strict';

const input = document.getElementById('capacity');
const processed = document.getElementById('processed');
const backlog = document.getElementById('backlog');
let instance = '';

window.chrome.webview.addEventListener('message', ({ data }) => {
  instance = data.instance;
  const root = document.documentElement;
  root.style.colorScheme = data.theme;
  root.style.setProperty('--surface', data.surface);
  root.style.setProperty('--text', data.text);
  root.style.setProperty('--accent', data.accent);
  document.querySelector('main').style.visibility = 'visible';
  window.chrome.webview.postMessage(instance + ':ready');
});

input.addEventListener('input', () => {
  const capacity = input.valueAsNumber;
  processed.value = String(capacity);
  backlog.value = String(20 - capacity);
  window.chrome.webview.postMessage(instance + ':value:' + capacity);
});
