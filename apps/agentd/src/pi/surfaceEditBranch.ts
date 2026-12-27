/** Emitted with the main worker extension. Keep this function self-contained.
 *
 * Pi's branch with the revisions the reader saved from an edit (PCP spec "Saving an edited surface"). The daemon
 * keeps one file for each beside the session's other surfaces, keyed to the entry it was saved after, and Pi's
 * session file is not written. Each shows up here as a successful call after that entry, read afresh every time, so
 * a worker that is already running sees an edit saved a moment ago.
 */
export function surfaceEditBranch(
  surfacesDirectory: string,
  io: {
    createHash: (algorithm: string) => { update: (text: string) => { digest: (encoding: 'hex') => string } };
    readdirSync: (directory: string) => string[];
    readFileSync: (file: string, encoding: 'utf8') => string;
    join: (...parts: string[]) => string;
  }
) {
  type Context = { sessionManager?: { getBranch?: () => unknown[]; getSessionId?: () => unknown } };
  type Edit = { toolCallId: string; entryId: string; revision: number; definition: { visual?: unknown } };
  function edits(sessionId: unknown): Edit[] {
    if (typeof sessionId !== 'string') return [];
    const key = io
      .createHash('sha256')
      .update(JSON.stringify([sessionId]))
      .digest('hex');
    const directory = io.join(surfacesDirectory, key, 'edits');
    let names: string[];
    try {
      names = io.readdirSync(directory).filter((name) => name.endsWith('.json'));
    } catch {
      return [];
    }
    return names.sort().flatMap((name) => {
      try {
        return [JSON.parse(io.readFileSync(io.join(directory, name), 'utf8')) as Edit];
      } catch {
        return [];
      }
    });
  }
  return (ctx: Context | undefined): unknown[] => {
    const branch = ctx?.sessionManager?.getBranch?.() ?? [];
    const saved = edits(ctx?.sessionManager?.getSessionId?.());
    if (!saved.length) return branch;
    return branch.flatMap((entry) => {
      const id = entry && typeof entry === 'object' ? Reflect.get(entry, 'id') : undefined;
      return [
        entry,
        ...saved
          .filter((edit) => edit.entryId === id && edit.definition)
          .flatMap(({ toolCallId, revision, definition }) => {
            const toolName = definition.visual === undefined ? 'ui_render' : 'ui_visualize';
            return [
              {
                type: 'message',
                id,
                message: {
                  role: 'assistant',
                  content: [{ type: 'toolCall', id: toolCallId, name: toolName, arguments: definition }]
                }
              },
              {
                type: 'message',
                id,
                message: {
                  role: 'toolResult',
                  toolCallId,
                  toolName,
                  content: [],
                  details: { revision, definition, editedByUser: true }
                }
              }
            ];
          })
      ];
    });
  };
}
