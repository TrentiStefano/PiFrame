// The libraries a custom visual may name (#326): built from the pinned npm packages into assets of the app.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { createContext, runInContext } from 'node:vm';
import { buildVisualLibraries, libraryNames } from '../../scripts/build-visual-libraries.mjs';

const read = (path) => readFileSync(new URL(`../../../${path}`, import.meta.url), 'utf8');
const built = await buildVisualLibraries();

test('the build has exactly the libraries of the contract, from exactly pinned packages', () => {
  const schema = JSON.parse(read('packages/pcp-spec/schema/visual.schema.json'));
  const names = schema.properties.visual.properties.libraries.items.anyOf.map((option) => option.const);
  assert.deepEqual([...libraryNames], names);
  assert.deepEqual(Object.keys(built), names);
  const { devDependencies } = JSON.parse(read('package.json'));
  for (const name of ['d3', 'chart.js', 'mermaid', 'three', 'katex'])
    assert.match(devDependencies[name], /^\d+\.\d+\.\d+$/, name);
});

test('d3, Chart.js and Three.js load where there is no document, as in a canvas worker', () => {
  for (const [name, global] of [
    ['d3', 'd3'],
    ['chartjs', 'Chart'],
    ['three', 'THREE']
  ]) {
    const scope = createContext({ console, setTimeout, clearTimeout });
    runInContext('var self = globalThis;', scope);
    runInContext(built[name].code, scope, { timeout: 30_000 });
    assert.ok(runInContext(`typeof ${global}`, scope) !== 'undefined', name);
  }
});

test('KaTeX carries its fonts and styles as data, so nothing is fetched', () => {
  const { code } = built.katex;
  assert.doesNotMatch(code, /url\(\s*["']?(?!data:)/);
  assert.doesNotMatch(code, /@font-face/);
  for (const family of ['KaTeX_Main', 'KaTeX_Math', 'KaTeX_Size4']) assert.ok(code.includes(family), family);
});

test('each build names the packages it holds, for the notices', () => {
  const holds = (library, name) => [...built[library].packages.values()].includes(name);
  assert.ok(holds('d3', 'd3-scale'));
  assert.ok(holds('mermaid', 'dompurify'));
  assert.ok(holds('chartjs', '@kurkle/color'));
});

test('Mermaid comes without its copyleft ELK layout, and says so when asked for it', () => {
  assert.deepEqual(
    [...built.mermaid.packages.values()].filter((name) => /elk/.test(name)),
    []
  );
  assert.ok(built.mermaid.code.includes('The ELK layout is not included in PiFrame.'));
});

test('pnpm install builds them, so no path to a release can miss the step', () => {
  assert.equal(JSON.parse(read('package.json')).scripts.postinstall, 'node tools/scripts/build-visual-libraries.mjs');
});
