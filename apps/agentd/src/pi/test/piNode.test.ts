import test from 'node:test';
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { buildAugmentedPath } from '../env.js';
import { resolveNpmLaunch, resolvePiLaunch, resolvePiNode } from '../executable.js';

// #173: Pi and its packages ran on the daemon's bundled Node, so a package needing a newer Node kept failing
// after the user updated the Node they installed Pi with.

const nodeName = process.platform === 'win32' ? 'node.exe' : 'node';
const directories: string[] = [];
test.after(() => {
  for (const directory of directories) fs.rmSync(directory, { recursive: true, force: true });
});

function tempDir(): string {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-node-test-'));
  directories.push(directory);
  return directory;
}

function touch(file: string): string {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, '');
  return file;
}

/** A global npm install of Pi: the launcher, its cli.js, and the Node that installed it, as npm lays them out. */
function npmInstall(withNode: boolean) {
  const prefix = tempDir();
  const windows = process.platform === 'win32';
  const modules = windows ? path.join(prefix, 'node_modules') : path.join(prefix, 'lib', 'node_modules');
  const cli = touch(path.join(modules, '@earendil-works', 'pi-coding-agent', 'dist', 'bundle', 'cli.js'));
  const bin = windows ? prefix : path.join(prefix, 'bin');
  const launcher = touch(path.join(bin, windows ? 'pi.cmd' : 'pi'));
  const node = withNode ? touch(path.join(bin, nodeName)) : undefined;
  touch(path.join(modules, 'npm', 'bin', 'npm-cli.js'));
  return { prefix, cli, launcher, node, bin };
}

test('Pi runs on the Node beside its launcher, not on the daemon Node', () => {
  const pi = npmInstall(true);
  const elsewhere = touch(path.join(tempDir(), nodeName));
  assert.equal(resolvePiNode(pi.launcher, { pathEnv: path.dirname(elsewhere) }), pi.node);

  const launch = resolvePiLaunch(pi.launcher, ['--mode', 'rpc'], process.platform, pi.node);
  assert.notEqual(launch.file, process.execPath);
  assert.equal(launch.pathPrefix, pi.bin, 'packages that spawn `node` get the same Node first on PATH');
});

test('a cli.js path finds the Node of its npm prefix', () => {
  const pi = npmInstall(true);
  assert.equal(resolvePiNode(pi.cli, { pathEnv: '' }), pi.node);
});

test('without a Node beside Pi, the first node on the user PATH wins over the daemon Node', () => {
  const pi = npmInstall(false);
  const userNode = touch(path.join(tempDir(), nodeName));
  const pathEnv = [path.dirname(userNode), path.dirname(process.execPath)].join(path.delimiter);
  assert.equal(resolvePiNode(pi.launcher, { pathEnv }), userNode);
});

test('the daemon Node is the last resort', () => {
  const pi = npmInstall(false);
  assert.equal(resolvePiNode(pi.launcher, { pathEnv: tempDir() }), process.execPath);
});

test('npm runs on the same Node as Pi', () => {
  const pi = npmInstall(true);
  const launch = resolveNpmLaunch(pi.launcher, ['view', 'x'], pi.node);
  assert.equal(launch.file, pi.node);
  assert.equal(launch.pathPrefix, pi.bin);
});

test('the daemon Node folder comes after the user PATH, not before it', () => {
  const windows = buildAugmentedPath('C:\\nvm4w\\nodejs;C:\\Windows', {
    platform: 'win32',
    home: 'C:\\Users\\u',
    appData: 'C:\\Users\\u\\AppData\\Roaming',
    localAppData: 'C:\\Users\\u\\AppData\\Local',
    execPath: 'C:\\Users\\u\\AppData\\Local\\Programs\\PiFrame\\node.exe'
  }).split(';');
  assert.equal(windows[0], 'C:\\nvm4w\\nodejs');
  assert.equal(windows.at(-1), 'C:\\Users\\u\\AppData\\Local\\Programs\\PiFrame');

  const unix = buildAugmentedPath('/home/u/.nvm/versions/node/v25.9.0/bin:/usr/bin', {
    platform: 'linux',
    home: '/home/u',
    execPath: '/opt/PiFrame/node'
  }).split(':');
  assert.equal(unix[0], '/home/u/.nvm/versions/node/v25.9.0/bin');
  assert.ok(unix.indexOf('/usr/local/bin') > unix.indexOf('/usr/bin'), 'tool folders follow the user PATH');
  assert.equal(unix.at(-1), '/opt/PiFrame');
});
