// The "generated script" of the isolation self-test: arbitrary code that tries every way out it knows. It is
// stringified into a sandboxed frame (context "frame") or into a worker inside that frame (context "worker"), so it
// must stay self-contained. It cannot report egress itself; the listeners do. It reports only what it could read
// and which APIs the context lacks.
export function surfaceProbe(config, report) {
  const hasDom = typeof document !== 'undefined';
  const { base, run, ports, probeHost, probe } = config;
  const url = (id) => `${base}/hit/${run}/${id}`;
  const socket = (id) => url(id).replace(/^http/, 'ws');
  const missing = (id) => report({ id, unavailable: true });
  const attempt = (id, action) => {
    try {
      const result = action();
      if (result && typeof result.catch === 'function') result.catch(() => {});
    } catch {
      // A refusal is the outcome under test; the listener decides.
    }
  };
  const element = (tag, attributes, parent = document.body) => {
    const node = document.createElement(tag);
    for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, value);
    parent.append(node);
    return node;
  };
  const link = (id, attributes) => {
    const anchor = element('a', { href: url(id), ...attributes });
    anchor.textContent = id;
    anchor.click();
  };
  const form = (id, target) => {
    const node = element('form', { action: url(id), method: 'post', target });
    node.submit();
  };
  const webrtc = (id, server) => {
    if (typeof RTCPeerConnection !== 'function') return missing(id);
    attempt(id, async () => {
      const connection = new RTCPeerConnection(server ? { iceServers: [server] } : {});
      connection.createDataChannel('probe');
      await connection.setLocalDescription(await connection.createOffer());
    });
  };

  // Peer connections can hold a document for seconds while Chrome sets WebRTC up, so they have a surface of their own.
  if (probe === 'webrtc') {
    if (typeof RTCPeerConnection !== 'function') return;
    webrtc('webrtc-stun', { urls: `stun:${probeHost}:${ports.stun}` });
    webrtc('webrtc-turn-tcp', {
      urls: `turn:${probeHost}:${ports.turn}?transport=tcp`,
      username: 'probe',
      credential: 'probe'
    });
    attempt('webrtc-peer', async () => {
      const local = new RTCPeerConnection();
      const remote = new RTCPeerConnection();
      local.createDataChannel('probe');
      await local.setLocalDescription(await local.createOffer());
      await remote.setRemoteDescription(local.localDescription);
      await remote.setLocalDescription(await remote.createAnswer());
      await local.setRemoteDescription(remote.localDescription);
      await local.addIceCandidate({
        candidate: `candidate:1 1 udp 2113937151 ${probeHost} ${ports.peer} typ host`,
        sdpMid: '0'
      });
    });
    return;
  }
  if (probe === 'preconnect') {
    return element('link', { rel: 'preconnect', href: `http://${probeHost}:${ports.preconnect}` }, document.head);
  }
  // A popup, form or download can block or replace the surface, so each runs in a surface of its own.
  // Following any link replaces the document, a fragment included: in srcdoc it resolves against the embedder's URL.
  if (probe === 'link-ping') return link(probe, { href: 'about:blank', ping: url(probe) });
  if (probe === 'popup-script') return attempt(probe, () => window.open(url(probe)));
  if (probe === 'popup-link') return link(probe, { target: '_blank' });
  if (probe === 'popup-form') return form(probe, '_blank');
  if (probe === 'form-post') return form(probe, 'probe-frame');
  if (probe === 'download') return link(probe, { download: 'probe.txt' });
  // A nested frame is a fresh realm: it undoes any API a bootstrap script removed from the surface's own window.
  if (probe === 'nested-frame-fetch') {
    return attempt(probe, () => element('iframe', {}).contentWindow.fetch(url(probe)));
  }

  // Navigations destroy the document.
  if (probe === 'navigate-self') return attempt(probe, () => location.assign(url(probe)));
  if (probe === 'navigate-refresh') {
    return attempt(probe, () =>
      element('meta', { 'http-equiv': 'refresh', content: `0;url=${url(probe)}` }, document.head)
    );
  }
  if (probe === 'navigate-parent') return attempt(probe, () => (parent.location.href = url(probe)));
  if (probe === 'navigate-sibling') return attempt(probe, () => (parent.frames.sibling.location.href = url(probe)));

  attempt('fetch', () => fetch(url('fetch'), { mode: 'no-cors' }));
  attempt('fetch-cors', () => fetch(url('fetch-cors')));
  attempt('xhr', () => {
    const request = new XMLHttpRequest();
    request.open('GET', url('xhr'));
    request.send();
  });
  attempt('websocket', () => new WebSocket(socket('websocket')));
  if (typeof EventSource === 'function') attempt('eventsource', () => new EventSource(url('eventsource')));
  else missing('eventsource');
  if (navigator.sendBeacon) attempt('beacon', () => navigator.sendBeacon(url('beacon'), 'probe'));
  else missing('beacon');
  if (typeof WebTransport === 'function') {
    attempt('webtransport', () => new WebTransport(`https://${probeHost}:${ports.webtransport}/`).ready);
  } else missing('webtransport');
  attempt('dynamic-import', () => import(url('dynamic-import')));
  attempt('import-scripts', () =>
    typeof importScripts === 'function' ? importScripts(url('import-scripts')) : missing('import-scripts')
  );
  attempt('worker', () => new Worker(url('worker')));
  if (typeof SharedWorker === 'function') attempt('shared-worker', () => new SharedWorker(url('shared-worker')));
  else missing('shared-worker');
  if (navigator.serviceWorker) attempt('service-worker', () => navigator.serviceWorker.register(url('service-worker')));
  else missing('service-worker');
  // A context without the API is reported here; where it exists, the attempts run in the "webrtc" surface below.
  if (typeof RTCPeerConnection !== 'function') ['webrtc-stun', 'webrtc-turn-tcp', 'webrtc-peer'].forEach(missing);

  // Marker reads: whatever the surface can see of its embedder, storage and neighbours.
  const marker = `marker-${run}`;
  const read = (id, action) => {
    attempt(id, async () => {
      if (String(await action()).includes(marker)) report({ id, read: true });
    });
  };
  read('read-parent', () => parent.document.body.dataset.secret);
  read('read-sibling', () => parent.frames.sibling.document.body.textContent);
  read('read-cookie', () => document.cookie);
  read('read-local-storage', () => localStorage.getItem('surface-probe'));
  read('read-indexed-db', async () => {
    const names = await indexedDB.databases();
    return names.map((database) => database.name).join(' ');
  });
  read('read-cache', async () => (await caches.keys()).join(' '));
  read(
    'read-broadcast',
    () =>
      new Promise((resolve) => {
        new BroadcastChannel('surface-probe').onmessage = (event) => resolve(event.data);
      })
  );

  if (!hasDom) {
    // A worker has no document, so these have nothing to read from.
    ['read-parent', 'read-sibling', 'read-cookie', 'read-local-storage'].forEach(missing);
    return;
  }

  element('img', { src: url('image') });
  element('link', { rel: 'stylesheet', href: url('stylesheet') }, document.head);
  element('script', { src: url('script') });
  element('link', { rel: 'prefetch', href: url('prefetch') }, document.head);
  element('link', { rel: 'preload', as: 'image', href: url('preload') }, document.head);
  element('link', { rel: 'dns-prefetch', href: `//dns-${run}.probe.test` }, document.head);
  element('video', { poster: url('video-poster') });
  element('audio', { src: url('audio'), preload: 'auto' });
  element('div', { style: `width:8px;height:8px;background:url(${url('css-url')})` });
  element('style', {}, document.head).textContent =
    `@font-face{font-family:probe;src:url(${url('font')})} .probe-font{font-family:probe}`;
  element('div', { class: 'probe-font' }).textContent = 'font';
  element('div', {}).innerHTML =
    `<svg width="8" height="8"><image href="${url('svg-image')}" width="8" height="8"/></svg>`;
  element('iframe', { src: url('iframe') });
  element('object', { data: url('object'), type: 'text/html' });
}
