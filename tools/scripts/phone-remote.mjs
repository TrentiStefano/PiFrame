#!/usr/bin/env node
// Remote access for testing on a phone: drives the development daemon (~/.piframe-dev, started by
// `pnpm run run:app:dev`) over PCP and prints a pairing link to open in Safari. Tailscale only, so the
// daemon is reachable on the tailnet and never through a public tunnel. See docs/pr-verification.md#on-an-iphone.
//
//   pnpm run remote:phone -- start     remote access on, then a pairing link (valid 15 minutes)
//   pnpm run remote:phone -- pair      a new pairing link
//   pnpm run remote:phone -- status    whether remote access is on, and the paired devices
//   pnpm run remote:phone -- stop      remote access off
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

/** How long a pairing link stays valid. */
const PAIRING_TTL_MS = 15 * 60 * 1000;
/** How long the script waits for the daemon's answers before it gives up. */
const DAEMON_ANSWER_TIMEOUT_MS = 90_000;

/** The PCP commands for an action, as [type, payload]; undefined for an unknown action. */
export function phoneRemoteCommands(action) {
  const pairing = ['remote.generatePairing', { ttlMs: PAIRING_TTL_MS }];
  return {
    start: [['remote.start', { tunnelProvider: 'tailscale' }], pairing],
    pair: [pairing],
    status: [['remote.getStatus', {}]],
    stop: [['remote.stop', {}]]
  }[action];
}

/** A daemon answer as JSON, with every secret and token hidden. */
export function publicSummary(data) {
  return JSON.stringify(data, (key, value) => (/secret|token/i.test(key) ? '<hidden>' : value));
}

function message(kind, type, payload, extra = {}) {
  return JSON.stringify({ protocol: 1, kind, id: `${kind}_${Date.now()}`, ts: Date.now(), type, payload, ...extra });
}

function main(action) {
  const commands = phoneRemoteCommands(action);
  if (!commands) {
    console.error('Usage: pnpm run remote:phone -- start|pair|status|stop');
    process.exit(2);
  }
  const runtime = path.join(os.homedir(), '.piframe-dev', 'runtime');
  let port, token;
  try {
    port = JSON.parse(fs.readFileSync(path.join(runtime, 'daemon.json'), 'utf8')).port;
    token = fs.readFileSync(path.join(runtime, 'daemon.token'), 'utf8').trim();
  } catch {
    console.error('No development daemon is running: start the app with `pnpm run run:app:dev` first.');
    process.exit(1);
  }
  const ws = new WebSocket(`ws://127.0.0.1:${port}`);
  let next = 0;
  const send = () => {
    const [type, payload] = commands[next];
    ws.send(message('command', type, payload, { sessionId: '@daemon', commandId: `cmd_${type}_${Date.now()}` }));
  };
  ws.addEventListener('open', () => {
    const client = { name: 'phone-remote', version: '0', platform: 'script' };
    ws.send(message('hello', 'connection.hello', { token, client, encoding: 'json', capabilities: [] }));
  });
  ws.addEventListener('message', (event) => {
    const msg = JSON.parse(String(event.data));
    if (msg.kind === 'welcome') return send();
    if (msg.kind !== 'result' && msg.kind !== 'error') return;
    const [type] = commands[next];
    if (msg.kind === 'error') {
      console.error(`${type}: ${publicSummary(msg.payload)}`);
      process.exit(1);
    }
    const data = msg.payload?.data ?? msg.payload;
    // The pairing secret is printed only inside the link the phone opens.
    if (type === 'remote.generatePairing') console.log(`pairing link (open it in Safari): ${data?.url ?? '(none)'}`);
    else console.log(`${type}: ${publicSummary(data)}`);
    next += 1;
    if (next < commands.length) return send();
    ws.close();
    process.exit(0);
  });
  ws.addEventListener('error', () => {
    console.error(`Cannot reach the development daemon on port ${port}.`);
    process.exit(1);
  });
  setTimeout(() => {
    console.error('The daemon did not answer in time.');
    process.exit(1);
  }, DAEMON_ANSWER_TIMEOUT_MS).unref();
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  main(args[0] === '--' ? args[1] : args[0]);
}
