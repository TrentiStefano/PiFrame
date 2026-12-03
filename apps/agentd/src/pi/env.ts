import * as os from 'node:os';
import * as path from 'node:path';

let cachedAugmentedPath: string | null = null;

export interface PathContext {
  platform: NodeJS.Platform;
  home: string;
  appData?: string;
  localAppData?: string;
  /** The daemon's own Node (bundled with the installer): the last resort, after the user's PATH. */
  execPath: string;
}

/**
 * The user's PATH, followed by standard tool directories it may lack (Homebrew, ~/.local/bin, npm, the
 * pi-node bootstrap) and last the daemon's own Node folder. The user's entries come first, so `node`,
 * `npm` and `#!/usr/bin/env node` resolve to the Node they installed Pi with, not the bundled one (#173).
 */
export function buildAugmentedPath(currentPath: string, context: PathContext): string {
  const pathApi = context.platform === 'win32' ? path.win32 : path.posix;
  const delimiter = context.platform === 'win32' ? ';' : ':';
  const dirs = currentPath.split(delimiter).filter(Boolean);
  const seen = new Set(dirs);

  function addDir(dir: string | undefined): void {
    if (!dir || seen.has(dir)) return;
    dirs.push(dir);
    seen.add(dir);
  }

  if (context.platform !== 'win32') {
    addDir('/opt/homebrew/bin');
    addDir('/opt/homebrew/sbin');
    addDir('/usr/local/bin');
    addDir('/usr/local/sbin');
    addDir(pathApi.join(context.home, '.local', 'bin'));
    addDir(pathApi.join(context.home, '.local', 'share', 'pi-node', 'current', 'bin'));
    addDir(pathApi.join(context.home, '.cargo', 'bin'));
    addDir(pathApi.join(context.home, '.bun', 'bin'));
  } else {
    if (context.appData) addDir(pathApi.join(context.appData, 'npm'));
    if (context.localAppData) addDir(pathApi.join(context.localAppData, 'npm'));
    if (context.localAppData) addDir(pathApi.join(context.localAppData, 'pi-node', 'current'));
    addDir(pathApi.join(context.home, '.local', 'bin'));
  }
  addDir(pathApi.dirname(context.execPath));
  return dirs.join(delimiter);
}

/** `buildAugmentedPath` for this process. */
export function getAugmentedPath(): string {
  cachedAugmentedPath ??= buildAugmentedPath(process.env.PATH || '', {
    platform: process.platform,
    home: os.homedir(),
    appData: process.env.APPDATA,
    localAppData: process.env.LOCALAPPDATA,
    execPath: process.execPath
  });
  return cachedAugmentedPath;
}

/**
 * Returns a cloned process.env with augmented PATH; `pathPrefix` (the folder of the Node that runs Pi) goes first.
 */
export function getAugmentedEnv(extra?: Record<string, string | undefined>, pathPrefix?: string): NodeJS.ProcessEnv {
  const augmented = getAugmentedPath();
  return {
    ...process.env,
    PATH: pathPrefix ? [pathPrefix, augmented].join(path.delimiter) : augmented,
    ...extra
  };
}
