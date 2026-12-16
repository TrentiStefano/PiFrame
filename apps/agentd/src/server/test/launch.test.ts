import test from 'node:test';
import * as assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';

test('daemon publishes readiness before Pi RPC initialization', { timeout: 20000 }, async (t) => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'piframe-launch-'));
  const pi = path.join(home, 'pi.cjs');
  fs.writeFileSync(
    pi,
    `
    if (process.argv.includes('--version')) console.log('0.99.2');
    else {
      console.log(JSON.stringify({ type: 'response', success: false }));
      require('node:fs').writeFileSync(__dirname + '/probe', 'started');
    }
  `
  );
  const daemon = spawn(process.execPath, [fileURLToPath(new URL('../../main.js', import.meta.url))], {
    env: {
      ...process.env,
      PI_FRAME_HOME: home,
      PI_FRAME_PI_PATH: pi,
      PI_CODING_AGENT_DIR: home,
      HOME: home,
      USERPROFILE: home
    },
    windowsHide: true
  });
  const done = once(daemon, 'exit');
  t.after(async () => {
    daemon.kill();
    await done;
    fs.rmSync(home, { recursive: true, force: true });
  });
  let output = '';
  for await (const chunk of daemon.stdout) {
    output += String(chunk);
    if (output.includes('[agentd] Ready.')) break;
  }
  assert.match(output, /Ready\./);
  assert.match(output, /version=0.99.2/);
  assert.equal(fs.existsSync(path.join(home, 'probe')), false);
});
