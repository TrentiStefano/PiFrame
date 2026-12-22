// The policy the custom visual frame needs from the client that mounts it (#324): no frame may navigate or load a page,
// and the inline relay and its blob worker keep working, on both listeners.
import { test } from 'node:test';
import * as assert from 'node:assert/strict';
import { ServerResponse, IncomingMessage } from 'node:http';
import { Socket } from 'node:net';
import { setSecurityHeaders } from '../static.js';

function policy(listener: 'local' | 'remote'): Map<string, string> {
  const response = new ServerResponse(new IncomingMessage(new Socket()));
  setSecurityHeaders(response, { listener, expectedHost: 'pi.example.ts.net' });
  const header = String(response.getHeader('Content-Security-Policy'));
  return new Map(
    header
      .split(';')
      .map((directive) => directive.trim())
      .filter((directive) => directive !== '')
      .map((directive) => {
        const [name = '', ...values] = directive.split(' ');
        return [name, values.join(' ')];
      })
  );
}

for (const listener of ['local', 'remote'] as const) {
  test(`${listener} listener: no frame may be navigated or loaded`, () => {
    assert.equal(policy(listener).get('frame-src'), "'none'");
  });

  test(`${listener} listener: the relay and its worker are still allowed`, () => {
    const directives = policy(listener);
    assert.match(directives.get('script-src') ?? '', /'unsafe-inline'.* blob:/);
    assert.match(directives.get('worker-src') ?? '', /blob:/);
    assert.match(directives.get('style-src') ?? '', /'unsafe-inline'/);
  });
}
