import type { SurfaceDefinition, SurfaceTable, surfaceSchema } from '@piframe/pcp-ts';

/** Emitted with the main worker extension. Keep this function self-contained. */
export function nativeSurfaceExtension(
  pi: { registerTool?: (definition: object) => void },
  schema: typeof surfaceSchema
): void {
  if (process.env.PI_SUBAGENT_CHILD === '1' || process.env.PI_SUBAGENT_PARENT_SESSION) return;
  type Rule = {
    const?: string | number;
    type?: string;
    anyOf?: readonly Rule[];
    minimum?: number;
    maximum?: number;
    minItems?: number;
    minLength?: number;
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
    } else if (rule.anyOf) {
      for (const option of rule.anyOf) {
        try {
          check(option, value, path);
          return;
        } catch {
          continue;
        }
      }
      throw new Error(path + ' needs one of ' + rule.anyOf.map((option) => option.type).join(', '));
    } else if (rule.items) {
      const min = rule.minItems ?? 0;
      if (!Array.isArray(value) || value.length < min || value.length > (rule.maxItems ?? Infinity))
        throw new Error(path + ' needs ' + min + ' to ' + rule.maxItems + ' entries');
      for (const [index, item] of value.entries()) check(rule.items, item, path + '[' + index + ']');
    } else if (rule.oneOf || rule.properties) {
      if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(path + ' must be an object');
      if (rule.oneOf) {
        const option = rule.oneOf.find((o) => o.properties?.component?.const === Reflect.get(value, 'component'));
        if (!option) throw new Error(path + '.component is unsupported. See ui_examples.');
        check(option, value, path);
      } else if (rule.properties) {
        for (const [key, child] of Object.entries(rule.properties))
          check(child, Reflect.get(value, key), path + '.' + key);
        if (Object.keys(value).length !== Object.keys(rule.properties).length)
          throw new Error(path + ' has extra fields. See ui_examples.');
      }
    } else if (rule.type === 'number' || rule.type === 'integer') {
      if (
        typeof value !== 'number' ||
        !Number.isFinite(value) ||
        (rule.type === 'integer' && !Number.isInteger(value)) ||
        value < (rule.minimum ?? -Infinity) ||
        value > (rule.maximum ?? Infinity)
      ) {
        throw new Error(path + ' needs a ' + rule.type + ' within the specified range');
      }
    } else if (rule.type === 'boolean') {
      if (typeof value !== 'boolean') throw new Error(path + ' needs a boolean');
    } else if (rule.type === 'null') {
      if (value !== null) throw new Error(path + ' needs null');
    } else if (
      typeof value !== 'string' ||
      value.length > 2 * (rule.maxLength ?? 0) ||
      Array.from(value).length < (rule.minLength ?? 0) ||
      Array.from(value).length > (rule.maxLength ?? 0) ||
      !new RegExp(rule.pattern ?? '').test(value)
    ) {
      throw new Error(path + ' must match ' + rule.pattern + ' and contain at most ' + rule.maxLength + ' characters');
    }
  }
  function checkPng(png: string) {
    const bytes = Buffer.from(png, 'base64');
    if (
      bytes.toString('base64') !== png ||
      bytes.length < 45 ||
      bytes.readUInt32BE(8) !== 13 ||
      bytes.toString('latin1', 12, 16) !== 'IHDR'
    ) {
      throw new Error('Image.png must be canonical base64 for a static PNG.');
    }
    const width = bytes.readUInt32BE(16);
    const height = bytes.readUInt32BE(20);
    if (!width || !height || width > 512 || height > 512) {
      throw new Error('Image.png dimensions must be within 512 by 512 pixels.');
    }
    // Exclude animation, compressed metadata and any trailing payload.
    let hasImageData = false;
    for (let offset = 33; offset + 12 <= bytes.length;) {
      const length = bytes.readUInt32BE(offset);
      const kind = bytes.toString('latin1', offset + 4, offset + 8);
      offset += 12 + length;
      if (offset > bytes.length) break;
      if (kind === 'IEND' && length === 0 && offset === bytes.length && hasImageData) return;
      if (kind === 'IDAT') hasImageData = true;
      else if (!['PLTE', 'tRNS', 'sRGB', 'gAMA', 'cHRM', 'pHYs', 'sBIT', 'bKGD'].includes(kind)) break;
    }
    throw new Error('Image.png needs complete static PNG data with only color and size metadata.');
  }
  function checkTable(table: SurfaceTable): void {
    for (const column of table.columns) {
      if (column.total && column.kind !== 'number') throw new Error('Only numeric columns can have a total.');
    }
    const ids = new Set<string>();
    for (const row of table.rows) {
      if (ids.has(row.id)) throw new Error('Duplicate table row ID ' + row.id);
      ids.add(row.id);
      if (row.cells.length > table.columns.length) throw new Error('Too many cells in table row ' + row.id);
      for (const [index, cell] of row.cells.entries()) {
        const column = table.columns[index]!;
        const kind = column.kind === 'text' ? 'string' : column.kind;
        if (cell !== null && typeof cell !== kind) {
          throw new Error('Table row ' + row.id + ', column ' + column.label + ' needs ' + column.kind);
        }
      }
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
      switch (node.component) {
        case 'Column':
        case 'Row':
        case 'Grid':
          for (const child of node.children) visit(child, depth + 1);
          break;
        case 'ButtonGroup':
          for (const child of node.children) {
            if (index.get(child)?.component !== 'Button') throw new Error('ButtonGroup children must be Buttons.');
            visit(child, depth + 1);
          }
          break;
        case 'TextField':
          if (Array.from(node.value).length > node.maxLength) throw new Error(id + '.value exceeds maxLength.');
          break;
        case 'Select':
        case 'MultiSelect': {
          const options = new Set(node.options.map(({ value }) => value));
          const selected = node.component === 'Select' ? [node.value] : node.value;
          if (
            options.size !== node.options.length ||
            new Set(selected).size !== selected.length ||
            selected.some((value) => !options.has(value))
          ) {
            throw new Error(id + ' needs unique options and selected values from those options.');
          }
          break;
        }
        case 'Slider':
          if (node.min >= node.max || node.value < node.min || node.value > node.max)
            throw new Error(id + ' needs min < max and a value within that range.');
          break;
        case 'DatePicker':
          if (new Date(node.value + 'T00:00:00Z').toISOString().slice(0, 10) !== node.value)
            throw new Error(id + '.value must be a valid calendar date.');
          break;
        case 'Disclosure':
        case 'Card':
          visit(node.child, depth + 1);
          break;
        case 'Tabs':
          for (const tab of node.tabs) visit(tab.child, depth + 1);
          break;
        case 'Accordion':
          for (const item of node.items) visit(item.child, depth + 1);
          break;
        case 'Image':
          checkPng(node.png);
          break;
        case 'Table':
          checkTable(node);
          break;
        case 'Statistic':
        case 'Progress':
        case 'Text':
        case 'Markdown':
        case 'CodeBlock':
        case 'Badge':
        case 'Icon':
        case 'Divider':
        case 'Button':
        case 'Checkbox':
        case 'Switch':
        case 'TimePicker':
          break;
      }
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
      title: 'Worker queue',
      alternative: 'Workers take the oldest waiting task first. Retries return to the queue.',
      message: {
        version: '1.0',
        createSurface: {
          surfaceId: 'queue',
          catalogId: 'piframe:1',
          components: [
            { id: 'root', component: 'Column', children: ['status', 'sections'] },
            { id: 'status', component: 'Row', children: ['fifo', 'retry'] },
            { id: 'fifo', component: 'Badge', text: 'First in, first out', tone: 'info' },
            { id: 'retry', component: 'Icon', name: 'info', label: 'Retry policy below' },
            {
              id: 'sections',
              component: 'Tabs',
              tabs: [
                { label: 'Overview', child: 'lanes' },
                { label: 'Retry policy', child: 'policy' }
              ]
            },
            { id: 'lanes', component: 'Grid', children: ['waiting', 'active'] },
            { id: 'waiting', component: 'Card', child: 'waitText' },
            { id: 'waitText', component: 'Markdown', text: '**Waiting**\n\nTasks enter at the back.' },
            { id: 'active', component: 'Card', child: 'activeText' },
            { id: 'activeText', component: 'Text', text: 'Workers take tasks from the front.' },
            { id: 'policy', component: 'Accordion', items: [{ label: 'Retry a task', child: 'code' }] },
            { id: 'code', component: 'CodeBlock', language: 'js', code: 'waiting.push(retry);' }
          ]
        }
      }
    },
    {
      schemaVersion: 1,
      title: 'Release checks',
      alternative: 'The unit tests report 86 checks and the browser job is still pending.',
      message: {
        version: '1.0',
        createSurface: {
          surfaceId: 'checks',
          catalogId: 'piframe:1',
          components: [
            { id: 'root', component: 'Column', children: ['reporting', 'jobs'] },
            { id: 'reporting', component: 'Progress', label: 'Jobs reporting', value: 0.5 },
            {
              id: 'jobs',
              component: 'Table',
              columns: [
                { label: 'Job', kind: 'text', total: false },
                { label: 'Checks', kind: 'number', total: true }
              ],
              rows: [
                { id: 'unit', cells: ['Unit tests', 86] },
                { id: 'browser', cells: ['Browser checks', null] }
              ]
            }
          ]
        }
      }
    },
    {
      schemaVersion: 1,
      title: 'Release rollout',
      alternative: 'Choose deployment limits, verification steps, and a maintenance window.',
      message: {
        version: '1.0',
        createSurface: {
          surfaceId: 'rollout',
          catalogId: 'piframe:1',
          components: [
            { id: 'root', component: 'Column', children: ['name', 'region', 'actions'] },
            {
              id: 'name',
              component: 'TextField',
              label: 'Plan name',
              value: 'Checkout API rollout',
              required: true,
              maxLength: 80,
              disabled: false
            },
            {
              id: 'region',
              component: 'Select',
              label: 'First region',
              value: 'eu',
              options: [
                { label: 'Europe', value: 'eu' },
                { label: 'North America', value: 'na' }
              ],
              disabled: false
            },
            { id: 'actions', component: 'ButtonGroup', children: ['validate', 'reset'] },
            { id: 'validate', component: 'Button', label: 'Check plan', action: 'validate', disabled: false },
            { id: 'reset', component: 'Button', label: 'Reset plan', action: 'reset', disabled: false }
          ]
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
      'Use only when a titled view helps. Supply a plain text alternative and a tree rooted at root. Group content with layouts and explore details with local tabs or accordions. Use typed tables, statistics or progress for dashboards. For a draft plan, use native form controls and local validate or reset buttons. Images accept only small embedded static PNGs. Call ui_examples for examples. Prefer prose for simple answers or if rendering fails.',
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
