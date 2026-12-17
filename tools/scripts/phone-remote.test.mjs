import test from 'node:test';
import assert from 'node:assert/strict';
import { phoneRemoteCommands, publicSummary } from './phone-remote.mjs';

test('start turns remote access on over Tailscale and asks for a pairing link', () => {
  assert.deepEqual(
    phoneRemoteCommands('start').map(([type]) => type),
    ['remote.start', 'remote.generatePairing']
  );
  assert.deepEqual(phoneRemoteCommands('start')[0][1], { tunnelProvider: 'tailscale' });
});

test('pair, status and stop send one command each; an unknown action sends none', () => {
  assert.deepEqual(
    phoneRemoteCommands('pair').map(([type]) => type),
    ['remote.generatePairing']
  );
  assert.deepEqual(
    phoneRemoteCommands('status').map(([type]) => type),
    ['remote.getStatus']
  );
  assert.deepEqual(
    phoneRemoteCommands('stop').map(([type]) => type),
    ['remote.stop']
  );
  assert.equal(phoneRemoteCommands('open'), undefined);
});

test('the printed summary hides secrets and tokens', () => {
  const text = publicSummary({ state: 'running', pairingSecret: 'abc', devices: [{ token: 'xyz', name: 'iPhone' }] });
  assert.ok(text.includes('running') && text.includes('iPhone'));
  assert.ok(!text.includes('abc') && !text.includes('xyz'));
});
