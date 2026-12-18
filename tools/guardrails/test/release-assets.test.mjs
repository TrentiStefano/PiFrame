import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { publishRelease } from '../../scripts/publish-release.mjs';
import test from 'node:test';
import { parse } from 'yaml';

const config = JSON.parse(readFileSync(new URL('../../../release-please-config.json', import.meta.url), 'utf8'));
const jobs = parse(readFileSync(new URL('../../../.github/workflows/release.yml', import.meta.url), 'utf8')).jobs;

test('Release Please reserves a build tag but leaves the release in draft', () => {
  const root = config.packages['.'];
  assert.equal(root.draft, true);
  assert.equal(root['force-tag-creation'], true);
});

test('failed builds leave a week to retry and cannot reach publication', () => {
  const build = jobs['build-release'];
  assert.equal(build.strategy['fail-fast'], false);
  assert.equal(build.steps.find((step) => step.uses?.startsWith('actions/upload-artifact@')).with['retention-days'], 7);
  const publish = jobs['publish-release'];
  assert.ok(publish.needs.includes('build-release'));
  assert.ok(publish.if.includes("needs.build-release.result == 'success'"));
  assert.equal(publish.steps.at(-1).run, 'node tools/scripts/publish-release.mjs');
});

function fixture(t, draft = true, failUpload = false) {
  const directory = mkdtempSync(join(tmpdir(), 'piframe-release-'));
  t.after(() => rmSync(directory, { recursive: true, force: true }));
  const tag = 'v1.7.0';
  const names = [
    'PiFrame-Setup-1.7.0-windows-x64.exe',
    'PiFrame-1.7.0-macos-x64.dmg',
    'PiFrame-1.7.0-macos-arm64.dmg',
    'PiFrame-1.7.0-linux-amd64.deb',
    'piframe-screenshot.png'
  ];
  const assets = names.map((name) => {
    writeFileSync(join(directory, name), name);
    return {
      name,
      size: name.length,
      state: 'uploaded',
      digest: 'sha256:' + createHash('sha256').update(name).digest('hex')
    };
  });
  const calls = [];
  const gh = (...args) => {
    calls.push(args);
    if (args[1] === 'upload' && failUpload) throw new Error('upload interrupted');
    if (args[1] === 'view') return JSON.stringify({ databaseId: 42, tagName: tag, isDraft: draft });
    if (args[0] === 'api') return JSON.stringify({ tag_name: tag, draft, assets });
  };
  return { directory, assets, calls, run: (manual = false) => publishRelease({ tag, manual, directory, gh }) };
}

test('publish only after checking the exact files uploaded to the draft', async (t) => {
  const { directory, assets, calls, run } = fixture(t);
  writeFileSync(join(directory, 'extra.txt'), 'unrelated');
  await run();
  assert.deepEqual(calls.slice(1), [
    ['release', 'upload', 'v1.7.0', ...assets.map((asset) => join(directory, asset.name)), '--clobber'],
    ['api', 'repos/{owner}/{repo}/releases/42'],
    ['api', 'repos/{owner}/{repo}/releases/42', '--method', 'PATCH', '-F', 'draft=false']
  ]);
});

test('missing or empty Apple Silicon installer stops the upload before any writes', async (t) => {
  const { directory, calls, run } = fixture(t);
  const installer = join(directory, 'PiFrame-1.7.0-macos-arm64.dmg');
  rmSync(installer);
  await assert.rejects(run(), /arm64/);
  writeFileSync(installer, '');
  await assert.rejects(run(), /arm64/);
  assert.deepEqual(calls, []);
});

test('missing, incomplete or corrupt remote assets keep the release in draft', async (t) => {
  for (const change of [{ name: 'wrong' }, { size: 0 }, { state: 'starter' }, { digest: 'sha256:wrong' }]) {
    const { assets, calls, run } = fixture(t);
    Object.assign(assets[2], change);
    await assert.rejects(run(), /arm64/);
    assert.ok(!calls.some((args) => args.includes('PATCH')));
  }
});

test('only a manual rebuild can replace assets of an already public release', async (t) => {
  const { calls, run } = fixture(t, false);
  await assert.rejects(run(), /draft release/);
  assert.equal(calls.length, 1);
  await run(true);
  assert.ok(calls.some((args) => args.includes('upload')));
  assert.ok(!calls.some((args) => args.includes('PATCH')));
});

test('interrupted uploads never publish', async (t) => {
  const { calls, run } = fixture(t, true, true);
  await assert.rejects(run(), /upload interrupted/);
  assert.ok(!calls.some((args) => args.includes('PATCH')));
});
