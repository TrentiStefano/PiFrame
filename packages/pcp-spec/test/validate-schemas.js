const fs = require('fs');
const path = require('path');
const Ajv2020 = require('ajv/dist/2020');
const addFormats = require('ajv-formats');

const ajv = new Ajv2020({ strict: true, allErrors: true });
addFormats(ajv);

const schemaDir = path.resolve(__dirname, '../schema');
const fixturesDir = path.resolve(__dirname, '../fixtures/pcp');

const schemaFiles = fs.readdirSync(schemaDir).filter((f) => f.endsWith('.schema.json'));
const validators = {};

for (const sf of schemaFiles) {
  const schema = JSON.parse(fs.readFileSync(path.join(schemaDir, sf), 'utf8'));
  const kind = sf.replace('.schema.json', '');
  validators[kind] = ajv.compile(schema);
  console.log(`Compiled schema for kind: ${kind}`);
}

const fixtureFiles = fs.readdirSync(fixturesDir).filter((f) => f.endsWith('.json'));
let passed = 0;
let failed = 0;

for (const ff of fixtureFiles) {
  const fullPath = path.join(fixturesDir, ff);
  const data = JSON.parse(fs.readFileSync(fullPath, 'utf8'));
  const isInvalidFixture = ff.includes('.invalid.');
  const kind = ff.split('.')[0];

  const validate = validators[kind] || validators.envelope;
  if (!validate) {
    console.error(`No validator found for fixture: ${ff}`);
    failed++;
    continue;
  }

  const valid = validate(data);

  if (isInvalidFixture) {
    if (valid) {
      console.error(`[FAIL] Expected ${ff} to be INVALID, but schema passed!`);
      failed++;
    } else {
      console.log(`[PASS] ${ff} correctly failed validation as expected.`);
      passed++;
    }
  } else {
    if (!valid) {
      console.error(`[FAIL] Expected ${ff} to be VALID, but failed:`, validate.errors);
      failed++;
    } else {
      console.log(`[PASS] ${ff} passed validation.`);
      passed++;
    }
  }
}

const surfaces = JSON.parse(fs.readFileSync(path.resolve(fixturesDir, '../surfaces.json'), 'utf8'));
const assert = require('node:assert/strict');
assert.equal(validators.surface(surfaces.valid), true);
assert.equal(validators.surface(surfaces.incompatible), false);
assert.equal(validators.surface(surfaces.review), true);
// Unsafe paths are refused by the schema itself, before either validator's tree checks.
const unsafePath = surfaces.rejectedReviews.filter(({ component }) => component.component === 'FileReference');
for (const { reason, component } of unsafePath) {
  const surface = structuredClone(surfaces.review);
  surface.message.createSurface.components = [component];
  assert.equal(validators.surface(surface), false, reason);
}
passed += 3 + unsafePath.length;
assert.equal(validators.surface(surfaces.diagrams), true);
const diagramWith = (component) => {
  const surface = structuredClone(surfaces.diagrams);
  surface.message.createSurface.components = [component];
  return surface;
};
// Bounds the schema holds by itself. References between nodes and groups are each validator's tree check.
const flow = surfaces.diagrams.message.createSurface.components[1];
const source = surfaces.diagrams.message.createSurface.components[3];
const oversized = {
  nodes: { ...flow, nodes: Array.from({ length: 61 }, (_, i) => ({ ...flow.nodes[0], id: 'n' + i })) },
  edges: { ...flow, edges: Array.from({ length: 121 }, () => flow.edges[0]) },
  source: { ...source, source: 'flowchart LR\n' + 'A-->B\n'.repeat(1400) }
};
for (const [name, component] of Object.entries(oversized)) {
  assert.equal(validators.surface(diagramWith({ ...component, id: 'root' })), false, name);
}
passed += 1 + Object.keys(oversized).length;

console.log(`\nValidation complete: ${passed} passed, ${failed} failed.`);
if (failed > 0) {
  process.exit(1);
}
