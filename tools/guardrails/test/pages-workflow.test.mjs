import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

// The site is uploaded in one job and deployed in another, as in GitHub's Pages template. In one job, deploy-pages
// can ask for the artifact before GitHub lists it ("No artifacts named github-pages"), and a re-run of the failed
// job uploads a second artifact, so the deploy then fails with "Multiple artifacts named github-pages".
const WORKFLOW = '.github/workflows/deploy-pages.yml';

/** The workflow's jobs as name → text, read from the two-space indented keys under `jobs:`. */
function jobs(text) {
  const body = text.slice(text.search(/^jobs:\s*$/m));
  const result = new Map();
  const parts = body.split(/^ {2}([A-Za-z0-9_-]+):\s*$/m).slice(1);
  for (let i = 0; i < parts.length; i += 2) result.set(parts[i], parts[i + 1]);
  return result;
}

test(`${WORKFLOW} uploads the site and deploys it in separate jobs`, () => {
  const text = readFileSync(fileURLToPath(new URL(`../../../${WORKFLOW}`, import.meta.url)), 'utf8');
  const all = jobs(text);
  const uploader = [...all].find(([, job]) => job.includes('actions/upload-pages-artifact@'));
  const deployer = [...all].find(([, job]) => job.includes('actions/deploy-pages@'));
  assert.ok(uploader, 'no job uploads the site with actions/upload-pages-artifact');
  assert.ok(deployer, 'no job deploys the site with actions/deploy-pages');
  assert.notEqual(uploader[0], deployer[0], 'the upload and the deploy run in the same job');
  assert.match(
    deployer[1],
    new RegExp(`^ {4}needs:\\s*\\[?\\s*${uploader[0]}\\b`, 'm'),
    'the deploy job must need the upload job'
  );
});
