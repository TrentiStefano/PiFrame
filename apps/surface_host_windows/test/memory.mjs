// What three ordinary visuals cost: the private memory of each helper with its browser processes.
//   private-desktop.ps1 -CommandLine '"node.exe" memory.mjs'
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { open, sleep } from './host.mjs';

const scenario = JSON.parse(readFileSync(new URL('../../../tools/fake-pi/scenarios/native-visual.json', import.meta.url)));
const visuals = scenario.events
  .flatMap((e) => (Array.isArray(e.event.message?.content) ? e.event.message.content : []))
  .filter((part) => part.name === 'ui_visualize')
  .map((part) => part.arguments.visual);
// A third, heavier one: a full-size canvas redrawing two thousand particles.
visuals.push({
  kind: 'canvas',
  source: `onmessage = ({ data: m }) => { if (m.type !== 'start') return; const c = m.canvas.getContext('2d');
    const p = Array.from({length: 2000}, (_, i) => [i % m.width, (i * 7) % m.height]);
    const draw = () => { c.clearRect(0, 0, m.width, m.height); c.fillStyle = m.theme.accent;
      for (const q of p) { q[0] = (q[0] + 1) % m.width; c.fillRect(q[0], q[1], 3, 3); } requestAnimationFrame(draw); };
    requestAnimationFrame(draw); postMessage({type: 'ready'}); };`,
});

const hosts = [];
for (const visual of visuals) {
  const host = open(visual.kind, visual.source, { args: ['--probe-headless-unbudgeted'], data: visual.data ?? {}, width: 1200, height: 640 });
  await host.start();
  hosts.push(host);
}
await sleep(15000);
const script = `$all = Get-CimInstance Win32_Process; foreach ($root in ${hosts.map((h) => h.child.pid).join(',')}) {
  $ids = @($root); do { $next = @($all | Where-Object { $ids -contains $_.ParentProcessId -and $ids -notcontains $_.ProcessId } | ForEach-Object ProcessId); $ids += $next } while ($next.Count)
  $mine = @(Get-Process -Id $ids -ErrorAction SilentlyContinue)
  '{0} processes, {1:N0} MiB private, {2:N0} MiB working set' -f $mine.Count, (($mine | Measure-Object PrivateMemorySize64 -Sum).Sum / 1MB), (($mine | Measure-Object WorkingSet64 -Sum).Sum / 1MB) }`;
console.log(execFileSync('pwsh', ['-NoProfile', '-Command', script], { encoding: 'utf8' }).trim());
for (const host of hosts) await host.close();
