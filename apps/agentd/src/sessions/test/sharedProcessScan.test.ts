import test from 'node:test';
import * as assert from 'node:assert/strict';
import { sharedProcessScan } from '../PiTerminalDetector.js';

// #184: a scan that failed (for example PowerShell timing out on a busy machine) answered `null`, which reads as
// "Pi may be open in this project", and that answer was reused by the next checks for two seconds.

const REUSE_MS = 2000;

function counted<T>(results: (T | null)[]) {
  let calls = 0;
  return {
    get calls() {
      return calls;
    },
    run: () => Promise.resolve(results[Math.min(calls++, results.length - 1)] ?? null)
  };
}

test('a successful scan is reused within the reuse window', async () => {
  let clock = 0;
  const scanner = counted<string[]>([['pi']]);
  const shared = sharedProcessScan(scanner.run, REUSE_MS, () => clock);
  assert.deepEqual(await shared.scan(), ['pi']);
  clock = REUSE_MS - 1;
  assert.deepEqual(await shared.scan(), ['pi']);
  assert.equal(scanner.calls, 1);
});

test('a failed scan is not reused: the next check scans again', async () => {
  let clock = 0;
  const scanner = counted<string[]>([null, []]);
  const shared = sharedProcessScan(scanner.run, REUSE_MS, () => clock);
  assert.equal(await shared.scan(), null);
  clock = 1;
  assert.deepEqual(await shared.scan(), [], 'the second check gets a real answer');
  assert.equal(scanner.calls, 2);
});

test('checks made while a scan runs share it', async () => {
  const scanner = counted<string[]>([['pi']]);
  const shared = sharedProcessScan(scanner.run, REUSE_MS, () => 0);
  const [a, b] = await Promise.all([shared.scan(), shared.scan()]);
  assert.deepEqual(a, ['pi']);
  assert.deepEqual(b, ['pi']);
  assert.equal(scanner.calls, 1);
});
