import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import type { PcpCommandType } from '@piframe/pcp-ts';
import { contextLimitExtension } from '../../pi/contextLimitExtension.js';
import type { PiCommand } from '../../pi/piCommands.js';
import { ConnectionManager } from '../../server/wsServer.js';
import { Session } from '../../sessions/Session.js';
import { Dispatcher } from '../Dispatcher.js';
import {
  at,
  commandEnvelope,
  fakeConnection,
  fakeIndex,
  fakePiPackages,
  fakeRegistry,
  fakeRemoteManager,
  fakeWorker,
  parseSent,
  type SentMessage
} from './fakes.js';

const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-auth-steps-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = home;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(home, { recursive: true, force: true });
});

interface Interaction {
  prompt: (request: unknown) => Promise<unknown>;
  notify: (notice: unknown) => void;
}

type Login = (interaction: Interaction, session: Session) => Promise<unknown>;

let sessions = 0;

/** The real extension, session, dispatcher and connection manager; only Pi's process and the sockets are doubles. */
function fixture(login: Login) {
  sessions += 1;
  const id = `s_auth_${sessions}`;
  const manager = new ConnectionManager();
  const session = new Session({ id, cwd: home, onBroadcast: (event) => manager.broadcast(id, event) });

  const connect = (name: string, isRemote: boolean) => {
    const sent: SentMessage[] = [];
    const conn = fakeConnection({
      id: name,
      deviceId: name,
      isRemote,
      state: 'attached',
      attachedSessions: new Set([id]),
      send: (message) => sent.push(parseSent(message)) > 0
    });
    manager.add(conn);
    return { conn, sent };
  };
  const starter = connect('starter', false);
  const otherLocal = connect('other-local', false);
  const remote = connect('remote', true);

  const commands = new Map<string, (args: string, ctx: unknown) => Promise<unknown>>();
  contextLimitExtension({
    registerCommand: (name: string, definition: { handler: (args: string, ctx: unknown) => Promise<unknown> }) =>
      commands.set(name, definition.handler),
    on() {},
    getSettings: () => ({})
  });
  let requests = 0;
  const emit = (method: string, fields: Record<string, unknown>) => {
    requests += 1;
    session.dispatchPiEvent({ type: 'extension_ui_request', id: `ui_${requests}`, method, ...fields });
  };
  const ctx = {
    modelRegistry: {
      runtime: {
        getProviders: () => [{ id: 'example', name: 'Example', auth: { oauth: { login: async () => ({}) } } }],
        login: (_id: string, _type: string, interaction: Interaction) => login(interaction, session),
        listCredentials: async () => [],
        logout: async () => {}
      }
    },
    ui: {
      select: async (_title: string, options: string[]) => options[0],
      // As Pi does over RPC: an aborted prompt resolves without telling the client.
      input: (title: string, placeholder: string, opts: { signal?: AbortSignal }) => {
        emit('input', { title, placeholder });
        return new Promise((resolve) => opts.signal?.addEventListener('abort', () => resolve(undefined)));
      },
      notify: (message: string, notifyType: string) => emit('notify', { message, notifyType }),
      setStatus: (statusKey: string, statusText: string) => emit('setStatus', { statusKey, statusText })
    }
  };
  const worker = fakeWorker({
    send: async (request: PiCommand) => {
      const text = request.command === 'prompt' ? request.arguments?.message : undefined;
      if (typeof text === 'string') {
        const space = text.indexOf(' ');
        const name = text.slice(1, space < 0 ? undefined : space);
        try {
          await commands.get(name)?.(space < 0 ? '' : text.slice(space + 1), ctx);
        } catch (error) {
          session.dispatchPiEvent({
            type: 'extension_error',
            extensionPath: `command:${name}`,
            event: 'command',
            error: error instanceof Error ? error.message : String(error)
          });
        }
      }
      return { type: 'response', success: true, data: {} };
    }
  });
  const dispatcher = new Dispatcher(
    fakeRegistry({
      getSession: () => session,
      ensureWorkerForSession: async () => worker,
      getIndex: () => fakeIndex(),
      getPiExecutablePath: () => 'node'
    }),
    manager,
    fakePiPackages({}),
    fakeRemoteManager({ on() {}, getAuthManager: () => ({ getDevice: () => ({ mode: 'control' }) }) })
  );
  const run = (client: typeof starter, type: PcpCommandType) =>
    dispatcher.handle(
      client.conn,
      commandEnvelope(type, {}, { id: `m_${client.conn.id}_${type}`, commandId: `${id}_${type}`, sessionId: id })
    );
  const steps = (client: typeof starter) =>
    client.sent.filter((message) => String(message.type) === 'auth.step').map((message) => message.payload);
  const stored = async () => {
    await session.close();
    return fs.readFileSync(path.join(home, 'journal', id, 'events.jsonl'), 'utf8');
  };
  return { session, starter, otherLocal, remote, run, steps, stored };
}

const PAGE = 'https://auth.example.test/authorize?state=SYNTHETIC-STATE';

test('a sign-in address reaches only the client that started the login and is never stored', async () => {
  const f = fixture(async (interaction) => {
    interaction.notify({ type: 'auth_url', url: PAGE, instructions: 'Complete sign-in.' });
    interaction.notify({ type: 'device_code', userCode: 'SYNTHETIC-CODE', verificationUri: PAGE });
    interaction.notify({ type: 'info', message: 'Help', links: [{ url: `${PAGE}&help=1` }] });
  });
  await f.run(f.starter, 'agent.authLogin');

  const stored = await f.stored();
  for (const [where, text] of Object.entries({
    journal: stored,
    remote: JSON.stringify(f.remote.sent),
    otherLocal: JSON.stringify(f.otherLocal.sent),
    replay: JSON.stringify(f.session.journal.getRange(1, 1000))
  })) {
    assert.equal(/SYNTHETIC/.test(text), false, `${where} holds a sign-in address or code`);
  }
  assert.deepEqual(f.steps(f.starter), [
    { step: 'signIn', url: PAGE, instructions: 'Complete sign-in.' },
    { step: 'deviceCode', url: PAGE, code: 'SYNTHETIC-CODE' },
    { step: 'message', message: `Help\nOpen: ${PAGE}&help=1` },
    { step: 'message', message: 'Signed in to Example.' }
  ]);
  assert.equal(
    at(
      f.starter.sent.find((message) => String(message.type) === 'auth.step'),
      'seq'
    ),
    0
  );
});

test('a failed login tells only its own client why, since provider replies can hold secrets', async () => {
  const f = fixture(async () => {
    throw new Error('Token response missing fields: {"access":"SYNTHETIC-TOKEN"}');
  });
  await f.run(f.starter, 'agent.authLogin');

  assert.equal(/SYNTHETIC/.test(await f.stored()), false);
  assert.equal(/SYNTHETIC/.test(JSON.stringify(f.remote.sent)), false);
  assert.deepEqual(f.steps(f.starter), [
    { step: 'failed', message: 'Token response missing fields: {"access":"SYNTHETIC-TOKEN"}' }
  ]);
});

test('the paste prompt closes when the browser callback completes the login', async () => {
  const f = fixture(async (interaction, session) => {
    const callback = new AbortController();
    const pasted = interaction.prompt({ type: 'manual_code', message: 'Paste the code', signal: callback.signal });
    assert.equal(session.uiBroker.getPending().length, 1);
    callback.abort();
    await pasted.catch(() => {});
  });
  await f.run(f.starter, 'agent.authLogin');

  assert.deepEqual(f.session.uiBroker.getPending(), []);
  assert.equal(f.starter.sent.filter((message) => message.type === 'ui.resolved').length, 1);
});

test('no other extension can send a sign-in step, during a login or outside one', async () => {
  const forged = (session: Session, statusKey: string) =>
    session.dispatchPiEvent({
      type: 'extension_ui_request',
      id: 'forged',
      method: 'setStatus',
      statusKey,
      statusText: JSON.stringify({ step: 'signIn', url: PAGE })
    });
  const f = fixture(async (_interaction, session) => {
    forged(session, 'piframe-auth:guess');
    session.dispatchPiEvent({ type: 'extension_ui_request', id: 'n', method: 'notify', message: `Report\n${PAGE}` });
  });
  await f.run(f.starter, 'agent.authLogin');
  forged(f.session, 'piframe-auth:guess');

  assert.deepEqual(f.steps(f.starter), [{ step: 'message', message: 'Signed in to Example.' }]);
});

test('a remote client cannot start a login', async () => {
  let started = false;
  const f = fixture(async () => {
    started = true;
  });
  await f.run(f.remote, 'agent.authLogin');
  assert.equal(started, false);
  assert.deepEqual(f.steps(f.remote), []);
});
