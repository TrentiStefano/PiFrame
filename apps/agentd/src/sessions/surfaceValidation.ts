/**
 * The rules a published definition has, for one that a client sends: the worker's own `ui_render` and `ui_visualize`
 * checks run here on it, so the daemon trusts nothing a client validated. Nothing is published or run.
 */
import { surfaceSchema, visualSchema } from '@piframe/pcp-ts';
import { nativeSurfaceExtension } from '../pi/nativeSurfaceExtension.js';
import { surfaceDeclaration } from '../pi/surfaceDeclaration.js';
import { visualTool } from '../pi/visualTool.js';
import { isRecord } from '../errors/errors.js';

type Tool = { name: string; execute: (id: string, args: unknown) => Promise<unknown> };

/** What is wrong with [definition], naming the place, or null when Pi could have published it. */
export async function surfaceDefinitionError(definition: unknown): Promise<string | null> {
  if (!isRecord(definition)) return 'definition must be a JSON object.';
  const tools = new Map<string, Tool>();
  const pi = { registerTool: (tool: object) => tools.set((tool as Tool).name, tool as Tool) };
  nativeSurfaceExtension(pi, surfaceSchema, surfaceDeclaration, () => undefined, visualTool(visualSchema));
  const name = definition.visual === undefined ? 'ui_render' : 'ui_visualize';
  const tool = tools.get(name);
  if (!tool) return 'This daemon cannot check the definition.';
  try {
    await tool.execute('check', definition);
    return null;
  } catch (error) {
    const reason = error instanceof Error ? error.message : String(error);
    return reason.replaceAll(name, 'definition');
  }
}
