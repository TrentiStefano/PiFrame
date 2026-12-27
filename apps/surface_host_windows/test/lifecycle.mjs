// Pause, resume and state (#338) in the shipped protections: a held visual draws nothing new and uses no processor, goes
// on where it was, and starts again with what it kept. Prints what a start and an idle renderer cost.
//   private-desktop.ps1 -CommandLine '"node.exe" lifecycle.mjs'
import { execFileSync } from 'node:child_process';
import { open, sleep, theme } from './host.mjs';

const args = ['--probe-layers', 'full'];
const WATCH_MS = 1500;
// Longer than the helper lets a visual stay silent.
const HUNG_MS = 12000;
const STARTS = 5;
let failed = false;
function check(name, ok, detail = '') {
  console.log(`${name}=${ok ? 'ok' : 'FAIL'}${detail ? ` (${detail})` : ''}`);
  if (!ok) failed = true;
}

async function snapshot(host) {
  host.lines.length = 0;
  host.send('snapshot');
  return (await host.until((l) => l.startsWith('snapshot='), 10000))?.slice(9);
}

/** Whether two pictures, a moment apart, differ. */
async function moves(host) {
  const before = await snapshot(host);
  await sleep(300);
  const after = await snapshot(host);
  if (!before || !after) throw new Error('no picture');
  return before !== after;
}

/** Processor time and private memory of the helper and its browser. */
function usage(host) {
  const script =
    `$all = Get-CimInstance Win32_Process; $ids = @(${host.child.pid}); do { $new = @($all | Where-Object ` +
    '{ $ids -contains $_.ParentProcessId -and $ids -notcontains $_.ProcessId } | ForEach-Object ProcessId); ' +
    '$ids += $new } while ($new.Count); $p = Get-Process -Id $ids -ErrorAction SilentlyContinue; ' +
    '"$([math]::Round(($p | Measure-Object CPU -Sum).Sum * 1000)) $(($p | Measure-Object PrivateMemorySize64 -Sum).Sum)"; exit 0';
  const [cpuMs, bytes] = execFileSync('powershell', ['-NoProfile', '-Command', script])
    .toString()
    .trim()
    .split(' ')
    .map(Number);
  return { cpuMs, at: Date.now(), mb: Math.round(bytes / 1048576) };
}

async function busy(host) {
  const from = usage(host);
  await sleep(WATCH_MS);
  const to = usage(host);
  return { percent: Math.round(((to.cpuMs - from.cpuMs) / (to.at - from.at)) * 100), mb: to.mb };
}

const canvas = `let background = '#000';
onmessage = ({ data: message }) => {
  if (message.type === 'theme') background = message.theme.background;
  if (message.type !== 'start') return;
  const context = message.canvas.getContext('2d');
  let step = message.state ? message.state.step : 0;
  const draw = () => {
    step += 1;
    context.fillStyle = background;
    context.fillRect(0, 0, message.width, message.height);
    context.fillStyle = '#fff';
    context.fillRect(step % message.width, 0, 9, message.height);
    if (step % 30 === 0) postMessage({ type: 'state', state: { step } });
    requestAnimationFrame(draw);
  };
  requestAnimationFrame(draw);
  postMessage({ type: 'ready' });
};`;
const page = `<!doctype html><style>
@keyframes go { to { transform: translateX(300px); } } div { width: 9px; height: 99px; background: #fff; }
#css { animation: go 3s linear infinite; }</style><div id="css"></div><div id="timer"></div><script>
onmessage = ({ data }) => {
  if (data.type !== 'start') return;
  let step = 0;
  setInterval(() => (timer.style.marginLeft = (step++ % 300) + 'px'), 16);
  postMessage({ type: 'ready' });
};</script>`;

/** The next state a visual keeps, opened with [state] of an earlier one. */
async function kept(state) {
  const host = open('canvas', canvas, { args });
  host.send('load ' + JSON.stringify({ kind: 'canvas', source: canvas, title: 'probe' }));
  await host.until((l) => l === 'loaded');
  host.post({ type: 'start', width: 480, height: 320, theme, data: {}, ...(state && { state }) });
  const line = await host.until((l) => l.includes('state'));
  await host.close();
  return JSON.parse(JSON.parse(line.slice(8))).state;
}

async function lifecycle(kind, source) {
  const host = open(kind, source, { args });
  await host.start();
  await host.until((l) => l.startsWith('message '));
  await sleep(500);
  check(`${kind}.moves`, await moves(host));
  const running = await busy(host);
  host.post({ type: 'pause' });
  await sleep(300);
  check(`${kind}.paused-stays-still`, !(await moves(host)));
  const paused = await busy(host);
  // The supervisor still takes a little.
  const cost = `${running.percent}% of a processor running, ${paused.percent}% paused, ${paused.mb} MiB`;
  check(`${kind}.paused-is-idle`, paused.percent <= 5, cost);
  const before = await snapshot(host);
  host.post({ type: 'theme', theme: { ...theme, background: '#803030' } });
  await sleep(300);
  check(`${kind}.paused-follows-the-theme`, (await snapshot(host)) !== before && !(await moves(host)));
  host.lines.length = 0;
  await sleep(HUNG_MS);
  check(`${kind}.paused-is-not-taken-for-hung`, !host.lines.some((l) => l.startsWith('gone=')));
  host.post({ type: 'resume' });
  await sleep(300);
  check(`${kind}.resumes`, await moves(host));
  await host.close();
}

await lifecycle('canvas', canvas);
await lifecycle('document', page);

const first = await kept();
const second = await kept(first);
check('state.goes-on', second.step === first.step + 30, `${first.step} then ${second.step}`);

const starts = [];
for (let i = 0; i < STARTS; i++) {
  const began = Date.now();
  const host = open('canvas', canvas, { args });
  await host.start();
  await host.until((l) => l.startsWith('message '));
  starts.push(Date.now() - began);
  await host.close();
}
console.log(`start-ms=${starts.sort((a, b) => a - b).join(',')}`);
console.log(failed ? 'lifecycle=FAIL' : 'lifecycle=pass');
process.exit(failed ? 1 : 0);
