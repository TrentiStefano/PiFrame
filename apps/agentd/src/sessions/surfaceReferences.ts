/**
 * References to published views in a message (PCP spec, "References"). The last line of the message holds them, and
 * each is checked against the revision this session's branch recorded: the client is not trusted with any of it.
 */
import { isDeepStrictEqual } from 'node:util';
import { createCodedError, isRecord, type JsonRecord } from '../errors/errors.js';
import { withSurfaceEdits } from './surfaceEdits.js';
import { findSurface } from './surfaceIndex.js';
import { surfaceIdOf } from './surfaceSchema.js';

const referenceMarker = 'PiFrame references: ';
/** As the client bounds what it stages (`surface_reference.dart`). */
const maxReferences = 4;
const maxSelectionBytes = 8 * 1024;

export function refuseReference(reason: string): never {
  throw createCodedError(`The reference was not sent: ${reason}`, 'COMMAND_REJECTED');
}

function referenceLine(text: unknown) {
  if (typeof text !== 'string') return;
  const line = text.slice(text.lastIndexOf('\n') + 1);
  return line.startsWith(referenceMarker) ? line.slice(referenceMarker.length) : undefined;
}

function list(value: unknown): JsonRecord[] {
  return Array.isArray(value) ? value.filter(isRecord) : [];
}

/** What [component] holds that [item] names, written as a client writes it, or nothing. */
function recordedItem(component: JsonRecord, kind: string, item: JsonRecord): unknown {
  switch (`${String(component.component)}.${kind}`) {
    case 'Table.rows': {
      const row = list(component.rows).find((row) => row.id === item.id);
      return row && { id: row.id, cells: row.cells };
    }
    case 'Chart.points': {
      // Categories may repeat: the value has to stand at one of the positions of that name.
      const series = list(component.series).find((series) => series.label === item.series);
      const categories = Array.isArray(component.categories) ? component.categories : [];
      const values = Array.isArray(series?.values) ? series.values : [];
      const at = categories.findIndex((category, index) => category === item.at && values[index] === item.value);
      return at < 0 ? undefined : { series: series?.label, at: item.at, value: values[at] };
    }
    case 'PieChart.points': {
      const slice = list(component.slices).find((slice) => slice.label === item.at);
      return slice && { series: null, at: slice.label, value: slice.value };
    }
    case 'ScatterChart.points': {
      const series = list(component.series).find((series) => series.label === item.series);
      const point = list(series?.points).find((point) => point.x === item.at && point.y === item.value);
      return point && { series: series?.label, at: point.x, value: point.y };
    }
    case 'Flowchart.nodes': {
      const node = list(component.nodes).find((node) => node.id === item.id);
      return node && { id: node.id, label: node.label };
    }
    case 'FileTree.files': {
      const file = list(component.files).find((file) => file.path === item.path);
      return file && { path: file.path, status: file.status };
    }
    case 'Diff.hunks': {
      const lines = String(component.diff).replace(/\n$/, '').split('\n');
      const start = lines.indexOf(String(item.header));
      if (start < 0 || !String(item.header).startsWith('@@ ')) return;
      const next = lines.findIndex((line, index) => index > start && line.startsWith('@@ '));
      return { header: item.header, lines: lines.slice(start + 1, next < 0 ? undefined : next) };
    }
  }
}

function checkSelection(definition: JsonRecord, selection: unknown) {
  if (!Array.isArray(selection) || selection.length === 0) refuseReference('its selection is malformed.');
  if (Buffer.byteLength(JSON.stringify(selection)) > maxSelectionBytes) refuseReference('its selection is too large.');
  const message = definition.message;
  const surface = isRecord(message) && isRecord(message.createSurface) ? message.createSurface : {};
  const components = list(surface.components);
  const seen = new Set<unknown>();
  for (const part of selection) {
    if (!isRecord(part)) refuseReference('its selection is malformed.');
    const { component: id, ...selected } = part;
    const [kind, ...others] = Object.keys(selected);
    const items = kind === undefined ? undefined : selected[kind];
    const component = components.find((component) => component.id === id);
    if (!component || seen.has(id) || others.length || !Array.isArray(items) || items.length === 0)
      refuseReference('this revision has no such selection.');
    seen.add(id);
    for (const item of items) {
      const recorded = isRecord(item) ? recordedItem(component, String(kind), item) : undefined;
      if (recorded === undefined || !isDeepStrictEqual(recorded, item))
        refuseReference('this revision does not hold what was selected.');
    }
  }
}

function checkReference(entries: JsonRecord[], reference: unknown) {
  if (!isRecord(reference)) refuseReference('it is malformed.');
  const { surfaceId, revision, toolCallId, title, type, selection, ...extra } = reference;
  if (Object.keys(extra).length) refuseReference('it is malformed.');
  const found = findSurface(entries, toolCallId, revision);
  if (!found) refuseReference('this session has no such view revision.');
  const { definition } = found;
  if (
    surfaceIdOf(definition) !== surfaceId ||
    definition.title !== title ||
    (isRecord(definition.visual) ? 'visual' : 'native') !== type
  )
    refuseReference('it does not describe the view this session recorded.');
  if (selection !== undefined) checkSelection(definition, selection);
}

/** Refuses a message that names any view, where nothing of a view may be sent: a side conversation's question. */
export function assertNoSurfaceReferences(text: unknown) {
  if (referenceLine(text) !== undefined) refuseReference('a side conversation cannot carry references.');
}

/** Refuses a message whose references this session cannot vouch for. A message without any passes. */
export function assertSurfaceReferences(
  session: { id: string; readOnly: boolean; isSubsession?: boolean; entries: JsonRecord[] } | undefined,
  text: unknown
) {
  const line = referenceLine(text);
  if (line === undefined) return;
  if (!session) refuseReference('this session is not open.');
  if (session.readOnly || session.isSubsession) refuseReference('this session is read-only.');
  // A leading slash would run a command or a prompt template, which would read the references as its arguments.
  if (String(text).startsWith('/')) refuseReference('a command cannot carry references.');
  let data: unknown;
  try {
    data = JSON.parse(line);
  } catch {
    refuseReference('it is malformed.');
  }
  const references = isRecord(data) ? data.references : undefined;
  if (!Array.isArray(references) || references.length === 0 || references.length > maxReferences)
    refuseReference(`a message carries 1 to ${maxReferences} references.`);
  // A revision the reader saved is in no recorded entry.
  const entries = withSurfaceEdits(session.id, session.entries);
  for (const reference of references) checkReference(entries, reference);
}
