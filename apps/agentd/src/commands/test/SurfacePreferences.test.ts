// The generation mode and automatic repair are one setting for every client, kept by the daemon (#336, PCP spec 4.8).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { Dispatcher } from '../Dispatcher.js';
import type { PcpCommandType } from '@piframe/pcp-ts';
import {
  commandEnvelope,
  fakeConnection,
  fakeConnectionManager,
  fakeIndex,
  fakePiPackages,
  fakeRegistry,
  fakeRemoteManager,
  parseSent,
  type SentMessage
} from './fakes.js';

function isolatedHome(t: test.TestContext) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-surface-preferences-'));
  const previous = process.env.PI_FRAME_HOME;
  process.env.PI_FRAME_HOME = home;
  t.after(() => {
    if (previous === undefined) delete process.env.PI_FRAME_HOME;
    else process.env.PI_FRAME_HOME = previous;
    fs.rmSync(home, { recursive: true, force: true });
  });
}

/** A daemon with two connected clients: a desktop one and a paired phone with [phoneMode] access. */
function daemon(phoneMode: 'view' | 'control' = 'control') {
  const events: SentMessage[] = [];
  const dispatcher = new Dispatcher(
    fakeRegistry({ getSession: () => undefined, getIndex: () => fakeIndex(), getPiExecutablePath: () => 'node' }),
    fakeConnectionManager({
      broadcast: (sessionId: string, event: object) => {
        assert.equal(sessionId, '@daemon');
        events.push(parseSent(JSON.stringify(event)));
      },
      broadcastLocal() {}
    }),
    fakePiPackages({}),
    fakeRemoteManager({ on() {}, getAuthManager: () => ({ getDevice: () => ({ mode: phoneMode }) }) })
  );
  let counter = 0;
  const client = (isRemote: boolean) => {
    const sent: SentMessage[] = [];
    const conn = fakeConnection({
      id: isRemote ? 'phone' : 'desktop',
      deviceId: 'd1',
      send: (message) => sent.push(parseSent(message)) > 0
    });
    conn.isRemote = isRemote;
    return async (type: PcpCommandType, payload: Record<string, unknown> = {}) => {
      counter += 1;
      const start = sent.length;
      await dispatcher.handle(
        conn,
        commandEnvelope(type, payload, { id: `m${counter}`, commandId: `cmd_${counter}`, sessionId: '@daemon' })
      );
      return sent.slice(start).find((message) => message.kind === 'result' || message.kind === 'error');
    };
  };
  return { desktop: client(false), phone: client(true), events };
}

test('a change by one client reaches the other and survives a daemon restart', async (t) => {
  isolatedHome(t);
  const { desktop, phone, events } = daemon();
  const defaults = { generation: 'automatic', automaticRepair: true };
  assert.deepEqual((await phone('surface.getPreferences'))?.payload.data, defaults);

  const changed = { generation: 'off', automaticRepair: true };
  assert.deepEqual((await desktop('surface.setPreferences', { generation: 'off' }))?.payload.data, changed);
  assert.equal(events.at(-1)?.type, 'surface.preferencesChanged');
  assert.deepEqual(events.at(-1)?.payload, changed);
  assert.deepEqual((await phone('surface.getPreferences'))?.payload.data, changed);

  await phone('surface.setPreferences', { automaticRepair: false });
  assert.deepEqual((await daemon().desktop('surface.getPreferences'))?.payload.data, {
    generation: 'off',
    automaticRepair: false
  });
});

test('unknown values are refused and a view-only device cannot change the setting', async (t) => {
  isolatedHome(t);
  const { desktop, phone, events } = daemon('view');
  for (const payload of [{ generation: 'sometimes' }, { automaticRepair: 'yes' }, { scriptExecution: true }, {}])
    assert.equal((await desktop('surface.setPreferences', payload))?.kind, 'error', JSON.stringify(payload));
  assert.equal((await phone('surface.setPreferences', { generation: 'off' }))?.kind, 'error');
  assert.deepEqual((await phone('surface.getPreferences'))?.payload.data, {
    generation: 'automatic',
    automaticRepair: true
  });
  assert.equal(events.length, 0);
});
