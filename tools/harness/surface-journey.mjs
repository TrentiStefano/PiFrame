// Goes through generated surfaces the way a reader does (#340), in the real app with fake-pi: saved views, local
// changes, a submission and its conflict, revisions, export, a side conversation, a fork, a daemon restart, custom
// visuals, the other theme and a narrow window. Each step waits for what a reader would see and saves a capture.
//
//   node tools/harness/surface-journey.mjs            builds the debug app first; about two minutes after that
//
// Uses an isolated harness run and a session written here. Not part of the gate.
import { spawnSync } from 'node:child_process';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';

const RUN = 'journey';
const ROOT = fileURLToPath(new URL('../..', import.meta.url));
const HOME = path.join(os.homedir(), '.piframe-harness', RUN);
const SHOTS = path.join(ROOT, 'scratch', 'harness', RUN);
const EXPORTS = path.join(HOME, '.piframe', 'exports');
const TITLE = 'Release plan';
const LIST = 'key:transcript-scroll';
const WAIT_MS = 20_000;
const SELF_TEST_MS = 60_000;
const POLL_MS = 250;

const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

function harness(...args) {
  const result = spawnSync(process.execPath, [path.join(ROOT, 'tools/harness/pf-harness.mjs'), ...args, '--run', RUN], {
    encoding: 'utf8'
  });
  if (result.status !== 0) throw new Error(`harness ${args.join(' ')}\n${result.stdout}\n${result.stderr}`);
  return result.stdout;
}

/** The widgets with exactly this key or text, in tree order. */
function widgets(selector) {
  const [, kind, value] = /^(key|text):(.*)$/.exec(selector);
  const found = JSON.parse(harness('tree', '--filter', value, '--limit', '200')).widgets ?? [];
  return found.filter((widget) => widget[kind] === value);
}

async function until(what, test, timeout = WAIT_MS) {
  for (const deadline = Date.now() + timeout; ; await sleep(POLL_MS)) {
    const value = test();
    if (value) return value;
    if (Date.now() > deadline) throw new Error(`Waited in vain for ${what}`);
  }
}

const shown = (selector) => widgets(selector).findIndex((widget) => !widget.covered);
/** The last copy on screen, which belongs to the newest answer. */
const newest = (selector) => widgets(selector).findLastIndex((widget) => !widget.covered);
const appears = (selector, timeout) => until(selector, () => shown(selector) >= 0, timeout);
const gone = (selector) => until(`${selector} to go`, () => widgets(selector).length === 0);

/** Taps the copy of a widget that is on screen, the first unless told otherwise: two answers may hold one view. */
async function tap(selector, copy = shown) {
  await appears(selector);
  harness('tap', `${selector}#${copy(selector)}`);
}

/** Scrolls the chat until a widget can be used. */
async function scrollTo(selector, direction) {
  for (let step = 0; step < 30; step++) {
    if (shown(selector) >= 0) return;
    harness('scroll', LIST, String(direction * 250));
    await sleep(POLL_MS);
  }
  throw new Error(`Scrolled in vain to ${selector}`);
}

async function send(text) {
  harness('type', text, '--into', 'key:composer-input-area');
  await tap('key:composer-send-btn');
}

function check(condition, message) {
  if (!condition) throw new Error(message);
}

/** A saved chat with a form and its second revision, as Pi would have written it. */
function writeSession() {
  const scenario = JSON.parse(
    fs.readFileSync(path.join(ROOT, 'tools/fake-pi/scenarios/surface-conflicts.json'), 'utf8')
  );
  const prompts = ['Plan the rollout', 'Add a canary step'];
  const lines = [
    { type: 'session', version: 3, id: 'harness-journey', cwd: path.join(HOME, 'fixtures', 'workspace') },
    { type: 'session_info', name: TITLE }
  ];
  let parentId = null;
  scenario.turns.slice(0, 2).forEach((turn, index) => {
    for (const { event } of turn) {
      if (event.type !== 'message_end') continue;
      const text = JSON.stringify(event.message).replaceAll('{{prompt}}', prompts[index]);
      const time = new Date(Date.now() - 600_000 + lines.length * 1000).toISOString();
      const id = `journey-${lines.length}`;
      lines.push({ type: 'message', id, parentId, message: JSON.parse(text.replaceAll('{{now}}', time)) });
      parentId = id;
    }
  });
  const file = path.join(HOME, 'pi-agent', 'sessions', 'harness-journey.jsonl');
  fs.writeFileSync(file, lines.map((line) => JSON.stringify(line)).join('\n') + '\n');
  return file;
}

const steps = {
  async 'saved views return without a run'() {
    await until('the list of sessions', () => widgets('text:workspace').length || widgets(`text:${TITLE}`).length);
    // A computer without Pi, as in CI, is offered its installation, over everything else.
    if (process.env.CI) {
      await tap('text:Got it');
      await gone('text:Got it');
      await tap('text:Later');
      await gone('text:Later');
    }
    if (widgets('text:Got it').length) await tap('text:Got it');
    if (!widgets(`text:${TITLE}`).length) await tap('text:workspace');
    await tap(`text:${TITLE}`);
    await appears('key:surface-field-name');
    check(widgets('key:composer-status-interrupt').length === 0, 'opening a saved chat started a run');
  },
  async 'an older form asks which values to send'() {
    await tap('key:surface-field-send');
    await appears('key:surface-submission-older');
    await appears('key:surface-submission-latest');
  },
  async 'an edit stays local until PiFrame shows what is sent'() {
    await tap('text:Cancel');
    await gone('key:surface-submission-older');
    harness('type', 'Canary checkout', '--into', `key:surface-field-name#${newest('key:surface-field-name')}`);
    harness('scenario', 'hello-world');
    await tap('key:surface-field-send', newest);
    await appears('key:surface-submission-message');
  },
  async 'a submission reaches Pi and the card says so'() {
    await tap('key:surface-submission-send');
    await gone('key:surface-submission-send');
    await until('the card to say it was sent', () => shown('text:Sent to Pi') >= 0);
  },
  async 'the expanded view opens the latest revision and steps back'() {
    await scrollTo('key:surface-expand-rollout', -1);
    await tap('key:surface-expand-rollout');
    await appears('key:expanded-surface');
    await appears('text:Revision 2 of 2');
    await tap('key:surface-revision-previous');
    await appears('text:Older revision 1. The latest is 2.');
  },
  async 'a view is exported as data'() {
    await tap('key:expanded-surface-close');
    await gone('key:expanded-surface');
    fs.rmSync(EXPORTS, { recursive: true, force: true });
    await tap('key:surface-actions-rollout');
    await tap('key:surface-action-save-json');
    const [file] = await until('the exported file', () => {
      const files = fs.existsSync(EXPORTS) ? fs.readdirSync(EXPORTS).filter((name) => name.endsWith('.json')) : [];
      return files.length && files;
    });
    const text = fs.readFileSync(path.join(EXPORTS, file), 'utf8');
    check(JSON.stringify(JSON.parse(text)).includes('Release rollout'), `${file} does not hold the view`);
    check(!text.includes('harness-journey') && !text.includes(os.homedir()), `${file} names the session or a folder`);
  },
  async 'a side conversation draws its own view'(file) {
    const before = fs.readFileSync(file);
    harness('scenario', 'side-surface');
    await send('/side Which service is slow?');
    await appears('text:Slow services');
    check(before.equals(fs.readFileSync(file)), 'the side conversation changed the session file');
  },
  async 'a fork before the update holds the first revision alone'() {
    await tap('key:sidecar-hide-btn');
    await gone('text:Slow services');
    await scrollTo('text:Add a canary step', -1);
    harness('hover', 'text:Add a canary step');
    await tap('text:Restart from here');
    await until('the fork', () => widgets('text:Add a canary step').length === 0 || shown(`text:${TITLE} (copy)`) >= 0);
    await scrollTo('key:surface-expand-rollout', -1);
    await tap('key:surface-expand-rollout');
    await appears('key:expanded-surface');
    check(widgets('key:surface-revision-previous').length === 0, 'the fork knows a revision made after it');
    await tap('key:expanded-surface-close');
  },
  async 'a prompt sent while the daemon is gone stays, and can be sent again'() {
    const daemonFile = path.join(HOME, 'runtime', 'daemon.json');
    const { pid } = JSON.parse(fs.readFileSync(daemonFile, 'utf8'));
    harness('scenario', 'native-visual');
    // The daemon of this run, named in its own home.
    process.kill(pid);
    await send('Show the orbit');
    const retry = await until('the failed message', () => {
      const button = JSON.parse(harness('tree', '--filter', 'retry-user-message-')).widgets?.[0];
      return button && `key:${button.key}`;
    });
    await until('the app to be connected again', () => widgets('text:Local Pi').length > 0);
    check(shown('key:surface-field-name') >= 0, 'the saved view is gone after the restart');
    await tap(retry);
    await until('the answer', () => widgets('text:Queue limit').length > 0);
  },
  async 'custom visuals run, or say why not'() {
    await scrollTo('key:surface-expand-orbit', -1);
    if (process.platform === 'win32') await appears('key:surface-visual-reset', SELF_TEST_MS);
    else await appears('text:Show source');
  },
  async 'the views follow the other theme in a narrow window'() {
    await tap('key:shell-theme-toggle');
    harness('resize', '664x900');
    await until('the light theme', () => JSON.parse(harness('state')).brightness === 'light');
    await scrollTo('key:surface-expand-queue-limit', 1);
  }
};

const failures = [];
// A new home each time: PiFrame remembers what an earlier run sent, and a daemon stopped by force leaves its lock.
fs.rmSync(HOME, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
harness('seed');
const file = writeSession();
fs.rmSync(SHOTS, { recursive: true, force: true });
fs.mkdirSync(SHOTS, { recursive: true });
try {
  harness('start', '--scenario', 'hello-world');
  let index = 0;
  for (const [name, step] of Object.entries(steps)) {
    index += 1;
    const shot = path.join(SHOTS, `${String(index).padStart(2, '0')}.png`);
    try {
      await step(file);
      await sleep(400);
      console.log(`ok   ${index} ${name}`);
    } catch (error) {
      failures.push(name);
      console.log(`FAIL ${index} ${name}\n     ${error.message}`);
    }
    harness('shot', name, '--out', shot);
    if (failures.length) break;
  }
} finally {
  harness('stop');
}
console.log(failures.length ? 'journey=FAIL' : `journey=pass, captures in ${path.relative(ROOT, SHOTS)}`);
process.exitCode = failures.length ? 1 : 0;
