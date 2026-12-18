import test from 'node:test';
import assert from 'node:assert/strict';
import { checkPrBody } from '../src/pr-body.mjs';

/** A complete body, as the PR template asks for it. Each test replaces one part of it. */
const COMPLETE = `## Closes

Closes #81 (spec #80).

## Summary

Adds the PR template and the body check.

## Evidence

- Before: \`pnpm run pr\` opened a PR with \`--fill\`.
- After: the check refuses a body without Merge Danger (see the attached output).

## Merge Danger

- **Door:** two-way
- **Blast Radius:** workflow

## Guardrail changes

none
`;

const replaceSection = (body, heading, content) =>
  body.replace(new RegExp(`(## ${heading}\\n)[\\s\\S]*?(?=\\n## |$)`), `$1\n${content}\n`);

const problemsOf = (body) => checkPrBody(body).problems;

test('a complete body passes with no problems', () => {
  assert.deepEqual(checkPrBody(COMPLETE), { ok: true, problems: [] });
});

test('a body without any image passes: screenshots are not required', () => {
  assert.equal(COMPLETE.includes('!['), false);
  assert.equal(checkPrBody(COMPLETE).ok, true);
});

test('a body with no linked issue is refused', () => {
  const body = replaceSection(COMPLETE, 'Closes', 'Adds the template.');
  assert.equal(checkPrBody(body).ok, false);
  assert.match(problemsOf(body).join('\n'), /Closes.*issue/);
});

test('a linked issue given as a URL counts', () => {
  const body = replaceSection(COMPLETE, 'Closes', 'https://github.com/TrentiStefano/PiFrame/issues/81');
  assert.equal(checkPrBody(body).ok, true);
});

test('a missing Closes section is refused', () => {
  const body = COMPLETE.replace(/## Closes\n[\s\S]*?(?=## Summary)/, '');
  assert.match(problemsOf(body).join('\n'), /Closes/);
});

test('an empty Summary is refused', () => {
  const body = replaceSection(COMPLETE, 'Summary', '');
  assert.match(problemsOf(body).join('\n'), /Summary is empty/);
});

test('an empty Evidence is refused', () => {
  const body = replaceSection(COMPLETE, 'Evidence', '<!-- hint only -->');
  assert.match(problemsOf(body).join('\n'), /Evidence is empty/);
});

test('a missing Merge Danger section is refused', () => {
  const body = COMPLETE.replace(/## Merge Danger\n[\s\S]*?(?=## Guardrail)/, '');
  assert.match(problemsOf(body).join('\n'), /Merge Danger/);
});

test('Merge Danger without Door is refused', () => {
  const body = COMPLETE.replace('- **Door:** two-way\n', '');
  assert.match(problemsOf(body).join('\n'), /Door/);
});

test('Door must say one-way or two-way', () => {
  const body = COMPLETE.replace('**Door:** two-way', '**Door:** sometimes');
  assert.match(problemsOf(body).join('\n'), /Door/);
});

test('Merge Danger without Blast Radius is refused', () => {
  const body = COMPLETE.replace('- **Blast Radius:** workflow\n', '');
  assert.match(problemsOf(body).join('\n'), /Blast Radius/);
});

test('Blast Radius must be one word', () => {
  const body = COMPLETE.replace('**Blast Radius:** workflow', '**Blast Radius:** the whole app and the daemon');
  assert.match(problemsOf(body).join('\n'), /Blast Radius/);
});

test('Guardrail changes: none passes, a description passes, empty is refused', () => {
  assert.equal(checkPrBody(COMPLETE).ok, true);
  const described = replaceSection(
    COMPLETE,
    'Guardrail changes',
    'Raises nothing; adds a PR body check to approval paths.'
  );
  assert.equal(checkPrBody(described).ok, true);
  const empty = replaceSection(COMPLETE, 'Guardrail changes', '');
  assert.match(problemsOf(empty).join('\n'), /Guardrail changes/);
});

test('Guardrail changes: None (any case, with a full stop) counts as none', () => {
  const body = replaceSection(COMPLETE, 'Guardrail changes', 'None.');
  assert.equal(checkPrBody(body).ok, true);
});

test('a leftover placeholder is refused', () => {
  const body = COMPLETE.replace('Adds the PR template and the body check.', 'TODO: describe the change');
  assert.match(problemsOf(body).join('\n'), /placeholder/);
  const angle = COMPLETE.replace('**Blast Radius:** workflow', '**Blast Radius:** <one word>');
  assert.match(problemsOf(angle).join('\n'), /placeholder/);
});

test('HTML comments (the template hints) are not content: a body with only hints fails every section', () => {
  const hintsOnly = `## Closes

<!-- Link the spec and tickets. -->

## Summary

<!-- What changes and why. -->

## Evidence

<!-- Before and after. -->

## Merge Danger

<!-- **Door:** one-way or two-way -->

## Guardrail changes

<!-- none, or describe the change. -->
`;
  const problems = problemsOf(hintsOnly).join('\n');
  assert.match(problems, /Closes/);
  assert.match(problems, /Summary is empty/);
  assert.match(problems, /Evidence is empty/);
  assert.match(problems, /Door/);
  assert.match(problems, /Guardrail changes/);
});

test('a heading inside a code fence is not a section', () => {
  const body = replaceSection(COMPLETE, 'Summary', '```md\n## Evidence\n```\n\nReal summary.');
  assert.equal(checkPrBody(body).ok, true);
});

test('CRLF bodies are read the same as LF bodies', () => {
  assert.deepEqual(checkPrBody(COMPLETE.replace(/\n/g, '\r\n')), checkPrBody(COMPLETE));
});

test('every missing part is named, not just the first', () => {
  const problems = problemsOf('## Summary\n\n## Evidence\n\n');
  assert.ok(problems.length >= 4, problems.join('\n'));
});

test('a Summary or Evidence of a few words is too short to review', () => {
  const summary = replaceSection(COMPLETE, 'Summary', 'Fix it.');
  assert.match(problemsOf(summary).join('\n'), /Summary is too short/);
  const evidence = replaceSection(COMPLETE, 'Evidence', 'See above.');
  assert.match(problemsOf(evidence).join('\n'), /Evidence is too short/);
});

test('Door is exactly one-way or two-way, and may be followed by an explanation', () => {
  const wrong = COMPLETE.replace('**Door:** two-way', '**Door:** one-wayish');
  assert.match(problemsOf(wrong).join('\n'), /Door/);
  const explained = COMPLETE.replace('**Door:** two-way', '**Door:** two-way (a revert restores the old behaviour)');
  assert.equal(checkPrBody(explained).ok, true);
  const dashed = COMPLETE.replace('**Door:** two-way', '**Door:** one-way — cannot be undone by a revert');
  assert.equal(checkPrBody(dashed).ok, true);
});

test('Blast Radius is a real word or phrase, not a single character', () => {
  const letter = COMPLETE.replace('**Blast Radius:** workflow', '**Blast Radius:** a');
  assert.match(problemsOf(letter).join('\n'), /Blast Radius/);
  const short = COMPLETE.replace('**Blast Radius:** workflow', '**Blast Radius:** ui');
  assert.equal(checkPrBody(short).ok, true);
});

test('Guardrail changes must be none or a short sentence, not a fragment', () => {
  const fragment = replaceSection(COMPLETE, 'Guardrail changes', 'Yes.');
  assert.match(problemsOf(fragment).join('\n'), /Guardrail changes is too short/);
});

test('a mention of TODO in the text is not a placeholder', () => {
  const mention = COMPLETE.replace(
    'Adds the PR template and the body check.',
    'Removes the TODO list from the sidebar.'
  );
  assert.equal(checkPrBody(mention).ok, true);
});

test('the template placeholder hints left in the body are refused', () => {
  const hint = COMPLETE.replace('**Door:** two-way', '**Door:** <one-way or two-way>');
  assert.match(problemsOf(hint).join('\n'), /placeholder/);
});

test('a line that starts with a leftover TODO marker is refused', () => {
  const marker = COMPLETE.replace('Adds the PR template and the body check.', 'TODO: describe the change');
  assert.match(problemsOf(marker).join('\n'), /placeholder/);
});

test('a local absolute path is refused: it exposes the author machine and helps no reader', () => {
  for (const path of [
    String.raw`C:\Users\someone\Pictures\Screenshot 2026-11-24.png`,
    'D:/Work/PiFrame/apps/agentd/src/main.ts',
    '/Users/someone/Desktop/log.txt',
    '/home/someone/.pi/agent/sessions/a.jsonl'
  ]) {
    const leaked = COMPLETE.replace('(see the attached output)', `(see \`${path}\`)`);
    assert.match(problemsOf(leaked).join('\n'), /Local path/, path);
  }
});

test('a local path inside a code fence is refused too: the body is public either way', () => {
  const log = String.raw`C:\Users\someone\verify.log`;
  const fenced = COMPLETE.replace('(see the attached output).', `(output below).\n\n\`\`\`\n${log}\n\`\`\``);
  assert.match(problemsOf(fenced).join('\n'), /Local path/);
});

test('repository-relative paths, home-relative paths and URLs are not local paths', () => {
  const fine = COMPLETE.replace(
    'Adds the PR template and the body check.',
    'Adds the check in `tools/guardrails/src/pr-body.mjs`, keeps `~/.piframe-dev`, see https://github.com/x/y/pull/1.'
  );
  assert.equal(checkPrBody(fine).ok, true);
});

const release = {
  author: { login: 'app/github-actions', is_bot: true },
  isCrossRepository: false,
  headRefName: 'release-please--branches--main--components--piframe-monorepo',
  baseRefName: 'main'
};

const notes = `## [1.7.0](https://github.com/TrentiStefano/PiFrame/compare/v1.6.0...v1.7.0) (2026-12-18)

### Features

* Improve transcript scrolling (#301)
`;

test('Release Please can submit generated notes without the manual review sections', () => {
  assert.deepEqual(checkPrBody(notes, release), { ok: true, problems: [] });
});

test('release notes alone cannot opt a local body, fork or different PR into the release format', () => {
  for (const metadata of [
    undefined,
    { ...release, author: { login: 'octocat', is_bot: false } },
    { ...release, author: { login: 'app/dependabot', is_bot: true } },
    { ...release, author: { login: 'app/github-actions', is_bot: false } },
    { ...release, isCrossRepository: true },
    { ...release, isCrossRepository: undefined },
    { ...release, headRefName: release.headRefName + '-copy' },
    { ...release, baseRefName: 'other' }
  ]) {
    assert.deepEqual(checkPrBody(notes, metadata), checkPrBody(notes));
  }
  assert.equal(checkPrBody(notes).ok, false);
});

test('release notes require a version and changes, and still reject placeholders and local paths', () => {
  for (const body of ['', '## Release\n* Change', '## 1.7.0\n', notes + 'TODO: explain', notes + '/home/dev/app']) {
    assert.equal(checkPrBody(body, release).ok, false);
  }
  assert.equal(checkPrBody(COMPLETE, release).ok, true);
});
