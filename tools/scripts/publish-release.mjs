import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { lstat } from 'node:fs/promises';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

async function describe(path) {
  const file = await lstat(path);
  if (!file.isFile() || !file.size) throw new Error(`Empty or invalid release asset: ${path}`);
  const hash = createHash('sha256');
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return { path, size: file.size, digest: `sha256:${hash.digest('hex')}` };
}

// Only the final job has write permission to attach assets. Build jobs supply data, never commands.
export async function publishRelease({ tag, manual, directory, gh }) {
  if (!/^v\d+\.\d+\.\d+$/.test(tag)) throw new Error(`Invalid release tag: ${tag}`);
  const version = tag.slice(1);
  const names = [
    `PiFrame-Setup-${version}-windows-x64.exe`,
    `PiFrame-${version}-macos-x64.dmg`,
    `PiFrame-${version}-macos-arm64.dmg`,
    `PiFrame-${version}-linux-amd64.deb`,
    'piframe-screenshot.png'
  ];
  // Validate the complete set before changing even one asset on a manual rebuild.
  const files = [];
  for (const name of names) files.push({ name, ...(await describe(join(directory, name))) });

  const release = JSON.parse(gh('release', 'view', tag, '--json', 'databaseId,tagName,isDraft'));
  if (release.tagName !== tag || !Number.isSafeInteger(release.databaseId) || (!manual && !release.isDraft)) {
    throw new Error(`Expected ${manual ? 'release' : 'draft release'} ${tag}`);
  }
  gh('release', 'upload', tag, ...files.map((file) => file.path), '--clobber');
  const endpoint = `repos/{owner}/{repo}/releases/${release.databaseId}`;
  const uploaded = JSON.parse(gh('api', endpoint));
  if (uploaded.tag_name !== tag || uploaded.draft !== release.isDraft) {
    throw new Error('Release changed during upload');
  }
  for (const file of files) {
    const asset = uploaded.assets.find((asset) => asset.name === file.name);
    if (asset?.state !== 'uploaded' || asset.size !== file.size || asset.digest !== file.digest) {
      throw new Error(`Missing or mismatched GitHub release asset: ${file.name}`);
    }
  }
  if (uploaded.draft) gh('api', endpoint, '--method', 'PATCH', '-F', 'draft=false');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await publishRelease({
    tag: process.env.RELEASE_TAG,
    manual: process.env.GITHUB_EVENT_NAME === 'workflow_dispatch',
    directory: 'artifacts',
    gh: (...args) => execFileSync('gh', args, { encoding: 'utf8' })
  });
  console.log(`Verified and published assets for ${process.env.RELEASE_TAG}`);
}
