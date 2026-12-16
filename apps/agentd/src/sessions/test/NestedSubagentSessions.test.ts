import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { SessionIndex } from '../SessionIndex.js';

// pi-subagents 0.27 saves an agent's session in `<project dir>/<parent session id>/`, one folder below its parent.
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-nested-subagents-'));
test.after(() => fs.rmSync(root, { recursive: true, force: true }));

const sessionsDir = path.join(root, 'sessions');
const projectDir = path.join(sessionsDir, '--C--work-project--');
const parentFile = path.join(projectDir, '2026-12-16T09-00-27-809Z_s_parent.jsonl');
const childFile = path.join(projectDir, 's_parent', '2026-12-16T09-11-56-224Z_child-1.jsonl');

const jsonl = (entries: Array<Record<string, unknown>>): string =>
  entries.map((entry) => JSON.stringify(entry)).join('\n') + '\n';

fs.mkdirSync(path.dirname(childFile), { recursive: true });
fs.writeFileSync(
  parentFile,
  jsonl([
    { type: 'session', version: 3, id: 's_parent', cwd: process.cwd() },
    { type: 'message', id: 'u1', parentId: null, message: { role: 'user', content: 'Review the merge' } },
    {
      type: 'message',
      id: 'r1',
      parentId: 'u1',
      message: {
        role: 'toolResult',
        toolName: 'Agent',
        toolCallId: 'call-1',
        content: [{ type: 'text', text: 'Agent started in background.\nAgent ID: 4a7c8727-3ac9-45e' }],
        details: {
          agentId: '4a7c8727-3ac9-45e',
          description: 'Trace startup differences',
          subagentType: 'codebase-analyzer',
          status: 'background'
        }
      }
    }
  ])
);
fs.writeFileSync(
  childFile,
  jsonl([
    { type: 'session', version: 3, id: 'child-1', cwd: process.cwd(), parentSession: parentFile },
    { type: 'model_change', id: 'm1', parentId: null, provider: 'github-copilot', modelId: 'gpt-6-luna' },
    { type: 'session_info', id: 'i1', parentId: 'm1', name: 'codebase-analyzer#4a7c8727' },
    {
      type: 'message',
      id: 'a1',
      parentId: 'i1',
      message: { role: 'assistant', content: [{ type: 'text', text: 'Startup differs in main.dart' }] },
      usage: { cost: 0.0123 }
    }
  ])
);
// A folder that is not named after a session holds no child sessions, whatever its files look like.
fs.mkdirSync(path.join(projectDir, 'subagent-artifacts'));
fs.writeFileSync(
  path.join(projectDir, 'subagent-artifacts', 'notes.jsonl'),
  jsonl([{ type: 'session', version: 3, id: 'artifact', cwd: process.cwd() }])
);

const index = (): SessionIndex => new SessionIndex({ sessionsDir, cachePath: path.join(root, 'index.json') });

test('an agent whose session sits in a folder named after its parent keeps its type, model, cost and steps', async () => {
  const subagents = await index().getSubagents('s_parent');

  assert.equal(subagents.length, 1);
  const agent = subagents[0]!;
  assert.equal(agent.id, '4a7c8727-3ac9-45e');
  assert.equal(agent.agentType, 'codebase-analyzer');
  assert.equal(agent.model, 'gpt-6-luna');
  assert.equal(agent.cost, 0.0123);
  assert.equal(agent.sessionId, 'child-1');
  assert.equal(agent.output, 'Startup differs in main.dart');
});

test('the scan finds a nested agent session and reads no other folder', async () => {
  const { sessions } = await index().scanFast();
  const ids = sessions.map((session) => session.id).sort();

  assert.deepEqual(ids, ['child-1', 's_parent']);
  assert.equal(sessions.find((session) => session.id === 'child-1')?.parentSession, parentFile);
});
