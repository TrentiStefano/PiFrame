// Generated from visual.schema.json by pnpm run codegen.

export interface SurfaceVisualDefinition {
  schemaVersion: 1;
  title: string;
  alternative: string;
  visual: SurfaceVisual;
}
export interface SurfaceVisual {
  surfaceId: string;
  kind: 'canvas' | 'document';
  source: string;
  data: {
    [k: string]: unknown;
  };
  /**
   * @minItems 0
   * @maxItems 5
   */
  libraries?: ('d3' | 'chartjs' | 'mermaid' | 'three' | 'katex')[];
}

export const visualSchema = {
  title: 'SurfaceVisualDefinition',
  type: 'object',
  properties: {
    schemaVersion: { const: 1 },
    title: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
    alternative: { type: 'string', minLength: 1, maxLength: 1000, pattern: '\\S' },
    visual: {
      title: 'SurfaceVisual',
      type: 'object',
      properties: {
        surfaceId: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
        kind: { anyOf: [{ const: 'canvas' }, { const: 'document' }] },
        source: { type: 'string', minLength: 1, maxLength: 1048576, pattern: '\\S' },
        data: { type: 'object' },
        libraries: {
          type: 'array',
          uniqueItems: true,
          minItems: 0,
          maxItems: 5,
          items: {
            anyOf: [{ const: 'd3' }, { const: 'chartjs' }, { const: 'mermaid' }, { const: 'three' }, { const: 'katex' }]
          }
        }
      },
      required: ['surfaceId', 'kind', 'source', 'data'],
      additionalProperties: false
    }
  },
  required: ['schemaVersion', 'title', 'alternative', 'visual'],
  additionalProperties: false
} as const;
