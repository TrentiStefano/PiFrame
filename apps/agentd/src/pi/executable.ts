import * as fs from 'node:fs';
import * as path from 'node:path';
import { getAugmentedPath } from './env.js';

export interface PiLaunchCommand {
  file: string;
  args: string[];
  /** Folder of the Node that runs Pi, put first on the child's PATH (see `getAugmentedEnv`). */
  pathPrefix?: string;
}

function isFile(candidate: string): boolean {
  try {
    return fs.statSync(candidate).isFile();
  } catch {
    return false;
  }
}

/** The global npm prefix of a file installed under `<prefix>/node_modules` or `<prefix>/lib/node_modules`. */
function npmPrefixDirs(file: string): string[] {
  const parts = path.resolve(file).split(path.sep);
  const index = parts.indexOf('node_modules');
  if (index <= 0) return [];
  const prefix = parts.slice(0, index).join(path.sep) || path.sep;
  // Windows keeps node.exe in the prefix; Unix keeps bin/node beside lib/.
  return [prefix, path.join(prefix, '..', 'bin')];
}

/**
 * The Node that Pi's own launcher runs on, so Pi, its packages and npm use the Node that Pi was installed with
 * (#173): a Node beside the launcher or in its npm prefix (as the npm shims do), then the first `node` on PATH,
 * and only then the daemon's own (bundled) Node.
 */
export function resolvePiNode(
  piExecutablePath: string,
  options: { platform?: NodeJS.Platform; pathEnv?: string } = {}
): string {
  const nodeName = (options.platform ?? process.platform) === 'win32' ? 'node.exe' : 'node';
  const dirs = [path.dirname(piExecutablePath), ...npmPrefixDirs(piExecutablePath)];
  try {
    const real = fs.realpathSync(piExecutablePath);
    dirs.push(path.dirname(real), ...npmPrefixDirs(real));
  } catch {}
  dirs.push(...(options.pathEnv ?? getAugmentedPath()).split(path.delimiter).filter(Boolean));
  for (const dir of dirs) {
    const candidate = path.join(dir, nodeName);
    if (isFile(candidate)) return candidate;
  }
  return process.execPath;
}

function nodeLaunch(node: string, args: string[]): PiLaunchCommand {
  return { file: node, args, pathPrefix: path.dirname(node) };
}

export function resolveNpmLaunch(
  piExecutablePath: string,
  args: string[],
  node = resolvePiNode(piExecutablePath)
): PiLaunchCommand {
  const directories = [path.dirname(piExecutablePath), ...getAugmentedPath().split(path.delimiter)];
  for (const directory of directories) {
    const cli = path.join(directory, 'node_modules', 'npm', 'bin', 'npm-cli.js');
    if (fs.existsSync(cli)) {
      return nodeLaunch(node, [cli, ...args]);
    }
    if (process.platform !== 'win32') {
      const executable = path.join(directory, 'npm');
      if (fs.existsSync(executable)) return { file: executable, args: [...args], pathPrefix: path.dirname(node) };
    }
  }
  throw new Error('npm was not found beside Pi or on PATH. Install npm to check package updates.');
}

/** Resolve Node entrypoints and Windows npm shims without invoking a shell. */
export function resolvePiLaunch(
  executablePath: string,
  args: string[] = [],
  platform = process.platform,
  node = resolvePiNode(executablePath, { platform })
): PiLaunchCommand {
  const extension = path.extname(executablePath).toLowerCase();
  if (['.js', '.cjs', '.mjs'].includes(extension)) {
    return nodeLaunch(node, [executablePath, ...args]);
  }

  if (platform === 'win32' && ['.cmd', '.bat'].includes(extension)) {
    // 1. Check for adjacent launcher (e.g. ~/.pi/agent/bin/pi-launcher.js)
    const adjacentLauncher = path.join(path.dirname(executablePath), 'pi-launcher.js');
    if (fs.existsSync(adjacentLauncher)) {
      return nodeLaunch(node, [adjacentLauncher, ...args]);
    }

    // 2. Check for npm package dist bundle
    const adjacentCli = path.join(
      path.dirname(executablePath),
      'node_modules',
      '@earendil-works',
      'pi-coding-agent',
      'dist',
      'bundle',
      'cli.js'
    );
    if (fs.existsSync(adjacentCli)) {
      return nodeLaunch(node, [adjacentCli, ...args]);
    }

    // 3. Parse shim script to extract target node script
    try {
      const content = fs.readFileSync(executablePath, 'utf8');
      const match = content.match(/node(?:\.exe)?\s+["']?([^"'\r\n]+\.c?js)["']?/i);
      if (match && match[1]) {
        let resolved = match[1].replace(/%~dp0/gi, path.dirname(executablePath) + path.sep);
        resolved = path.resolve(path.dirname(executablePath), resolved);
        if (fs.existsSync(resolved)) {
          return nodeLaunch(node, [resolved, ...args]);
        }
      }
    } catch {}

    // 4. Fallback for Windows .cmd/.bat: wrap via cmd.exe to avoid libuv spawn EINVAL
    const comSpec = process.env.ComSpec || 'cmd.exe';
    return { file: comSpec, args: ['/d', '/s', '/c', executablePath, ...args], pathPrefix: path.dirname(node) };
  }

  // A `#!/usr/bin/env node` launcher finds the same Node first on PATH.
  return { file: executablePath, args: [...args], pathPrefix: path.dirname(node) };
}
