// The licence notices of bundled npm packages, for THIRD_PARTY_NOTICES.md and for the files the app writes itself
// (the standalone HTML export of a custom visual).
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';

function licenseText(packageDir) {
  const file = readdirSync(packageDir).find((entry) => /^(licen[cs]e|copying)(\.(md|txt))?$/i.test(entry));
  return file ? readFileSync(join(packageDir, file), 'utf8').replace(/\r\n/g, '\n').trim() : null;
}

/** One section per package and version, by name, from `[name, directory]` pairs. */
export function licenceSections(found) {
  const sections = [...found]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([name, dir]) => {
      const manifest = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'));
      const text = licenseText(dir);
      if (!text) throw new Error(`No license file found for ${name} in ${dir}`);
      const homepage = manifest.homepage ? ` (${manifest.homepage})` : '';
      // The Eclipse license asks a distributor to say where the source is.
      const repository = manifest.repository?.url ?? manifest.repository;
      const source = /^EPL/.test(manifest.license) ? `\nSource of this version: ${repository}` : '';
      return `### ${name} ${manifest.version}\n\nLicense: ${manifest.license ?? 'see the text below'}${homepage}${source}\n\n\`\`\`text\n${text}\n\`\`\``;
    });
  // Two copies of one version read the same.
  return [...new Set(sections)];
}
