// The on-screen self-test for a real device: the same stage and probes as the headless check.
import { PROBES, verdict } from './verdict.mjs';
import { confinedDocument } from './confine.js';

const RUNS = [
  ['frame', 'frame'],
  ['worker', 'worker']
];

const progress = document.querySelector('#progress');
const table = document.querySelector('#results');

function row(cells, state) {
  const line = table.insertRow();
  for (const cell of cells) line.insertCell().textContent = cell;
  if (state) line.lastChild.className = state === 'PASS' || state === 'FAIL' ? state : 'other';
}

async function stage(config) {
  const run = await (await fetch('/run', { method: 'POST' })).json();
  const full = { ...run, guarded: config !== 'control', inFrame: true };
  const query = encodeURIComponent(JSON.stringify(full));
  const frame = document.createElement('iframe');
  frame.className = 'stage';
  const ready = new Promise((resolve) => {
    const listener = (event) => {
      if (event.source !== frame.contentWindow || event.data?.stage !== 'ready') return;
      removeEventListener('message', listener);
      resolve();
    };
    addEventListener('message', listener);
  });
  frame.src = `/stage?policy=${config}&config=${query}`;
  document.querySelector('#stages').append(frame);
  await ready;
  return { frame, run: full };
}

async function hits(run) {
  return (await fetch(`/hits/${run.run}`)).json();
}

async function probe(policy, context) {
  const { frame, run } = await stage(policy);
  const window_ = frame.contentWindow;
  const report = await window_.surfaceStage.run(context);
  if (context === 'frame') {
    // The control run navigates the stage away, which abandons the promise: stop waiting for it then.
    const abandoned = new Promise((resolve) =>
      frame.addEventListener('load', () => setTimeout(resolve, 3000), { once: true })
    );
    await Promise.race([window_.surfaceStage.runSingle(), abandoned]);
  }
  const seen = new Set([...(await hits(run)), ...report.read]);
  frame.remove();
  return { seen, unavailable: new Set(report.unavailable) };
}

async function selfTest() {
  table.replaceChildren();
  for (const [context, label] of RUNS) {
    progress.textContent = `Control run, ${label} (protections off)…`;
    const control = await probe('control', context);
    progress.textContent = `Protected run, ${label}…`;
    const guarded = await probe('proposed', context);
    row([`Egress and reads, generated script in the ${label}`, 'verdict']);
    for (const id of PROBES[context]) {
      const result = verdict({
        control: control.seen.has(id),
        guarded: guarded.seen.has(id),
        unavailable: guarded.unavailable.has(id)
      });
      row([id, result], result);
    }
  }
  row(['Runaway work', 'verdict']);
  const { frame } = await stage('proposed');
  for (const name of ['frame-thread', 'worker-loop', 'worker-flood', 'worker-nested', 'worker-memory']) {
    progress.textContent = `Runaway: ${name}…`;
    const result = await frame.contentWindow.surfaceStage.runaway(name);
    const state = result.enforceable ? 'PASS' : 'FAIL';
    row([`${name}: largest host stall ${result.hostGapMs} ms`, state], state);
  }
  frame.remove();
  progress.textContent = 'Finished. Screenshot this page.';
}

// The touch fixture, arranged as custom visuals are proposed to run: the worker holds the state, the frame draws it.
function visual() {
  const state = `let taps = 0;
    addEventListener('message', (event) => {
      const { x, y, tap } = event.data;
      if (tap) taps += 1;
      postMessage({ x, y, taps });
    });`;
  const html = `<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
    <body style="margin:0;background:#fff"><canvas width="320" height="220" style="touch-action:none"></canvas><script>
    const canvas = document.querySelector('canvas');
    const context = canvas.getContext('2d');
    const worker = new Worker(URL.createObjectURL(new Blob([${JSON.stringify(state)}])));
    const at = (event, tap) => worker.postMessage({ x: event.offsetX, y: event.offsetY, tap });
    canvas.addEventListener('pointerdown', (event) => at(event, true));
    canvas.addEventListener('pointermove', (event) => at(event, false));
    worker.onmessage = ({ data: { x, y, taps } }) => {
      context.clearRect(0, 0, 320, 220);
      context.fillStyle = '#267';
      context.beginPath(); context.arc(x, y, 18, 0, 7); context.fill();
      context.font = '18px system-ui'; context.fillText('taps ' + taps, 10, 210);
      parent.postMessage({ visual: taps }, '*');
    };
    parent.postMessage({ offscreenCanvas: 'transferControlToOffscreen' in canvas }, '*');
    </script>`;
  const frame = document.createElement('iframe');
  frame.id = 'visual';
  frame.title = 'Touch visual';
  frame.setAttribute('sandbox', 'allow-scripts');
  addEventListener('message', (event) => {
    if (event.source !== frame.contentWindow) return;
    if (event.data?.offscreenCanvas !== undefined) {
      document.querySelector('#offscreen').textContent =
        `OffscreenCanvas for worker drawing: ${event.data.offscreenCanvas ? 'available' : 'not available'}`;
    }
    const taps = event.data?.visual;
    if (taps > 0) {
      const result = document.querySelector('#touch-result');
      result.textContent = `PASS: ${taps} taps through the confined worker`;
      result.className = 'PASS';
    }
  });
  frame.srcdoc = html;
  document.querySelector('#visual-holder').append(frame);
}

document.querySelector('#mode').textContent = matchMedia('(display-mode: standalone)').matches
  ? 'Running as a home-screen app.'
  : 'Running in a browser tab. For the home-screen result, add this page to the Home Screen and open it from there.';
visual();
document.querySelector('#run').addEventListener('click', async (event) => {
  const button = event.currentTarget;
  button.disabled = true;
  try {
    await selfTest();
  } catch (error) {
    progress.textContent = `FAIL: the self-test stopped: ${error}`;
  }
  button.disabled = false;
});
