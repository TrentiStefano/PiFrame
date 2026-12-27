import type { surfaceSchema } from '@piframe/pcp-ts';

/** The keywords of the surface schema that a listing or a refusal reads. */
export type SurfaceRule = {
  const?: string | number;
  type?: string;
  anyOf?: readonly SurfaceRule[];
  properties?: Record<string, SurfaceRule>;
  items?: SurfaceRule;
  minimum?: number;
  maximum?: number;
  minItems?: number;
  maxItems?: number;
  maxLength?: number;
  pattern?: string;
};

/** Emitted with the main worker extension. Keep this function self-contained.
 *
 * What the surface tools declare to the model, derived from the PCP schema so it cannot drift. A declaration is
 * only guidance and travels in every request, so it lists the catalog in a compact notation and leaves the loose
 * objects to `execute()`, which checks the whole schema and names what to fix.
 */
export function surfaceDeclaration(schema: typeof surfaceSchema) {
  /** A rule in the listing's notation, also used to say what a refused value should have been. */
  function describe(rule: SurfaceRule): string {
    if (rule.const !== undefined) return String(rule.const);
    if (rule.anyOf) return rule.anyOf.map(describe).join('|');
    if (rule.items) return `[${describe(rule.items)}] ${rule.minItems ?? 0}-${rule.maxItems}`;
    if (rule.properties) {
      const fields = Object.entries(rule.properties).map(([key, child]) => `${key} ${describe(child)}`);
      return `{${fields.join(', ')}}`;
    }
    if (rule.type === 'integer' || rule.type === 'number') {
      const name = rule.type === 'integer' ? 'int' : 'num';
      const { minimum = 0, maximum = 0 } = rule;
      // Limits that only keep numbers finite are not worth their characters.
      if (maximum > 1e9) return minimum === 0 ? `${name}≥0` : name;
      return `${name} ${minimum}..${maximum}`;
    }
    if (rule.type !== 'string') return rule.type === 'boolean' ? 'bool' : String(rule.type);
    const pattern = rule.pattern ?? '';
    const choices = /^\^\(([\w|-]+)\)\$$/.exec(pattern)?.[1];
    if (choices) return choices;
    if (pattern === '^[a-zA-Z][a-zA-Z0-9_-]*$') return 'id';
    if (pattern.startsWith('^(19[0-9]{2}')) return 'YYYY-MM-DD';
    if (pattern.startsWith('^([01][0-9]')) return 'HH:mm';
    if (pattern.startsWith('^(?!/)')) return `path≤${rule.maxLength}`;
    if (pattern.startsWith('^iVBORw0KGgo')) return `base64-PNG≤${rule.maxLength}`;
    return `str≤${rule.maxLength}`;
  }

  const surface = schema.properties.message.properties.createSurface.properties;
  const listing = surface.components.items.oneOf.map((option) => {
    const fields = Object.entries(option.properties as Record<string, SurfaceRule>)
      .filter(([key]) => key !== 'id' && key !== 'component')
      .map(([key, rule]) => `${key} ${describe(rule)}`);
    return `${option.properties.component.const}: ${fields.join(', ') || '(no fields)'}`;
  });
  const string = { type: 'string' };
  const component = { type: 'object', properties: { id: string, component: string } };
  const object = (properties: Record<string, object>, required = Object.keys(properties)) => ({
    type: 'object',
    properties,
    required,
    additionalProperties: false
  });
  const render = object({
    schemaVersion: { const: schema.properties.schemaVersion.const },
    title: string,
    alternative: string,
    message: object({
      version: { const: schema.properties.message.properties.version.const },
      createSurface: object({
        surfaceId: string,
        catalogId: { const: surface.catalogId.const },
        components: {
          type: 'array',
          items: component,
          description: [
            `1 to ${surface.components.maxItems} flat components forming one tree from the one with id root.`,
            'Each is {id, component, ...fields}: component is a name below. Give all its fields and no others; a false bool too.',
            'id is a letter then up to 63 letters, digits, _ or -. str≤N is at most N characters, path is relative',
            'to the workspace, and [X] a-b is a list of a to b X.',
            ...listing
          ].join('\n')
        }
      })
    })
  });
  const update = object(
    {
      surfaceId: string,
      baseRevision: { type: 'integer', minimum: 1 },
      title: string,
      alternative: string,
      data: {
        type: 'array',
        items: { type: 'object', properties: { id: string, fields: { type: 'object' } } },
        description: 'Each {id, fields}: new values for fields of an existing component.'
      },
      components: { type: 'array', items: component, description: 'Whole components, as ui_render lists them.' },
      definition: { type: 'object', description: 'A complete replacement: all the arguments of ui_render.' },
      edits: {
        type: 'array',
        items: object({ oldText: string, newText: string }),
        description: 'Custom visual only: exact replacements in its source, applied in order; each oldText occurs once.'
      },
      visualData: { type: 'object', description: 'Custom visual only: the complete new visual.data.' }
    },
    ['surfaceId', 'baseRevision']
  );
  return { render, update, describe };
}
