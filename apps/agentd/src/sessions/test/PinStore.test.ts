// The daemon keeps a session's pinned messages in its own file and builds the pin rail of the current branch:
// every user prompt and every pinned final answer, with the position the client needs to draw it (#247, ADR 0031).
import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { deletePins, isPinnable, pinRail, readPins, setPinned } from '../pinStore.js';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-pin-store-'));
const previousHome = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = root;
test.after(() => {
  if (previousHome === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previousHome;
  fs.rmSync(root, { recursive: true, force: true });
});

const text = (value: string) => [{ type: 'text', text: value }];
const toolCall = [{ type: 'toolCall', id: 'call', name: 'read', arguments: {} }];

/** A branch of two runs: the first answer follows a tool-call message, the second follows an intermediate text. */
const branch: Array<Record<string, unknown>> = [
  { id: 'u1', role: 'user', content: 'Make a  plan\nfor the release', timestamp: 1 },
  { id: 'a1', role: 'assistant', content: toolCall, timestamp: 2 },
  { id: 't1', role: 'toolResult', toolCallId: 'call', content: text('file'), timestamp: 3 },
  { id: 'a2', role: 'assistant', content: text('The plan'), timestamp: 4 },
  { id: 'u2', role: 'user', content: text('Ship it'), timestamp: 5 },
  { id: 'a3', role: 'assistant', content: [...text('Checking first'), ...toolCall], timestamp: 6 },
  { id: 't2', role: 'toolResult', toolCallId: 'call', content: text('ok'), timestamp: 7 },
  { id: 'a4', role: 'assistant', content: text('Done'), timestamp: 8 }
];

test('the pin rail lists every prompt by its position among the branch messages', () => {
  assert.deepEqual(pinRail(branch, []), {
    messageCount: 6,
    marks: [
      { entryId: 'u1', role: 'user', position: 0, excerpt: 'Make a plan for the release', timestamp: 1, pinned: false },
      { entryId: 'u2', role: 'user', position: 3, excerpt: 'Ship it', timestamp: 5, pinned: false }
    ]
  });
});

test('a pinned final answer is named by the tool-call message it follows, with its own text', () => {
  const rail = pinRail(branch, ['a1', 'a4', 'u2']);
  assert.deepEqual(
    rail.marks.map((mark) => [mark.entryId, mark.role, mark.position, mark.excerpt, mark.pinned]),
    [
      ['u1', 'user', 0, 'Make a plan for the release', false],
      ['a1', 'assistant', 1, 'The plan', true],
      ['u2', 'user', 3, 'Ship it', true],
      ['a4', 'assistant', 5, 'Done', true]
    ]
  );
});

test('only prompts and final answers with a stored id can be pinned', () => {
  assert.equal(isPinnable(branch, 'u1'), true);
  assert.equal(isPinnable(branch, 'a1'), true, 'the final answer, under the id the transcript gives it');
  assert.equal(isPinnable(branch, 'a2'), false, 'merged into a1');
  assert.equal(isPinnable(branch, 'a3'), false, 'an intermediate text is a step, not the final answer');
  assert.equal(isPinnable(branch, 'a4'), true);
  assert.equal(isPinnable(branch, 't1'), false);
  assert.equal(isPinnable(branch, 'missing'), false);
  const live = [{ id: 'msg_9', role: 'user', content: 'Hi', timestamp: 9, provisional: true }];
  assert.equal(isPinnable(live, 'msg_9'), false, 'a provisional id is not stored yet');
});

test('a pin off the current branch stays stored but has no mark', () => {
  assert.deepEqual(
    pinRail(branch, ['gone']).marks.map((mark) => mark.entryId),
    ['u1', 'u2']
  );
});

test('a time written as an ISO string reaches the rail as milliseconds', () => {
  const iso = '2026-12-15T13:30:31.261Z';
  const rail = pinRail(
    [
      { id: 'u1', role: 'user', content: 'Plan', timestamp: iso },
      { id: 'u2', role: 'user', content: 'Ship', timestamp: 'soon' }
    ],
    []
  );
  assert.deepEqual(
    rail.marks.map((mark) => mark.timestamp),
    [Date.parse(iso), null]
  );
});

test('a long excerpt is cut', () => {
  const long = [{ id: 'u', role: 'user', content: 'word '.repeat(100), timestamp: 1 }];
  const [mark] = pinRail(long, []).marks;
  assert.ok(mark && mark.excerpt.length <= 121 && mark.excerpt.endsWith('…'));
});

test('pins are saved per session, survive a reload of the store and are deleted with the session', () => {
  setPinned('s_pins', 'u1', true, 100);
  setPinned('s_pins', 'a4', true, 200);
  setPinned('s_pins', 'u1', true, 300);
  assert.deepEqual(readPins('s_pins'), [
    { entryId: 'u1', pinnedAt: 100 },
    { entryId: 'a4', pinnedAt: 200 }
  ]);
  assert.ok(fs.existsSync(path.join(root, 'pins', 's_pins.json')));
  assert.deepEqual(readPins('s_other'), [], 'another session, or a fork, starts with none');

  setPinned('s_pins', 'u1', false, 400);
  setPinned('s_pins', 'never', false, 400);
  assert.deepEqual(readPins('s_pins'), [{ entryId: 'a4', pinnedAt: 200 }]);

  deletePins('s_pins');
  assert.deepEqual(readPins('s_pins'), []);
  assert.equal(fs.existsSync(path.join(root, 'pins', 's_pins.json')), false);
});

test('a session id that is not a plain name is refused', () => {
  assert.throws(() => setPinned('../escape', 'u1', true, 1));
});
