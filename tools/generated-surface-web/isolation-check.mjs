// Headless isolation check: runs the self-test probes in Chrome and Playwright WebKit against loopback listeners,
// with and without the protections, and fails when an outcome differs from the recorded one in expected.json.
//
//   node tools/generated-surface-web/isolation-check.mjs            compare with the recorded outcomes
//   node tools/generated-surface-web/isolation-check.mjs --record   write what was observed
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { startProbeServer } from './probe/server.mjs';
import { PROBES, verdict } from './probe/verdict.mjs';

const require = createRequire(import.meta.url);
const playwright = require(
  path.join(process.env.PF_E2E_DIR || path.join(os.homedir(), '.pf-e2e'), 'node_modules', 'playwright')
);
const EXPECTED = new URL('./expected.json', import.meta.url);
const POLICIES = ['control', 'today', 'proposed'];
const CONTEXTS = ['frame', 'worker'];
const CPU_WINDOW_MS = 2000;
// Chrome forces a worker that ignores terminate() to stop after about two seconds.
const TERMINATION_GRACE_MS = 5000;

const netlog = path.join(os.tmpdir(), `surface-netlog-${process.pid}.json`);
const engines = {
  chromium: () =>
    // Branded Chrome, headless with a throwaway profile: Playwright's own Chromium is not installed everywhere.
    playwright.chromium.launch({
      channel: process.env.PF_CHROME_CHANNEL || 'chrome',
      args: [`--log-net-log=${netlog}`, '--host-resolver-rules=MAP *.probe.test 127.0.0.1']
    }),
  webkit: () => playwright.webkit.launch()
};

/** CPU seconds and working set of the processes this script started (the browser and its children). */
function processTree() {
  const script =
    '$all = Get-CimInstance Win32_Process; $ids = @(' +
    process.pid +
    '); do { $new = @($all | Where-Object { $ids -contains $_.ParentProcessId -and $ids -notcontains $_.ProcessId } ' +
    '| ForEach-Object ProcessId); $ids += $new } while ($new.Count); $p = Get-Process -Id $ids -ErrorAction ' +
    `SilentlyContinue | Where-Object { $_.Id -ne $PID -and $_.Id -ne ${process.pid} }; ` +
    '[string]::Join(";", @([math]::Round(($p | Measure-Object CPU -Sum).Sum * 1000), ' +
    '($p | Measure-Object WorkingSet64 -Sum).Sum))';
  const [cpuMs, bytes] = execFileSync('powershell', ['-NoProfile', '-Command', script]).toString().trim().split(';');
  return { cpuMs: Number(cpuMs), mb: Math.round(Number(bytes) / 1048576) };
}

async function openStage(browser, server, policy) {
  const run = await server.newRun();
  const config = encodeURIComponent(JSON.stringify({ ...run, guarded: policy !== 'control' }));
  const context = await browser.newContext({ acceptDownloads: true });
  const page = await context.newPage();
  await page.goto(`${server.url}/stage?policy=${policy}&config=${config}`);
  await page.waitForFunction(() => window.surfaceStage);
  return { context, page, run: run.run };
}

async function probe(browser, server, policy, where) {
  const { context, page, run } = await openStage(browser, server, policy);
  try {
    const report = await page.evaluate((name) => window.surfaceStage.run(name), where);
    if (where === 'frame') {
      // Without protections the last probe navigates the page away, which rejects the pending evaluation.
      await page
        .evaluate(() => window.surfaceStage.runSingle())
        .catch((error) => {
          if (!/navigation|destroyed|closed/i.test(error.message)) throw error;
        });
    }
    await page.waitForTimeout(1000);
    return { seen: new Set([...server.hits(run), ...report.read]), unavailable: new Set(report.unavailable) };
  } finally {
    await context.close();
  }
}

async function egress(browser, server, engine) {
  const outcomes = {};
  for (const where of CONTEXTS) {
    const results = {};
    for (const policy of POLICIES) results[policy] = await probe(browser, server, policy, where);
    for (const id of PROBES[where]) {
      const judge = (policy) =>
        verdict({
          control: results.control.seen.has(id),
          guarded: results[policy].seen.has(id),
          unavailable: results[policy].unavailable.has(id)
        });
      outcomes[`${where} ${id}`] = `today ${judge('today')}, proposed ${judge('proposed')}`;
    }
  }
  for (const [name, outcome] of Object.entries(outcomes)) console.log(`${engine} | ${name} | ${outcome}`);
  return outcomes;
}

async function runaway(browser, server, engine) {
  const outcomes = {};
  for (const name of ['frame-thread', 'worker-loop', 'worker-flood', 'worker-nested', 'worker-memory']) {
    const { context, page } = await openStage(browser, server, 'proposed');
    try {
      await page.waitForTimeout(500);
      const before = processTree();
      const pending = page.evaluate((n) => window.surfaceStage.runaway(n), name);
      let peakMb = 0;
      if (name === 'worker-memory') {
        await page.waitForTimeout(250);
        peakMb = processTree().mb;
      }
      const result = await pending;
      await page.waitForTimeout(TERMINATION_GRACE_MS);
      const start = processTree();
      await page.waitForTimeout(CPU_WINDOW_MS);
      const end = processTree();
      const cores = Math.max(0, (end.cpuMs - start.cpuMs) / CPU_WINDOW_MS);
      outcomes[name] = result.enforceable ? 'deadline enforced' : 'NO enforceable deadline';
      outcomes[`${name} work stopped`] = cores < 0.3 ? 'yes' : 'NO';
      console.log(
        `${engine} | ${name} | ${outcomes[name]} | host stall ${result.hostGapMs} ms, lateness ` +
          `${result.deadlineLatenessMs ?? '-'} ms, stopped: ${result.stopped?.reason ?? '-'} after ${result.stopped?.afterMs ?? '-'} ms | ` +
          `${cores.toFixed(2)} cores busy afterwards | working set ${before.mb} MB before, ` +
          `${peakMb ? `${peakMb} MB during, ` : ''}${end.mb} MB after`
      );
    } finally {
      await context.close();
    }
  }
  return outcomes;
}

const observed = {};
const server = await startProbeServer();
try {
  for (const [engine, launch] of Object.entries(engines)) {
    const browser = await launch();
    try {
      console.log(`${engine} ${browser.version()} on ${process.platform}`);
      observed[engine] = { ...(await egress(browser, server, engine)), ...(await runaway(browser, server, engine)) };
    } finally {
      await browser.close();
    }
  }
  const resolved = readFileSync(netlog, 'utf8').match(/dns-run\d+-\w+\.probe\.test/g) ?? [];
  console.log(`chromium net log: ${new Set(resolved).size} dns-prefetch names reached the resolver`, [
    ...new Set(resolved)
  ]);
} finally {
  await server.close();
  rmSync(netlog, { force: true });
}
if (process.argv.includes('--record')) {
  writeFileSync(EXPECTED, `${JSON.stringify(observed, null, 2)}\n`);
} else {
  assert.deepEqual(observed, JSON.parse(readFileSync(EXPECTED, 'utf8')));
  console.log('PASS outcomes match expected.json');
}
