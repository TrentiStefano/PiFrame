#!/usr/bin/env node
/**
 * PR-body check adapter: reads a pull request body and asks `checkPrBody` (tools/guardrails/src/pr-body.mjs) for the
 * verdict. Exits 1 and names each missing part when the body is incomplete. See docs/pr-verification.md#pr-body-check.
 *
 *   node tools/scripts/check-pr-body.mjs --file body.md     a body on disk
 *   node tools/scripts/check-pr-body.mjs --pr 81            the body of a pull request, read with `gh` (GH_TOKEN, GH_REPO)
 *
 * `.github/workflows/pr-body.yml` runs it with `--pr` on every pull-request event; `pnpm run pr` checks the body it is
 * given before it creates the pull request, through the same checkPrBody.
 */
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { checkPrBody } from '../guardrails/src/index.mjs';

function argValue(name) {
  const i = process.argv.indexOf(name);
  return i === -1 ? undefined : process.argv[i + 1];
}

function readPullRequest(number) {
  const fields = 'body,author,isCrossRepository,baseRefName,headRefName';
  const json = execFileSync('gh', ['pr', 'view', number, '--json', fields], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'inherit']
  });
  return JSON.parse(json);
}

const file = argValue('--file');
const pr = argValue('--pr');
if (!file === !pr) {
  console.error('Usage: check-pr-body.mjs (--file <body.md> | --pr <number>)');
  process.exit(2);
}

const pull = pr ? readPullRequest(pr) : undefined;
const { ok, problems } = pull ? checkPrBody(pull.body, pull) : checkPrBody(readFileSync(file, 'utf8'));
if (ok) {
  console.log('✔ The pull request body passes the PR body check.');
  process.exit(0);
}
console.error('✖ The pull request body is incomplete:');
for (const problem of problems) console.error(`  - ${problem}`);
console.error('Fill in .github/pull_request_template.md (every section) and check again.');
process.exit(1);
