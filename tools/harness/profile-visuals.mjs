// Measures a long chat full of custom visuals (#338) in the real Windows app: frame times while scrolling through it,
// expanding a visual and passing over many of them, and the renderers alive with their memory. Uses an isolated harness
// run and a session written here: 60 turns, a visual that never stops moving in every third.
//
//   node tools/harness/profile-visuals.mjs            builds the profile app first; about a minute after that
//
// Windows only: other desktops run no visual, and it reads processes with PowerShell. Not part of the gate.
import { execFileSync, spawnSync } from 'node:child_process';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';

const RUN = 'visuals';
const TURNS = 60;
const HOME = path.join(os.homedir(), '.piframe-harness', RUN);
const HARNESS = fileURLToPath(new URL('./pf-harness.mjs', import.meta.url));
const TITLE = 'Many visuals';
const LIST = 'key:transcript-scroll';
const SELF_TEST_MS = 40_000;
const IDLE_MS = 32_000;

const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

function harness(...args) {
  const result = spawnSync(process.execPath, [HARNESS, ...args, '--run', RUN], { encoding: 'utf8' });
  if (result.status !== 0) throw new Error(`harness ${args.join(' ')}\n${result.stdout}\n${result.stderr}`);
  return result.stdout;
}

const source = `onmessage = ({ data: message }) => {
  if (message.type !== 'start') return;
  const context = message.canvas.getContext('2d');
  let angle = message.state ? message.state.angle : 0;
  let frames = 0;
  const draw = () => {
    angle += 0.02;
    context.clearRect(0, 0, message.width, message.height);
    context.fillStyle = message.theme.accent;
    context.fillRect(message.width / 2 + 90 * Math.cos(angle), message.height / 2 + 90 * Math.sin(angle), 12, 12);
    if (++frames % 60 === 0) postMessage({ type: 'state', state: { angle } });
    requestAnimationFrame(draw);
  };
  requestAnimationFrame(draw);
  postMessage({ type: 'ready' });
};`;

function writeSession() {
  const id = 'harness-many-visuals';
  const lines = [
    { type: 'session', id, cwd: path.join(HOME, 'fixtures', 'workspace') },
    { type: 'session_info', name: TITLE }
  ];
  let parentId = null;
  const start = Date.now() - TURNS * 60_000;
  const add = (message) => {
    const entry = `${id}-${lines.length}`;
    lines.push({
      type: 'message',
      id: entry,
      parentId,
      message: { ...message, timestamp: new Date(start + lines.length * 1000).toISOString() }
    });
    parentId = entry;
  };
  for (let turn = 1; turn <= TURNS; turn++) {
    add({ role: 'user', content: `Question ${turn}` });
    if (turn % 3 === 0) {
      const call = `visual-${turn}`;
      const args = {
        schemaVersion: 1,
        title: `Orbit ${turn}`,
        alternative: 'A square circles the middle.',
        visual: { surfaceId: `orbit-${turn}`, kind: 'canvas', source, data: {} }
      };
      add({ role: 'assistant', content: [{ type: 'toolCall', id: call, name: 'ui_visualize', arguments: args }] });
      add({
        role: 'toolResult',
        toolCallId: call,
        toolName: 'ui_visualize',
        content: [{ type: 'text', text: args.title }],
        isError: false
      });
    }
    add({ role: 'assistant', content: [{ type: 'text', text: `Answer ${turn}. ${'A line of prose. '.repeat(20)}` }] });
  }
  const folder = path.join(HOME, 'pi-agent', 'sessions');
  fs.writeFileSync(path.join(folder, `${id}.jsonl`), lines.map((line) => JSON.stringify(line)).join('\n') + '\n');
}

/** The helpers of this run's app and the private memory of their process trees. */
function renderers() {
  const script =
    "$all = Get-CimInstance Win32_Process; $app = @($all | Where-Object { $_.Name -eq 'PiFrame.exe' -and " +
    "$_.ExecutablePath -like '*\\runner\\Profile\\*' } | ForEach-Object ProcessId); $hosts = @($all | Where-Object { " +
    "$_.Name -eq 'PiFrameSurfaceHost.exe' -and $app -contains $_.ParentProcessId } | ForEach-Object ProcessId); " +
    '$ids = $hosts; do { $new = @($all | Where-Object { $ids -contains $_.ParentProcessId -and $ids -notcontains ' +
    '$_.ProcessId } | ForEach-Object ProcessId); $ids += $new } while ($new.Count); $bytes = 0; if ($ids.Count) { ' +
    '$bytes = (Get-Process -Id $ids -ErrorAction SilentlyContinue | Measure-Object PrivateMemorySize64 -Sum).Sum }; ' +
    '"$($hosts.Count) $bytes"; exit 0';
  const [count, bytes] = execFileSync('powershell', ['-NoProfile', '-Command', script]).toString().trim().split(' ');
  return { count: Number(count), mb: Math.round(Number(bytes) / 1048576) };
}

let most = 0;
function report(label) {
  const { count, mb } = renderers();
  most = Math.max(most, count);
  console.log(`${label} | ${count} renderers | ${mb} MiB`);
}

function frames(label, duration, action) {
  const args = ['frames', label, '--duration', String(duration), ...(action ? ['--do', action] : [])];
  const { count, buildP90Ms, rasterP90Ms, worstTotalMs, overBudget } = JSON.parse(harness(...args));
  console.log(
    `${label} | ${count} frames | build p90 ${buildP90Ms} ms, raster p90 ${rasterP90Ms} ms, ` +
      `worst ${worstTotalMs.toFixed(1)} ms | ${overBudget} over budget`
  );
}

harness('seed');
writeSession();
try {
  console.log(harness('start', '--profile').trim().split('\n').at(-1));
  await sleep(SELF_TEST_MS);
  harness('tap', `text:${TITLE}`);
  await sleep(4000);
  report('opened');
  frames('still', 3000);
  for (let step = 0; step < 4; step++) {
    frames(`scroll-${step}`, 1500, `scroll ${LIST} -700`);
    report(`after scroll ${step}`);
  }
  // Fast passes over many visuals: each is mounted and removed.
  for (let pass = 0; pass < 3; pass++) {
    for (let step = 0; step < 8; step++) harness('scroll', LIST, pass % 2 === 0 ? '-1500' : '1500');
    report(`after pass ${pass}`);
  }
  // Back to the newest turn, whose visual is expanded.
  for (let step = 0; step < 6; step++) harness('scroll', LIST, '3000');
  await sleep(3000);
  report('back at the end');
  frames('expand', 2500, `tap key:surface-expand-orbit-${TURNS}`);
  report('expanded');
  harness('key', 'Escape');
  frames('after-passes', 3000);
  report('settled');
  await sleep(IDLE_MS);
  report('after the idle limit');
  console.log(`most renderers at once: ${most}`);
} finally {
  if (!process.argv.includes('--keep')) harness('stop');
}
