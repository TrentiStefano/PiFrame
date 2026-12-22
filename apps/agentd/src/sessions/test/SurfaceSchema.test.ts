import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { restoreSurfaces } from '../surfaceHistory.js';
import type { SurfaceMigrations } from '../surfaceSchema.js';
import type { JsonRecord } from '../../errors/errors.js';

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'surface-schema-'));
const previous = process.env.PI_FRAME_HOME;
process.env.PI_FRAME_HOME = root;
test.after(() => {
  if (previous === undefined) delete process.env.PI_FRAME_HOME;
  else process.env.PI_FRAME_HOME = previous;
  fs.rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

/** Version 0 exists only in these tests: it named the drawing `view`. */
const older = {
  schemaVersion: 0,
  title: 'Queue plan',
  alternative: 'Eight requests wait.',
  view: { surfaceId: 'plan', catalogId: 'piframe:1', components: [] }
};
const fixtures: SurfaceMigrations = new Map([
  [
    0,
    ({ view, ...rest }: JsonRecord) => ({ ...rest, schemaVersion: 1, message: { version: '1.0', createSurface: view } })
  ]
]);

function history(definition: object, details: object | undefined = { revision: 2, definition }) {
  return [
    {
      id: 'a1',
      role: 'assistant',
      content: [{ type: 'toolCall', name: 'ui_update', id: 'call', arguments: { surfaceId: 'plan', baseRevision: 1 } }]
    },
    { id: 'r1', role: 'toolResult', toolName: 'ui_update', toolCallId: 'call', content: [], details }
  ] as JsonRecord[];
}

/** The definition and revision a client receives for the call. */
function restore(sessionId: string, entries: JsonRecord[], migrations?: SurfaceMigrations) {
  restoreSurfaces(sessionId, entries, undefined, migrations);
  const [block] = entries[0]!.content as JsonRecord[];
  return [block!.surfaceRevision, block!.arguments];
}

function savedCopies() {
  const surfaces = path.join(root, 'surfaces');
  return fs
    .readdirSync(surfaces, { recursive: true, encoding: 'utf8' })
    .filter((file) => file.endsWith('.json'))
    .map((file) => fs.readFileSync(path.join(surfaces, file), 'utf8'));
}

const summary = (schemaVersion: number, surfaceId: object = { surfaceId: 'plan' }) => ({
  schemaVersion,
  title: 'Queue plan',
  alternative: 'Eight requests wait.',
  message: { createSurface: { ...surfaceId, components: [] } }
});

test('an older definition is converted each time it is read, and the saved original stays as recorded', () => {
  const converted = {
    schemaVersion: 1,
    title: 'Queue plan',
    alternative: 'Eight requests wait.',
    message: { version: '1.0', createSurface: older.view }
  };
  const entries = history(older);
  assert.deepEqual(restore('s_older', entries, fixtures), [2, converted]);
  assert.deepEqual(restore('s_older', entries, fixtures), [2, converted]);
  assert.deepEqual(restore('s_older', history(older, undefined), fixtures), [2, converted]);
  assert.deepEqual(savedCopies(), [JSON.stringify({ revision: 2, definition: older })]);
  assert.deepEqual((entries[1]!.details as JsonRecord).definition, older);
});

test('an unknown, newer or broken definition is reduced to its saved title and summary', () => {
  const failing: SurfaceMigrations = new Map([
    [
      0,
      () => {
        throw new Error('Cannot convert');
      }
    ]
  ]);
  const newer = {
    schemaVersion: 7,
    title: 'Queue plan',
    alternative: 'Eight requests wait.',
    message: { createSurface: { surfaceId: 'plan', layers: [] } }
  };
  assert.deepEqual(restore('s_newer', history(newer)), [2, summary(7)]);
  assert.deepEqual(restore('s_newer', history(newer, undefined)), [2, summary(7)]);
  assert.deepEqual(restore('s_unknown', history(older)), [2, summary(0, {})]);
  assert.deepEqual(restore('s_failing', history(older), failing), [2, summary(0, {})]);
  const broken = { schemaVersion: 1, title: 'Queue plan', alternative: 'Eight requests wait.', message: 'lost' };
  assert.deepEqual(restore('s_broken', history(broken)), [2, summary(1, {})]);
  assert.ok(savedCopies().includes(JSON.stringify({ revision: 2, definition: newer })));
});
