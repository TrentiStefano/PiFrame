import type { SurfaceVisualDefinition, visualSchema } from '@piframe/pcp-ts';

/**
 * The `ui_visualize` contract, emitted with the main worker extension. Keep this function self-contained.
 * It only checks and describes the payload: nothing in a worker ever parses or runs the source.
 */
export function visualTool(schema: typeof visualSchema) {
  const maxSourceBytes = 1024 * 1024;
  const maxDataBytes = 2 * 1024 * 1024;
  const maxDataDepth = 32;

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

  /** The limits the closed schema cannot express. */
  function validate({ visual }: SurfaceVisualDefinition): void {
    if (Buffer.byteLength(visual.source) > maxSourceBytes)
      throw new Error('Reduce visual.source to 1 MiB or less: move values into visual.data.');
    if (visual.source.includes('\u0000') || /\p{Surrogate}/u.test(visual.source))
      throw new Error('visual.source must be text without NUL or unpaired surrogate characters.');
    checkData(visual.data);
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
          '<!doctype html>\n<label>Limit <input id="limit" type="range" min="1" max="50"></label>\n<output id="shown"></output>\n<script>\n  limit.oninput = () => (shown.textContent = limit.value);\n  onmessage = ({ data: message }) => {\n    if (message.type !== \'start\') return;\n    limit.value = shown.textContent = message.data.limit;\n    postMessage({ type: \'ready\' });\n  };\n</script>',
        data: { limit: 10 }
      }
    }
  ];

  // Declarations travel in every model request, so they stay loose: execute() checks the whole schema and limits.
  const string = { type: 'string' };
  const object = (properties: Record<string, object>) => ({
    type: 'object',
    properties,
    required: Object.keys(properties),
    additionalProperties: false
  });
  const parameters = object({
    schemaVersion: { const: schema.properties.schemaVersion.const },
    title: string,
    alternative: string,
    visual: object({
      surfaceId: string,
      kind: schema.properties.visual.properties.kind,
      source: string,
      data: { type: 'object' }
    })
  });

  return {
    name: 'ui_visualize',
    label: 'Show custom visual',
    description:
      'Draw a bespoke simulation or graphic that ui_render cannot. Send the complete program in visual.source (1 MiB) and its values in visual.data (2 MiB), with a title and a plain text alternative. kind canvas: a worker script drawing on an OffscreenCanvas, no DOM, network or libraries. kind document: one self-contained HTML document. A canvas also gets {type:"pointer",phase:"down"|"move"|"up"|"cancel",x,y,button,buttons} and, once clicked, {type:"key",phase,key}; send wheel:true with ready to get {type:"wheel",x,y,deltaX,deltaY} too. Esc and Tab stay PiFrame\'s. A document takes input itself on Windows; web and iPhone show only its fallback, so prefer canvas. Through onmessage it gets {type:"start", width, height, theme, data} (for canvas, plus canvas and pixelRatio: size the canvas by it for sharpness), then theme and resize; it must postMessage({type:"ready"}) within 5 s. To suggest an action it may postMessage({type:"propose",label,message,values}): label 60, message 500 characters in 8 lines, values flat (16 texts, numbers, booleans or text lists); PiFrame shows it and only the reader can send it to you. It can send nothing else and load nothing, and may not run on the reader\'s device, so say in the answer what it shows. Change one by calling again with its surfaceId and the complete source. ui_examples shows both protocols.',
    parameters,
    schema,
    validate,
    examples
  };
}

export type VisualTool = ReturnType<typeof visualTool>;
