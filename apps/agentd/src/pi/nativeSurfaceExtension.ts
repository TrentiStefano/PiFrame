import type {
  SurfaceChart,
  SurfaceDefinition,
  SurfaceDiff,
  SurfaceFileTree,
  SurfaceFlowchart,
  SurfacePieChart,
  SurfaceScatterChart,
  SurfaceTable,
  SurfaceVisualDefinition,
  surfaceSchema
} from '@piframe/pcp-ts';
import type { VisualTool } from './visualTool.js';
import type { SurfaceRepair } from './surfaceRepair.js';
import type { surfaceDeclaration } from './surfaceDeclaration.js';

/** Emitted with the main worker extension. Keep this function self-contained. */
export function nativeSurfaceExtension(
  pi: {
    registerTool?: (definition: object) => void;
    on?: (event: 'before_agent_start', handler: (event: object, ctx?: object) => void) => void;
    getActiveTools?: () => string[];
    setActiveTools?: (names: string[]) => void;
  },
  schema: typeof surfaceSchema,
  declare: typeof surfaceDeclaration,
  storedMode: () => unknown = () => undefined,
  visual?: VisualTool,
  repair?: SurfaceRepair,
  /** Pi's branch with the revisions the reader saved (surfaceEditBranch.ts). */
  branchOf: (ctx: { sessionManager?: { getBranch?: () => unknown[] } } | undefined) => unknown[] = (ctx) =>
    ctx?.sessionManager?.getBranch?.() ?? []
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
    required?: readonly string[];
  };
  const declared = declare(schema);
  /** Model text quoted back in an error, cut so a refusal stays short. */
  const clip = (value: unknown) => String(value).slice(0, 64);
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
      throw new Error(path + ' needs one of ' + declared.describe(rule));
    } else if (rule.items) {
      const min = rule.minItems ?? 0;
      if (!Array.isArray(value) || value.length < min || value.length > (rule.maxItems ?? Infinity))
        throw new Error(path + ' needs ' + min + ' to ' + rule.maxItems + ' entries');
      for (const [index, item] of value.entries()) {
        try {
          check(rule.items, item, path + '[' + index + ']');
        } catch (error) {
          const name = field(item, 'component');
          if (!rule.items.oneOf || typeof name !== 'string') throw error;
          throw new Error(`${(error as Error).message} (${clip(name)} "${clip(field(item, 'id'))}")`, { cause: error });
        }
      }
    } else if (rule.oneOf || rule.properties) {
      if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(path + ' must be an object');
      if (rule.oneOf) {
        const option = rule.oneOf.find((o) => o.properties?.component?.const === Reflect.get(value, 'component'));
        if (!option) {
          const names = rule.oneOf.map((o) => o.properties?.component?.const).join(', ');
          throw new Error(path + '.component is unsupported. Use one of ' + names + '.');
        }
        check(option, value, path);
      } else if (rule.properties) {
        const fields = Object.keys(rule.properties);
        const extra = Object.keys(value).filter((key) => !fields.includes(key));
        if (extra.length)
          throw new Error(
            `${path} has extra fields: ${extra.slice(0, 5).map(clip).join(', ')}. Allowed: ${fields.join(', ')}.`
          );
        for (const [key, child] of Object.entries(rule.properties)) {
          if (!Object.hasOwn(value, key)) {
            if (rule.required && !rule.required.includes(key)) continue;
            throw new Error(`${path}.${key} is missing; expected ${declared.describe(child)}`);
          }
          check(child, Reflect.get(value, key), path + '.' + key);
        }
      }
    } else if (rule.type === 'object') {
      // Free JSON data; its owner bounds it.
      if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(path + ' must be an object');
    } else if (rule.type === 'number' || rule.type === 'integer') {
      if (
        typeof value !== 'number' ||
        !Number.isFinite(value) ||
        (rule.type === 'integer' && !Number.isInteger(value)) ||
        value < (rule.minimum ?? -Infinity) ||
        value > (rule.maximum ?? Infinity)
      ) {
        throw new Error(
          path + ' needs a ' + rule.type + ' within the specified range; expected ' + declared.describe(rule)
        );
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
      throw new Error(`${path} needs ${declared.describe(rule)}, at most ${rule.maxLength} characters`);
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
  // Charts name their series and slices in legends and text, so the names must differ.
  function checkChart(chart: SurfaceChart | SurfacePieChart | SurfaceScatterChart): void {
    const named = chart.component === 'PieChart' ? chart.slices : chart.series;
    if (new Set(named.map((item) => item.label)).size !== named.length)
      throw new Error(chart.id + ' needs unique series or slice labels.');
    if (chart.component !== 'Chart') return;
    if (chart.stacked && chart.kind === 'line') throw new Error('Set stacked on only bar and area charts.');
    for (const series of chart.series) {
      if (series.values.length !== chart.categories.length)
        throw new Error(chart.id + ' needs one value per category in every series, or null.');
      if (
        chart.stacked &&
        chart.kind === 'area' &&
        series.values.some((value) => typeof value === 'number' && value < 0)
      )
        throw new Error('A stacked area chart cannot take negative values. Use a stacked bar chart.');
    }
  }
  // A path is the identity of a file, so a tree names each once and never also as a folder.
  function checkTree(tree: SurfaceFileTree): void {
    const paths = new Set(tree.files.map((file) => file.path));
    if (paths.size !== tree.files.length) throw new Error(tree.id + ' needs unique file paths.');
    for (const path of paths) {
      for (let end = path.lastIndexOf('/'); end > 0; end = path.lastIndexOf('/', end - 1)) {
        if (paths.has(path.slice(0, end))) throw new Error(tree.id + ' lists a path as both a file and a folder.');
      }
    }
  }
  function checkDiff({ id, diff }: SurfaceDiff): void {
    const header = /^@@ -\d+(,\d+)? \+\d+(,\d+)? @@/;
    const lines = diff.replace(/\n$/, '').split('\n');
    if (!header.test(lines[0]!)) throw new Error(id + '.diff must start with a unified diff hunk header, @@ -1 +1 @@.');
    let hunks = 0;
    for (const line of lines) {
      if (header.test(line)) hunks += 1;
      else if (line !== '' && !' +-\\'.includes(line[0]!))
        throw new Error(id + '.diff lines must start with a space, +, - or \\. Leave out file headers.');
    }
    if (hunks > 50) throw new Error(id + '.diff needs 50 hunks or fewer.');
  }
  // Edges and groups refer to nodes by ID. Cycles, self-loops and repeated edges are ordinary diagrams.
  function checkFlowchart({ id, nodes, edges, groups }: SurfaceFlowchart): void {
    const known = new Set(nodes.map((node) => node.id));
    if (known.size !== nodes.length) throw new Error(id + ' needs unique node IDs.');
    for (const edge of edges) {
      for (const end of [edge.from, edge.to]) {
        if (!known.has(end)) throw new Error(id + ' has an edge to missing node ' + end + '.');
      }
    }
    if (new Set(groups.map((group) => group.id)).size !== groups.length)
      throw new Error(id + ' needs unique group IDs.');
    const grouped = new Set<string>();
    for (const node of groups.flatMap((group) => group.nodes)) {
      if (!known.has(node)) throw new Error(id + ' has a group with missing node ' + node + '.');
      if (grouped.has(node)) throw new Error(id + ' can put node ' + node + ' in only one group.');
      grouped.add(node);
    }
  }
  function validate(args: SurfaceDefinition, label = 'ui_render') {
    check(schema, args, label);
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
        case 'MultiSelect':
        case 'Checklist': {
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
        case 'FileTree':
          checkTree(node);
          break;
        case 'Diff':
          checkDiff(node);
          break;
        case 'Flowchart':
          checkFlowchart(node);
          break;
        case 'Chart':
        case 'PieChart':
        case 'ScatterChart':
          checkChart(node);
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
        case 'FileReference':
        case 'Timeline':
        case 'Mermaid':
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
            { id: 'actions', component: 'ButtonGroup', children: ['validate', 'reset', 'submit'] },
            { id: 'validate', component: 'Button', label: 'Check plan', action: 'validate', disabled: false },
            { id: 'reset', component: 'Button', label: 'Reset plan', action: 'reset', disabled: false },
            {
              id: 'submit',
              component: 'Button',
              label: 'Send plan',
              action: { type: 'submit', intent: 'Prepare the rollout with these settings.' },
              disabled: false
            }
          ]
        }
      }
    },
    {
      schemaVersion: 1,
      title: 'Build measurements',
      alternative: 'Build time fell over three runs. Compilation takes most of it.',
      message: {
        version: '1.0',
        createSurface: {
          surfaceId: 'build',
          catalogId: 'piframe:1',
          components: [
            { id: 'root', component: 'Column', children: ['trend', 'stages', 'sizes'] },
            {
              id: 'trend',
              component: 'Chart',
              kind: 'bar',
              stacked: true,
              label: 'Build time',
              xLabel: 'Run',
              yLabel: 'Seconds',
              categories: ['1', '2', '3'],
              series: [
                { label: 'Compile', values: [80, 72, 64] },
                { label: 'Test', values: [40, 38, null] }
              ]
            },
            {
              id: 'stages',
              component: 'PieChart',
              kind: 'donut',
              label: 'Last full run',
              slices: [
                { label: 'Compile', value: 72 },
                { label: 'Test', value: 38 }
              ]
            },
            {
              id: 'sizes',
              component: 'ScatterChart',
              label: 'Module size and build time',
              xLabel: 'Files',
              yLabel: 'Seconds',
              series: [
                {
                  label: 'Modules',
                  points: [
                    { x: 12, y: 8 },
                    { x: 90, y: 41 }
                  ]
                }
              ]
            }
          ]
        }
      }
    }
  ];
  examples.push({
    schemaVersion: 1,
    title: 'Cache change',
    alternative: 'Cache.ts now serves repeated reads from memory. Pick the follow-up work.',
    message: {
      version: '1.0',
      createSurface: {
        surfaceId: 'cache-change',
        catalogId: 'piframe:1',
        components: [
          { id: 'root', component: 'Column', children: ['files', 'change', 'store', 'todo'] },
          {
            id: 'files',
            component: 'FileTree',
            label: 'Changed files',
            files: [{ path: 'src/Cache.ts', status: 'modified' }]
          },
          {
            id: 'change',
            component: 'Diff',
            path: 'src/Cache.ts',
            diff: '@@ -1,2 +1,2 @@\n get(key) {\n-  return this.store.read(key);\n+  return this.entries.get(key);',
            truncated: false
          },
          { id: 'store', component: 'FileReference', label: 'The wrapped store', path: 'src/Store.ts' },
          {
            id: 'todo',
            component: 'Checklist',
            label: 'Follow-up work',
            value: [],
            options: [{ value: 'test', label: 'Add an eviction test' }],
            disabled: false
          }
        ]
      }
    }
  });
  type Published = SurfaceDefinition | SurfaceVisualDefinition;
  type Revision = { revision: number; definition: Published; editedByUser?: boolean };
  type Context = { sessionManager?: { getBranch?: () => unknown[] } };
  type Node = SurfaceDefinition['message']['createSurface']['components'][number];
  type Change = {
    surfaceId: string;
    baseRevision: number;
    title?: string;
    alternative?: string;
    data?: { id: string; fields: object }[];
    components?: Node[];
    definition?: SurfaceDefinition;
    edits?: unknown;
    visualData?: unknown;
  };
  // Results Pi has not written yet, for calls that share one assistant message.
  // Nothing else is remembered: a restarted worker reads the recorded branch.
  const unrecorded = new Map<string, Revision>();
  function field(value: unknown, key: string): unknown {
    return value && typeof value === 'object' ? Reflect.get(value, key) : undefined;
  }
  function surfaceIdOf(definition: Published | undefined): unknown {
    return field(field(field(definition, 'message'), 'createSurface') ?? field(definition, 'visual'), 'surfaceId');
  }
  function latest(ctx: Context | undefined, surfaceId: string): Revision | undefined {
    const calls: { id: unknown; result?: unknown }[] = [];
    for (const entry of branchOf(ctx)) {
      const message = field(entry, 'message');
      const content = field(message, 'content');
      if (field(message, 'role') === 'assistant' && Array.isArray(content)) {
        for (const block of content) {
          const name = field(block, 'name');
          if (
            field(block, 'type') === 'toolCall' &&
            (name === 'ui_render' || name === 'ui_update' || name === 'ui_visualize')
          )
            calls.push({ id: field(block, 'id') });
        }
      } else if (field(message, 'role') === 'toolResult') {
        const id = field(message, 'toolCallId');
        const call = [...calls].reverse().find((c) => c.id === id && c.result === undefined);
        if (call) call.result = field(message, 'isError') ? null : (field(message, 'details') ?? null);
      }
    }
    let current: Revision | undefined;
    for (const { id, result } of calls) {
      const record = result === undefined ? unrecorded.get(String(id)) : result;
      if (result !== undefined) unrecorded.delete(String(id));
      // Sessions saved before revisions hold the bare definition.
      const definition = (field(record, 'definition') ?? record) as Published | undefined;
      if (!definition || surfaceIdOf(definition) !== surfaceId) continue;
      const revision = field(record, 'revision');
      current = {
        definition,
        revision: typeof revision === 'number' ? revision : (current?.revision ?? 0) + 1,
        editedByUser: field(record, 'editedByUser') === true
      };
    }
    return current;
  }
  /**
   * A complete replacement names no base revision, so over an edit of the user it is stale until Pi has read that
   * edit with ui_inspect.
   */
  function assertRead(ctx: Context | undefined, surfaceId: string, previous: Revision | undefined): void {
    if (!previous?.editedByUser) return;
    const read = branchOf(ctx).some((entry) => {
      const message = field(entry, 'message');
      const details = field(message, 'details');
      return (
        field(message, 'toolName') === 'ui_inspect' &&
        field(details, 'surfaceId') === surfaceId &&
        field(details, 'seenUserRevision') === previous.revision
      );
    });
    if (read) return;
    const stale = new Error(
      `Surface ${clip(surfaceId)} is at revision ${previous.revision}, edited by the user. Read it with ui_inspect, ` +
        `then change it with ui_update and baseRevision ${previous.revision}, or send the call again.`
    );
    throw Object.assign(stale, { notRepair: true });
  }
  function publish(callId: string, definition: Published, revision: number) {
    const record: Revision = { revision, definition };
    unrecorded.set(callId, record);
    return {
      content: [
        { type: 'text', text: [definition.title, definition.alternative].join('\n') },
        { type: 'text', text: `Surface ${surfaceIdOf(definition)}, revision ${revision}.` }
      ],
      details: record
    };
  }
  function childrenOf(node: Node): unknown[] {
    const listed = field(node, 'tabs') ?? field(node, 'items');
    if (Array.isArray(listed)) return listed.map((item) => field(item, 'child'));
    const children = field(node, 'children') ?? [field(node, 'child')];
    return Array.isArray(children) ? children : [];
  }
  function reachable(nodes: Node[]) {
    const index = new Map(nodes.map((node) => [node.id, node]));
    const found = new Set<unknown>(['root']);
    for (const id of found) {
      const node = index.get(String(id));
      if (node) for (const child of childrenOf(node)) found.add(child);
    }
    return found;
  }
  function replaceComponents(nodes: Node[], components: Node[]): Node[] {
    const replaced = new Map(components.map((node) => [node.id, node]));
    if (replaced.size !== components.length) throw new Error('Duplicate component ID. Use unique IDs.');
    const known = new Set(nodes.map((node) => node.id));
    const next = [
      ...nodes.map((node) => replaced.get(node.id) ?? node),
      ...components.filter((node) => !known.has(node.id))
    ];
    const before = reachable(nodes);
    const after = reachable(next);
    // What a replacement leaves behind goes with it. New orphans are still a mistake.
    return next.filter((node) => after.has(node.id) || !before.has(node.id) || replaced.has(node.id));
  }
  function apply(base: SurfaceDefinition, change: Change): SurfaceDefinition {
    if (change.definition) {
      if (change.definition.message?.createSurface?.surfaceId !== change.surfaceId)
        throw new Error('definition.message.createSurface must keep surfaceId ' + change.surfaceId + '.');
      return change.definition;
    }
    const next = structuredClone(base);
    next.title = change.title ?? next.title;
    next.alternative = change.alternative ?? next.alternative;
    const surface = next.message.createSurface;
    for (const { id, fields } of change.data ?? []) {
      const node = surface.components.find((n) => n.id === id);
      if (!node) throw new Error('data names missing component ' + clip(id) + '.');
      for (const key of Object.keys(fields)) {
        if (['id', 'component', 'children', 'child', 'tabs', 'items'].includes(key))
          throw new Error('data cannot change ' + clip(id) + '.' + key + '. Replace it with components instead.');
      }
      Object.assign(node, fields);
    }
    // validate() rejects an empty list, which this cast would otherwise hide.
    if (change.components)
      surface.components = replaceComponents(surface.components, change.components) as typeof surface.components;
    return next;
  }
  /** The declaration leaves these loose, so their shape is checked before anything is read from them. */
  function checkChange({ data, components, definition }: Change): void {
    const max = schema.properties.message.properties.createSurface.properties.components.maxItems;
    const object = (value: unknown) => Boolean(value) && typeof value === 'object' && !Array.isArray(value);
    const list = (value: unknown) => Array.isArray(value) && value.length > 0 && value.length <= max;
    const entry = (item: unknown) => {
      const fields = field(item, 'fields');
      return (
        typeof field(item, 'id') === 'string' &&
        object(fields) &&
        !Object.hasOwn(fields as object, '__proto__') &&
        Object.keys(item as object).length === 2
      );
    };
    if (data !== undefined && !(list(data) && data.every(entry)))
      throw new Error(`ui_update.data needs 1 to ${max} entries of exactly {id, fields}, with fields an object.`);
    if (
      components !== undefined &&
      !(list(components) && components.every((node) => typeof field(node, 'id') === 'string'))
    )
      throw new Error(`ui_update.components needs 1 to ${max} whole components, each with a string id.`);
    if (definition !== undefined && !object(definition))
      throw new Error('ui_update.definition must be an object with all the arguments of ui_render.');
  }
  function update(callId: string, change: Change, ctx: Context | undefined) {
    const native = ['data', 'components', 'definition'];
    const custom = ['edits', 'visualData'];
    const allowed = ['surfaceId', 'baseRevision', 'title', 'alternative', ...native, ...custom];
    const extra = Object.keys(change).find((key) => !allowed.includes(key));
    if (extra) throw new Error('ui_update has no field ' + clip(extra) + '.');
    checkChange(change);
    const current = latest(ctx, change.surfaceId);
    if (!current)
      throw new Error('No surface ' + clip(change.surfaceId) + ' in this conversation. Create it with ui_render.');
    const { revision, definition: base } = current;
    const given = (names: string[]) => names.filter((name) => Reflect.get(change, name) !== undefined).length;
    if (!('message' in base)) {
      if (given(native) || !given(custom))
        throw new Error(
          `Surface ${clip(change.surfaceId)} is a custom visual. Send edits and/or visualData, ` +
            'or call ui_visualize with its surfaceId and the complete source.'
        );
      if (cutOff(ctx, callId)) throw new Error('The reply was cut off before this call was complete. Send it again.');
    } else {
      if (given(custom))
        throw new Error(
          `Surface ${clip(change.surfaceId)} is not a custom visual: send data, components or definition.`
        );
      if (given(native) !== 1) throw new Error('Send exactly one of data, components or definition.');
      if (change.definition && (change.title !== undefined || change.alternative !== undefined))
        throw new Error('Put title and alternative inside definition.');
    }
    if (change.baseRevision !== revision) {
      const conflict = new Error(
        `Surface ${clip(change.surfaceId)} is at revision ${revision}` +
          `${current.editedByUser ? ', edited by the user' : ''}, not ${clip(change.baseRevision)}. ` +
          `Apply your change to revision ${revision} and send baseRevision ${revision}.`
      );
      throw Object.assign(conflict, { staleRevision: true });
    }
    // A change that fails its checks publishes nothing: the revision before it stays current.
    try {
      let next: Published;
      if ('message' in base) {
        next = apply(base, change);
        validate(next, 'ui_update');
      } else {
        next = visual!.edit(base, change);
        // Its byte limits first: they say more than the schema's character counts.
        visual!.validate(next);
        check(visual!.schema, next, 'ui_update');
      }
      return publish(callId, next, revision + 1);
    } catch (error) {
      const reason = error instanceof Error ? error.message : String(error);
      throw new Error(`${reason} Revision ${revision} is unchanged.`, { cause: error });
    }
  }
  const tools: { name: string; execute: (...args: never[]) => Promise<unknown>; [key: string]: unknown }[] = [];
  tools.push({
    name: 'ui_examples',
    label: 'Show examples',
    description:
      'Read complete ui_render examples for the PiFrame catalog when needed, or the exact JSON schema of up to 10 named components; a ui_visualize library name gives its example.',
    parameters: {
      type: 'object',
      properties: { components: { type: 'array', items: { type: 'string' } } },
      additionalProperties: false
    },
    async execute(_id: string, args?: { components?: unknown }) {
      const names = Array.isArray(args?.components) ? args.components.slice(0, 10) : [];
      const options = schema.properties.message.properties.createSurface.properties.components.items.oneOf;
      const shapes = names.map((name) => {
        const option = options.find((o) => o.properties.component.const === name);
        // A library of a custom visual is asked for by its name, like a component.
        const example = visual?.libraryExamples.find((entry) => entry.library === name)?.example;
        if (option || example) return JSON.stringify(option ?? example);
        return `No component ${clip(name)}.`;
      });
      return {
        content: [
          {
            type: 'text',
            text: names.length ? shapes.join('\n') : JSON.stringify([...examples, ...(visual?.examples ?? [])])
          }
        ]
      };
    }
  });
  tools.push({
    name: 'ui_render',
    label: 'Show generated surface',
    description:
      'Use only when a titled view helps. Supply a plain text alternative and a tree rooted at root. Group content with layouts and explore details with local tabs or accordions. Use typed tables, statistics or progress for dashboards, and Chart (line, bar, area, stacked), PieChart (pie, donut) or ScatterChart to compare data series. To review a proposed change, use FileTree, Diff (hunks only, one file each), FileReference and Checklist with workspace-relative paths. For a draft plan, use native form controls and local validate or reset buttons. A Button whose action is {"type":"submit","intent":"..."} asks the user to send your intent text with the form values; nothing is sent until they confirm. To explain a process or a history, use Flowchart (nodes, edges, direction, optional groups), Timeline or Mermaid, each with a text summary. Mermaid draws only flowchart/graph TD, TB, BT, LR or RL with nodes id[box], id(rounded), id((circle)) or id{diamond}, links -->, ---, -.->, ==> with an optional |label| or -- label -->, and flat subgraph ... end blocks; anything else, including sequence diagrams, click, style, classDef, init directives and HTML such as <br/>, shows its source instead. Images accept only small embedded static PNGs. Call ui_examples for examples or exact component schemas. Prefer prose for simple answers or if rendering fails.',
    promptGuidelines: [
      'Give each view its own createSurface.surfaceId. Reusing an ID in this conversation publishes a new revision of that surface; to change one that exists, use ui_update.',
      'Give each surface a distinct createSurface.surfaceId within the answer. Put [[surface:ID]] on its own line where that view belongs in the final answer. Use the actual ID and introduce each surface in ordinary prose. PiFrame appends successful unreferenced views at the end.',
      'For progressive display, order the arguments as schemaVersion, title, alternative and message, with components last in createSurface. List root first, followed by its children in reading order.'
    ],
    parameters: declared.render,
    async execute(id: string, args: SurfaceDefinition, _signal?: unknown, _update?: unknown, ctx?: Context) {
      validate(args);
      const previous = latest(ctx, args.message.createSurface.surfaceId);
      assertRead(ctx, args.message.createSurface.surfaceId, previous);
      return publish(id, args, (previous?.revision ?? 0) + 1);
    }
  });
  tools.push({
    name: 'ui_update',
    label: 'Update generated surface',
    description:
      'Refresh or refine a surface already shown in this conversation. Name its surfaceId and the baseRevision you read. For a ui_render surface send exactly one of: data (change fields of existing components), components (replace or add whole components by ID; what they leave unused is removed) or definition (regenerate it). For a custom visual send edits of its source and/or visualData. Earlier answers keep their revision. Call it when asked or while working, never to poll.',
    parameters: declared.update,
    async execute(id: string, args: Change, _signal?: unknown, _update?: unknown, ctx?: Context) {
      return update(id, args, ctx);
    }
  });

  /** A reply that ran out of tokens or was stopped can still leave arguments that look complete. */
  function cutOff(ctx: Context | undefined, callId: string): boolean {
    return (ctx?.sessionManager?.getBranch?.() ?? []).some((entry) => {
      const message = field(entry, 'message');
      const content = field(message, 'content');
      return (
        ['length', 'aborted', 'error'].includes(String(field(message, 'stopReason'))) &&
        Array.isArray(content) &&
        content.some((block) => field(block, 'id') === callId)
      );
    });
  }
  if (visual) {
    tools.push({
      name: visual.name,
      label: visual.label,
      description: visual.description,
      parameters: visual.parameters,
      async execute(id: string, args: SurfaceVisualDefinition, _signal?: unknown, _update?: unknown, ctx?: Context) {
        if (cutOff(ctx, id))
          throw new Error('The reply was cut off before this call was complete. Send the whole visual again, smaller.');
        check(visual.schema, args, 'ui_visualize');
        visual.validate(args);
        const previous = latest(ctx, args.visual.surfaceId);
        assertRead(ctx, args.visual.surfaceId, previous);
        return publish(id, args, (previous?.revision ?? 0) + 1);
      }
    });
  }

  // The shared generation mode (PCP spec 4.8). It is read again before every run and every call, so a change in
  // Settings reaches a running worker without a restart. Off is enforced here; On request is guidance.
  let registered = false;
  let hidden = false;
  function register(): void {
    registered = true;
    for (const tool of tools) {
      pi.registerTool?.({
        ...tool,
        async execute(...args: never[]) {
          const run = async () => {
            if (storedMode() !== 'off') return tool.execute(...args);
            const off = new Error('Generated visuals are turned off in PiFrame settings. Answer in prose.');
            throw Object.assign(off, { notRepair: true });
          };
          if (!repair || !['ui_render', 'ui_update', 'ui_visualize'].includes(tool.name)) return run();
          const given: unknown[] = args;
          const published = (id: string) => latest(given[4] as Context | undefined, id) !== undefined;
          return repair.run(tool.name, String(given[0]), given[1], published, run);
        }
      });
    }
  }
  if (storedMode() !== 'off') register();
  /** The surfaces whose latest revision the reader saved: Pi is told of them before each run. */
  function editedByUser(ctx: Context | undefined): string | undefined {
    const ids = branchOf(ctx).flatMap((entry) => {
      const details = field(field(entry, 'message'), 'details');
      const id = surfaceIdOf(field(details, 'definition') as Published | undefined);
      return field(details, 'editedByUser') === true && typeof id === 'string' ? [id] : [];
    });
    const lines = [...new Set(ids)].flatMap((id) => {
      const current = latest(ctx, id);
      return current?.editedByUser ? [`- ${clip(id)}: revision ${current.revision}, edited by the user`] : [];
    });
    if (!lines.length) return;
    return (
      'The user edited these PiFrame views and saved them. These are their latest revisions:\n' +
      `${lines.join('\n')}\n` +
      'Read one with ui_inspect before you refer to or change it, and base ui_update on that revision.'
    );
  }
  pi.on?.('before_agent_start', (event, ctx) => {
    const mode = storedMode();
    if (mode !== 'off' && !registered) register();
    if (mode === 'off' ? !hidden : hidden) {
      const names = tools.map((tool) => tool.name);
      const others = (pi.getActiveTools?.() ?? []).filter((name) => !names.includes(name));
      pi.setActiveTools?.(mode === 'off' ? others : [...others, ...names]);
      hidden = mode === 'off';
    }
    const sections = field(field(event, 'systemPromptOptions'), 'sections') as Record<string, string> | undefined;
    if (!sections) return;
    const edited = editedByUser(ctx);
    if (edited) sections['piframe-surface-edits'] = edited;
    else delete sections['piframe-surface-edits'];
    if (mode === 'onRequest')
      sections['piframe-visuals'] =
        'PiFrame generates visuals on request. Call ui_render, ui_update or ui_visualize only when the user explicitly asks ' +
        'for a visual, diagram, chart, table or interactive view, in words or with /visualize. Otherwise answer in prose.';
    else delete sections['piframe-visuals'];
  });
}
