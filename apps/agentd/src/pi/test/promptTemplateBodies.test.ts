import test from 'node:test';
import * as assert from 'node:assert/strict';
import { promptTemplateBody, withPromptTemplateBodies } from '../promptTemplateBodies.js';

// #284: Pi stores a sent prompt template as its body, so the app needs the body to show the template command.

test('a template body drops its frontmatter and is trimmed, as Pi expands it', () => {
  assert.equal(
    promptTemplateBody('﻿---\r\ndescription: Grill a plan\r\n---\r\n\r\n# Grill With Docs\r\n\r\nAsk $ARGUMENTS\r\n'),
    '# Grill With Docs\n\nAsk $ARGUMENTS'
  );
  assert.equal(promptTemplateBody('# No frontmatter\n'), '# No frontmatter\n');
});

test('prompt commands gain their body; other commands and unreadable templates are unchanged', () => {
  const files: Record<string, string> = { '/prompts/grill.md': '---\ndescription: d\n---\nBody of grill' };
  const readFile = (path: string): string => {
    const content = files[path];
    if (content === undefined) throw new Error(`ENOENT: ${path}`);
    return content;
  };
  const skill = { name: 'skill:grill', source: 'skill', sourceInfo: { path: '/skills/grill/SKILL.md' } };
  const missing = { name: 'gone', source: 'prompt', sourceInfo: { path: '/prompts/gone.md' } };
  assert.deepEqual(
    withPromptTemplateBodies(
      [{ name: 'grill', source: 'prompt', sourceInfo: { path: '/prompts/grill.md' } }, skill, missing],
      readFile
    ),
    [
      { name: 'grill', source: 'prompt', sourceInfo: { path: '/prompts/grill.md' }, content: 'Body of grill' },
      skill,
      missing
    ]
  );
});
