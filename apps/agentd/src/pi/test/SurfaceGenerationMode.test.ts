// The shared generation mode decides what a loaded worker extension offers the model (#336, PCP spec 4.8).
import { test, type TestContext } from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';
import { ensureContextLimitExtension } from '../contextLimitExtension.js';
import { SURFACE_PREFERENCES_FILE } from '../../config/surfacePreferences.js';

type Tool = { name: string; execute(id: string, args: unknown, ...rest: unknown[]): Promise<unknown> };
type Run = { systemPromptOptions: { sections: Record<string, string> } };
type Handler = (event: Run, ctx: object) => unknown;

/** The emitted extension, loaded the way Pi loads it, over a stored [mode]. */
async function worker(t: TestContext, mode?: string) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-generation-'));
  t.after(() => {
    Reflect.deleteProperty(globalThis, Symbol.for('piframe:subagent-bridge'));
    fs.rmSync(dir, { recursive: true, force: true });
  });
  const setMode = (generation: string) =>
    fs.writeFileSync(path.join(dir, SURFACE_PREFERENCES_FILE), JSON.stringify({ generation }));
  if (mode) setMode(mode);
  const module: { default: (pi: object) => void } = await import(pathToFileURL(ensureContextLimitExtension(dir)).href);
  const tools = new Map<string, Tool>();
  const runHandlers: Handler[] = [];
  let active = ['read'];
  module.default({
    on(name: string, handler: Handler) {
      if (name === 'before_agent_start') runHandlers.push(handler);
    },
    registerCommand() {},
    registerTool(tool: Tool) {
      tools.set(tool.name, tool);
      active.push(tool.name);
    },
    getActiveTools: () => [...active],
    setActiveTools(names: string[]) {
      active = names;
    }
  });
  const sections: Record<string, string> = {};
  /** One run of the agent: the tools the model is offered and the guidance added to its prompt. */
  const run = async () => {
    for (const handler of runHandlers) await handler({ systemPromptOptions: { sections } }, {});
    return {
      offered: active.filter((name) => name.startsWith('ui_')).sort(),
      guidance: Object.values(sections).join('')
    };
  };
  return { tools, run, setMode };
}
const UI_TOOLS = ['ui_examples', 'ui_inspect', 'ui_render', 'ui_update', 'ui_visualize'];
/** Reading creates and changes nothing, so Off keeps it (#323). */
const READ_TOOLS = ['ui_inspect'];

test('Automatic, the default, offers the generation tools without extra guidance', async (t) => {
  const { tools, run } = await worker(t);
  assert.deepEqual([...tools.keys()].filter((name) => name.startsWith('ui_')).sort(), UI_TOOLS);
  assert.deepEqual(await run(), { offered: UI_TOOLS, guidance: '' });
});

test('On request offers the tools and tells the model to wait for the user to ask', async (t) => {
  const { run } = await worker(t, 'onRequest');
  const { offered, guidance } = await run();
  assert.deepEqual(offered, UI_TOOLS);
  assert.match(guidance, /only when the user explicitly asks.*\/visualize/s);
});

test('Off registers no generation tools', async (t) => {
  const { tools, run } = await worker(t, 'off');
  assert.deepEqual([...tools.keys()].filter((name) => name.startsWith('ui_')).sort(), READ_TOOLS);
  assert.deepEqual((await run()).offered, READ_TOOLS);
});

test('a running worker follows a mode change from its next run, and refuses a call once Off', async (t) => {
  const { tools, run, setMode } = await worker(t);
  await run();
  setMode('off');
  const drawing = UI_TOOLS.filter((name) => !READ_TOOLS.includes(name));
  for (const name of drawing)
    await assert.rejects(tools.get(name)!.execute('call', {}), /turned off.*PiFrame settings/i, name);
  assert.deepEqual((await run()).offered, READ_TOOLS);
  setMode('onRequest');
  assert.deepEqual((await run()).offered, UI_TOOLS);
  setMode('automatic');
  assert.deepEqual(await run(), { offered: UI_TOOLS, guidance: '' });
});

test('a worker started while Off gains the tools when generation is turned on', async (t) => {
  const { tools, run, setMode } = await worker(t, 'off');
  setMode('automatic');
  assert.deepEqual((await run()).offered, UI_TOOLS);
  assert.deepEqual([...tools.keys()].filter((name) => name.startsWith('ui_')).sort(), UI_TOOLS);
});
