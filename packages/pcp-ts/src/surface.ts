// Generated from surface.schema.json by pnpm run codegen.

export type SurfaceComponent = SurfaceColumn | SurfaceText | SurfaceDisclosure;

export interface SurfaceDefinition {
  schemaVersion: 1;
  title: string;
  alternative: string;
  message: SurfaceMessage;
}
export interface SurfaceMessage {
  version: '1.0';
  createSurface: SurfaceCreation;
}
export interface SurfaceCreation {
  surfaceId: string;
  catalogId: 'piframe:1';
  /**
   * @minItems 1
   * @maxItems 200
   */
  components: [SurfaceComponent, ...SurfaceComponent[]];
}
export interface SurfaceColumn {
  id: string;
  component: 'Column';
  /**
   * @minItems 1
   * @maxItems 200
   */
  children: [string, ...string[]];
}
export interface SurfaceText {
  id: string;
  component: 'Text';
  text: string;
}
export interface SurfaceDisclosure {
  id: string;
  component: 'Disclosure';
  label: string;
  child: string;
}

export const surfaceSchema = {
  title: 'SurfaceDefinition',
  type: 'object',
  properties: {
    schemaVersion: { const: 1 },
    title: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
    alternative: { type: 'string', minLength: 1, maxLength: 1000, pattern: '\\S' },
    message: {
      title: 'SurfaceMessage',
      type: 'object',
      properties: {
        version: { const: '1.0' },
        createSurface: {
          title: 'SurfaceCreation',
          type: 'object',
          properties: {
            surfaceId: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
            catalogId: { const: 'piframe:1' },
            components: {
              type: 'array',
              minItems: 1,
              maxItems: 200,
              items: {
                title: 'SurfaceComponent',
                oneOf: [
                  {
                    title: 'SurfaceColumn',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Column' },
                      children: {
                        type: 'array',
                        minItems: 1,
                        maxItems: 200,
                        items: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' }
                      }
                    },
                    required: ['id', 'component', 'children'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceText',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Text' },
                      text: { type: 'string', minLength: 1, maxLength: 16384, pattern: '\\S' }
                    },
                    required: ['id', 'component', 'text'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceDisclosure',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Disclosure' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      child: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' }
                    },
                    required: ['id', 'component', 'label', 'child'],
                    additionalProperties: false
                  }
                ]
              }
            }
          },
          required: ['surfaceId', 'catalogId', 'components'],
          additionalProperties: false
        }
      },
      required: ['version', 'createSurface'],
      additionalProperties: false
    }
  },
  required: ['schemaVersion', 'title', 'alternative', 'message'],
  additionalProperties: false
} as const;
