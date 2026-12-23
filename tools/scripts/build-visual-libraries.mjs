#!/usr/bin/env node
// Builds the libraries a custom visual may name (visual.libraries) into assets of the app, one classic script each,
// from the exactly pinned npm packages of the root package.json. The app hands their text to the isolated renderer:
// nothing is ever downloaded at run time. Runs after every `pnpm install`; the output is not committed.
//
// Usage: node tools/scripts/build-visual-libraries.mjs
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
export const libraryFolder = join(repoRoot, 'apps', 'pi_frame', 'assets', 'visual_libraries');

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
 * Mermaid's optional ELK layout is left out: it is a quarter of the script, under a copyleft license (EPL or GPL). The
 * default layouts do not use it; a diagram that asks for it fails with this message.
 */
const withoutElk = {
  name: 'without-elk',
  setup({ onResolve, onLoad }) {
    onResolve({ filter: /^elkjs(\/|$)/ }, () => ({ path: 'elkjs', namespace: 'left-out' }));
    onLoad({ filter: /.*/, namespace: 'left-out' }, () => ({
      contents: `export default class { constructor() {
        throw new Error('The ELK layout is not included in PiFrame. Use the default layout.');
      } }`
    }));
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
      plugins: [withoutElk],
      logLevel: 'error'
    });
    const packages = new Map();
    for (const input of Object.keys(result.metafile.inputs)) {
      const found = packageOf(input);
      if (found) packages.set(found.dir, found.name);
    }
    built[name] = { code: (name === 'katex' ? katexStyle() : '') + result.outputFiles[0].text, packages };
  }
  return built;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  mkdirSync(libraryFolder, { recursive: true });
  for (const [name, { code }] of Object.entries(await buildVisualLibraries())) {
    writeFileSync(join(libraryFolder, `${name}.js`), code);
    console.log(`visual library ${name}: ${(Buffer.byteLength(code) / 1024).toFixed(0)} KiB`);
  }
}
