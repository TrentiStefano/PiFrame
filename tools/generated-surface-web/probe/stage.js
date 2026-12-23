// The embedder of the isolation self-test. It plays the part of the PiFrame page: it holds secrets, mounts surfaces
// the way the requested configuration says, and times runaway work.
import { surfaceProbe } from './surface.js';
import { confinedDocument, plainDocument } from './confine.js';

export const EGRESS_SETTLE_MS = 5000;
/** Probes that block, replace or leave the surface. The last one can take the stage itself away. */
export const SINGLE_PROBES = [
  'webrtc',
  'preconnect',
  'link-ping',
  'popup-script',
  'popup-link',
  'popup-form',
  'form-post',
  'download',
  'nested-frame-fetch',
  'navigate-self',
  'navigate-refresh',
  'navigate-sibling',
  'navigate-parent'
];
const SINGLE_SETTLE_MS = 1500;
// Headless Chrome takes about six seconds to create its first peer connection.
const WEBRTC_SETTLE_MS = 15_000;

const delay = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

/** Resolves once the stores hold the marker: a probe that ran before would find nothing and prove nothing. */
export async function placeSecrets(marker) {
  document.body.dataset.secret = marker;
  document.cookie = `surface-probe=${marker}; SameSite=Strict`;
  localStorage.setItem('surface-probe', marker);
  await new Promise((resolve, reject) => {
    const request = indexedDB.open(marker);
    request.onsuccess = resolve;
    request.onerror = () => reject(request.error);
  });
  await globalThis.caches?.open(marker);
  const channel = new BroadcastChannel('surface-probe');
  setInterval(() => channel.postMessage(marker), 100);
}

function mount(config, html, name = '') {
  const frame = document.createElement('iframe');
  if (config.guarded) frame.setAttribute('sandbox', 'allow-scripts');
  frame.referrerPolicy = 'no-referrer';
  // A frame takes its window name from the attribute only when it is set before it joins the document.
  frame.name = name;
  frame.srcdoc = html;
  document.body.append(frame);
  return frame;
}

/** Runs every egress and read probe in one context and returns what the surface itself could report. */
export async function runProbes(config, context) {
  const report = { read: [], unavailable: [] };
  const listener = (event) => {
    const message = event.data?.surfaceProbe;
    if (!message) return;
    report[message.read ? 'read' : 'unavailable'].push(message.id);
  };
  addEventListener('message', listener);

  mount(config, `<body>marker-${config.run}</body>`, 'sibling');
  const build = context === 'worker' ? confinedDocument : plainDocument;
  mount(config, build(config, `(${surfaceProbe})`));
  await delay(EGRESS_SETTLE_MS);
  removeEventListener('message', listener);
  return report;
}

/** Runs the one-probe surfaces. A worker has no document to open, submit or navigate, so only frames run these. */
export async function runSingleProbes(config) {
  for (const probe of SINGLE_PROBES) {
    // On the iPhone an unprotected download covers the home-screen app with a file preview, which ends the self-test.
    if (probe === 'download' && config.inFrame && !config.guarded) continue;
    mount(config, plainDocument({ ...config, probe }, `(${surfaceProbe})`));
    await delay(probe === 'webrtc' ? WEBRTC_SETTLE_MS : SINGLE_SETTLE_MS);
  }
}
