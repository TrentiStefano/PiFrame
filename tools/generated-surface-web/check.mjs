import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import path from 'node:path';
import os from 'node:os';
import { startServer } from './serve.mjs';

const require = createRequire(import.meta.url);
const { chromium, webkit, devices } = require(
  path.join(process.env.PF_E2E_DIR || path.join(os.homedir(), '.pf-e2e'), 'node_modules', 'playwright')
);
const readyTimeout = 30_000;
const hostGapLimitMs = 400;

for (const { engine, launch, options, touch } of [
  {
    engine: chromium,
    // Branded Chrome with a throwaway profile: Playwright's own Chromium is not installed everywhere.
    launch: { channel: process.env.PF_CHROME_CHANNEL || 'chrome' },
    options: { viewport: { width: 900, height: 720 } },
    touch: false
  },
  {
    engine: webkit,
    options: { ...devices['iPhone 12'], viewport: { width: 390, height: 844 } },
    touch: true
  }
]) {
  const { server, url } = await startServer();
  try {
    const browser = await engine.launch(launch);
    try {
      const page = await browser.newPage(options);
      page.setDefaultTimeout(readyTimeout);
      page.on('pageerror', (error) => console.error(error));
      page.on('requestfailed', (request) => console.error(request.url(), request.failure()));
      await page.addInitScript(() => {
        window.surfaceProbe = { instances: [], boundaryChecks: false };
        addEventListener('message', (event) => {
          if (event.data === 'surface-probe-complete') window.surfaceProbe.boundaryChecks = true;
          if (event.origin !== 'null' || typeof event.data !== 'string') return;
          try {
            const message = JSON.parse(event.data);
            if (message?.kind === 'status' && message.value === 'ready') {
              window.surfaceProbe.instances.push(message.instance);
            }
          } catch {
            /* malformed messages are part of the regression */
          }
        });
      });
      await page.goto(url);
      const semantics = page.locator('flt-semantics-placeholder');
      await semantics.waitFor({ state: 'attached' });
      // Flutter puts its accessibility activation target offscreen.
      await semantics.evaluate((element) => element.click());
      const buttons = (name) => page.getByRole('button', { name, exact: true });
      const activate = (button) => (touch ? button.tap() : button.click());
      const visual = page.frameLocator('iframe[title="Queue simulation"]');
      const higher = visual.getByRole('button', { name: 'Increase limit' });

      await buttons('Start simulation').waitFor();
      assert.equal(await page.locator('iframe[title="Queue simulation"]').count(), 0);
      await activate(buttons('Start simulation'));
      await activate(higher);
      await page.getByText('Limit 4', { exact: true }).waitFor();
      console.log(`PASS ${engine.name()} ${browser.version()} ${touch ? 'emulated touch' : 'pointer'} and local value`);
      await activate(buttons('Light theme'));
      await visual.locator('html[data-theme="light"]').waitFor();
      await visual.getByText('4 accepted · 1 dropped').waitFor();
      console.log(`PASS ${engine.name()} theme input preserves the simulation value`);
      const activeFrame = page.locator('iframe[title="Queue simulation"]');
      const fallback = page.getByText(
        'Five requests arrive together. With a limit of three, three are accepted and two are dropped.'
      );
      await page.evaluate(() => {
        const deadline = performance.now() + 1500;
        let lastFrame;
        window.surfaceProbe.longestFrameGapMs = 0;
        function sample(timestamp) {
          if (lastFrame !== undefined) {
            window.surfaceProbe.longestFrameGapMs = Math.max(
              window.surfaceProbe.longestFrameGapMs,
              timestamp - lastFrame
            );
          }
          lastFrame = timestamp;
          if (timestamp < deadline) requestAnimationFrame(sample);
        }
        requestAnimationFrame(sample);
      });
      await activate(visual.getByRole('button', { name: 'Stress test' }));
      await activeFrame.waitFor({ state: 'detached' });
      await page.getByText('Workload stopped.').waitFor();
      const gap = await page.evaluate(() => Math.round(window.surfaceProbe.longestFrameGapMs));
      // The work never ends by itself, so a gap near the watchdog means it did not hold the page's thread.
      assert.ok(gap < hostGapLimitMs, `host animation-frame gap ${gap} ms`);
      console.log(`INFO ${engine.name()} longest host animation-frame gap during endless stress: ${gap} ms`);
      if (process.env.PF_SURFACE_SHOTS) {
        await page.screenshot({ path: path.join(process.env.PF_SURFACE_SHOTS, `${engine.name()}-fallback.png`) });
      }
      await fallback.waitFor();
      await activate(buttons('Start simulation'));
      await activate(visual.getByRole('button', { name: 'Decrease limit' }));
      await page.getByText('Limit 2', { exact: true }).waitFor();
      await activate(buttons('Stop simulation'));
      await activeFrame.waitFor({ state: 'detached' });
      await fallback.waitFor();
      await activate(buttons('Start simulation'));
      await activate(higher);
      await page.getByText('Limit 4', { exact: true }).waitFor();
      console.log(`PASS ${engine.name()} workload deadline, explicit stop and restart`);
      if (process.env.PF_SURFACE_SHOTS) {
        await page.screenshot({ path: path.join(process.env.PF_SURFACE_SHOTS, `${engine.name()}-running.png`) });
      }

      await page.evaluate(() => {
        document.body.dataset.probe = 'synthetic-parent-value';
        document.cookie = 'surface_probe=synthetic-cookie; SameSite=Strict';
        localStorage.setItem('surface_probe', 'synthetic-storage');
        const sibling = document.createElement('iframe');
        sibling.name = 'synthetic-sibling';
        sibling.hidden = true;
        sibling.srcdoc = '<p>synthetic sibling value</p>';
        document.body.append(sibling);
      });
      const instances = await page.evaluate(() => window.surfaceProbe.instances);
      const firstInstance = instances[0];
      const activeInstance = instances.at(-1);
      assert.equal(instances.length, 3);
      assert.equal(new Set(instances).size, 3);
      await activeFrame.evaluate((frame, instance) => {
        const data = JSON.stringify({ version: 1, instance, kind: 'value', value: 1 });
        // Isolate each predicate by varying just the origin or the source.
        window.dispatchEvent(
          new MessageEvent('message', { source: frame.contentWindow, origin: location.origin, data })
        );
        window.dispatchEvent(
          new MessageEvent('message', { source: window.frames['synthetic-sibling'], origin: 'null', data })
        );
      }, activeInstance);
      await higher.evaluate(
        (_, { current, previous, origin }) => {
          const send = (payload) => parent.postMessage(JSON.stringify(payload), origin);
          const value = { version: 1, instance: current, kind: 'value', value: 1 };
          send({ ...value, instance: previous });
          send({ ...value, version: 2 });
          send({ ...value, value: 0 });
          send({ ...value, value: '1' });
          send({ ...value, kind: 'unrecognized' });
          send({ ...value, extra: true });
          parent.postMessage(' '.repeat(200) + JSON.stringify(value), origin);
          parent.postMessage('{broken', origin);
          parent.postMessage(value, origin);
          parent.postMessage('surface-probe-complete', origin);
        },
        { current: activeInstance, previous: firstInstance, origin: new URL(url).origin }
      );
      await page.waitForFunction(() => window.surfaceProbe.boundaryChecks);
      await page.getByText('Limit 4', { exact: true }).waitFor();
      console.log(`PASS ${engine.name()} origin, source, instance and message validation`);

      await higher.evaluate(
        (_, { instance, origin }) => {
          const data = JSON.stringify({ version: 1, instance, kind: 'value', value: 2 });
          for (let sent = 0; sent < 500; sent += 1) parent.postMessage(data, origin);
        },
        { instance: activeInstance, origin: new URL(url).origin }
      );
      await activeFrame.waitFor({ state: 'detached' });
      await page.getByText('The simulation sent too many messages.').waitFor();
      console.log(`PASS ${engine.name()} a message flood costs the surface its instance`);
      await activate(buttons('Start simulation'));
      await activate(higher);
      await page.getByText('Limit 4', { exact: true }).waitFor();

      // Fail the check if a synthetic request reaches the browser network stack.
      const requests = [];
      await page.route('**/synthetic-probe', (route) => {
        requests.push(route.request().url());
        return route.abort();
      });
      const denied = await higher.evaluate(async (_, origin) => {
        function blocked(read) {
          try {
            read();
            return false;
          } catch (error) {
            return error.name === 'SecurityError';
          }
        }
        function cookieIsolated() {
          try {
            return document.cookie === '';
          } catch (error) {
            return error.name === 'SecurityError';
          }
        }
        function workerIsolated(probe) {
          return new Promise((resolve) => {
            let worker;
            try {
              worker = new Worker(probe);
            } catch (error) {
              resolve(error.name === 'SecurityError');
              return;
            }
            const workerProbeDeadlineMs = 1000;
            const deadline = setTimeout(() => {
              worker.terminate();
              resolve(false);
            }, workerProbeDeadlineMs);
            worker.addEventListener(
              'error',
              (event) => {
                event.preventDefault();
                clearTimeout(deadline);
                worker.terminate();
                resolve(true);
              },
              { once: true }
            );
          });
        }
        const probe = new URL('/synthetic-probe', origin).href;
        return {
          parent: blocked(() => parent.document.body.dataset.probe),
          storage: blocked(() => localStorage.getItem('surface_probe')),
          cookie: cookieIsolated(),
          sibling: blocked(() => parent.frames['synthetic-sibling'].document.body.textContent),
          popup: window.open('about:blank') === null,
          fetchBlocked: await fetch('https://surface-probe.invalid/synthetic-probe').then(
            () => false,
            () => true
          ),
          workerBlocked: await workerIsolated(probe)
        };
      }, url);
      assert.deepEqual(denied, {
        parent: true,
        storage: true,
        cookie: true,
        sibling: true,
        popup: true,
        fetchBlocked: true,
        workerBlocked: true
      });
      console.log(`PASS ${engine.name()} parent data, credential, sibling, fetch and worker denial`);

      await higher.evaluate((_, origin) => {
        const probe = new URL('/synthetic-probe', origin).href;
        try {
          top.location.href = probe;
        } catch (error) {
          if (error.name !== 'SecurityError') throw error;
        }
        location.href = probe;
      }, url);
      assert.equal(page.url(), url);
      await activeFrame.waitFor({ state: 'detached' });
      await fallback.waitFor();
      assert.deepEqual(requests, []);
      console.log(`PASS ${engine.name()} top and frame network navigation denied`);
    } finally {
      await browser.close();
    }
  } finally {
    await new Promise((resolve, reject) => server.close((error) => (error ? reject(error) : resolve())));
  }
}
