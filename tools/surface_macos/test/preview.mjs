// The prototype in the running macOS app, with real mouse and key events: preview.sh first. It moves the mouse of this
// computer. Captures go to bin/captures.
import { execFileSync, spawn } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { sleep } from './host.mjs';

const bin = join(dirname(fileURLToPath(import.meta.url)), '..', 'bin');
const captures = join(bin, 'captures');
mkdirSync(captures, { recursive: true });
const app = spawn(join(bin, 'Preview.app', 'Contents', 'MacOS', 'pi_frame'), [], {
  stdio: ['ignore', 'pipe', 'inherit']
});
const events = [];
let rest = '';
app.stdout.setEncoding('utf8');
app.stdout.on('data', (chunk) => {
  const lines = (rest + chunk).split('\n');
  rest = lines.pop();
  for (const line of lines) {
    if (line.startsWith('PROBE ')) events.push(JSON.parse(line.slice(6)));
    else console.log(`app: ${line}`);
  }
});
const state = () => events.findLast((e) => e.event === 'state');
async function until(test, ms = 15000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(50)) if (state() && test(state())) return true;
  return false;
}
let failed = false;
function check(name, ok, detail = '') {
  console.log(`${name}=${ok ? 'ok' : 'FAIL'}${detail === '' ? '' : ` (${detail})`}`);
  if (!ok) failed = true;
}
const act = (...words) => execFileSync(join(bin, 'clicker'), words.map(String));
const at = (name, x = 0.5, y = 0.5) => {
  const [left, top, width, height] = state().places[name];
  return [left + width * x, top + height * y];
};
const press = (name) => act('click', ...at(name));
async function capture(name) {
  await sleep(700);
  const [left, top] = state().places.visual;
  execFileSync('screencapture', ['-x', '-R', `${left - 24},${top - 88},700,520`, join(captures, `${name}.png`)]);
}

check('app.starts', await until((s) => s.places.simulation, 40000));
await sleep(1500);
await capture('fallback');
// The first click on an app behind others only brings it forward.
act('click', ...at('visual', 0.95, 0.9));
await sleep(500);
press('simulation');
check('simulation.runs', await until((s) => s.phase === 'running'), state()?.failure ?? '');
await sleep(500);
// The slider is 56 pixels below the top of the visual, under its label.
act('drag', ...at('visual', 0.23, 0.26), ...at('visual', 0.75, 0.26));
check('simulation.mouse', await until((s) => s.kept?.value > 10, 4000), JSON.stringify(state().kept));
// A click gives a slider no focus on macOS, so the keyboard starts in the field and reaches the slider with Tab.
act('click', ...at('visual', 0.85, 0.14));
act('key', 0);
check('simulation.typing', await until((s) => s.kept?.note === 'a', 4000), JSON.stringify(state().kept));
const before = state().kept?.value;
act('key', 48);
act('key', 123);
check('simulation.keyboard', await until((s) => s.kept?.value === before - 1, 4000), JSON.stringify(state().kept));
await capture('dark');
press('theme');
check(
  'simulation.theme',
  await until((s) => s.kept?.background === 'rgb(255, 255, 255)', 4000),
  JSON.stringify(state().kept)
);
await capture('light');
press('cover');
await until((s) => s.places.covered, 4000);
await sleep(300);
const kept = JSON.stringify(state().kept);
press('covered');
check('cover.takes-the-click', await until((s) => s.pressed === 1, 4000), `pressed ${state().pressed}`);
await sleep(300);
check('cover.visual-untouched', JSON.stringify(state().kept) === kept);
await capture('covered');
press('cover');
await sleep(300);
press('drawing');
check('drawing.runs', await until((s) => s.kept?.frames >= 120), JSON.stringify(state().kept));
await capture('drawing');
press('hang');
check('hang.runs', await until((s) => s.phase === 'running'));
await sleep(1000);
press('theme');
check('hang.app-answers', await until((s) => s.phase === 'running' && s.longestGapMs >= 0, 1000));
check(
  'hang.stopped',
  await until((s) => s.phase === 'failed', 20000),
  `${events.findLast((e) => e.event === 'gone')?.reason}; longest gap between frames of the app ${state().longestGapMs} ms`
);
await capture('stopped');
check('hang.gap', state().longestGapMs < 500, `${state().longestGapMs} ms`);
app.kill();
console.log(failed ? 'preview=FAIL' : 'preview=pass');
process.exit(failed ? 1 : 0);
