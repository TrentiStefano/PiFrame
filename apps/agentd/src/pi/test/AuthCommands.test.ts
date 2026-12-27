import test from 'node:test';
import * as assert from 'node:assert/strict';
import { contextLimitExtension } from '../contextLimitExtension.js';
import { adaptPiEvent } from '../PiEventAdapter.js';
import { parseAuthStep } from '../authSteps.js';

/** The slash-command definition the extension registers: its handler takes the argument text and the context. */
interface CommandDefinition {
  handler: (args: string, ctx: unknown) => Promise<unknown>;
}

test('PiFrame auth commands use Pi auth runtime, mask secret prompts, and never return credentials', async () => {
  const commands = new Map<string, CommandDefinition>();
  const steps: Array<Record<string, unknown>> = [];
  const calls: Array<Record<string, unknown>> = [];
  const labels: string[] = [];
  const credentials = [{ providerId: 'anthropic', type: 'api_key' }];
  const runtime = {
    getProviders: () => [
      { id: 'anthropic', name: 'Anthropic', auth: { apiKey: { login: async () => ({}) } } },
      { id: 'oauth-only', name: 'OAuth only', auth: { oauth: { login: async () => ({}) } } }
    ],
    login: async (
      providerId: string,
      type: string,
      interaction: {
        prompt: (request: unknown) => Promise<unknown>;
        notify: (notice: unknown) => void;
      },
      options: { getDeviceId: () => string; agentName: string }
    ) => {
      calls.push({ providerId, type, deviceId: options.getDeviceId(), agentName: options.agentName });
      const secret = await interaction.prompt({ type: 'secret', message: 'API key', placeholder: 'sk-' });
      const selection = await interaction.prompt({
        type: 'select',
        message: 'Account',
        options: [
          { id: 'personal', label: 'Work' },
          { id: 'team', label: 'Work' }
        ]
      });
      assert.equal(secret, 'secret-value');
      assert.equal(selection, 'team');
      interaction.notify({ type: 'auth_url', url: 'https://sign-in.test/authorize', instructions: 'Sign in.' });
      interaction.notify({
        type: 'device_code',
        userCode: 'ABCD-1234',
        verificationUri: 'https://sign-in.test/device'
      });
      interaction.notify({ type: 'info', message: 'Continue in browser', links: [{ url: 'https://example.test' }] });
      return { type: 'api_key', key: secret };
    },
    listCredentials: async () => credentials,
    getProvider: (id: string) => ({ id, name: 'Anthropic' }),
    logout: async (id: string) => calls.push({ logout: id })
  };
  const ctx = {
    modelRegistry: { runtime },
    ui: {
      select: async (_title: string, options: string[]) => {
        labels.push(...options);
        if (_title === 'piframe-local:Sign in to a Pi provider') return options[0];
        return options.at(-1);
      },
      input: async (_title: string, placeholder: string) => {
        assert.equal(placeholder, 'piframe-secret:sk-');
        return 'secret-value';
      },
      setStatus: (channel: string, text: string) => {
        assert.equal(channel, 'piframe-auth:test');
        steps.push(JSON.parse(text));
      }
    }
  };
  contextLimitExtension({
    registerCommand: (name: string, definition: CommandDefinition) => commands.set(name, definition),
    on() {},
    getSettings: () => ({})
  });

  const loginResult = await commands
    .get('piframe-auth-login')!
    .handler('{"channel":"piframe-auth:test","deviceId":"123e4567-e89b-12d3-a456-426614174000"}', ctx);
  assert.equal(loginResult, undefined);
  assert.deepEqual(calls[0], {
    providerId: 'anthropic',
    type: 'api_key',
    deviceId: '123e4567-e89b-12d3-a456-426614174000',
    agentName: 'PiFrame'
  });
  assert.ok(labels.includes('OAuth only (oauth-only) — OAuth'));
  assert.ok(labels.includes('Work (2)'));
  assert.equal(JSON.stringify(steps).includes('secret-value'), false);
  assert.deepEqual(steps, [
    { step: 'signIn', url: 'https://sign-in.test/authorize', instructions: 'Sign in.' },
    { step: 'deviceCode', url: 'https://sign-in.test/device', code: 'ABCD-1234' },
    { step: 'message', message: 'Continue in browser\nOpen: https://example.test' },
    { step: 'message', message: 'Signed in to Anthropic.' }
  ]);

  await commands.get('piframe-auth-logout')!.handler('{"channel":"piframe-auth:test"}', ctx);
  assert.deepEqual(calls.at(-1), { logout: 'anthropic' });
  assert.deepEqual(steps.at(-1), { step: 'message', message: 'Signed out of anthropic.' });
});

test('auth secret UI requests are local-only; normal extension input stays shareable', () => {
  const secret = adaptPiEvent(
    {
      type: 'extension_ui_request',
      id: 'secret',
      method: 'input',
      title: 'piframe-local:API key',
      placeholder: 'piframe-secret:API key'
    },
    { sessionId: 's' }
  );
  const normal = adaptPiEvent(
    {
      type: 'extension_ui_request',
      id: 'normal',
      method: 'input',
      placeholder: 'Project name'
    },
    { sessionId: 's' }
  );

  assert.equal(secret[0]!.payload.localOnly, true);
  assert.equal(secret[0]!.payload.title, 'API key');
  const authSelector = adaptPiEvent(
    {
      type: 'extension_ui_request',
      id: 'selector',
      method: 'select',
      title: 'piframe-local:Choose provider',
      options: ['A']
    },
    { sessionId: 's' }
  );
  assert.equal(authSelector[0]!.payload.localOnly, true);
  assert.equal(authSelector[0]!.payload.title, 'Choose provider');
  assert.equal(normal[0]!.payload.localOnly, false);
});

test('a sign-in step opens https addresses only; any other address is text', () => {
  const parse = (step: Record<string, unknown>) => parseAuthStep(JSON.stringify(step));
  assert.deepEqual(parse({ step: 'signIn', url: 'https://sign-in.test/a' }), {
    step: 'signIn',
    url: 'https://sign-in.test/a'
  });
  for (const url of ['http://sign-in.test/a', 'file:///etc/passwd', 'javascript:alert(1)', 'sign-in.test']) {
    assert.deepEqual(parse({ step: 'signIn', url }), { step: 'message', message: url });
    assert.deepEqual(parse({ step: 'deviceCode', url, code: 'AB' }), { step: 'message', message: `AB\n${url}` });
  }
  for (const status of [undefined, 'not json', '[]', '{}', '{"step":"signIn"}', '{"step":"other","message":"x"}']) {
    assert.equal(parseAuthStep(status), null);
  }
});
