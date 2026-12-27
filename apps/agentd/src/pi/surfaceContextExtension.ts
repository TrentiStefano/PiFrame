/** Emitted with the main worker extension. Keep this function self-contained.
 *
 * `ui_inspect` reads surfaces back from the session's active branch, and `context_with_system` leaves definitions
 * that later ones replaced out of model requests. Pi's recorded history is only read. A definition is handled as
 * data with a title; a custom visual only names its surface under `visual`.
 */
export function surfaceContextExtension(
  pi: {
    registerTool?: (definition: object) => void;
    on?: (
      event: 'context_with_system',
      handler: (event: { messages: unknown[] }, ctx?: object) => object | undefined
    ) => void;
  },
  /** Pi's branch with the revisions the reader saved (surfaceEditBranch.ts). */
  branchOf: (ctx: { sessionManager?: { getBranch?: () => unknown[] } } | undefined) => unknown[] = (ctx) =>
    ctx?.sessionManager?.getBranch?.() ?? []
): void {
  if (process.env.PI_SUBAGENT_CHILD === '1' || process.env.PI_SUBAGENT_PARENT_SESSION) return;
  /** Characters of one `ui_inspect` answer, so reading a surface back stays smaller than a large definition. */
  const INSPECT_CHARS = 24_000;
  /** Text shorter than this stays: replacing it saves little and costs the prompt cache. */
  const KEEP_CHARS = 1_000;
  const DATA_MARKER = 'PiFrame data: ';
  type Json = Record<string, unknown>;
  type Call = {
    name: string;
    callId: unknown;
    /** Where the call's arguments and its result are in the messages. */
    at: number;
    block: Json;
    resultAt?: number;
    failed?: boolean;
    surfaceId?: string;
    revision?: number;
    definition?: Json;
    byUser?: boolean;
  };
  function record(value: unknown): Json | undefined {
    return value && typeof value === 'object' && !Array.isArray(value) ? (value as Json) : undefined;
  }
  function surfaceIdOf(definition: unknown): string | undefined {
    const found = record(definition);
    const surface = record(record(found?.message)?.createSurface);
    const id = surface?.surfaceId ?? record(found?.visual)?.surfaceId ?? found?.surfaceId;
    return typeof id === 'string' ? id : undefined;
  }
  /** Every publishing call of [messages] in order, with the revision its successful result recorded. */
  function publications(messages: unknown[]): Call[] {
    const calls: Call[] = [];
    const latest = new Map<string, number>();
    for (const [at, value] of messages.entries()) {
      const message = record(value);
      if (message?.role === 'assistant' && Array.isArray(message.content)) {
        for (const item of message.content) {
          const block = record(item);
          const name = block?.name;
          if (block?.type !== 'toolCall' || typeof name !== 'string') continue;
          if (name === 'ui_render' || name === 'ui_update' || name === 'ui_visualize')
            calls.push({ name, callId: block.id, at, block });
        }
      } else if (message?.role === 'toolResult') {
        const call = [...calls].reverse().find((c) => c.callId === message.toolCallId && c.resultAt === undefined);
        if (!call) continue;
        call.resultAt = at;
        const args = record(call.block.arguments);
        if (message.isError) {
          call.failed = true;
          call.surfaceId = surfaceIdOf(args) ?? surfaceIdOf(args?.definition) ?? (args?.surfaceId as string);
          continue;
        }
        const details = record(message.details);
        // Sessions saved before revisions hold the bare definition, or only the arguments.
        const definition = record(details?.definition) ?? details ?? (call.name === 'ui_update' ? undefined : args);
        const surfaceId = surfaceIdOf(definition);
        if (!definition || surfaceId === undefined) continue;
        const revision = details?.revision;
        call.definition = definition;
        call.surfaceId = surfaceId;
        call.byUser = details?.editedByUser === true;
        call.revision = typeof revision === 'number' ? revision : (latest.get(surfaceId) ?? 0) + 1;
        latest.set(surfaceId, call.revision);
      }
    }
    return calls;
  }
  function kind(definition: Json): string {
    return record(definition.message) ? 'native' : 'custom';
  }
  function components(definition: Json): Json[] | undefined {
    const list = record(record(definition.message)?.createSurface)?.components;
    return Array.isArray(list) ? (list as Json[]) : undefined;
  }
  /** The values the user sent from one revision: the last line of their message carries them. */
  function submissions(messages: unknown[], call: Call): unknown[] {
    const found: unknown[] = [];
    for (const value of messages) {
      const message = record(value);
      if (message?.role !== 'user') continue;
      const content = Array.isArray(message.content)
        ? message.content.map((part) => record(part)?.text ?? '').join('\n')
        : String(message.content);
      const line = content.slice(content.lastIndexOf('\n') + 1);
      if (!line.startsWith(DATA_MARKER)) continue;
      try {
        const data = record(JSON.parse(line.slice(DATA_MARKER.length)));
        if (data?.toolCallId === call.callId && data?.surfaceId === call.surfaceId && data?.revision === call.revision)
          found.push({ values: data?.values });
      } catch {
        continue;
      }
    }
    return found;
  }
  /** At most one answer's worth of [body] from [offset], with how to ask for the rest. */
  function bounded(header: string, body: string, offset: number): string {
    const end = Math.min(body.length, offset + INSPECT_CHARS);
    const rest =
      end < body.length
        ? `\nCut at character ${end} of ${body.length}. Call ui_inspect again with offset ${end} for the rest, ` +
          'or name componentIds to read only those.'
        : '';
    return `${header}\n${body.slice(offset, end)}${rest}`;
  }
  type Query = { surfaceId?: string; revision?: number; componentIds?: string[]; offset?: number };
  const byUser = (call: Call) => (call.byUser ? ', edited by the user' : '');
  /** The answer, and the revision of the user's it read, which lets Pi replace it. */
  function inspect(
    messages: unknown[],
    { surfaceId, revision, componentIds, offset = 0 }: Query
  ): { text: string; seenUserRevision?: number } {
    const published = publications(messages).filter((call) => call.definition);
    if (surfaceId === undefined) {
      const latest = new Map(published.map((call) => [call.surfaceId, call]));
      if (!latest.size) return { text: 'There are no surfaces in this conversation.' };
      const lines = [...latest.values()].map((call) => {
        const definition = call.definition!;
        const about = `${JSON.stringify(definition.title)}, ${kind(definition)}, revision ${call.revision}`;
        return `${call.surfaceId}: ${about}${byUser(call)}`;
      });
      return { text: bounded('Surfaces in this conversation:', lines.join('\n'), offset) };
    }
    const revisions = published.filter((call) => call.surfaceId === surfaceId);
    const last = revisions.at(-1);
    if (!last) throw new Error(`No surface ${surfaceId} in this conversation.`);
    const call = revision === undefined ? last : revisions.filter((c) => c.revision === revision).at(-1);
    if (!call)
      throw new Error(`Surface ${surfaceId} has no revision ${revision}. The latest revision is ${last.revision}.`);
    const definition = call.definition!;
    const header =
      `Surface ${surfaceId} ${JSON.stringify(definition.title)}, ${kind(definition)}, ` +
      `revision ${call.revision} of ${last.revision}${byUser(call)}.`;
    const seen = call.byUser ? { seenUserRevision: call.revision } : {};
    const visual = record(definition.visual);
    if (visual) {
      // The source as written, not as a JSON string, so that ui_update can quote it; first, as data can be long.
      const { source, data, ...rest } = visual;
      const sent = submissions(messages, call);
      const about = { title: definition.title, alternative: definition.alternative, visual: rest };
      const text = bounded(
        `${header} To change it, call ui_update with baseRevision ${last.revision}.`,
        `${JSON.stringify(sent.length ? { ...about, submitted: sent } : about)}\nsource:\n${String(source)}` +
          `\ndata:\n${JSON.stringify(data)}`,
        offset
      );
      return { text, ...seen };
    }
    const body: Json = {};
    const sent = submissions(messages, call);
    if (sent.length) body.submitted = sent;
    if (componentIds?.length) {
      const known = new Map((components(definition) ?? []).map((node) => [node.id, node]));
      body.components = componentIds.flatMap((id) => known.get(id) ?? []);
      const missing = componentIds.filter((id) => !known.has(id));
      if (missing.length) body.notFound = `No component ${missing.join(', ')} in this revision.`;
    } else body.definition = definition;
    return { text: bounded(header, JSON.stringify(body), offset), ...seen };
  }

  /** The text of a tool result, or undefined when it holds something else. */
  function textOf(message: Json): string | undefined {
    if (!Array.isArray(message.content)) return;
    const parts = message.content.map((part) => record(part)?.text);
    return parts.every((part) => typeof part === 'string') ? parts.join('\n') : undefined;
  }
  /** Whether later requests may not edit what came before this message: signed thinking is bound to it. */
  function bindsHistory(value: unknown): boolean {
    const message = record(value);
    if (message?.role !== 'assistant' || !Array.isArray(message.content)) return false;
    // A local server's "signature" only names the field its reasoning came in.
    if (message.api === 'openai-completions') return false;
    return message.content.some((item) => {
      const block = record(item);
      return block?.type === 'thinking' && Boolean(block.thinkingSignature);
    });
  }
  /**
   * The messages of one request, or undefined to send them as they are. A replacement depends only on the history
   * up to the last user message, so requests keep the same prefix, and the running turn is never touched.
   */
  function summarize(messages: unknown[], edits: { surfaceId: string; revision: number }[]): unknown[] | undefined {
    let turn = messages.length - 1;
    while (turn >= 0 && record(messages[turn])?.role !== 'user') turn -= 1;
    let bound = messages.length - 1;
    while (bound >= 0 && !bindsHistory(messages[bound])) bound -= 1;
    const editable = (at: number) => at > bound && at < turn;
    const settled = messages.slice(0, Math.max(turn, 0));
    const calls = publications(settled);
    const next = [...messages];
    let changed = false;
    // Replaces what a call sent. Ids and names stay, so every result keeps its call.
    function omit(at: number, block: Json, args: Json) {
      const message = record(next[at])!;
      const content = (message.content as unknown[]).map((item) =>
        record(item)?.id === block.id ? { ...block, arguments: args } : item
      );
      next[at] = { ...message, content };
      changed = true;
    }
    for (const [index, call] of calls.entries()) {
      if (!editable(call.at) || call.surfaceId === undefined) continue;
      if (JSON.stringify(call.block.arguments).length <= KEEP_CHARS) continue;
      // A revision the user saved after this one; it is not among the messages.
      const edited = edits
        .filter((edit) => edit.surfaceId === call.surfaceId && edit.revision > (call.revision ?? 0))
        .at(-1);
      // A patch needs the definition it changes, so only a later complete one replaces this call.
      const replaced = calls
        .slice(index + 1)
        .some(
          (later) =>
            later.surfaceId === call.surfaceId &&
            later.definition &&
            (call.failed || later.name !== 'ui_update' || record(later.block.arguments)?.definition !== undefined)
        );
      if (!replaced && !edited) continue;
      const definition = call.definition;
      omit(call.at, call.block, {
        surfaceId: call.surfaceId,
        summary: definition
          ? `Left out to save context. This call published ${kind(definition)} surface ` +
            `${JSON.stringify(definition.title)}, revision ${call.revision}, ` +
            (edited
              ? `which the user then edited: revision ${edited.revision}, edited by the user, is the latest. `
              : 'which a later call replaced. ') +
            'ui_inspect can read it.'
          : 'Left out to save context. This call failed; a later call published this surface.'
      });
    }
    // Reading tools repeat whole definitions and examples.
    const copies = new Set<string>();
    for (let at = settled.length - 1; at >= 0; at -= 1) {
      const message = record(settled[at]);
      const name = message?.toolName;
      if (message?.role !== 'toolResult' || message.isError || (name !== 'ui_inspect' && name !== 'ui_examples'))
        continue;
      const text = textOf(message);
      if (text === undefined || text.length <= KEEP_CHARS) continue;
      const read = record(message.details)?.surfaceId;
      const replaced = calls.some(
        (call) =>
          call.at > at &&
          call.surfaceId === read &&
          call.definition &&
          (call.name !== 'ui_update' || record(call.block.arguments)?.definition !== undefined)
      );
      if (editable(at) && (copies.has(text) || replaced)) {
        const reason = copies.has(text)
          ? 'the same text appears later in this conversation'
          : 'a later definition of this surface is in this conversation';
        next[at] = { ...message, content: [{ type: 'text', text: `Left out to save context: ${reason}.` }] };
        changed = true;
      }
      copies.add(text);
    }
    return changed ? next : undefined;
  }

  // Reading creates and changes nothing, so it stays available when generation is Off (PCP spec 4.8): the
  // summaries in a request must always have a way back.
  pi.registerTool?.({
    name: 'ui_inspect',
    label: 'Read generated surfaces',
    description:
      'Read surfaces already shown in this conversation when the user refers back to one, or when its definition was left out of the context. Without surfaceId it lists them. With surfaceId it returns that definition and any values the user submitted; add revision for an earlier one, componentIds for only those components, or offset to continue a cut answer. It does not see edits the user has not sent.',
    parameters: {
      type: 'object',
      properties: {
        surfaceId: { type: 'string', maxLength: 64 },
        revision: { type: 'integer', minimum: 1 },
        componentIds: { type: 'array', minItems: 1, maxItems: 50, items: { type: 'string', maxLength: 64 } },
        offset: { type: 'integer', minimum: 0 }
      },
      additionalProperties: false
    },
    async execute(
      _id: string,
      args: Query,
      _signal?: unknown,
      _update?: unknown,
      ctx?: { sessionManager?: { getBranch?: () => unknown[] } }
    ) {
      const messages = branchOf(ctx).map((entry) => record(entry)?.message);
      const { text, seenUserRevision } = inspect(messages, args);
      return {
        content: [{ type: 'text', text }],
        details: { surfaceId: args.surfaceId, ...(seenUserRevision !== undefined && { seenUserRevision }) }
      };
    }
  });
  /** The revisions the user saved on this branch: the messages of a request do not hold them. */
  function userEdits(ctx: Parameters<typeof branchOf>[0]) {
    return branchOf(ctx).flatMap((entry) => {
      const details = record(record(record(entry)?.message)?.details);
      const surfaceId = surfaceIdOf(details?.definition);
      return details?.editedByUser === true && surfaceId ? [{ surfaceId, revision: Number(details.revision) }] : [];
    });
  }
  pi.on?.('context_with_system', (event, ctx) => {
    try {
      const messages = summarize(event.messages, userEdits(ctx));
      return messages && { messages };
    } catch (error) {
      // The full context goes out.
      console.error(`PiFrame surface summaries: ${error instanceof Error ? error.message : String(error)}`);
      return;
    }
  });
}
