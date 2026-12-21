import type { SurfaceDefinition, surfaceSchema } from '@piframe/pcp-ts';

/** Emitted with the main worker extension. Keep this function self-contained. */
export function nativeSurfaceExtension(
  pi: { registerTool?: (definition: object) => void },
  schema: typeof surfaceSchema
): void {
  if (process.env.PI_SUBAGENT_CHILD === '1' || process.env.PI_SUBAGENT_PARENT_SESSION) return;
  type Rule = {
    const?: string | number;
    oneOf?: readonly Rule[];
    properties?: Record<string, Rule>;
    items?: Rule;
    maxItems?: number;
    maxLength?: number;
    pattern?: string;
  };
  // This extension also runs outside the daemon bundle. Enforce the closed
  // schema even in Pi versions/providers with relaxed tool argument checks.
  function check(rule: Rule, value: unknown, path: string): void {
    if (rule.const !== undefined) {
      if (value !== rule.const) throw new Error(path + ' must be ' + rule.const);
    } else if (rule.items) {
      if (!Array.isArray(value) || !value.length || value.length > (rule.maxItems ?? 0))
        throw new Error(path + ' needs 1 to ' + rule.maxItems + ' entries');
      for (const [index, item] of value.entries()) check(rule.items, item, path + '[' + index + ']');
    } else if (rule.oneOf || rule.properties) {
      if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(path + ' must be an object');
      if (rule.oneOf) {
        const option = rule.oneOf.find((o) => o.properties?.component?.const === Reflect.get(value, 'component'));
        if (!option) throw new Error(path + '.component must be Column, Text or Disclosure');
        check(option, value, path);
      } else if (rule.properties) {
        for (const [key, child] of Object.entries(rule.properties))
          check(child, Reflect.get(value, key), path + '.' + key);
        if (Object.keys(value).length !== Object.keys(rule.properties).length)
          throw new Error(path + ' has extra fields. See ui_examples.');
      }
    } else if (
      typeof value !== 'string' ||
      value.length > 2 * (rule.maxLength ?? 0) ||
      Array.from(value).length > (rule.maxLength ?? 0) ||
      !new RegExp(rule.pattern ?? '').test(value)
    ) {
      throw new Error(path + ' must match ' + rule.pattern + ' and contain at most ' + rule.maxLength + ' characters');
    }
  }
  function validate(args: SurfaceDefinition) {
    check(schema, args, 'ui_render');
    if (Buffer.byteLength(JSON.stringify(args)) > 2 * 1024 * 1024)
      throw new Error('Reduce the definition to 2 MiB or less.');
    const nodes = args.message.createSurface.components;
    const index = new Map(nodes.map((node) => [node.id, node]));
    if (index.size !== nodes.length) throw new Error('Duplicate component ID. Use unique IDs.');
    const seen = new Set<string>();
    function visit(id: string, depth: number) {
      if (depth > 20) throw new Error('Use at most 20 nesting levels.');
      if (seen.has(id)) throw new Error('Cycle or repeated child at ' + id + '. Use each component once.');
      const node = index.get(id);
      if (!node) throw new Error('Define missing component ' + id);
      seen.add(id);
      if (node.component === 'Column') for (const child of node.children) visit(child, depth + 1);
      if (node.component === 'Disclosure') visit(node.child, depth + 1);
    }
    visit('root', 1);
    if (seen.size !== nodes.length) throw new Error('Remove unreachable components or link them from root.');
  }
  const examples: SurfaceDefinition[] = [
    {
      schemaVersion: 1,
      title: 'Request path',
      alternative: 'Repeated reads bypass storage on a cache hit.',
      message: {
        version: '1.0',
        createSurface: {
          surfaceId: 'cache',
          catalogId: 'piframe:1',
          components: [
            { id: 'root', component: 'Column', children: ['intro', 'hit'] },
            { id: 'intro', component: 'Text', text: 'A cache serves repeated reads.' },
            { id: 'hit', component: 'Disclosure', label: 'Show cache hit', child: 'detail' },
            { id: 'detail', component: 'Text', text: 'The database receives no query.' }
          ]
        }
      }
    },
    {
      schemaVersion: 1,
      title: 'Queue depth',
      alternative: 'Eight tasks are waiting.',
      message: {
        version: '1.0',
        createSurface: {
          surfaceId: 'queue',
          catalogId: 'piframe:1',
          components: [{ id: 'root', component: 'Text', text: '8 pending tasks' }]
        }
      }
    }
  ];
  pi.registerTool?.({
    name: 'ui_examples',
    label: 'Show examples',
    description: 'Read complete ui_render examples for the PiFrame catalog when needed.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    async execute() {
      return { content: [{ type: 'text', text: JSON.stringify(examples) }] };
    }
  });
  pi.registerTool?.({
    name: 'ui_render',
    label: 'Show generated surface',
    description:
      'Use only when a titled view helps. Supply a plain text alternative and a tree rooted at root. Column lists child IDs, Text is literal, Disclosure reveals its child locally. Call ui_examples for examples. Prefer prose for simple answers or if rendering fails.',
    promptGuidelines: [
      'Give each surface a distinct createSurface.surfaceId within the answer. Put [[surface:ID]] on its own line where that view belongs in the final answer. Use the actual ID and introduce each surface in ordinary prose. PiFrame appends successful unreferenced views at the end.',
      'For progressive display, order the arguments as schemaVersion, title, alternative and message, with components last in createSurface. List root first, followed by its children in reading order.'
    ],
    parameters: schema,
    async execute(_id: string, args: SurfaceDefinition) {
      validate(args);
      return {
        content: [{ type: 'text', text: [args.title, args.alternative].join('\n') }],
        details: args
      };
    }
  });
}
