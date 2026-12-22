// Generated from surface.schema.json by pnpm run codegen.

export type SurfaceComponent =
  | SurfaceColumn
  | SurfaceText
  | SurfaceDisclosure
  | SurfaceRow
  | SurfaceGrid
  | SurfaceCard
  | SurfaceDivider
  | SurfaceTabs
  | SurfaceAccordion
  | SurfaceMarkdown
  | SurfaceCodeBlock
  | SurfaceBadge
  | SurfaceIcon
  | SurfaceImage
  | SurfaceTable
  | SurfaceStatistic
  | SurfaceProgress
  | SurfaceTextField
  | SurfaceCheckbox
  | SurfaceSwitch
  | SurfaceSelect
  | SurfaceMultiSelect
  | SurfaceSlider
  | SurfaceDatePicker
  | SurfaceTimePicker
  | SurfaceButton
  | SurfaceButtonGroup
  | SurfaceChart
  | SurfacePieChart
  | SurfaceScatterChart
  | SurfaceFileTree
  | SurfaceFileReference
  | SurfaceDiff
  | SurfaceChecklist
  | SurfaceFlowchart
  | SurfaceTimeline
  | SurfaceMermaid;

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
export interface SurfaceRow {
  id: string;
  component: 'Row';
  /**
   * @minItems 1
   * @maxItems 200
   */
  children: [string, ...string[]];
}
export interface SurfaceGrid {
  id: string;
  component: 'Grid';
  /**
   * @minItems 1
   * @maxItems 200
   */
  children: [string, ...string[]];
}
export interface SurfaceCard {
  id: string;
  component: 'Card';
  child: string;
}
export interface SurfaceDivider {
  id: string;
  component: 'Divider';
}
export interface SurfaceTabs {
  id: string;
  component: 'Tabs';
  /**
   * @minItems 1
   * @maxItems 12
   */
  tabs: [SurfaceSection, ...SurfaceSection[]];
}
export interface SurfaceSection {
  label: string;
  child: string;
}
export interface SurfaceAccordion {
  id: string;
  component: 'Accordion';
  /**
   * @minItems 1
   * @maxItems 12
   */
  items: [SurfaceSection1, ...SurfaceSection1[]];
}
export interface SurfaceSection1 {
  label: string;
  child: string;
}
export interface SurfaceMarkdown {
  id: string;
  component: 'Markdown';
  text: string;
}
export interface SurfaceCodeBlock {
  id: string;
  component: 'CodeBlock';
  code: string;
  language: string;
}
export interface SurfaceBadge {
  id: string;
  component: 'Badge';
  text: string;
  tone: string;
}
export interface SurfaceIcon {
  id: string;
  component: 'Icon';
  name: string;
  label: string;
}
export interface SurfaceImage {
  id: string;
  component: 'Image';
  png: string;
  alt: string;
}
export interface SurfaceTable {
  id: string;
  component: 'Table';
  /**
   * @minItems 1
   * @maxItems 16
   */
  columns: [SurfaceTableColumn, ...SurfaceTableColumn[]];
  /**
   * @minItems 0
   * @maxItems 200
   */
  rows: SurfaceTableRow[];
}
export interface SurfaceTableColumn {
  label: string;
  kind: string;
  total: boolean;
}
export interface SurfaceTableRow {
  id: string;
  /**
   * @minItems 0
   * @maxItems 16
   */
  cells: (string | number | boolean | null)[];
}
export interface SurfaceStatistic {
  id: string;
  component: 'Statistic';
  label: string;
  value: string;
}
export interface SurfaceProgress {
  id: string;
  component: 'Progress';
  label: string;
  value: number;
}
export interface SurfaceTextField {
  id: string;
  component: 'TextField';
  label: string;
  value: string;
  required: boolean;
  maxLength: number;
  disabled: boolean;
}
export interface SurfaceCheckbox {
  id: string;
  component: 'Checkbox';
  label: string;
  value: boolean;
  disabled: boolean;
}
export interface SurfaceSwitch {
  id: string;
  component: 'Switch';
  label: string;
  value: boolean;
  disabled: boolean;
}
export interface SurfaceSelect {
  id: string;
  component: 'Select';
  label: string;
  value: string;
  /**
   * @minItems 1
   * @maxItems 16
   */
  options: [SurfaceOption, ...SurfaceOption[]];
  disabled: boolean;
}
export interface SurfaceOption {
  value: string;
  label: string;
}
export interface SurfaceMultiSelect {
  id: string;
  component: 'MultiSelect';
  label: string;
  /**
   * @minItems 0
   * @maxItems 16
   */
  value: string[];
  /**
   * @minItems 1
   * @maxItems 16
   */
  options: [SurfaceOption1, ...SurfaceOption1[]];
  disabled: boolean;
}
export interface SurfaceOption1 {
  value: string;
  label: string;
}
export interface SurfaceSlider {
  id: string;
  component: 'Slider';
  label: string;
  value: number;
  min: number;
  max: number;
  disabled: boolean;
}
export interface SurfaceDatePicker {
  id: string;
  component: 'DatePicker';
  label: string;
  value: string;
  disabled: boolean;
}
export interface SurfaceTimePicker {
  id: string;
  component: 'TimePicker';
  label: string;
  value: string;
  disabled: boolean;
}
export interface SurfaceButton {
  id: string;
  component: 'Button';
  label: string;
  action: 'validate' | 'reset' | SurfaceSubmit;
  disabled: boolean;
}
export interface SurfaceSubmit {
  type: 'submit';
  intent: string;
}
export interface SurfaceButtonGroup {
  id: string;
  component: 'ButtonGroup';
  /**
   * @minItems 1
   * @maxItems 8
   */
  children: [string, ...string[]];
}
export interface SurfaceChart {
  id: string;
  component: 'Chart';
  kind: string;
  stacked: boolean;
  label: string;
  xLabel: string;
  yLabel: string;
  /**
   * @minItems 0
   * @maxItems 100
   */
  categories: string[];
  /**
   * @minItems 1
   * @maxItems 6
   */
  series: [SurfaceChartSeries, ...SurfaceChartSeries[]];
}
export interface SurfaceChartSeries {
  label: string;
  /**
   * @minItems 0
   * @maxItems 100
   */
  values: (number | null)[];
}
export interface SurfacePieChart {
  id: string;
  component: 'PieChart';
  kind: string;
  label: string;
  /**
   * @minItems 0
   * @maxItems 8
   */
  slices: SurfaceChartSlice[];
}
export interface SurfaceChartSlice {
  label: string;
  value: number;
}
export interface SurfaceScatterChart {
  id: string;
  component: 'ScatterChart';
  label: string;
  xLabel: string;
  yLabel: string;
  /**
   * @minItems 1
   * @maxItems 6
   */
  series: [SurfaceScatterSeries, ...SurfaceScatterSeries[]];
}
export interface SurfaceScatterSeries {
  label: string;
  /**
   * @minItems 0
   * @maxItems 200
   */
  points: SurfacePoint[];
}
export interface SurfacePoint {
  x: number;
  y: number;
}
export interface SurfaceFileTree {
  id: string;
  component: 'FileTree';
  label: string;
  /**
   * @minItems 1
   * @maxItems 200
   */
  files: [SurfaceTreeFile, ...SurfaceTreeFile[]];
}
export interface SurfaceTreeFile {
  path: string;
  status: string;
}
export interface SurfaceFileReference {
  id: string;
  component: 'FileReference';
  label: string;
  path: string;
}
export interface SurfaceDiff {
  id: string;
  component: 'Diff';
  path: string;
  diff: string;
  truncated: boolean;
}
export interface SurfaceChecklist {
  id: string;
  component: 'Checklist';
  label: string;
  /**
   * @minItems 0
   * @maxItems 50
   */
  value: string[];
  /**
   * @minItems 1
   * @maxItems 50
   */
  options: [SurfaceOption2, ...SurfaceOption2[]];
  disabled: boolean;
}
export interface SurfaceOption2 {
  value: string;
  label: string;
}
export interface SurfaceFlowchart {
  id: string;
  component: 'Flowchart';
  label: string;
  summary: string;
  direction: string;
  /**
   * @minItems 1
   * @maxItems 60
   */
  nodes: [SurfaceFlowNode, ...SurfaceFlowNode[]];
  /**
   * @minItems 0
   * @maxItems 120
   */
  edges: SurfaceFlowEdge[];
  /**
   * @minItems 0
   * @maxItems 8
   */
  groups: SurfaceFlowGroup[];
}
export interface SurfaceFlowNode {
  id: string;
  label: string;
  detail: string;
  shape: string;
}
export interface SurfaceFlowEdge {
  from: string;
  to: string;
  label: string;
  kind: string;
}
export interface SurfaceFlowGroup {
  id: string;
  label: string;
  /**
   * @minItems 1
   * @maxItems 60
   */
  nodes: [string, ...string[]];
}
export interface SurfaceTimeline {
  id: string;
  component: 'Timeline';
  label: string;
  summary: string;
  /**
   * @minItems 1
   * @maxItems 50
   */
  entries: [SurfaceTimelineEntry, ...SurfaceTimelineEntry[]];
}
export interface SurfaceTimelineEntry {
  time: string;
  title: string;
  detail: string;
  status: string;
}
export interface SurfaceMermaid {
  id: string;
  component: 'Mermaid';
  label: string;
  summary: string;
  source: string;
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
                  },
                  {
                    title: 'SurfaceRow',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Row' },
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
                    title: 'SurfaceGrid',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Grid' },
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
                    title: 'SurfaceCard',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Card' },
                      child: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' }
                    },
                    required: ['id', 'component', 'child'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceDivider',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Divider' }
                    },
                    required: ['id', 'component'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceTabs',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Tabs' },
                      tabs: {
                        type: 'array',
                        minItems: 1,
                        maxItems: 12,
                        items: {
                          title: 'SurfaceSection',
                          type: 'object',
                          properties: {
                            label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                            child: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' }
                          },
                          required: ['label', 'child'],
                          additionalProperties: false
                        }
                      }
                    },
                    required: ['id', 'component', 'tabs'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceAccordion',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Accordion' },
                      items: {
                        type: 'array',
                        minItems: 1,
                        maxItems: 12,
                        items: {
                          title: 'SurfaceSection',
                          type: 'object',
                          properties: {
                            label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                            child: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' }
                          },
                          required: ['label', 'child'],
                          additionalProperties: false
                        }
                      }
                    },
                    required: ['id', 'component', 'items'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceMarkdown',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Markdown' },
                      text: { type: 'string', minLength: 1, maxLength: 16384, pattern: '\\S' }
                    },
                    required: ['id', 'component', 'text'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceCodeBlock',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'CodeBlock' },
                      code: { type: 'string', minLength: 1, maxLength: 16384, pattern: '\\S' },
                      language: { type: 'string', minLength: 1, maxLength: 24, pattern: '^[a-zA-Z0-9_+#-]+$' }
                    },
                    required: ['id', 'component', 'code', 'language'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceBadge',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Badge' },
                      text: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      tone: {
                        type: 'string',
                        minLength: 1,
                        maxLength: 7,
                        pattern: '^(neutral|info|success|warning|danger)$'
                      }
                    },
                    required: ['id', 'component', 'text', 'tone'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceIcon',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Icon' },
                      name: {
                        type: 'string',
                        minLength: 1,
                        maxLength: 9,
                        pattern: '^(info|warning|check|file|folder|branch)$'
                      },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' }
                    },
                    required: ['id', 'component', 'name', 'label'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceImage',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Image' },
                      png: {
                        type: 'string',
                        minLength: 12,
                        maxLength: 65536,
                        pattern: '^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$'
                      },
                      alt: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' }
                    },
                    required: ['id', 'component', 'png', 'alt'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceTable',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Table' },
                      columns: {
                        type: 'array',
                        minItems: 1,
                        maxItems: 16,
                        items: {
                          title: 'SurfaceTableColumn',
                          type: 'object',
                          properties: {
                            label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                            kind: { type: 'string', minLength: 4, maxLength: 7, pattern: '^(text|number|boolean)$' },
                            total: { type: 'boolean' }
                          },
                          required: ['label', 'kind', 'total'],
                          additionalProperties: false
                        }
                      },
                      rows: {
                        type: 'array',
                        minItems: 0,
                        maxItems: 200,
                        items: {
                          title: 'SurfaceTableRow',
                          type: 'object',
                          properties: {
                            id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            cells: {
                              type: 'array',
                              minItems: 0,
                              maxItems: 16,
                              items: {
                                anyOf: [
                                  { type: 'string', minLength: 0, maxLength: 256 },
                                  { type: 'number', minimum: -1000000000000000, maximum: 1000000000000000 },
                                  { type: 'boolean' },
                                  { type: 'null' }
                                ]
                              }
                            }
                          },
                          required: ['id', 'cells'],
                          additionalProperties: false
                        }
                      }
                    },
                    required: ['id', 'component', 'columns', 'rows'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceStatistic',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Statistic' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' }
                    },
                    required: ['id', 'component', 'label', 'value'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceProgress',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Progress' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'number', minimum: 0, maximum: 1 }
                    },
                    required: ['id', 'component', 'label', 'value'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceTextField',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'TextField' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'string', minLength: 0, maxLength: 2000, pattern: '[\\s\\S]*' },
                      required: { type: 'boolean' },
                      maxLength: { type: 'integer', minimum: 1, maximum: 2000 },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'required', 'maxLength', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceCheckbox',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Checkbox' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'boolean' },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceSwitch',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Switch' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'boolean' },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceSelect',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Select' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      options: {
                        type: 'array',
                        items: {
                          title: 'SurfaceOption',
                          type: 'object',
                          properties: {
                            value: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' }
                          },
                          required: ['value', 'label'],
                          additionalProperties: false
                        },
                        minItems: 1,
                        maxItems: 16
                      },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'options', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceMultiSelect',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'MultiSelect' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: {
                        type: 'array',
                        items: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                        minItems: 0,
                        maxItems: 16
                      },
                      options: {
                        type: 'array',
                        items: {
                          title: 'SurfaceOption',
                          type: 'object',
                          properties: {
                            value: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' }
                          },
                          required: ['value', 'label'],
                          additionalProperties: false
                        },
                        minItems: 1,
                        maxItems: 16
                      },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'options', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceSlider',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Slider' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'integer', minimum: -1000, maximum: 1000 },
                      min: { type: 'integer', minimum: -1000, maximum: 1000 },
                      max: { type: 'integer', minimum: -1000, maximum: 1000 },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'min', 'max', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceDatePicker',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'DatePicker' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: {
                        type: 'string',
                        minLength: 10,
                        maxLength: 10,
                        pattern: '^(19[0-9]{2}|20[0-9]{2}|2100)-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
                      },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceTimePicker',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'TimePicker' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: { type: 'string', minLength: 5, maxLength: 5, pattern: '^([01][0-9]|2[0-3]):[0-5][0-9]$' },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceButton',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Button' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      action: {
                        anyOf: [
                          { const: 'validate' },
                          { const: 'reset' },
                          {
                            title: 'SurfaceSubmit',
                            type: 'object',
                            properties: {
                              type: { const: 'submit' },
                              intent: { type: 'string', minLength: 1, maxLength: 500, pattern: '\\S' }
                            },
                            required: ['type', 'intent'],
                            additionalProperties: false
                          }
                        ]
                      },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'action', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceButtonGroup',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'ButtonGroup' },
                      children: {
                        type: 'array',
                        items: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                        minItems: 1,
                        maxItems: 8
                      }
                    },
                    required: ['id', 'component', 'children'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceChart',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Chart' },
                      kind: { type: 'string', minLength: 3, maxLength: 4, pattern: '^(line|bar|area)$' },
                      stacked: { type: 'boolean' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      xLabel: { type: 'string', minLength: 0, maxLength: 80 },
                      yLabel: { type: 'string', minLength: 0, maxLength: 80 },
                      categories: {
                        type: 'array',
                        minItems: 0,
                        maxItems: 100,
                        items: { type: 'string', minLength: 1, maxLength: 80, pattern: '\\S' }
                      },
                      series: {
                        type: 'array',
                        minItems: 1,
                        maxItems: 6,
                        items: {
                          title: 'SurfaceChartSeries',
                          type: 'object',
                          properties: {
                            label: { type: 'string', minLength: 1, maxLength: 80, pattern: '\\S' },
                            values: {
                              type: 'array',
                              minItems: 0,
                              maxItems: 100,
                              items: {
                                anyOf: [
                                  { type: 'number', minimum: -1000000000000000, maximum: 1000000000000000 },
                                  { type: 'null' }
                                ]
                              }
                            }
                          },
                          required: ['label', 'values'],
                          additionalProperties: false
                        }
                      }
                    },
                    required: [
                      'id',
                      'component',
                      'kind',
                      'stacked',
                      'label',
                      'xLabel',
                      'yLabel',
                      'categories',
                      'series'
                    ],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfacePieChart',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'PieChart' },
                      kind: { type: 'string', minLength: 3, maxLength: 5, pattern: '^(pie|donut)$' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      slices: {
                        type: 'array',
                        minItems: 0,
                        maxItems: 8,
                        items: {
                          title: 'SurfaceChartSlice',
                          type: 'object',
                          properties: {
                            label: { type: 'string', minLength: 1, maxLength: 80, pattern: '\\S' },
                            value: { type: 'number', minimum: 0, maximum: 1000000000000000 }
                          },
                          required: ['label', 'value'],
                          additionalProperties: false
                        }
                      }
                    },
                    required: ['id', 'component', 'kind', 'label', 'slices'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceScatterChart',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'ScatterChart' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      xLabel: { type: 'string', minLength: 0, maxLength: 80 },
                      yLabel: { type: 'string', minLength: 0, maxLength: 80 },
                      series: {
                        type: 'array',
                        minItems: 1,
                        maxItems: 6,
                        items: {
                          title: 'SurfaceScatterSeries',
                          type: 'object',
                          properties: {
                            label: { type: 'string', minLength: 1, maxLength: 80, pattern: '\\S' },
                            points: {
                              type: 'array',
                              minItems: 0,
                              maxItems: 200,
                              items: {
                                title: 'SurfacePoint',
                                type: 'object',
                                properties: {
                                  x: { type: 'number', minimum: -1000000000000000, maximum: 1000000000000000 },
                                  y: { type: 'number', minimum: -1000000000000000, maximum: 1000000000000000 }
                                },
                                required: ['x', 'y'],
                                additionalProperties: false
                              }
                            }
                          },
                          required: ['label', 'points'],
                          additionalProperties: false
                        }
                      }
                    },
                    required: ['id', 'component', 'label', 'xLabel', 'yLabel', 'series'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceFileTree',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'FileTree' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      files: {
                        type: 'array',
                        items: {
                          title: 'SurfaceTreeFile',
                          type: 'object',
                          properties: {
                            path: {
                              type: 'string',
                              minLength: 1,
                              maxLength: 512,
                              pattern:
                                '^(?!/)(?!.*(^|/)\\.{1,2}(/|$))(?!.*//)(?!.*/$)[^\\\\:\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b-\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]+$'
                            },
                            status: {
                              type: 'string',
                              minLength: 5,
                              maxLength: 9,
                              pattern: '^(added|modified|deleted|renamed|unchanged)$'
                            }
                          },
                          required: ['path', 'status'],
                          additionalProperties: false
                        },
                        minItems: 1,
                        maxItems: 200
                      }
                    },
                    required: ['id', 'component', 'label', 'files'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceFileReference',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'FileReference' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      path: {
                        type: 'string',
                        minLength: 1,
                        maxLength: 512,
                        pattern:
                          '^(?!/)(?!.*(^|/)\\.{1,2}(/|$))(?!.*//)(?!.*/$)[^\\\\:\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b-\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]+$'
                      }
                    },
                    required: ['id', 'component', 'label', 'path'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceDiff',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Diff' },
                      path: {
                        type: 'string',
                        minLength: 1,
                        maxLength: 512,
                        pattern:
                          '^(?!/)(?!.*(^|/)\\.{1,2}(/|$))(?!.*//)(?!.*/$)[^\\\\:\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b-\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]+$'
                      },
                      diff: {
                        type: 'string',
                        minLength: 1,
                        maxLength: 65536,
                        pattern: '^[^\\u0000\\u202a-\\u202e\\u2066-\\u2069]*$'
                      },
                      truncated: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'path', 'diff', 'truncated'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceChecklist',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Checklist' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      value: {
                        type: 'array',
                        items: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                        minItems: 0,
                        maxItems: 50
                      },
                      options: {
                        type: 'array',
                        items: {
                          title: 'SurfaceOption',
                          type: 'object',
                          properties: {
                            value: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' }
                          },
                          required: ['value', 'label'],
                          additionalProperties: false
                        },
                        minItems: 1,
                        maxItems: 50
                      },
                      disabled: { type: 'boolean' }
                    },
                    required: ['id', 'component', 'label', 'value', 'options', 'disabled'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceFlowchart',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Flowchart' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      summary: { type: 'string', minLength: 1, maxLength: 1000, pattern: '\\S' },
                      direction: { type: 'string', minLength: 2, maxLength: 2, pattern: '^(TB|BT|LR|RL)$' },
                      nodes: {
                        type: 'array',
                        items: {
                          title: 'SurfaceFlowNode',
                          type: 'object',
                          properties: {
                            id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            label: {
                              type: 'string',
                              minLength: 1,
                              maxLength: 120,
                              pattern:
                                '^(?=.*\\S)[^\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]+$'
                            },
                            detail: {
                              type: 'string',
                              minLength: 0,
                              maxLength: 500,
                              pattern: '^[^\\u0000\\u202a-\\u202e\\u2066-\\u2069]*$'
                            },
                            shape: {
                              type: 'string',
                              minLength: 3,
                              maxLength: 7,
                              pattern: '^(box|rounded|diamond|circle)$'
                            }
                          },
                          required: ['id', 'label', 'detail', 'shape'],
                          additionalProperties: false
                        },
                        minItems: 1,
                        maxItems: 60
                      },
                      edges: {
                        type: 'array',
                        items: {
                          title: 'SurfaceFlowEdge',
                          type: 'object',
                          properties: {
                            from: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            to: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            label: {
                              type: 'string',
                              minLength: 0,
                              maxLength: 60,
                              pattern:
                                '^[^\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]*$'
                            },
                            kind: { type: 'string', minLength: 4, maxLength: 6, pattern: '^(arrow|line|dotted|thick)$' }
                          },
                          required: ['from', 'to', 'label', 'kind'],
                          additionalProperties: false
                        },
                        minItems: 0,
                        maxItems: 120
                      },
                      groups: {
                        type: 'array',
                        items: {
                          title: 'SurfaceFlowGroup',
                          type: 'object',
                          properties: {
                            id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                            label: {
                              type: 'string',
                              minLength: 1,
                              maxLength: 120,
                              pattern:
                                '^(?=.*\\S)[^\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]+$'
                            },
                            nodes: {
                              type: 'array',
                              items: {
                                type: 'string',
                                minLength: 1,
                                maxLength: 64,
                                pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$'
                              },
                              minItems: 1,
                              maxItems: 60
                            }
                          },
                          required: ['id', 'label', 'nodes'],
                          additionalProperties: false
                        },
                        minItems: 0,
                        maxItems: 8
                      }
                    },
                    required: ['id', 'component', 'label', 'summary', 'direction', 'nodes', 'edges', 'groups'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceTimeline',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Timeline' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      summary: { type: 'string', minLength: 1, maxLength: 1000, pattern: '\\S' },
                      entries: {
                        type: 'array',
                        items: {
                          title: 'SurfaceTimelineEntry',
                          type: 'object',
                          properties: {
                            time: {
                              type: 'string',
                              minLength: 1,
                              maxLength: 60,
                              pattern:
                                '^(?=.*\\S)[^\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]+$'
                            },
                            title: {
                              type: 'string',
                              minLength: 1,
                              maxLength: 120,
                              pattern:
                                '^(?=.*\\S)[^\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060-\\u2069\\ufeff]+$'
                            },
                            detail: {
                              type: 'string',
                              minLength: 0,
                              maxLength: 500,
                              pattern: '^[^\\u0000\\u202a-\\u202e\\u2066-\\u2069]*$'
                            },
                            status: {
                              type: 'string',
                              minLength: 4,
                              maxLength: 8,
                              pattern: '^(none|done|current|upcoming|problem)$'
                            }
                          },
                          required: ['time', 'title', 'detail', 'status'],
                          additionalProperties: false
                        },
                        minItems: 1,
                        maxItems: 50
                      }
                    },
                    required: ['id', 'component', 'label', 'summary', 'entries'],
                    additionalProperties: false
                  },
                  {
                    title: 'SurfaceMermaid',
                    type: 'object',
                    properties: {
                      id: { type: 'string', minLength: 1, maxLength: 64, pattern: '^[a-zA-Z][a-zA-Z0-9_-]*$' },
                      component: { const: 'Mermaid' },
                      label: { type: 'string', minLength: 1, maxLength: 120, pattern: '\\S' },
                      summary: { type: 'string', minLength: 1, maxLength: 1000, pattern: '\\S' },
                      source: {
                        type: 'string',
                        minLength: 1,
                        maxLength: 8000,
                        pattern: '^[^\\u0000\\u202a-\\u202e\\u2066-\\u2069]*$'
                      }
                    },
                    required: ['id', 'component', 'label', 'summary', 'source'],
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
