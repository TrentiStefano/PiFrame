import type { SurfaceVisualDefinition, visualSchema } from '@piframe/pcp-ts';

/**
 * The `ui_visualize` contract, emitted with the main worker extension. Keep this function self-contained.
 * It only checks and describes the payload: nothing in a worker ever parses or runs the source.
 */
export function visualTool(schema: typeof visualSchema) {
  const maxSourceBytes = 1024 * 1024;
  const maxDataBytes = 2 * 1024 * 1024;
  const maxDataDepth = 32;
  // These measure text and build elements, so a canvas worker, which has no document, cannot run them.
  const documentLibraries = ['mermaid', 'katex'];

  function checkData(data: object): void {
    // Walk without recursion: a hostile payload can nest far enough to exhaust the stack.
    const pending: [unknown, number][] = [[data, 1]];
    for (let next = pending.pop(); next; next = pending.pop()) {
      const [value, depth] = next;
      if (!value || typeof value !== 'object') continue;
      if (depth > maxDataDepth) throw new Error('Nest visual.data at most 32 levels.');
      for (const child of Object.values(value)) pending.push([child, depth + 1]);
    }
    if (Buffer.byteLength(JSON.stringify(data)) > maxDataBytes)
      throw new Error('Reduce visual.data to 2 MiB or less: aggregate or sample it before sending.');
  }

  function checkLibraries({ kind, libraries = [] }: SurfaceVisualDefinition['visual']): void {
    for (const [index, name] of libraries.entries()) {
      if (libraries.indexOf(name) !== index) throw new Error(`visual.libraries names ${name} twice: list each once.`);
      if (kind === 'canvas' && documentLibraries.includes(name))
        throw new Error(`${name} needs a document: use kind document, or draw on the canvas without it.`);
    }
  }

  /** The limits the closed schema cannot express. */
  function validate({ visual }: SurfaceVisualDefinition): void {
    if (Buffer.byteLength(visual.source) > maxSourceBytes)
      throw new Error('Reduce visual.source to 1 MiB or less: move values into visual.data.');
    if (visual.source.includes('\u0000') || /\p{Surrogate}/u.test(visual.source))
      throw new Error('visual.source must be text without NUL or unpaired surrogate characters.');
    checkData(visual.data);
    checkLibraries(visual);
  }

  type Edits = { oldText: string; newText: string }[];
  type Change = { title?: string; alternative?: string; edits?: unknown; visualData?: unknown };
  const maxEdits = 50;

  function checkEdits(edits: unknown): Edits {
    const entry = (item: unknown) =>
      !!item &&
      typeof item === 'object' &&
      Object.keys(item).length === 2 &&
      typeof Reflect.get(item, 'oldText') === 'string' &&
      Reflect.get(item, 'oldText') !== '' &&
      typeof Reflect.get(item, 'newText') === 'string';
    if (!Array.isArray(edits) || !edits.length || edits.length > maxEdits || !edits.every(entry))
      throw new Error(
        `ui_update.edits needs 1 to ${maxEdits} entries of exactly {oldText, newText}, oldText not empty.`
      );
    return edits as Edits;
  }

  /**
   * The complete definition a change of [base] gives. Each edit replaces the one place its oldText occurs in the
   * source as the edits before it left it. The result is checked by the caller as a new visual is.
   */
  function edit(base: SurfaceVisualDefinition, change: Change): SurfaceVisualDefinition {
    let { source, data } = base.visual;
    for (const [index, { oldText, newText }] of (change.edits === undefined
      ? []
      : checkEdits(change.edits)
    ).entries()) {
      const at = source.indexOf(oldText);
      if (at < 0)
        throw new Error(`edits[${index}].oldText is not in the source. Copy it exactly as ui_inspect shows it.`);
      if (at !== source.lastIndexOf(oldText))
        throw new Error(`edits[${index}].oldText occurs more than once. Include more of the text around it.`);
      source = source.slice(0, at) + newText + source.slice(at + oldText.length);
      // Stops a chain of edits from growing text without bound before the result is checked.
      if (source.length > maxSourceBytes) break;
    }
    if (change.visualData !== undefined) {
      if (!change.visualData || typeof change.visualData !== 'object' || Array.isArray(change.visualData))
        throw new Error('ui_update.visualData must be an object: the complete new visual.data.');
      data = change.visualData as SurfaceVisualDefinition['visual']['data'];
    }
    return {
      ...base,
      title: change.title ?? base.title,
      alternative: change.alternative ?? base.alternative,
      visual: { ...base.visual, source, data }
    };
  }

  const examples: SurfaceVisualDefinition[] = [
    {
      schemaVersion: 1,
      title: 'Orbit',
      alternative: 'One planet circles a star once every four seconds.',
      visual: {
        surfaceId: 'orbit',
        kind: 'canvas',
        source:
          "onmessage = ({ data: message }) => {\n  if (message.type !== 'start') return;\n  const context = message.canvas.getContext('2d');\n  const { period } = message.data;\n  // A click suggests an action; only the reader can send it.\n  onmessage = ({ data: input }) => {\n    if (input.type === 'pointer' && input.phase === 'down')\n      postMessage({ type: 'propose', label: 'Ask about this orbit', message: 'Explain an orbit of this period.', values: { period } });\n  };\n  const draw = (time) => {\n    const angle = (time / 1000 / period) * 2 * Math.PI;\n    context.clearRect(0, 0, message.width, message.height);\n    context.fillStyle = message.theme.accent;\n    context.fillRect(message.width / 2 + 60 * Math.cos(angle), message.height / 2 + 60 * Math.sin(angle), 8, 8);\n    requestAnimationFrame(draw);\n  };\n  requestAnimationFrame(draw);\n  postMessage({ type: 'ready' });\n};",
        data: { period: 4 }
      }
    },
    {
      schemaVersion: 1,
      title: 'Queue limit',
      alternative: 'A slider sets how many tasks the queue accepts before it rejects new ones.',
      visual: {
        surfaceId: 'queue-limit',
        kind: 'document',
        source:
          '<!doctype html>\n<label>Limit <input id="limit" type="range" min="1" max="50"></label>\n<output id="shown"></output>\n<script>\n  limit.oninput = () => {\n    shown.textContent = limit.value;\n    postMessage({ type: \'state\', state: { limit: limit.value } });\n  };\n  onmessage = ({ data: message }) => {\n    if (message.type !== \'start\') return;\n    limit.value = shown.textContent = (message.state || message.data).limit;\n    postMessage({ type: \'ready\' });\n  };\n</script>',
        data: { limit: 10 }
      }
    }
  ];

  type Library = NonNullable<SurfaceVisualDefinition['visual']['libraries']>[number];
  const example = (
    library: Library,
    kind: 'canvas' | 'document',
    title: string,
    alternative: string,
    data: Record<string, unknown>,
    lines: string[]
  ): { library: Library; example: SurfaceVisualDefinition } => ({
    library,
    example: {
      schemaVersion: 1,
      title,
      alternative,
      visual: { surfaceId: `${library}-example`, kind, libraries: [library], source: lines.join('\n'), data }
    }
  });
  const onStart = (lines: string[]) => [
    'onmessage = ({ data: message }) => {',
    "  if (message.type !== 'start') return;",
    ...lines,
    "  postMessage({ type: 'ready' });",
    '};'
  ];
  const page = (element: string, lines: string[]) => [
    '<!doctype html>',
    element,
    '<script>',
    ...onStart(lines),
    '</script>'
  ];

  // Shown only when ui_examples is asked for a library by name.
  const libraryExamples = [
    example('d3', 'canvas', 'Growth', 'A line of values rising over five steps.', { values: [3, 5, 9, 14, 22] }, [
      ...onStart([
        "  const context = message.canvas.getContext('2d');",
        '  const { values } = message.data;',
        '  const x = d3.scaleLinear([0, values.length - 1], [20, message.width - 20]);',
        '  const y = d3.scaleLinear([0, d3.max(values)], [message.height - 20, 20]);',
        '  context.strokeStyle = message.theme.accent;',
        '  context.beginPath();',
        '  d3.line((value, i) => x(i), (value) => y(value)).context(context)(values);',
        '  context.stroke();'
      ])
    ]),
    example(
      'chartjs',
      'canvas',
      'Requests by day',
      'Requests rise from Monday to Wednesday.',
      { days: ['Mon', 'Tue', 'Wed'], requests: [12, 19, 31] },
      [
        ...onStart([
          '  const { canvas, width, height, pixelRatio, theme, data } = message;',
          '  canvas.width = width;',
          '  canvas.height = height;',
          '  Chart.defaults.color = theme.text;',
          '  new Chart(canvas, {',
          "    type: 'bar',",
          "    data: { labels: data.days, datasets: [{ label: 'Requests', data: data.requests, backgroundColor: theme.accent }] },",
          '    options: { responsive: false, animation: false, devicePixelRatio: pixelRatio }',
          '  });'
        ])
      ]
    ),
    example(
      'mermaid',
      'document',
      'Request path',
      'A request goes from the client to the server and back.',
      { diagram: 'sequenceDiagram\n  Client->>Server: request\n  Server-->>Client: reply' },
      [
        '<!doctype html>',
        '<div id="out"></div>',
        '<script>',
        'onmessage = async ({ data: message }) => {',
        "  if (message.type !== 'start') return;",
        "  mermaid.initialize({ startOnLoad: false, theme: message.theme.dark ? 'dark' : 'default' });",
        "  out.innerHTML = (await mermaid.render('diagram', message.data.diagram)).svg;",
        "  postMessage({ type: 'ready' });",
        '};',
        '</script>'
      ]
    ),
    example('three', 'canvas', 'Cube', 'A cube in three dimensions that a drag turns.', {}, [
      ...onStart([
        '  const { canvas, width, height, pixelRatio, theme } = message;',
        '  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true });',
        '  renderer.setPixelRatio(pixelRatio);',
        '  renderer.setSize(width, height, false);',
        '  renderer.setClearColor(theme.background);',
        '  const scene = new THREE.Scene();',
        '  const camera = new THREE.PerspectiveCamera(50, width / height);',
        '  camera.position.z = 4;',
        '  const cube = new THREE.Mesh(new THREE.BoxGeometry(2, 2, 2), new THREE.MeshNormalMaterial());',
        '  cube.rotation.set(0.5, 0.7, 0);',
        '  scene.add(cube);',
        '  renderer.setAnimationLoop(() => renderer.render(scene, camera));',
        '  let last = null;',
        '  onmessage = ({ data: input }) => {',
        "    if (input.type !== 'pointer') return;",
        "    if (input.phase === 'down') last = input;",
        "    else if (input.phase !== 'move') last = null;",
        '    else if (last) {',
        '      cube.rotation.x += (input.y - last.y) / 100;',
        '      cube.rotation.y += (input.x - last.x) / 100;',
        '      last = input;',
        '    }',
        '  };'
      ])
    ]),
    example(
      'katex',
      'document',
      'Normal density',
      'The formula of the normal probability density.',
      { formula: 'f(x) = \\frac{1}{\\sigma\\sqrt{2\\pi}} e^{-\\frac{(x-\\mu)^2}{2\\sigma^2}}' },
      page('<div id="out"></div>', ['  katex.render(message.data.formula, out, { displayMode: true });'])
    )
  ];

  // Declarations travel in every model request, so they stay loose: execute() checks the whole schema and limits.
  const string = { type: 'string' };
  const object = (properties: Record<string, object>) => ({
    type: 'object',
    properties,
    required: Object.keys(properties),
    additionalProperties: false
  });
  const visual = object({
    surfaceId: string,
    kind: schema.properties.visual.properties.kind,
    source: string,
    data: { type: 'object' }
  });
  // The one field of a visual that may be left out; the names are the whole of what it accepts.
  const libraries = {
    type: 'array',
    items: { enum: schema.properties.visual.properties.libraries.items.anyOf.map((option) => option.const) }
  };
  const parameters = object({
    schemaVersion: { const: schema.properties.schemaVersion.const },
    title: string,
    alternative: string,
    visual: { ...visual, properties: { ...visual.properties, libraries } }
  });

  return {
    name: 'ui_visualize',
    label: 'Show custom visual',
    description:
      'Draw a bespoke simulation or graphic that ui_render cannot. Send the complete program in visual.source (1 MiB) and its values in visual.data (2 MiB), with a title and a plain text alternative. kind canvas: a worker script drawing on an OffscreenCanvas, no DOM or network. kind document: one self-contained HTML document. To use a bundled library, list it in visual.libraries: d3, chartjs or three (either kind), mermaid or katex (document only); it is then the global d3, Chart, THREE, mermaid or katex. A canvas also gets {type:"pointer",phase:"down"|"move"|"up"|"cancel",x,y,button,buttons} and, once clicked, {type:"key",phase,key}; send wheel:true with ready to get {type:"wheel",x,y,deltaX,deltaY} too. Esc and Tab stay PiFrame\'s. A document takes input itself on Windows; web and iPhone show only its fallback, so prefer canvas. Through onmessage it gets {type:"start", width, height, theme, data} (theme.reducedMotion: do not move on your own; for canvas, plus canvas and pixelRatio: size the canvas by it for sharpness), then theme and resize; it must postMessage({type:"ready"}) within 5 s. To suggest an action it may postMessage({type:"propose",label,message,values}): label 60, message 500 characters in 8 lines, values flat (16 texts, numbers, booleans or text lists); PiFrame shows it and only the reader can send it to you. PiFrame pauses its timers and frames and may restart it, so when the reader changes something postMessage({type:"state",state:{...}}) (an object under 16 KiB, not every frame); start then has it as state. It can send nothing else and load nothing, and may not run on the reader\'s device, so say in the answer what it shows. Change one with ui_update edits or visualData, or call again with its surfaceId and the complete source. ui_examples shows both protocols, and an example of each library when asked for its name.',
    parameters,
    schema,
    validate,
    edit,
    examples,
    libraryExamples
  };
}

export type VisualTool = ReturnType<typeof visualTool>;
