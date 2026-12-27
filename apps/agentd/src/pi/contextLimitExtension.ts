import { surfaceSchema, visualSchema } from '@piframe/pcp-ts';
import { nativeSurfaceExtension } from './nativeSurfaceExtension.js';
import { visualTool } from './visualTool.js';
import { surfaceContextExtension } from './surfaceContextExtension.js';
import { surfaceEditBranch } from './surfaceEditBranch.js';
import { surfaceRepair } from './surfaceRepair.js';
import { surfaceDeclaration } from './surfaceDeclaration.js';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { getPiFrameBaseDir } from '../config/config.js';
import { SURFACE_PREFERENCES_FILE } from '../config/surfacePreferences.js';
import type { PiModelInfo } from './piCommands.js';
import type { StdioPiTransport } from './StdioPiTransport.js';
import type { ContextPolicy } from './contextPolicy.js';
import { subagentBridgeExtension } from './subagentBridgeExtension.js';

/** Self-contained: emitted as a Pi extension without importing daemon dependencies. */
export function contextLimitExtension(pi: any): void {
  let policy: { limit: number | null; percent: number } | null = null;
  let applying = false;
  let compacting = false;
  let lastAttemptTokens: number | null = null;
  const apply = async (ctx: any) => {
    if (!policy || !ctx.model || applying) return;
    if (typeof pi.getSettings !== 'function') {
      throw new Error('Update Pi: this version does not expose getSettings for context limits.');
    }
    const model = ctx.model;
    const maximum = model.piframeOriginalContextWindow ?? model.contextWindow;
    const limit = Math.min(policy.limit ?? maximum, maximum);
    const settings = pi.getSettings();
    const compaction = settings.compaction ?? {};
    const overrides = compaction.modelOverrides?.[`${model.provider}/${model.id}`];
    const reserve = overrides?.reserveTokens ?? compaction.reserveTokens ?? 16384;
    if (!Number.isSafeInteger(reserve) || reserve < 0) throw new Error('Invalid Pi compaction.reserveTokens');
    const threshold = Math.max(1, Math.floor(limit * (1 - policy.percent / 100)));
    // Pi checks window - reserveTokens before the next assistant/tool continuation.
    // Shift only the in-memory window; never rewrite Pi settings or the model catalogue.
    // A larger native reserve can compact earlier, but never later than our threshold.
    const window = Math.max(1, Math.min(maximum, threshold + reserve - 1));
    if (
      model.contextWindow === window &&
      model.piframeOriginalContextWindow === maximum &&
      model.piframeContextPolicy?.limit === policy.limit &&
      model.piframeContextPolicy?.percent === policy.percent
    )
      return;
    applying = true;
    try {
      const ok = await pi.setModel({
        ...model,
        contextWindow: window,
        piframeOriginalContextWindow: maximum,
        piframeContextPolicy: policy,
        // RPC get_state serializes this live value; do not confuse cumulative session tokens with context usage.
        get piframeContextUsage() {
          return typeof ctx.getContextUsage === 'function' ? ctx.getContextUsage() : null;
        }
      });
      if (!ok) throw new Error('Could not apply the limit to the active model.');
    } finally {
      applying = false;
    }
  };
  pi.registerCommand('piframe-reload', {
    description: 'PiFrame internal reload',
    handler: async (_args: string, ctx: any) => {
      // ctx.reload() is Pi's own resource reload (extensions, skills, prompts, context files).
      if (typeof ctx?.reload !== 'function') throw new Error('Update Pi: reload is not available in this version.');
      await ctx.reload();
    }
  });
  const localAuthTitle = (title: string) => `piframe-local:${title}`;
  // Sign-in addresses, codes and provider errors go to the daemon through a private status key (authSteps.ts): it
  // hands them to the client that started the command and never stores them, unlike a notice.
  const authReporter = (ctx: { ui: { setStatus: (key: string, text: string) => void } }, args: string) => {
    const { channel, deviceId } = JSON.parse(args);
    if (typeof channel !== 'string' || !channel.startsWith('piframe-auth:')) {
      throw new Error('Invalid PiFrame auth channel');
    }
    const report = (step: Record<string, unknown>) => ctx.ui.setStatus(channel, JSON.stringify(step));
    return { report, deviceId };
  };
  const reportAuthFailure = (report: (step: Record<string, unknown>) => void, error: unknown) => {
    const message = error instanceof Error ? error.message : String(error);
    if (!/cancel/i.test(message)) report({ step: 'failed', message });
  };
  const authTimeoutMs = 10 * 60 * 1000;
  const getAuthRuntime = (ctx: any) => {
    // Pi exposes auth operations through ModelRuntime internally, while its public extension facade is read-only.
    const runtime = ctx?.modelRegistry?.runtime;
    if (!runtime || typeof runtime.login !== 'function' || typeof runtime.logout !== 'function') {
      throw new Error('Update Pi: authentication management is not available in this version.');
    }
    return runtime;
  };
  pi.registerCommand('piframe-auth-login', {
    description: 'PiFrame internal provider login',
    handler: async (args: string, ctx: any) => {
      const { report, deviceId } = authReporter(ctx, args);
      if (typeof deviceId !== 'string' || deviceId.length > 128) throw new Error('Invalid PiFrame auth device ID');
      const runtime = getAuthRuntime(ctx);
      const choices = runtime.getProviders().flatMap((provider: any) => {
        const auth = provider.auth ?? {};
        const name = provider.name ?? provider.id;
        const result = [];
        if (typeof auth.oauth?.login === 'function')
          result.push({ provider, type: 'oauth', label: `${name} (${provider.id}) — OAuth` });
        if (typeof auth.apiKey?.login === 'function')
          result.push({ provider, type: 'api_key', label: `${name} (${provider.id}) — API key` });
        return result;
      });
      if (choices.length === 0) {
        report({ step: 'message', message: 'No interactive Pi provider login is available.' });
        return;
      }
      const selectedLabel = await ctx.ui.select(
        localAuthTitle('Sign in to a Pi provider'),
        choices.map((choice: any) => choice.label),
        { timeout: authTimeoutMs }
      );
      const selected = choices.find((choice: any) => choice.label === selectedLabel);
      if (!selected) return;
      try {
        await runtime.login(
          selected.provider.id,
          selected.type,
          {
            signal: AbortSignal.timeout(authTimeoutMs),
            prompt: async (prompt: any) => {
              let answer: string | undefined;
              if (prompt.type === 'select') {
                const labels = prompt.options.map(
                  (option: any, index: number) =>
                    `${option.label}${prompt.options.filter((other: any) => other.label === option.label).length > 1 ? ` (${index + 1})` : ''}`
                );
                const choice = await ctx.ui.select(localAuthTitle(prompt.message), labels, {
                  signal: prompt.signal,
                  timeout: authTimeoutMs
                });
                const index = labels.indexOf(choice);
                answer = index < 0 ? undefined : prompt.options[index].id;
              } else {
                const placeholder =
                  prompt.type === 'secret' ? `piframe-secret:${prompt.placeholder ?? ''}` : prompt.placeholder;
                answer = await ctx.ui.input(localAuthTitle(prompt.message), placeholder, {
                  signal: prompt.signal,
                  timeout: authTimeoutMs
                });
              }
              if (answer === undefined) throw new Error('Authentication cancelled');
              return answer;
            },
            notify: (event: any) => {
              if (event.type === 'auth_url') {
                report({ step: 'signIn', url: event.url, instructions: event.instructions });
              } else if (event.type === 'device_code') {
                report({ step: 'deviceCode', url: event.verificationUri, code: event.userCode });
              } else {
                const links = (event.links ?? []).map((link: any) => `${link.label ?? 'Open'}: ${link.url}`);
                report({ step: 'message', message: [event.message, ...links].join('\n') });
              }
            }
          },
          { getDeviceId: () => deviceId, agentName: 'PiFrame' }
        );
        report({ step: 'message', message: `Signed in to ${selected.provider.name ?? selected.provider.id}.` });
      } catch (error) {
        reportAuthFailure(report, error);
      }
    }
  });
  pi.registerCommand('piframe-auth-logout', {
    description: 'PiFrame internal provider logout',
    handler: async (args: string, ctx: any) => {
      const { report } = authReporter(ctx, args);
      const runtime = getAuthRuntime(ctx);
      const credentials = await runtime.listCredentials();
      if (credentials.length === 0) {
        report({ step: 'message', message: 'No stored Pi credentials to log out of.' });
        return;
      }
      const choices = credentials.map((credential: any) => {
        const provider = runtime.getProvider(credential.providerId);
        return {
          credential,
          label: `${provider?.name ?? credential.providerId} (${credential.providerId}) — ${credential.type}`
        };
      });
      const selectedLabel = await ctx.ui.select(
        localAuthTitle('Sign out of a Pi provider'),
        choices.map((choice: any) => choice.label),
        { timeout: authTimeoutMs }
      );
      const selected = choices.find((choice: any) => choice.label === selectedLabel);
      if (!selected) return;
      try {
        await runtime.logout(selected.credential.providerId);
        report({ step: 'message', message: `Signed out of ${selected.credential.providerId}.` });
      } catch (error) {
        reportAuthFailure(report, error);
      }
    }
  });
  pi.registerCommand('piframe-context-policy', {
    description: 'PiFrame internal context policy',
    handler: async (args: string, ctx: any) => {
      const next = JSON.parse(args);
      if (
        (next.limit !== null && (!Number.isSafeInteger(next.limit) || next.limit <= 0)) ||
        typeof next.percent !== 'number' ||
        !Number.isFinite(next.percent) ||
        next.percent <= 0 ||
        next.percent >= 100
      ) {
        throw new Error('Invalid PiFrame context policy');
      }
      const previous = policy;
      policy = next;
      try {
        await apply(ctx);
        lastAttemptTokens = null;
      } catch (error) {
        policy = previous;
        throw error;
      }
    }
  });
  pi.on('session_start', async (_event: unknown, ctx: any) => {
    compacting = false;
    lastAttemptTokens = null;
    // Older Pi versions keep their native defaults until a policy is explicitly requested.
    if (typeof pi.getSettings !== 'function') {
      policy = null;
      return;
    }
    policy = { limit: null, percent: 2.5 };
    await apply(ctx);
  });
  pi.on('agent_settled', (_event: unknown, ctx: any) => {
    if (!policy || compacting || pi.getSettings().compaction?.enabled === false) return;
    const usage = ctx.getContextUsage();
    const tokens = usage?.tokens;
    if (typeof tokens !== 'number' || !ctx.model) return;
    const maximum = ctx.model.piframeOriginalContextWindow ?? ctx.model.contextWindow;
    const limit = Math.min(policy.limit ?? maximum, maximum);
    const threshold = Math.max(1, Math.floor(limit * (1 - policy.percent / 100)));
    if (tokens < threshold) {
      lastAttemptTokens = null;
      return;
    }
    // No tight retries when a summary fails or cannot shrink the retained context.
    if (lastAttemptTokens !== null && tokens <= lastAttemptTokens) return;
    lastAttemptTokens = tokens;
    compacting = true;
    try {
      ctx.compact({
        customInstructions: `Keep the summarized context below ${threshold} tokens while preserving decisions and pending work.`,
        onComplete: () => {
          compacting = false;
        },
        onError: () => {
          compacting = false;
        }
      });
    } catch (error) {
      compacting = false;
      throw error;
    }
  });
  pi.on('model_select', async (_event: unknown, ctx: any) => {
    await apply(ctx);
  });
  pi.on('before_agent_start', async (_event: unknown, ctx: any) => {
    await apply(ctx);
  });
}

export function ensureContextLimitExtension(baseDir = getPiFrameBaseDir(), isSubsession = false): string {
  const directory = path.join(baseDir, 'runtime');
  fs.mkdirSync(directory, { recursive: true });
  const file = path.join(directory, isSubsession ? 'child-context-limit.mjs' : 'context-limit.mjs');
  // Main workers also receive surface tools. All workers keep the context limit and the bridge that
  // reports pi-subagents' live state and stops agents (subagentBridgeExtension).
  const preferences = JSON.stringify(path.join(baseDir, SURFACE_PREFERENCES_FILE));
  const source = [
    ...(isSubsession
      ? []
      : [
          `import { createHash } from 'node:crypto';`,
          `import { readdirSync, readFileSync } from 'node:fs';`,
          `import { join } from 'node:path';`
        ]),
    `const piframeContextLimit = ${contextLimitExtension.toString()};`,
    `const piframeSubagentBridge = ${subagentBridgeExtension.toString()};`,
    ...(isSubsession ? [] : [`const piframeNativeSurface = ${nativeSurfaceExtension.toString()};`]),
    ...(isSubsession ? [] : [`const piframeVisualTool = ${visualTool.toString()};`]),
    ...(isSubsession ? [] : [`const piframeSurfaceDeclaration = ${surfaceDeclaration.toString()};`]),
    ...(isSubsession ? [] : [`const piframeSurfaceContext = ${surfaceContextExtension.toString()};`]),
    ...(isSubsession ? [] : [`const piframeSurfaceRepair = ${surfaceRepair.toString()};`]),
    ...(isSubsession ? [] : [`const piframeSurfaceEditBranch = ${surfaceEditBranch.toString()};`]),
    ...(isSubsession
      ? []
      : [
          'const piframePreferences = () => {',
          `  try { return JSON.parse(readFileSync(${preferences}, 'utf8')); } catch { return {}; }`,
          '};',
          'const piframeGenerationMode = () => piframePreferences().generation;',
          'const piframeAutomaticRepair = () => piframePreferences().automaticRepair !== false;'
        ]),
    'export default function piframeExtensions(pi) {',
    '  piframeContextLimit(pi);',
    ...(isSubsession
      ? []
      : [
          `  const piframeVisual = piframeVisualTool(${JSON.stringify(visualSchema)});`,
          '  const piframeRepair = piframeSurfaceRepair(pi, piframeAutomaticRepair);',
          `  const piframeBranch = piframeSurfaceEditBranch(${JSON.stringify(path.join(baseDir, 'surfaces'))}, { createHash, readdirSync, readFileSync, join });`,
          `  piframeNativeSurface(pi, ${JSON.stringify(surfaceSchema)}, piframeSurfaceDeclaration, piframeGenerationMode, piframeVisual, piframeRepair, piframeBranch);`
        ]),
    ...(isSubsession ? [] : ['  piframeSurfaceContext(pi, piframeBranch);']),
    '  // The bridge must never take the context limit down with it.',
    '  try { piframeSubagentBridge(pi); } catch (error) { console.error(`PiFrame subagent bridge: ${error?.message ?? error}`); }',
    '}',
    ''
  ].join('\n');
  if (!fs.existsSync(file) || fs.readFileSync(file, 'utf8') !== source) {
    const temporary = `${file}.${process.pid}.tmp`;
    fs.writeFileSync(temporary, source, { mode: 0o600 });
    fs.renameSync(temporary, file);
  }
  return file;
}

export async function applyContextPolicy(worker: StdioPiTransport, policy: ContextPolicy): Promise<any> {
  const configuration = { limit: policy.contextWindowOverride, percent: policy.compactionReservePercent };
  await worker.send({
    command: 'prompt',
    arguments: { message: `/piframe-context-policy ${JSON.stringify(configuration)}` }
  });
  const state = (await worker.send({ command: 'get_state' })).data;
  const applied = state?.model?.piframeContextPolicy;
  if (applied?.limit !== configuration.limit || applied?.percent !== configuration.percent) {
    throw new Error('Pi did not apply the context limit. Update Pi and restart the worker.');
  }
  return physicalModel(state.model);
}

export function physicalModel(model: PiModelInfo | null | undefined): PiModelInfo | null | undefined {
  if (!model || model.piframeOriginalContextWindow === undefined) return model;
  const { piframeOriginalContextWindow, piframeContextPolicy, piframeContextUsage, ...rest } = model;
  return { ...rest, contextWindow: piframeOriginalContextWindow };
}
