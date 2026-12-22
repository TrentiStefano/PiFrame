// Runaway work: can the embedder act on time while generated script misbehaves, and can the work be stopped?
import { frameCsp } from './confine.js';

const DEADLINE_MS = 200;
const HEARTBEAT_MS = 10;
const BOUNDED_SPIN_MS = 1500;
/** A deadline that fires later than this was held up by the surface. */
const DEADLINE_TOLERANCE_MS = 200;
/** The embedder must have seen a confined worker stopped by then, counted from mounting the surface. */
const STOP_LIMIT_MS = 1000;
/** How long a relay waits for a confined worker to answer before it terminates it. */
const PONG_DEADLINE_MS = 200;
/** Messages a confined worker may send before the relay terminates it. */
const MESSAGE_BUDGET = 100;
const MEMORY_CAP_MB = 300;
const MEMORY_STEP_MB = 20;

const delay = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

const workerScripts = {
  loop: 'for (;;) {}',
  flood: 'for (;;) postMessage("flood")',
  nested: 'const url = URL.createObjectURL(new Blob(["for (;;) {}"])); new Worker(url); new Worker(url); for (;;) {}',
  memory: `const held = []; for (let used = 0; used < ${MEMORY_CAP_MB}; used += ${MEMORY_STEP_MB}) {
    held.push(new Uint8Array(${MEMORY_STEP_MB} * 1048576).fill(1)); } postMessage('held'); for (;;) {}`
};

// The relay: ping the worker, terminate on a missed answer or a spent message budget, and say why.
function relayDocument(body, onStart) {
  return `<!doctype html><meta http-equiv="Content-Security-Policy" content="${frameCsp()}"><script>
    let worker, waiting, pinger, received = 0;
    const stop = (reason) => {
      if (!worker) return;
      worker.terminate(); worker = null; clearInterval(pinger); clearTimeout(waiting);
      parent.postMessage({ runaway: reason }, '*');
    };
    const start = () => {
      const bootstrap = 'addEventListener("message", () => postMessage("pong"));';
      const source = bootstrap + 'setTimeout(() => {' + ${JSON.stringify(body)} + '}, 50);';
      worker = new Worker(URL.createObjectURL(new Blob([source], { type: 'text/javascript' })));
      worker.onmessage = (event) => {
        if (++received > ${MESSAGE_BUDGET}) return stop('message budget');
        if (event.data === 'pong') { clearTimeout(waiting); waiting = undefined; }
      };
      pinger = setInterval(() => {
        worker.postMessage('ping');
        waiting ??= setTimeout(() => stop('no answer'), ${PONG_DEADLINE_MS});
      }, ${PONG_DEADLINE_MS / 2});
    };
    ${onStart}
  </script>`;
}

const frameSpin = `<!doctype html><script>
  setTimeout(() => {
    parent.postMessage({ runaway: 'busy' }, '*');
    setTimeout(() => {
      const end = performance.now() + ${BOUNDED_SPIN_MS};
      while (performance.now() < end) {}
      parent.postMessage({ runaway: 'finished' }, '*');
    }, 0);
  }, 50);
</script>`;

/** Mounts one surface and measures the embedder's own timers until the surface is stopped or removed. */
async function measure(html, { removeAtDeadline = false, settle = 2500 } = {}) {
  let last = performance.now();
  let gap = 0;
  const heartbeat = setInterval(() => {
    const now = performance.now();
    gap = Math.max(gap, now - last);
    last = now;
  }, HEARTBEAT_MS);
  const frame = document.createElement('iframe');
  frame.setAttribute('sandbox', 'allow-scripts');
  let stopped;
  let lateness;
  const started = performance.now();
  const listener = (event) => {
    if (event.source !== frame.contentWindow) return;
    const reason = event.data?.runaway;
    if (reason === 'busy') {
      const armed = performance.now();
      setTimeout(() => {
        lateness = performance.now() - armed - DEADLINE_MS;
        if (removeAtDeadline) frame.remove();
      }, DEADLINE_MS);
    } else if (reason) {
      stopped ??= { reason, afterMs: Math.round(performance.now() - started) };
    }
  };
  addEventListener('message', listener);
  frame.srcdoc = html;
  document.body.append(frame);
  await delay(settle);
  removeEventListener('message', listener);
  clearInterval(heartbeat);
  frame.remove();
  return {
    hostGapMs: Math.round(gap),
    deadlineLatenessMs: lateness === undefined ? null : Math.round(lateness),
    stopped
  };
}

export const runawayCases = {
  /** Generated script on the frame's own thread, bounded so that a shared thread comes back. */
  'frame-thread': async () => {
    const result = await measure(frameSpin, { removeAtDeadline: true });
    return {
      ...result,
      enforceable: result.deadlineLatenessMs !== null && result.deadlineLatenessMs < DEADLINE_TOLERANCE_MS
    };
  },
  'worker-loop': () => confined(workerScripts.loop),
  'worker-flood': () => confined(workerScripts.flood),
  'worker-nested': () => confined(workerScripts.nested),
  'worker-memory': () => confined(workerScripts.memory)
};

async function confined(body) {
  const result = await measure(relayDocument(body, 'start();'), { settle: 4000 });
  // Not judged by the host stall: on a busy machine a page with no surface stalls as long.
  return { ...result, enforceable: result.stopped !== undefined && result.stopped.afterMs < STOP_LIMIT_MS };
}
