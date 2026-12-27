// A headless Firefox driven over its own WebDriver BiDi port: Playwright needs a patched Firefox of its own, and this
// uses the installed one (PF_FIREFOX overrides the path) with a throwaway profile. Nothing appears on the desktop.
import { execFileSync, spawn } from 'node:child_process';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

const FIREFOX = process.env.PF_FIREFOX || 'C:/Program Files/Mozilla Firefox/firefox.exe';
const START_TIMEOUT_MS = 60_000;
const CLEANUP_ATTEMPTS = 20;
const CLEANUP_PAUSE_MS = 500;
const PREFERENCES = [
  ['browser.shell.checkDefaultBrowser', false],
  ['browser.startup.homepage_override.mstone', 'ignore'],
  ['datareporting.policy.dataSubmissionEnabled', false],
  ['app.update.disabledForTesting', true],
  ['toolkit.telemetry.reportingpolicy.firstRun', false]
];

/** `preferences` adds to the profile; `onEvent` is told the BiDi events named in `events`. */
export async function launchFirefox({ preferences = [], events = [], onEvent } = {}) {
  const profile = mkdtempSync(path.join(os.tmpdir(), 'surface-firefox-'));
  writeFileSync(
    path.join(profile, 'user.js'),
    [...PREFERENCES, ...preferences]
      .map(([name, value]) => `user_pref(${JSON.stringify(name)}, ${JSON.stringify(value)});`)
      .join('\n')
  );
  const child = spawn(
    FIREFOX,
    ['--headless', '--no-remote', '--wait-for-browser', '--profile', profile, '--remote-debugging-port', '0'],
    { stdio: ['ignore', 'pipe', 'pipe'] }
  );
  const endpoint = await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Firefox did not start')), START_TIMEOUT_MS);
    let output = '';
    for (const stream of [child.stdout, child.stderr]) {
      stream.on('data', (chunk) => {
        output += chunk;
        const found = /WebDriver BiDi listening on (ws:\/\/\S+)/.exec(output);
        if (!found) return;
        clearTimeout(timer);
        resolve(found[1]);
      });
    }
  });

  const socket = new WebSocket(`${endpoint}/session`);
  await new Promise((resolve, reject) => {
    socket.onopen = resolve;
    socket.onerror = reject;
  });
  const pending = new Map();
  let sent = 0;
  socket.onmessage = ({ data }) => {
    const message = JSON.parse(data);
    if (message.type === 'event') return onEvent?.(message.method, message.params);
    const waiting = pending.get(message.id);
    if (!waiting) return;
    pending.delete(message.id);
    if (message.type === 'success') waiting.resolve(message.result);
    else waiting.reject(new Error(`${message.error}: ${message.message}`));
  };
  const command = (method, params = {}) =>
    new Promise((resolve, reject) => {
      pending.set(++sent, { resolve, reject });
      socket.send(JSON.stringify({ id: sent, method, params }));
    });

  const session = await command('session.new', { capabilities: {} });
  if (events.length) await command('session.subscribe', { events });

  /** Evaluates an expression in a browsing context and returns its value, which must be a JSON string. */
  const evaluate = async (context, expression) => {
    const { type, result, exceptionDetails } = await command('script.evaluate', {
      expression: `(async () => JSON.stringify(await (${expression})))()`,
      target: { context },
      awaitPromise: true
    });
    if (type !== 'success') throw new Error(exceptionDetails.text);
    return result.value === undefined ? undefined : JSON.parse(result.value);
  };

  return {
    version: session.capabilities.browserVersion,
    async newPage({ width = 900, height = 720 } = {}) {
      const { context } = await command('browsingContext.create', { type: 'tab' });
      await command('browsingContext.setViewport', { context, viewport: { width, height } });
      return {
        goto: (url) => command('browsingContext.navigate', { context, url, wait: 'complete' }),
        evaluate: (expression) => evaluate(context, expression),
        /** Evaluates in every frame of the page. */
        async evaluateInFrames(expression) {
          const tree = await command('browsingContext.getTree', { root: context });
          const frames = tree.contexts[0].children ?? [];
          return Promise.all(frames.map((frame) => evaluate(frame.context, expression)));
        },
        async screenshot(file) {
          const { data } = await command('browsingContext.captureScreenshot', { context });
          const picture = Buffer.from(data, 'base64');
          if (file) writeFileSync(file, picture);
          return picture;
        },
        /** WebDriver input sources, as `input.performActions` takes them. */
        input: (actions) => command('input.performActions', { context, actions }),
        setViewport: (size) => command('browsingContext.setViewport', { context, viewport: size }),
        close: () => command('browsingContext.close', { context })
      };
    },
    async close() {
      await command('browser.close').catch(() => {});
      socket.close();
      // Only the process this function started, and its children.
      if (child.exitCode === null) {
        try {
          execFileSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { stdio: 'ignore' });
        } catch {
          child.kill();
        }
      }
      // Windows refuses to delete the profile until the last Firefox process has let go of it.
      for (let attempt = 1; ; attempt++) {
        try {
          return await rm(profile, { recursive: true, force: true });
        } catch (error) {
          if (attempt === CLEANUP_ATTEMPTS) throw error;
          await new Promise((resolve) => setTimeout(resolve, CLEANUP_PAUSE_MS));
        }
      }
    }
  };
}
