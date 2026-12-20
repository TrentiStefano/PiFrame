/** Emitted with the main worker extension. Keep this function self-contained. */
export function nativeSurfaceExtension(pi: { registerTool?: (definition: object) => void }): void {
  const title = { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' };
  const paragraph = { ...title, maxLength: 1000 };
  pi.registerTool?.({
    name: 'ui_render',
    label: 'Show interactive detail',
    description:
      'Explain a topic with a title and summary. Supply a checkbox label and the extra detail it reveals locally.',
    parameters: {
      type: 'object',
      properties: { title, summary: paragraph, label: title, detail: paragraph },
      required: ['title', 'summary', 'label', 'detail'],
      additionalProperties: false
    },
    async execute(_id: string, args: { title: string; summary: string; label: string; detail: string }) {
      return {
        content: [{ type: 'text', text: [args.title, args.summary, args.detail].join('\n') }],
        details: args
      };
    }
  });
}
