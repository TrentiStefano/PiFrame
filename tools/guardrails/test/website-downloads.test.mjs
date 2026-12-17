import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../../../website/js/main.js', import.meta.url), 'utf8');

test('offer the release page on Macs and phones, and matching desktop installers otherwise', async () => {
  const assets = ['windows-x64.exe', 'macos-arm64.dmg', 'macos-x64.dmg', 'linux-amd64.deb'].map((name) => ({
    name,
    browser_download_url: name
  }));
  for (const [platform, expected] of [
    ['MacIntel', 'releases'],
    ['iPhone', 'releases'],
    ['Linux Android', 'releases'],
    ['Windows', 'windows-x64.exe'],
    ['Linux', 'linux-amd64.deb']
  ]) {
    const hero = { href: 'releases' };
    const mac = { href: 'releases', querySelector: () => null };
    const pill = {};
    const elements = { heroDownloadBtn: hero, detectedOsLabel: {}, heroReleasePill: pill };
    runInNewContext(source + '\ninitOsDetectionAndReleaseApi()', {
      window: { navigator: { platform, maxTouchPoints: 0 } },
      document: {
        addEventListener() {},
        getElementById: (id) => elements[id],
        querySelector: (selector) => (selector.includes('#cardMac') ? mac : null)
      },
      fetch: async () => ({ ok: true, json: () => ({ tag_name: 'v1.6.0', assets }) })
    });
    await new Promise((resolve) => setImmediate(resolve));
    assert.match(pill.textContent, /v1\.6\.0/);
    assert.equal(hero.href, expected, platform);
    assert.equal(mac.href, 'releases');
  }
});
