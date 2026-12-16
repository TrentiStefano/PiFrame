import * as fs from 'node:fs';

/** A command as Pi's `get_commands` lists it. */
export interface PiCommand {
  name?: string;
  source?: string;
  sourceInfo?: { path?: unknown };
  [key: string]: unknown;
}

/**
 * The body Pi sends to the model for a prompt template file, as Pi's own `parseFrontmatter` reads it: newlines
 * normalised, a leading byte-order mark dropped, and, when the file opens with `---` frontmatter, the text after
 * it, trimmed.
 */
export function promptTemplateBody(raw: string): string {
  const normalized = raw.replace(/^﻿/, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  if (!normalized.startsWith('---')) return normalized;
  const end = normalized.indexOf('\n---', 3);
  return end === -1 ? normalized : normalized.slice(end + 4).trim();
}

/**
 * Pi lists prompt templates without their text, but stores a sent template as its expanded body. Each prompt
 * command gains `content`, its body, so the app can show such a message as the template command it came from.
 * A template whose file cannot be read is listed unchanged.
 */
export function withPromptTemplateBodies(
  commands: PiCommand[],
  readFile: (path: string) => string = (path) => fs.readFileSync(path, 'utf8')
): PiCommand[] {
  return commands.map((command) => {
    const path = command.sourceInfo?.path;
    if (command.source !== 'prompt' || typeof path !== 'string' || path.length === 0) return command;
    try {
      return { ...command, content: promptTemplateBody(readFile(path)) };
    } catch {
      return command;
    }
  });
}
