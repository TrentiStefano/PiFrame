// The macOS prototype of custom visuals (#308) keeps the protections its evidence was taken with. The isolation itself
// needs a Mac: tools/surface_macos/README.md.
import { test } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';

const read = (path: string) => fs.readFileSync(new URL(`../../../../../${path}`, import.meta.url), 'utf8');
const prototype = read('tools/surface_macos/VisualSurface.swift');

/** The text of a policy constant, its string parts joined. */
function policy(source: string, name: string): string {
  const statement = new RegExp(`${name}\\s*=([\\s\\S]*?sandbox allow-scripts")`).exec(source)?.[1] ?? '';
  return [...statement.matchAll(/"([^"]*)"/g)].map((part) => part[1]).join('');
}

test('the macOS prototype sends the page policies of the Windows renderer', () => {
  const windows = read('apps/surface_host_windows/Surface.cs');
  for (const [mac, win] of [
    ['canvasPolicy', 'CanvasPolicy'],
    ['documentPolicy', 'DocumentPolicy']
  ] as const) {
    assert.match(policy(prototype, mac), /^default-src 'none'; .*sandbox allow-scripts$/);
    assert.equal(policy(prototype, mac), policy(windows, win));
  }
});

test('the preview in the app runs with the protections that were attacked', () => {
  const attacked = /PRODUCT = \[([^\]]*)\]/.exec(read('tools/surface_macos/test/layers.mjs'))?.[1] ?? '';
  const names = [...attacked.matchAll(/'(\w+)'/g)].map((name) => name[1]);
  const shown = /layers: \[([^\]]*)\]/.exec(read('tools/surface_macos/PreviewBridge.swift'))?.[1] ?? '';
  assert.ok(names.includes('peer') && names.includes('preconnect'));
  assert.deepEqual([...shown.matchAll(/\.(\w+)/g)].map((name) => name[1]).sort(), names.sort());
});

test('the shipped macOS app holds nothing of the prototype', () => {
  assert.doesNotMatch(read('apps/pi_frame/macos/Runner/MainFlutterWindow.swift'), /VisualSurface|PreviewBridge/);
});
