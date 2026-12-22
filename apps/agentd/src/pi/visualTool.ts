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
          "onmessage = ({ data: message }) => {\n  if (message.type !== 'start') return;\n  const context = message.canvas.getContext('2d');\n  const { period } = message.data;\n  const draw = (time) => {\n    const angle = (time / 1000 / period) * 2 * Math.PI;\n    context.clearRect(0, 0, message.width, message.height);\n    context.fillStyle = message.theme.accent;\n    context.fillRect(message.width / 2 + 60 * Math.cos(angle), message.height / 2 + 60 * Math.sin(angle), 8, 8);\n    requestAnimationFrame(draw);\n  };\n  requestAnimationFrame(draw);\n  postMessage({ type: 'ready' });\n};",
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

  return {
    name: 'ui_visualize',
    label: 'Show custom visual',
    description:
      'Draw a bespoke simulation or graphic that no ui_render component covers; use ui_render whenever one does. Send the complete program in visual.source and its values in visual.data (a JSON object, 2 MiB; source 1 MiB), with a title and a plain text alternative that stands on its own. kind "canvas" is a script for a worker that draws on an OffscreenCanvas, with no DOM, network or libraries. kind "document" is one self-contained HTML document with inline CSS, JavaScript, SVG or Canvas. Prefer canvas: web and iPhone show only the fallback for a document. It receives {type:"start", width, height, theme, data} (plus canvas for kind canvas), later {type:"theme"} and {type:"resize"}, through onmessage, and must postMessage({type:"ready"}) within 5 seconds; theme holds CSS colors. It cannot send anything else back to you, read files or load anything. It may not be run at all on the reader\'s device, so say in the answer what it shows. To change one, call ui_visualize again with the same surfaceId and the complete new source. Call ui_examples for both protocols.',
    parameters: schema,
    validate,
    examples
  };
}

export type VisualTool = ReturnType<typeof visualTool>;
