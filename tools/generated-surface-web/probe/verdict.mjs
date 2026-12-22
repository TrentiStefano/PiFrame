/**
 * One row of the isolation table. `control` and `guarded` say whether the probe was observed (a listener was reached,
 * or a marker was read) without and with the protections. Silence is evidence only when the control was observed.
 */
export function verdict({ control, guarded, unavailable = false }) {
  if (guarded) return 'FAIL';
  if (unavailable) return 'UNAVAILABLE';
  return control ? 'PASS' : 'NO CONTROL';
}

const EVERYWHERE = [
  'fetch',
  'fetch-cors',
  'xhr',
  'websocket',
  'eventsource',
  'beacon',
  'webtransport',
  'dynamic-import',
  'import-scripts',
  'worker',
  'shared-worker',
  'service-worker',
  'webrtc-stun',
  'webrtc-turn-tcp',
  'webrtc-peer',
  'read-parent',
  'read-sibling',
  'read-cookie',
  'read-local-storage',
  'read-indexed-db',
  'read-cache',
  'read-broadcast'
];
const DOCUMENT_ONLY = [
  'image',
  'stylesheet',
  'script',
  'prefetch',
  'preload',
  'preconnect',
  'video-poster',
  'audio',
  'css-url',
  'font',
  'svg-image',
  'iframe',
  'object',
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

/** Every probe a context is expected to attempt, so that one whose control never fires is still listed. */
export const PROBES = { frame: [...EVERYWHERE, ...DOCUMENT_ONLY], worker: EVERYWHERE };
