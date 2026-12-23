// The script of the custom visual frame (#324), run as the browser runs it, against a fake port, canvas and worker. The
// document is a constant of the app (visual_frame_document.dart) and is served to nobody else. Isolation itself needs a
// real browser: tools/generated-surface-web/product-check.mjs.
import { test } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as vm from 'node:vm';

const document_ = fs.readFileSync(
  new URL('../../../../pi_frame/lib/data/surfaces/visual_frame_document.dart', import.meta.url),
  'utf8'
);
const html = /r'''([\s\S]*?)'''/.exec(document_)?.[1] ?? '';
const relay = /<script>([\s\S]*)<\/script>/.exec(html)?.[1] ?? '';

type Message = Record<string, unknown>;

/** Objects made inside the vm context have other prototypes than the test's. */
const plain = (value: unknown): unknown => JSON.parse(JSON.stringify(value));

/** One mounted frame: what the page hears, and the workers the relay created. */
function mount() {
  const heard: Message[] = [];
  const workers: FakeWorker[] = [];
  const blobs: string[] = [];
  const canvas = {
    width: 0,
    height: 0,
    transferControlToOffscreen: () => ({ offscreen: true })
  };
  const body = { style: { background: '' } };
  let now = 0;

  class FakeWorker {
    posted: Message[] = [];
    terminated = false;
    onmessage: ((event: { data: unknown }) => void) | null = null;
    onerror: ((event: { message: string; preventDefault(): void }) => void) | null = null;
    constructor(readonly url: string) {
      workers.push(this);
    }
    postMessage(message: Message) {
      this.posted.push(message);
    }
    terminate() {
      this.terminated = true;
    }
    says(data: unknown) {
      this.onmessage?.({ data });
    }
  }

  const port = {
    onmessage: null as ((event: { data: string }) => void) | null,
    postMessage: (wire: string) => heard.push(JSON.parse(wire) as Message)
  };
  const parent = {};
  let connect: ((event: unknown) => void) | null = null;
  vm.runInNewContext(relay, {
    parent,
    Worker: FakeWorker,
    Blob: class {
      constructor(parts: string[]) {
        blobs.push(parts.join(''));
      }
    },
    URL: { createObjectURL: () => `blob:null/${blobs.length - 1}` },
    addEventListener: (_: string, listener: (event: unknown) => void) => (connect = listener),
    removeEventListener: () => (connect = null),
    document: { querySelector: () => canvas, body },
    devicePixelRatio: 2,
    performance: { now: () => now }
  });

  const deliver = (event: unknown) => connect?.(event);
  return {
    heard,
    workers,
    blobs,
    canvas,
    body,
    parent,
    deliver,
    advance: (milliseconds: number) => (now += milliseconds),
    connect: () => deliver({ source: parent, ports: [port] }),
    send: (message: Message) => port.onmessage?.({ data: JSON.stringify(message) })
  };
}

const start = {
  k: 'start',
  source: 'onmessage = () => {};',
  data: '{"period":4}',
  theme: { dark: true, background: '#101010' },
  width: 400,
  height: 300
};

function running() {
  const frame = mount();
  frame.connect();
  frame.send(start);
  const worker = frame.workers[0];
  assert.ok(worker);
  return { frame, worker };
}

test('the frame allows its relay and a blob worker, and nothing else', () => {
  const policy = /content="(default-src[^"]*)"/.exec(html)?.[1];
  assert.equal(
    policy,
    "default-src 'none'; script-src 'unsafe-inline' blob:; style-src 'unsafe-inline'; worker-src blob:; " +
      "connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'"
  );
  assert.doesNotMatch(html, /allow-same-origin|https?:/);
});

test('the port is taken only from the page, and only once', () => {
  const frame = mount();
  frame.deliver({ source: {}, ports: [{}] });
  assert.equal(frame.heard.length, 0);
  frame.connect();
  assert.deepEqual(frame.heard, [{ k: 'hello' }]);
});

test('the script of the model runs only in a worker, which gets the canvas, the values and the pixel ratio', () => {
  const { frame, worker } = running();
  assert.deepEqual(plain(worker.posted[0]), {
    type: 'start',
    width: 400,
    height: 300,
    theme: start.theme,
    data: { period: 4 },
    pixelRatio: 2,
    canvas: { offscreen: true }
  });
  assert.equal(frame.canvas.width, 400);
  assert.equal(frame.body.style.background, '#101010');
  assert.equal(frame.blobs[0], start.source);
  assert.match(frame.blobs[1] ?? '', /importScripts\("blob:null\/0"\)/);
  assert.doesNotMatch(relay, /eval\(|new Function|innerHTML/);
});

test('theme and size reach the worker', () => {
  const { frame, worker } = running();
  frame.send({ k: 'msg', data: '{"type":"theme","theme":{"background":"#fafafa"}}' });
  frame.send({ k: 'msg', data: '{"type":"resize","width":200,"height":300}' });
  assert.equal(frame.body.style.background, '#fafafa');
  assert.deepEqual(plain(worker.posted.at(-1)), { type: 'resize', width: 200, height: 300, pixelRatio: 2 });
});

test('a pong counts only for the ping that is waiting', () => {
  const { frame, worker } = running();
  frame.send({ k: 'ping', n: 1 });
  assert.deepEqual(plain(worker.posted.at(-1)), { pfPing: 1 });
  worker.says({ pfPong: 1 });
  assert.deepEqual(frame.heard.at(-1), { k: 'pong', n: 1 });
  worker.says({ pfPong: 1 });
  assert.deepEqual(frame.heard.at(-1), { k: 'bad' });
  assert.equal(worker.terminated, true);
});

test('text of the worker is forwarded as it is; anything else ends the worker', () => {
  const { frame, worker } = running();
  worker.says('{"type":"ready"}');
  assert.deepEqual(frame.heard.at(-1), { k: 'msg', data: '{"type":"ready"}' });
  worker.says({ type: 'ready' });
  assert.deepEqual(frame.heard.at(-1), { k: 'bad' });
  assert.equal(worker.terminated, true);
  const count = frame.heard.length;
  worker.says('{"type":"ready"}');
  assert.equal(frame.heard.length, count);
});

test('a flood ends the worker before it can fill the page', () => {
  const { frame, worker } = running();
  for (let sent = 0; sent < 1000; sent += 1) worker.says('{}');
  assert.equal(worker.terminated, true);
  assert.equal(frame.heard.filter((message) => message.k === 'msg').length, 30);
  assert.deepEqual(frame.heard.at(-1), { k: 'flood' });
});

test('the budget is per second', () => {
  const { frame, worker } = running();
  for (let sent = 0; sent < 30; sent += 1) worker.says('{}');
  frame.advance(1000);
  worker.says('{}');
  assert.equal(worker.terminated, false);
});

test('a text over the budget ends the worker without being forwarded', () => {
  const { frame, worker } = running();
  worker.says('x'.repeat(16 * 1024 + 1));
  assert.deepEqual(frame.heard.at(-1), { k: 'oversize' });
  assert.equal(worker.terminated, true);
});

test('an error of the script is reported, cut to the length the page accepts', () => {
  const { frame, worker } = running();
  worker.onerror?.({ message: 'boom'.repeat(500), preventDefault: () => {} });
  const report = JSON.parse(String(frame.heard.at(-1)?.data)) as { type: string; message: string };
  assert.equal(report.type, 'error');
  assert.equal(report.message.length, 500);
});

test('a second start does not add a second worker', () => {
  const { frame } = running();
  frame.send(start);
  assert.equal(frame.workers.length, 1);
});

/** The code the relay puts in front of the script of the model, run as a worker global. */
function workerGlobal(prelude: string) {
  const sent: unknown[] = [];
  const listeners: ((event: { data: unknown; stopImmediatePropagation(): void }) => void)[] = [];
  const imported: string[] = [];
  const self: Record<string, unknown> = {
    postMessage: (message: unknown) => sent.push(message),
    addEventListener: (_: string, listener: (typeof listeners)[number]) => listeners.push(listener),
    importScripts: (url: string) => imported.push(url),
    Worker: class {},
    SharedWorker: class {}
  };
  self.self = self;
  vm.runInNewContext(prelude, self);
  return { self, sent, listeners, imported };
}

test('the worker answers pings out of the sight of the script, which can only send text', () => {
  const prelude = running().frame.blobs[1] ?? '';
  const worker = workerGlobal(prelude);
  let stopped = false;
  worker.listeners[0]?.({ data: { pfPing: 7 }, stopImmediatePropagation: () => (stopped = true) });
  assert.equal(stopped, true);
  const post = worker.self.postMessage as (message: unknown) => void;
  post({ pfPong: 8 });
  post({ type: 'ready' });
  post('x'.repeat(16 * 1024 + 1));
  post(undefined);
  assert.equal(
    JSON.stringify(worker.sent),
    JSON.stringify([{ pfPong: 7 }, '{"pfPong":8}', '{"type":"ready"}', { pfOversize: true }, { pfBad: true }])
  );
  assert.equal(worker.self.Worker, undefined);
  assert.equal(worker.self.SharedWorker, undefined);
  assert.equal(JSON.stringify(worker.imported), '["blob:null/0"]');
});

test('the libraries a visual asked for run after the relay keeps postMessage, and before its script', () => {
  const frame = mount();
  frame.connect();
  frame.send({ ...start, libraries: ['self.d3 = {};', 'self.THREE = {};'] });
  assert.deepEqual(frame.blobs.slice(0, 3), ['self.d3 = {};', 'self.THREE = {};', start.source]);
  const bootstrap = frame.blobs[3] ?? '';
  assert.match(bootstrap, /importScripts\("blob:null\/0","blob:null\/1","blob:null\/2"\);$/);
  assert.ok(bootstrap.indexOf('self.postMessage = ') < bootstrap.indexOf('importScripts('));
});
