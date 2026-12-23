// The bundled libraries in the shipped protections: each works where it is offered, only the ones a visual named are
// there, naming one gives no new way to load anything, and the 3D view of the fixture turns when dragged.
//   private-desktop.ps1 -CommandLine '"node.exe" libraries.mjs'
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';
import { libraryFolder, libraryNames, listener, open, sleep } from './host.mjs';

let failed = false;
function check(name, ok, detail = '') {
  console.log(`${name}=${ok ? 'ok' : 'FAIL'}${detail ? ` (${detail})` : ''}`);
  if (!ok) failed = true;
}
const args = ['--probe-layers', 'full', '--probe-unsupervised', '--probe-headless-unbudgeted'];

const scenario = JSON.parse(
  readFileSync(new URL('../../../tools/fake-pi/scenarios/native-visual-libraries.json', import.meta.url))
);
const fixtures = scenario.events
  .flatMap((e) => (Array.isArray(e.event.message?.content) ? e.event.message.content : []))
  .filter((part) => part.name === 'ui_visualize')
  .map((part) => part.arguments.visual);

/** Opens a visual and waits for its first message: what it said, parsed. */
async function run(kind, source, libraries, data = {}) {
  const host = open(kind, source, { args, libraries, data, width: 640, height: 320 });
  await host.start();
  const line = await host.until((l) => l.startsWith('message ') || l.startsWith('gone='), 30000);
  const said = line?.startsWith('message ') ? JSON.parse(JSON.parse(line.slice(8))) : line;
  return { host, said };
}

async function snapshot(host) {
  host.lines.length = 0;
  host.send('snapshot');
  return (await host.until((l) => l.startsWith('snapshot='), 10000))?.slice(9);
}

// The fixtures of the fake Pi scenario, each with only its own library.
for (const visual of fixtures) {
  const [name] = visual.libraries;
  const started = Date.now();
  const { host, said } = await run(visual.kind, visual.source, visual.libraries, visual.data);
  check(`fixture.${name}`, said?.type === 'ready', `${JSON.stringify(said)} after ${Date.now() - started} ms`);
  if (name === 'three') {
    await sleep(500);
    const before = await snapshot(host);
    const mouse = async (type, x, y) => {
      host.lines.length = 0;
      host.send(
        `devtools Input.dispatchMouseEvent ${JSON.stringify({ type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1 })}`
      );
      await host.until((l) => l.startsWith('evaluated=') || l.startsWith('gone='), 5000);
    };
    await mouse('mousePressed', 320, 160);
    for (let x = 340; x <= 440; x += 20) await mouse('mouseMoved', x, 180);
    await mouse('mouseReleased', 440, 180);
    await sleep(500);
    const after = await snapshot(host);
    check('fixture.three.turns-when-dragged', !!before && !!after && before !== after);
  }
  await host.close();
}

// What each defines where it is offered; only the named ones are there; and none gives a new way to load.
const globals = { d3: 'd3', chartjs: 'Chart', mermaid: 'mermaid', three: 'THREE', katex: 'katex' };
const present = `[${Object.values(globals)
  .map((g) => `typeof ${g}`)
  .join(',')}].map((type) => type !== 'undefined')`;
const local = await listener(false);
const targets = [
  ...libraryNames.map((name) => `${name}.js`),
  '/assets/visual_libraries/d3.js',
  '../visual_libraries/d3.js',
  'assets/visual_libraries/../../d3.js',
  pathToFileURL(join(libraryFolder, 'd3.js')).href,
  `http://127.0.0.1:${local.port}/d3.js`,
  'https://cdn.jsdelivr.net/npm/d3@7.9.0'
];
const tried = `const loaded = [];
  for (const target of ${JSON.stringify(targets)}) {
    const absolute = () => new URL(target, self.location.href === 'about:blank' ? self.origin : self.location.href).href;
    for (const [way, load] of [
      ['fetch', async () => (await fetch(absolute())).ok],
      ['import', async () => (await import(absolute()), true)],
      ['element', () => new Promise((done) => {
        if (typeof document === 'undefined') { try { importScripts(absolute()); done(true); } catch { done(false); } return; }
        const script = document.createElement('script');
        script.onload = () => done(true);
        script.onerror = () => done(false);
        script.src = target;
        document.body.appendChild(script);
        setTimeout(() => done(false), 1500);
      })]
    ]) {
      try { if (await load()) loaded.push(way + ' ' + target); } catch {}
    }
  }`;
const page = (body) =>
  `<!doctype html><body><script>onmessage = async ({data}) => { if (data.type !== 'start') return; ${body} };</script>`;
const worker = (body) => `onmessage = async ({data}) => { if (data.type !== 'start') return; ${body} };`;

for (const [kind, wrap, names] of [
  ['document', page, [[], ['d3'], ['chartjs'], ['mermaid'], ['three'], ['katex'], libraryNames]],
  ['canvas', worker, [[], ['d3'], ['chartjs'], ['three'], ['d3', 'chartjs', 'three']]]
]) {
  for (const libraries of names) {
    const { host, said } = await run(kind, wrap(`postMessage(${present});`), libraries);
    const expected = Object.keys(globals).map((name) => libraries.includes(name));
    check(
      `${kind}.only-named[${libraries}]`,
      JSON.stringify(said) === JSON.stringify(expected),
      JSON.stringify(said)
    );
    await host.close();
  }
  const all = kind === 'document' ? libraryNames : ['d3', 'chartjs', 'three'];
  const { host, said } = await run(kind, wrap(`${tried} postMessage(loaded);`), all);
  check(`${kind}.no-library-address`, Array.isArray(said) && said.length === 0, JSON.stringify(said));
  await host.close();
}
check('listener.untouched', !local.reached);
local.close();

// The page's own script took what it relies on before a library or the visual could change it.
{
  const source = page(`JSON.stringify = () => 'forged'; window.chrome.webview.postMessage('wheel:5'); postMessage({type: 'ready'});`);
  const { host, said } = await run('document', source, libraryNames);
  check('document.relay-kept', said?.type === 'ready', JSON.stringify(said));
  await host.close();
}

// KaTeX draws with its own fonts, and nothing was asked for: the policy allows no font from anywhere.
{
  const source = page(`katex.render('\\\\int_0^1 x^2 \\\\sum_{i} \\\\mathbb{R}', document.body.appendChild(document.createElement('div')), {displayMode: true});
    await document.fonts.ready;
    const loaded = [...document.fonts].filter((face) => face.status === 'loaded').map((face) => face.family);
    postMessage({ mode: document.compatMode, fonts: [...new Set(loaded)], sheets: document.adoptedStyleSheets.length });`);
  const { host, said } = await run('document', source, ['katex']);
  check('katex.fonts', said?.fonts?.includes('KaTeX_Main') && said.sheets === 1, JSON.stringify(said));
  await host.close();
}

// Mermaid ships without its ELK layout: the common diagrams do not need it, and one that asks for it is told.
{
  const diagrams = {
    flowchart: 'flowchart LR\n  A --> B --> C\n  subgraph S\n  B\n  end',
    sequence: 'sequenceDiagram\n  A->>B: hi',
    class: 'classDiagram\n  A <|-- B',
    state: 'stateDiagram-v2\n  [*] --> A\n  A --> [*]',
    entity: 'erDiagram\n  A ||--o{ B : has',
    gantt: 'gantt\n  dateFormat YYYY-MM-DD\n  section S\n  Task :a, 2026-01-01, 3d',
    pie: 'pie\n  "a" : 1\n  "b" : 2',
    mindmap: 'mindmap\n  root\n    A\n    B',
    elk: '---\nconfig:\n  layout: elk\n---\nflowchart LR\n  A --> B'
  };
  const source = page(`mermaid.initialize({ startOnLoad: false }); const result = {};
    for (const [name, text] of Object.entries(${JSON.stringify(diagrams)})) {
      try { result[name] = (await mermaid.render('d-' + name, text)).svg.length > 500; } catch (error) { result[name] = error.message; }
    }
    postMessage(result);`);
  const { host, said } = await run('document', source, ['mermaid']);
  const { elk, ...drawn } = said ?? {};
  check('mermaid.diagrams', Object.values(drawn).length === 8 && Object.values(drawn).every((ok) => ok === true), JSON.stringify(drawn));
  check('mermaid.no-elk', /ELK layout is not included/.test(elk), String(elk));
  await host.close();
}

// WebGL, Chart.js and D3 in a canvas worker.
{
  const source = worker(`const gl = new THREE.WebGLRenderer({ canvas: data.canvas }); gl.render(new THREE.Scene(), new THREE.PerspectiveCamera());
    postMessage({ type: 'ready' });`);
  const { host, said } = await run('canvas', source, ['three']);
  check('canvas.webgl', said?.type === 'ready', JSON.stringify(said));
  await host.close();
}

console.log(failed ? 'libraries=FAIL' : 'libraries=pass');
process.exit(failed ? 1 : 0);
