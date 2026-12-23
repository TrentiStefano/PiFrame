import * as fs from 'node:fs';
import * as path from 'node:path';
import { surfaceSchema } from '@piframe/pcp-ts';
import { getPiFrameBaseDir } from '../config/config.js';
import { SURFACE_PREFERENCES_FILE } from '../config/surfacePreferences.js';
import { nativeSurfaceExtension } from '../pi/nativeSurfaceExtension.js';
import { surfaceDeclaration } from '../pi/surfaceDeclaration.js';

/** The rendering tools of a side conversation (ADR 0021): native components only, so no custom visual and no script. */
export const SIDE_SURFACE_TOOLS = ['ui_render', 'ui_update', 'ui_examples'];

/** The status under which the side worker names the tools Pi registered; Pi's `get_state` does not list them. */
export const SIDE_TOOLS_STATUS_KEY = 'piframe-side-tools';

type ReportUi = { setStatus: (key: string, text: string) => void };

/** Emitted with the side worker extension. Keep this function self-contained. */
export function sideToolReport(
  pi: {
    on?: (event: 'session_start', handler: (event: object, ctx: { ui: ReportUi }) => void) => void;
    getAllTools?: () => { name: string }[];
  },
  statusKey: string
): void {
  pi.on?.('session_start', (_event, ctx) => {
    ctx.ui.setStatus(statusKey, JSON.stringify((pi.getAllTools?.() ?? []).map((tool) => tool.name)));
  });
}

/**
 * The one extension a side worker loads, with discovery off. It takes no visual tool, no repair and no store of
 * saved edits: its views are read back only from the worker's own in-memory branch. It reads the shared generation
 * preference and writes nothing.
 */
export function ensureSideSurfaceExtension(baseDir = getPiFrameBaseDir()): string {
  const directory = path.join(baseDir, 'runtime');
  fs.mkdirSync(directory, { recursive: true });
  const file = path.join(directory, 'side-surfaces.mjs');
  const preferences = JSON.stringify(path.join(baseDir, SURFACE_PREFERENCES_FILE));
  const source = [
    `import { readFileSync } from 'node:fs';`,
    `const piframeNativeSurface = ${nativeSurfaceExtension.toString()};`,
    `const piframeSurfaceDeclaration = ${surfaceDeclaration.toString()};`,
    `const piframeSideToolReport = ${sideToolReport.toString()};`,
    'const piframeGenerationMode = () => {',
    `  try { return JSON.parse(readFileSync(${preferences}, 'utf8')).generation; } catch { return undefined; }`,
    '};',
    'export default function piframeSideSurfaces(pi) {',
    `  piframeNativeSurface(pi, ${JSON.stringify(surfaceSchema)}, piframeSurfaceDeclaration, piframeGenerationMode);`,
    `  piframeSideToolReport(pi, ${JSON.stringify(SIDE_TOOLS_STATUS_KEY)});`,
    '}',
    ''
  ].join('\n');
  if (!fs.existsSync(file) || fs.readFileSync(file, 'utf8') !== source) {
    const temporary = `${file}.${process.pid}.tmp`;
    fs.writeFileSync(temporary, source, { mode: 0o600 });
    fs.renameSync(temporary, file);
  }
  return file;
}
