#!/usr/bin/env node
// Builds the libraries a custom visual may name (visual.libraries) into assets of the app, one classic script each,
// from the exactly pinned npm packages of the root package.json. The app hands their text to the isolated renderer:
// nothing is ever downloaded at run time. Runs after every `pnpm install`; the output is not committed.
// The standalone HTML export of a custom visual writes a file from these, so each script gets its licence notices
// beside it, and the scripts the Windows helper puts around a program are copied for the same file.
//
// Usage: node tools/scripts/build-visual-libraries.mjs
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { licenceSections } from './package-licences.mjs';

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
export const libraryFolder = join(repoRoot, 'apps', 'pi_frame', 'assets', 'visual_libraries');

export const hostFolder = join(repoRoot, 'apps', 'pi_frame', 'assets', 'visual_export');
/** What runs around a program, in PiFrame's Windows helper and in an exported file. */
export const hostFiles = ['canvas.html', 'canvas.js', 'document.js'];

/** What each script defines, as the global of the same library on the web. */
const entries = {
  d3: "import * as d3 from 'd3'; globalThis.d3 = d3;",
  chartjs: "import Chart from 'chart.js/auto'; globalThis.Chart = Chart;",
  mermaid: "import mermaid from 'mermaid'; globalThis.mermaid = mermaid;",
  three: "import * as THREE from 'three'; globalThis.THREE = THREE;",
  katex: "import katex from 'katex'; globalThis.katex = katex;"
};
export const libraryNames = Object.keys(entries);

/** The package of a bundled input path, or null for the entry itself. */
function packageOf(input) {
  const marker = 'node_modules/';
  const index = input.lastIndexOf(marker);
  if (index < 0) return null;
  const parts = input.slice(index + marker.length).split('/');
  const name = parts[0].startsWith('@') ? `${parts[0]}/${parts[1]}` : parts[0];
  return { name, dir: resolve(repoRoot, input.slice(0, index + marker.length) + name) };
}

/**
 * KaTeX's style sheet as a script: a constructed style sheet and fonts made from bytes. Neither is a request, so the
 * renderer's policy, which allows no font and no style from anywhere, stays as it is.
 */
function katexStyle() {
  const folder = dirname(createRequire(join(repoRoot, 'package.json')).resolve('katex/dist/katex.min.css'));
  const fonts = [];
  const css = readFileSync(join(folder, 'katex.min.css'), 'utf8').replace(/@font-face\{([^}]*)\}/g, (_, rule) => {
    const value = (property) => new RegExp(`${property}:\\s*([^;]+)`).exec(rule)?.[1].replace(/["']/g, '');
    const file = /url\((fonts\/[\w-]+\.woff2)\)/.exec(rule)?.[1];
    if (!file) throw new Error(`A KaTeX font face has no woff2 file: ${rule}`);
    const bytes = readFileSync(join(folder, file)).toString('base64');
    fonts.push([value('font-family'), value('font-style'), value('font-weight'), bytes]);
    return '';
  });
  return `(() => {
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(${JSON.stringify(css)});
  document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  for (const [family, style, weight, data] of ${JSON.stringify(fonts)}) {
    const bytes = Uint8Array.from(atob(data), (c) => c.charCodeAt(0));
    document.fonts.add(new FontFace(family, bytes, { style, weight }));
  }
})();
`;
}

/**
 * Leaves elkjs out of Mermaid as Mermaid's own tiny build does: it is a quarter of the script, under a copyleft license
 * (EPL or GPL). Without its layouts registered, Mermaid lays such diagrams out with dagre, its fallback.
 */
const withoutElk = {
  name: 'without-elk',
  setup({ onLoad, onEnd }) {
    const registration = '...elkLayoutLoaders()';
    let removed = 0;
    onLoad({ filter: /mermaid[\\/]dist[\\/]chunks[\\/].*\.mjs$/ }, ({ path }) => {
      const contents = readFileSync(path, 'utf8');
      if (!contents.includes(registration)) return undefined;
      removed += 1;
      return { contents: contents.replace(registration, ''), loader: 'js' };
    });
    // A new Mermaid may register them another way.
    onEnd(() => {
      if (removed !== 1) throw new Error(`Mermaid registers its ELK layouts in ${removed} known places, not 1.`);
    });
  }
};

export async function buildVisualLibraries() {
  // esbuild is a devDependency of apps/agentd, so resolve it from there.
  const { build } = createRequire(join(repoRoot, 'apps', 'agentd', 'package.json'))('esbuild');
  const built = {};
  for (const [name, contents] of Object.entries(entries)) {
    const result = await build({
      absWorkingDir: repoRoot,
      stdin: { contents, resolveDir: repoRoot },
      bundle: true,
      format: 'iife',
      platform: 'browser',
      target: 'es2022',
      minify: true,
      charset: 'utf8',
      legalComments: 'inline',
      write: false,
      metafile: true,
      plugins: name === 'mermaid' ? [withoutElk] : [],
      logLevel: 'error'
    });
    const packages = new Map();
    // What is in the script, not everything the bundler read.
    const [{ inputs }] = Object.values(result.metafile.outputs);
    for (const [input, { bytesInOutput }] of Object.entries(inputs)) {
      const found = bytesInOutput > 0 && packageOf(input);
      if (found) packages.set(found.dir, found.name);
    }
    built[name] = { code: (name === 'katex' ? katexStyle() : '') + result.outputFiles[0].text, packages };
  }
  return built;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  mkdirSync(libraryFolder, { recursive: true });
  for (const [name, { code, packages }] of Object.entries(await buildVisualLibraries())) {
    writeFileSync(join(libraryFolder, `${name}.js`), code);
    const found = [...packages].map(([dir, packageName]) => [packageName, dir]);
    writeFileSync(join(libraryFolder, `${name}.LICENSE.txt`), `${licenceSections(found).join('\n\n')}\n`);
    console.log(`visual library ${name}: ${(Buffer.byteLength(code) / 1024).toFixed(0)} KiB`);
  }
  mkdirSync(hostFolder, { recursive: true });
  for (const file of hostFiles) {
    copyFileSync(join(repoRoot, 'apps', 'surface_host_windows', 'web', file), join(hostFolder, file));
  }
}
