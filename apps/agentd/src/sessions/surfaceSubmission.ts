import { isDeepStrictEqual } from 'node:util';
import type { SurfaceDefinition } from '@piframe/pcp-ts';
import { createCodedError, isRecord, type JsonRecord } from '../errors/errors.js';
import { isSurfaceTool } from './surfaceHistory.js';
import { surfaceSchemaVersion } from './surfaceSchema.js';

// Bounds on a submission as a whole. Each value is also checked against the field it belongs to.
const maxTextBytes = 128 * 1024;
const maxValuesBytes = 64 * 1024;
const dataMarker = 'PiFrame data: ';
// What a custom visual may propose, as the client bounds it (PCP spec, "Custom visuals").
const maxProposalBytes = 2 * 1024;
const maxProposalValues = 16;
const maxProposalText = 500;
const maxProposalItem = 64;
const maxProposalNumber = 1e15;

type Component = SurfaceDefinition['message']['createSurface']['components'][number];
type Field = Exclude<Extract<Component, { disabled: boolean }>, { component: 'Button' }>;

function refuse(reason: string): never {
  throw createCodedError(`The form was not sent: ${reason}`, 'COMMAND_REJECTED');
}

/** The components of the revision the daemon recorded for this call, or null for a custom visual. */
function recorded(entries: JsonRecord[], surface: JsonRecord): Component[] | null {
  for (const entry of entries) {
    if (entry.role !== 'assistant' || !Array.isArray(entry.content)) continue;
    for (const block of entry.content) {
      if (!isRecord(block) || block.type !== 'toolCall' || !isSurfaceTool(block.name)) continue;
      // Only a successful call carries a revision.
      if (block.id !== surface.toolCallId || block.surfaceRevision !== surface.revision) continue;
      // restoreSurfaces put the published definition here when it numbered the call.
      // A view kept only as its summary has nothing to send.
      const created = (block.arguments as Partial<SurfaceDefinition>).message?.createSurface;
      if (created && created.surfaceId === surface.surfaceId && created.components?.length) return created.components;
      // A visual of another schema version keeps its program to read; no client runs it, so it submits nothing.
      const { visual, schemaVersion } = block.arguments as {
        visual?: { surfaceId?: unknown };
        schemaVersion?: unknown;
      };
      if (schemaVersion === surfaceSchemaVersion && visual?.surfaceId === surface.surfaceId) return null;
    }
  }
  return refuse('this session has no such view revision.');
}

function isDate(value: string) {
  const parsed = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value;
}

/** Whether a field can hold [value]. */
function fits(component: Field, value: unknown): boolean {
  switch (component.component) {
    case 'TextField':
      return (
        typeof value === 'string' &&
        Array.from(value).length <= component.maxLength &&
        (!component.required || value.trim().length > 0)
      );
    case 'Checkbox':
    case 'Switch':
      return typeof value === 'boolean';
    case 'Select':
      return component.options.some((option) => option.value === value);
    case 'MultiSelect':
    case 'Checklist':
      return (
        Array.isArray(value) &&
        new Set(value).size === value.length &&
        value.every((selected) => component.options.some((option) => option.value === selected))
      );
    case 'Slider':
      return Number.isInteger(value) && Number(value) >= component.min && Number(value) <= component.max;
    case 'DatePicker':
      return typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value) && isDate(value);
    case 'TimePicker':
      return typeof value === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(value);
  }
}

function checkValues(components: Component[], values: JsonRecord) {
  let fields = 0;
  for (const component of components) {
    if (!('disabled' in component) || component.disabled || component.component === 'Button') continue;
    fields += 1;
    if (!Object.hasOwn(values, component.id) || !fits(component, values[component.id]))
      refuse(`the value of "${component.id}" does not fit its field.`);
  }
  if (Object.keys(values).length !== fields) refuse('it has values for fields that cannot be edited.');
}

function fitsProposal(value: unknown): boolean {
  if (typeof value === 'boolean') return true;
  if (typeof value === 'number') return Math.abs(value) <= maxProposalNumber;
  if (typeof value === 'string') return Array.from(value).length <= maxProposalText;
  return (
    Array.isArray(value) &&
    value.length <= maxProposalValues &&
    value.every((item) => typeof item === 'string' && Array.from(item).length <= maxProposalItem)
  );
}

/** A visual declares no fields: its values are only held to their shapes and sizes. */
function checkProposal(values: JsonRecord) {
  const entries = Object.entries(values);
  if (
    entries.length > maxProposalValues ||
    Buffer.byteLength(JSON.stringify(values)) > maxProposalBytes ||
    !entries.every(([key, value]) => /^[a-zA-Z][a-zA-Z0-9_-]{0,63}$/.test(key) && fitsProposal(value))
  )
    refuse('the values of the visual are out of bounds.');
}

/** The last line of the message carries the same values Pi reads, so the two cannot differ. */
export function dataLine(text: string): unknown {
  const line = text.slice(text.lastIndexOf('\n') + 1);
  if (!line.startsWith(dataMarker)) return;
  try {
    return JSON.parse(line.slice(dataMarker.length));
  } catch {
    return;
  }
}

function isCount(value: unknown) {
  return Number.isSafeInteger(value) && Number(value) >= 0;
}

/** Checks the structured values of an `agent.prompt`. The client is not trusted with any of them. */
export function assertSurfaceSubmission(session: { readOnly: boolean; entries: JsonRecord[] }, payload: JsonRecord) {
  if (session.readOnly) refuse('this session is read-only.');
  const { surface, text, images } = payload;
  if (!isRecord(surface)) refuse('its values are missing.');
  // What the user had been told before sending; surfaceSubmissions.ts compares it with what there is.
  const { submissionId, knownSubmissions = 0, knownRevision = surface.revision, ...data } = surface;
  const { surfaceId, revision, toolCallId, values } = data;
  if (
    Object.keys(data).length !== 4 ||
    !isCount(knownSubmissions) ||
    !isCount(knownRevision) ||
    typeof submissionId !== 'string' ||
    !/^[a-zA-Z0-9_-]{1,64}$/.test(submissionId) ||
    typeof surfaceId !== 'string' ||
    typeof revision !== 'number' ||
    typeof toolCallId !== 'string' ||
    !isRecord(values)
  )
    refuse('its values are malformed.');
  if (images !== undefined) refuse('it cannot carry attachments.');
  // A leading slash would run a command or a prompt template instead of sending a message.
  if (typeof text !== 'string' || text.startsWith('/')) refuse('its message is not a form submission.');
  if (Buffer.byteLength(text) > maxTextBytes || Buffer.byteLength(JSON.stringify(values)) > maxValuesBytes)
    refuse('it is too large.');
  if (!isDeepStrictEqual(dataLine(text), data)) refuse('its message does not show these values.');
  const components = recorded(session.entries, data);
  if (components) checkValues(components, values);
  else checkProposal(values);
}
