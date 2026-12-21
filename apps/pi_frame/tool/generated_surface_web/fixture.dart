// The only executable content in this entry point is this synthetic fixture.
String queueSimulation({required String instance, required String parentOrigin}) =>
    _simulation.replaceFirst('@INSTANCE@', instance).replaceFirst('@PARENT_ORIGIN@', parentOrigin);

const _simulation = r'''
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta http-equiv="Content-Security-Policy"
      content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline';
               connect-src 'none'; worker-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="referrer" content="no-referrer">
  <title>Queue simulation</title>
  <style>
    :root {
      color-scheme: dark;
      --background: #16212b;
      --foreground: #edf2f7;
      --accent: #8ed4f3;
    }
    :root[data-theme="light"] {
      color-scheme: light;
      --background: #eaf3f8;
      --foreground: #172a37;
      --accent: #14597a;
    }
    body {
      background: var(--background);
      color: var(--foreground);
      font: 16px system-ui, sans-serif;
      margin: 0;
      padding: 18px;
    }
    h2 { font-size: 19px; margin: 0 0 8px; }
    p { margin: 8px 0; }
    meter { width: 100%; height: 24px; accent-color: var(--accent); }
    button {
      font: inherit;
      min-height: 44px;
      min-width: 44px;
      border: 1px solid currentColor;
      border-radius: 6px;
      background: transparent;
      color: var(--accent);
    }
    #stress { margin-top: 12px; padding: 0 12px; }
    button:disabled { opacity: .5; }
    .controls { display: flex; align-items: center; gap: 12px; }
  </style>
</head>
<body>
  <h2>Queue simulation</h2>
  <p>Five requests arrive together.</p>
  <meter id="meter" min="0" max="5" aria-label="Accepted requests"></meter>
  <p><output id="result" aria-live="polite"></output></p>
  <div class="controls">
    <button id="lower" aria-label="Decrease limit">−</button>
    <output id="limit"></output>
    <button id="higher" aria-label="Increase limit">+</button>
  </div>
  <button id="stress">Stress test</button>
  <script>
    const instance = '@INSTANCE@';
    const parentOrigin = @PARENT_ORIGIN@;
    const incoming = 5;
    let limit = 3;
    const lower = document.querySelector('#lower');
    const higher = document.querySelector('#higher');
    const send = (kind, value) =>
        parent.postMessage(JSON.stringify({version: 1, instance, kind, value}), parentOrigin);
    function render() {
      const accepted = Math.min(incoming, limit);
      document.querySelector('#meter').value = accepted;
      document.querySelector('#result').textContent =
          accepted + ' accepted · ' + (incoming - accepted) + ' dropped';
      document.querySelector('#limit').textContent = 'Limit ' + limit;
      lower.disabled = limit === 1;
      higher.disabled = limit === incoming;
      send('value', limit);
    }
    addEventListener('message', (event) => {
      if (event.source !== parent || event.origin !== parentOrigin ||
          typeof event.data !== 'string' || event.data.length > 200) return;
      let message;
      try { message = JSON.parse(event.data); } catch { return; }
      if (!message || message.version !== 1 || message.instance !== instance ||
          message.kind !== 'theme' || !['light', 'dark'].includes(message.value)) return;
      document.documentElement.dataset.theme = message.value;
    });
    lower.addEventListener('click', () => { limit -= 1; render(); });
    higher.addEventListener('click', () => { limit += 1; render(); });
    document.querySelector('#stress').addEventListener('click', (event) => {
      event.currentTarget.disabled = true;
      send('status', 'busy');
      // A bounded CPU exercise deliberately outruns the host watchdog.
      const dispatchGraceMs = 50;
      const exerciseMs = 700;
      setTimeout(() => {
        const end = performance.now() + exerciseMs;
        while (performance.now() < end) { /* exercise the frame's UI thread */ }
      }, dispatchGraceMs);
    });
    send('status', 'ready');
    render();
  </script>
</body>
</html>
''';
