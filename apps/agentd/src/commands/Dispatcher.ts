import { modelInfoOf, type PiModelInfo } from '../pi/piCommands.js';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { randomUUID } from 'node:crypto';
import { ulid } from 'ulid';
import { AUTH_CHANNEL_PREFIX, type AuthSink } from '../pi/authSteps.js';
import type { Connection } from '../server/connection.js';
import type { Session } from '../sessions/Session.js';
import type { SessionRegistry } from '../sessions/SessionRegistry.js';
import { assertSurfaceReferences } from '../sessions/surfaceReferences.js';
import { forgetDroppedSubmissions, sendReferencesOnce, submitSurfaceOnce } from '../sessions/surfaceSubmissions.js';
import { reportVisualFailure } from '../sessions/surfaceRepairReports.js';
import type { ConnectionManager } from '../server/wsServer.js';
import { CommandDeduplicator } from './CommandRecord.js';
import { getPiFrameBaseDir, loadConfig, patchConfig } from '../config/config.js';
import { WorkspaceService } from '../workspace/WorkspaceService.js';
import { WorkspaceWatcher, createWorkspaceWatchDeps } from '../workspace/WorkspaceWatcher.js';
import { SessionIndex } from '../sessions/SessionIndex.js';
import { deletePins, isPinnable, pinRail, readPins, setPinned } from '../sessions/pinStore.js';
import { findSurface, listSurfaces } from '../sessions/surfaceIndex.js';
import { saveSurfaceEdit, withSurfaceEdits } from '../sessions/surfaceEdits.js';
import { surfaceDefinitionError } from '../sessions/surfaceValidation.js';
import { applyContextPolicy, physicalModel } from '../pi/contextLimitExtension.js';
import {
  DEFAULT_COMPACTION_RESERVE_PERCENT,
  readContextPolicy,
  validateContextLimit,
  validateReservePercent,
  writeContextPolicy
} from '../pi/contextPolicy.js';
import { readSurfacePreferences, writeSurfacePreferences } from '../config/surfacePreferences.js';
import { filterModelsByEnabledPatterns, readEnabledModelPatterns } from '../pi/modelScope.js';
import { parsePiBuiltinCommand, PI_BUILTIN_SLASH_COMMANDS } from '../pi/builtinSlashCommands.js';
import { withPromptTemplateBodies } from '../pi/promptTemplateBodies.js';
import { getCopilotEntitlements } from '../pi/copilotModels.js';
import { PiPackageService, type PiPackageOperations } from '../pi/PiPackageService.js';
import type { RemoteManager } from '../remote/RemoteManager.js';
import { SnapshotBuilder } from '../journal/SnapshotBuilder.js';
import { TRANSCRIPT_MESSAGE_PAGE_SIZE, transcriptMessagePage } from '../journal/transcriptMessagePage.js';
import { SystemMetricsService } from '../metrics/SystemMetricsService.js';
import { AgentsService } from '../pi/agents/AgentsService.js';
import { StdioPiTransport } from '../pi/StdioPiTransport.js';
import { SideConversationManager } from '../side/SideConversationManager.js';
import { reportClientTiming } from '../config/devLog.js';
import { formatClientTimings, parseClientTimings } from './clientTimings.js';
import type {
  PcpCommand,
  PcpAck,
  PcpResult,
  PcpErrorCode,
  PcpResultState,
  PiAvailableModel,
  PcpEvent
} from '@piframe/pcp-ts';
import { isPcpErrorCode } from '@piframe/pcp-ts';
import {
  createCodedError,
  errorCode,
  errorMessage,
  isRecord,
  readProperty,
  type JsonRecord
} from '../errors/errors.js';

/** The display name: Pi's name, else its id. Empty when neither is set (never the string "undefined"). */
export function modelName(model: PiModelInfo): string {
  if (model.name != null) return String(model.name);
  return model.id != null ? String(model.id) : '';
}

/** The sorted input-token thresholds of a model's price tiers; anything that is not a finite number is dropped. */
export function inputTierThresholds(cost: unknown): number[] {
  const tiers: unknown = readProperty(cost, 'tiers');
  if (!Array.isArray(tiers)) return [];
  return tiers
    .map((tier: unknown) => readProperty(tier, 'inputTokensAbove'))
    .filter((n): n is number => typeof n === 'number' && Number.isFinite(n))
    .sort((a, b) => a - b);
}

/** The error hint a caught value carries, when it is a string. */
function hintOf(err: unknown): string | undefined {
  const hint = readProperty(err, 'hint');
  return typeof hint === 'string' ? hint : undefined;
}

/** The structured details a caught value carries: an object or an array; anything else is dropped. */
function detailsOf(err: unknown): Record<string, unknown> | unknown[] | undefined {
  const details = readProperty(err, 'details');
  if (Array.isArray(details)) return details;
  return isRecord(details) ? details : undefined;
}

function getOrCreateAuthDeviceId(): string {
  const directory = getPiFrameBaseDir();
  const file = path.join(directory, 'auth-device-id');
  fs.mkdirSync(directory, { recursive: true, mode: 0o700 });
  try {
    const existing = fs.readFileSync(file, 'utf8').trim();
    if (/^[0-9a-f-]{36}$/i.test(existing)) return existing;
    throw new Error('Invalid PiFrame auth device ID file.');
  } catch (error: unknown) {
    if (errorCode(error) !== 'ENOENT') throw error;
  }
  const id = randomUUID();
  try {
    fs.writeFileSync(file, id, { encoding: 'utf8', flag: 'wx', mode: 0o600 });
    return id;
  } catch (error: unknown) {
    if (errorCode(error) !== 'EEXIST') throw error;
    const existing = fs.readFileSync(file, 'utf8').trim();
    if (/^[0-9a-f-]{36}$/i.test(existing)) return existing;
    throw new Error('Invalid PiFrame auth device ID file.');
  }
}

const SHARED_READ_COMMANDS = new Set([
  'workspace.refresh',
  'workspace.listFiles',
  'session.subagents',
  'session.getStats',
  'agent.getModels',
  'agent.getCommands'
]);

// How long a queued message waits for a running compaction to finish before it is delivered anyway.
const COMPACTION_WAIT_MS = 10 * 60_000;

// How often the queued message re-checks whether the compaction has ended.
const COMPACTION_POLL_MS = 200;

export class Dispatcher {
  private registry: SessionRegistry;
  private connectionManager: ConnectionManager;
  private deduplicator = new CommandDeduplicator();
  private sharedReads = new Map<string, Promise<any>>();
  private workspaceService = new WorkspaceService();
  private sessionIndex: SessionIndex;
  private piPackages: PiPackageOperations;
  private remoteManager?: RemoteManager;
  private metricsService: SystemMetricsService;
  private agentsService: AgentsService;
  private sideManager: SideConversationManager;
  private workspaceWatcher: WorkspaceWatcher;

  constructor(
    registry: SessionRegistry,
    connectionManager: ConnectionManager,
    piPackages?: PiPackageOperations,
    remoteManager?: RemoteManager,
    metricsService?: SystemMetricsService,
    agentsService?: AgentsService,
    sideManager?: SideConversationManager
  ) {
    this.registry = registry;
    this.connectionManager = connectionManager;
    this.sessionIndex = registry.getIndex();
    this.piPackages = piPackages ?? new PiPackageService(registry.getPiExecutablePath());
    this.remoteManager = remoteManager;
    this.metricsService = metricsService ?? new SystemMetricsService();
    this.agentsService =
      agentsService ??
      new AgentsService({
        getAvailableModels: () => this.fetchAvailableModelsForAgents()
      });
    this.sideManager =
      sideManager ??
      new SideConversationManager({
        piExecutablePath: registry.getPiExecutablePath(),
        connectionManager,
        sessionRegistry: registry
      });

    // workspace.changed is a nudge to re-read the status, not history: it skips the journal, like system.metrics.
    this.workspaceWatcher = new WorkspaceWatcher({
      ...createWorkspaceWatchDeps(),
      emit: (sessionIds, rootPath) => {
        for (const sessionId of sessionIds) {
          this.connectionManager.broadcast(sessionId, {
            protocol: 1,
            kind: 'event',
            id: `evt_${ulid()}`,
            ts: Date.now(),
            sessionId,
            seq: 0,
            type: 'workspace.changed',
            payload: { rootPath }
          } as PcpEvent);
        }
      }
    });

    this.connectionManager.onClose?.((conn) => {
      this.metricsService.handleConnectionClose(conn.id);
      this.workspaceWatcher.dropConnection(conn.id);
    });

    if (this.remoteManager) {
      this.remoteManager.on('statusChanged', (status) => {
        // Broadcast ONLY to local connections (H2/H4: never leak pairing secrets or client IPs to remote devices)
        this.connectionManager.broadcastLocal('@daemon', {
          protocol: 1,
          kind: 'event',
          id: `ev_${ulid()}`,
          ts: Date.now(),
          sessionId: '@daemon',
          seq: 0,
          type: 'remote.statusChanged',
          payload: status
        } as PcpEvent);
      });
    }
  }

  public getMetricsService(): SystemMetricsService {
    return this.metricsService;
  }

  public getAgentsService(): AgentsService {
    return this.agentsService;
  }

  public getSideManager(): SideConversationManager {
    return this.sideManager;
  }

  /** Watches the repository of a session a client attached to, so the client hears when its Git status changes. */
  public watchWorkspace(conn: Connection, sessionId: string): void {
    const cwd = this.registry.getSession(sessionId)?.cwd;
    if (cwd) this.workspaceWatcher.watch(conn.id, sessionId, cwd);
  }

  public unwatchWorkspace(conn: Connection, sessionId: string): void {
    this.workspaceWatcher.unwatch(conn.id, sessionId);
  }

  public async dispose(): Promise<void> {
    this.metricsService.stop();
    this.workspaceWatcher.dispose();
    await this.sideManager.dispose();
  }

  private async reloadWorkerSession(sessionId: string): Promise<{ reloaded: true }> {
    const session = this.registry.getSession(sessionId);
    if (session?.isStreaming || session?.isCompacting) {
      throw createCodedError('Wait for the answer to finish before reloading.', 'COMMAND_REJECTED');
    }
    const worker = await this.registry.ensureWorkerForSession(sessionId);
    // The internal extension command calls Pi's ctx.reload(), which re-runs session_start and resets the context policy.
    await worker.send({ command: 'prompt', arguments: { message: '/piframe-reload' } });
    const policy = readContextPolicy(sessionId);
    await applyContextPolicy(worker, policy);
    return { reloaded: true };
  }

  private async runPiAuthAction(conn: Connection, sessionId: string, action: 'login' | 'logout'): Promise<void> {
    const session = this.registry.getSession(sessionId);
    if (!session) throw Object.assign(new Error(`Session ${sessionId} not found`), { code: 'SESSION_NOT_FOUND' });
    if (session.isStreaming || session.isCompacting) {
      throw Object.assign(new Error('Wait for the answer to finish before managing authentication.'), {
        code: 'COMMAND_REJECTED'
      });
    }
    const worker = await this.registry.ensureWorkerForSession(sessionId);
    // Only this connection, which the remote allowlist makes a local one, hears about the sign-in (PCP spec 5.5).
    const sink: AuthSink = {
      channel: `${AUTH_CHANNEL_PREFIX}${randomUUID()}`,
      deliver: (step) => {
        conn.send({
          protocol: 1,
          kind: 'event',
          id: `evt_${ulid()}`,
          ts: Date.now(),
          sessionId,
          seq: 0,
          type: 'auth.step',
          payload: { ...step }
        });
      }
    };
    session.authSink = sink;
    const args = { channel: sink.channel, ...(action === 'login' ? { deviceId: getOrCreateAuthDeviceId() } : {}) };
    try {
      await worker.send({
        command: 'prompt',
        arguments: { message: `/piframe-auth-${action} ${JSON.stringify(args)}` },
        timeoutMs: 11 * 60 * 1000
      });
      // Pi answers after its last step, but the session reads queued events in microtasks: let them run first.
      await new Promise((resolve) => setImmediate(resolve));
    } finally {
      if (session.authSink === sink) {
        session.authSink = null;
        session.uiBroker.cancelLocalOnly();
      }
    }
  }

  private async fetchAvailableModelsForAgents(): Promise<{ models: PiAvailableModel[]; warning?: string }> {
    let rawModels: PiModelInfo[] = [];
    let warning: string | undefined;

    const activeWorker = this.registry.getSupervisor().getActiveWorker();
    if (activeWorker) {
      try {
        const res = await activeWorker.send({ command: 'get_available_models' });
        if (Array.isArray(res.data?.models)) {
          rawModels = res.data.models;
        }
      } catch (err: unknown) {
        warning = `Failed to get models from active worker: ${errorMessage(err) || 'unknown error'}`;
      }
    } else {
      const piPath = this.registry.getPiExecutablePath();
      if (piPath) {
        let tempWorker: StdioPiTransport | null = null;
        try {
          tempWorker = new StdioPiTransport({
            executablePath: piPath,
            capabilities: this.registry.getSupervisor().getCapabilities()
          });
          await tempWorker.start({ cwd: os.tmpdir(), args: ['--mode', 'rpc'] });
          const res = await tempWorker.send({ command: 'get_available_models', timeoutMs: 10000 });
          if (Array.isArray(res.data?.models)) {
            rawModels = res.data.models;
          }
        } catch (err: unknown) {
          warning = `Pi is not available to query models: ${errorMessage(err) || 'unknown error'}`;
        } finally {
          if (tempWorker) {
            try {
              await tempWorker.stop({ graceMs: 1000 });
            } catch {}
          }
        }
      } else {
        warning = 'Pi executable is not configured';
      }
    }

    if (rawModels.length === 0) {
      return { models: [], warning };
    }

    const entitlements = await getCopilotEntitlements().catch(() => ({
      diagnostic: { available: true, message: '' },
      allowedModelIds: new Set<string>()
    }));

    const filtered = filterModelsByEnabledPatterns(
      rawModels.filter(
        (model: PiModelInfo) =>
          model.provider !== 'github-copilot' ||
          (entitlements.diagnostic.available &&
            typeof model.id === 'string' &&
            entitlements.allowedModelIds.has(model.id))
      ),
      readEnabledModelPatterns()
    );

    const mapped: PiAvailableModel[] = filtered.map((m: PiModelInfo) => {
      const fullId = m.provider ? `${m.provider}/${m.id}` : String(m.id);
      return {
        id: fullId,
        name: modelName(m),
        contextWindow: typeof m.contextWindow === 'number' ? m.contextWindow : 0,
        reasoning: !!m.reasoning,
        tiers: inputTierThresholds(m.cost)
      };
    });

    return { models: mapped, warning };
  }

  public async handle(conn: Connection, cmd: PcpCommand): Promise<void> {
    const commandId = cmd.commandId;
    const type = cmd.type;

    // 1. Check idempotency / deduplication
    const existing = this.deduplicator.get(commandId);
    if (existing) {
      if (existing.state === 'executing') {
        this.sendAck(conn, commandId);
        existing.waiters.push((payload) => {
          this.sendResult(
            conn,
            commandId,
            payload.state === 'completed' ? 'deduplicated' : payload.state,
            payload.data,
            payload.error
          );
        });
        return;
      }

      this.sendAck(conn, commandId);
      this.sendResult(
        conn,
        commandId,
        existing.state === 'completed' ? 'deduplicated' : existing.state,
        existing.resultPayload?.data,
        existing.resultPayload?.error
      );
      return;
    }

    // Register new command record
    this.deduplicator.register(commandId, type);

    // 2. Immediate ACK
    this.sendAck(conn, commandId);

    // 3. Execute command
    try {
      const data = await this.executeShared(conn, cmd);
      const payload = this.deduplicator.complete(commandId, 'completed', data);
      this.sendResult(conn, commandId, 'completed', payload.data);
    } catch (err: unknown) {
      const rawCode = errorCode(err);
      const code = typeof rawCode === 'string' ? rawCode : undefined;
      const isRejected =
        code === 'COMMAND_REJECTED' ||
        code === 'CONFIG_INVALID' ||
        code === 'SESSION_NOT_FOUND' ||
        code === 'BRANCH_INVALID_NAME' ||
        code === 'BRANCH_NOT_FOUND' ||
        code === 'WORKSPACE_DIRTY' ||
        (code ?? '').startsWith('WORKSPACE_') ||
        (code ?? '').startsWith('REMOTE_') ||
        (code ?? '').startsWith('SIDE_');
      const state = isRejected ? 'rejected' : 'failed';
      const payload = this.deduplicator.complete(commandId, state, undefined, errorMessage(err));

      // Codes outside the protocol list fall back to the generic code for their class.
      const payloadCode: PcpErrorCode = isPcpErrorCode(code) ? code : isRejected ? 'COMMAND_REJECTED' : 'INTERNAL';
      // Send detailed PcpError envelope first, before terminal command.result
      conn.send({
        protocol: 1,
        kind: 'error',
        id: `err_${ulid()}`,
        ts: Date.now(),
        commandId,
        type: 'error',
        payload: {
          code: payloadCode,
          message: errorMessage(err),
          hint: hintOf(err),
          details: detailsOf(err)
        }
      });

      this.sendResult(conn, commandId, state, undefined, payload.error);
    }
  }

  /**
   * Identical read commands from one connection that arrive while the first is still running share its result.
   * On startup the app asks for the same workspace status, models and subagents several times per session,
   * and each copy spawned git or Pi requests that slowed every other command.
   */
  private executeShared(conn: Connection, cmd: PcpCommand): Promise<any> {
    if (!SHARED_READ_COMMANDS.has(cmd.type) || !cmd.sessionId) return this.execute(conn, cmd);
    const key = `${conn.id}|${cmd.type}|${cmd.sessionId}|${JSON.stringify(cmd.payload ?? {})}`;
    const running = this.sharedReads.get(key);
    if (running) return running;
    const task = this.execute(conn, cmd).finally(() => this.sharedReads.delete(key));
    this.sharedReads.set(key, task);
    return task;
  }

  private sendAck(conn: Connection, commandId: string): void {
    conn.send({
      protocol: 1,
      kind: 'ack',
      id: `ack_${ulid()}`,
      ts: Date.now(),
      commandId,
      type: 'command.ack',
      payload: { state: 'accepted' }
    } as PcpAck);
  }

  private sendResult(conn: Connection, commandId: string, state: PcpResultState, data?: unknown, error?: string): void {
    conn.send({
      protocol: 1,
      kind: 'result',
      id: `res_${ulid()}`,
      ts: Date.now(),
      commandId,
      type: 'command.result',
      payload: { state, data, error }
    } as PcpResult);
  }

  /** The entry ids of a session's stored pins. */
  private pinnedIds(sessionId: string): string[] {
    return readPins(sessionId).map((pin) => pin.entryId);
  }

  private async requireWorkspaceSession(
    sessionId?: string
  ): Promise<NonNullable<ReturnType<SessionRegistry['getSession']>>> {
    if (!sessionId)
      throw Object.assign(new Error('sessionId is required for workspace commands.'), { code: 'SESSION_NOT_FOUND' });
    let session = this.registry.getSession(sessionId);
    if (!session) {
      try {
        session = await this.registry.openSession(sessionId);
      } catch (_) {}
    }
    if (!session) throw Object.assign(new Error(`Session ${sessionId} not found.`), { code: 'SESSION_NOT_FOUND' });
    return session;
  }

  /** The folder a workspace command acts on: the session folder, or the worktree `payload.folder` names (#176). */
  private workspaceFolder(
    session: NonNullable<ReturnType<SessionRegistry['getSession']>>,
    payload: unknown
  ): Promise<string> {
    const folder = typeof payload === 'object' && payload !== null ? Reflect.get(payload, 'folder') : undefined;
    return this.workspaceService.resolveFolder(session.cwd, folder);
  }

  private assertWorkspaceWritable(session: NonNullable<ReturnType<SessionRegistry['getSession']>>): void {
    if (session.readOnly) {
      throw Object.assign(new Error('Repository writes are disabled for read-only sessions.'), {
        code: 'COMMAND_REJECTED'
      });
    }
    const activeTool = Array.from(session.activeTools.values()).some((tool) => tool.isRunning);
    if (
      activeTool ||
      session.isStreaming ||
      session.isCompacting ||
      ['working', 'retrying', 'compacting', 'awaiting_user'].includes(session.status)
    ) {
      throw Object.assign(new Error('Repository writes are disabled while the Pi worker is active.'), {
        code: 'COMMAND_REJECTED'
      });
    }
  }

  private async validateSessionCwd(candidateCwd?: unknown): Promise<string> {
    const raw = typeof candidateCwd === 'string' ? candidateCwd.trim() : '';
    if (!raw) {
      return process.env.INIT_CWD || process.cwd();
    }
    const resolved = path.resolve(raw);
    if (!fs.existsSync(resolved)) {
      throw Object.assign(new Error(`Directory '${raw}' does not exist`), {
        code: 'WORKSPACE_NOT_FOUND'
      });
    }
    const stat = fs.statSync(resolved);
    if (!stat.isDirectory()) {
      throw Object.assign(new Error(`Path '${raw}' is not a directory`), {
        code: 'WORKSPACE_INVALID'
      });
    }
    return resolved;
  }

  /** Hands a prompt to the session's worker. [commit] runs immediately before the write. */
  private async deliverPrompt(session: Session, payload: JsonRecord, commit?: () => void): Promise<unknown> {
    // §2.8 Rule: If streaming is active, require explicit streamingBehavior
    if (session.isStreaming && !payload.streamingBehavior) {
      const err = createCodedError(
        'Agent is streaming. Specify streamingBehavior ("steer" or "followUp").',
        'COMMAND_REJECTED',
        'Use Steer or Follow-up while the agent is streaming.'
      );
      throw err;
    }

    // Pi refuses prompts while a compaction runs; deliver the message once it ends instead of failing it.
    for (const deadline = Date.now() + COMPACTION_WAIT_MS; session.isCompacting && Date.now() < deadline;) {
      await new Promise((resolve) => setTimeout(resolve, COMPACTION_POLL_MS));
    }

    const worker = await this.registry.ensureWorkerForSession(session.id);
    commit?.();

    if (payload.streamingBehavior === 'steer' || payload.streamingBehavior === 'followUp') {
      // Pi's prompt queues while its run is active and starts a run when idle. A bare steer/follow_up
      // sent just as the run ends (e.g. during post-run compaction) would sit in the queue unanswered.
      const res = await worker.send({
        command: 'prompt',
        arguments: { message: payload.text, images: payload.images, streamingBehavior: payload.streamingBehavior }
      });
      return res.data;
    } else {
      try {
        const res = await worker.send({
          command: 'prompt',
          arguments: { message: payload.text, images: payload.images }
        });
        return res.data;
      } catch (error) {
        // The daemon can see the run as idle while Pi still owns it (between agent_end and agent_settled,
        // or during a retry). Pi then rejects a plain prompt; queue it as a follow-up instead of failing.
        if (!/already processing/i.test(String((error as Error)?.message ?? error))) throw error;
        session.isStreaming = true;
        const res = await worker.send({
          command: 'follow_up',
          arguments: { message: payload.text, images: payload.images }
        });
        return res.data;
      }
    }
  }

  private async execute(conn: Connection, cmd: PcpCommand): Promise<any> {
    const payload = (cmd.payload || {}) as Record<string, any>;
    const sessionId = cmd.sessionId;

    // -------------------------------------------------------------------------
    // STRICT DEFAULT-DENY ALLOWLIST FOR REMOTE CONNECTIONS (C1, C2)
    // -------------------------------------------------------------------------
    if (conn.isRemote) {
      // 1. Verify that the device credential is still active in the database
      let dev = this.remoteManager?.getAuthManager().getDevice(conn.deviceId);
      if (!dev) {
        conn.close(4003, 'Device Revoked');
        throw Object.assign(new Error('Remote device is not registered or has expired'), {
          code: 'REMOTE_FORBIDDEN'
        });
      }

      const mode = dev.mode; // 'view' | 'control'

      // Commands permitted in 'view' mode (observability and non-mutating inspection, plus abort/interrupt)
      const VIEW_ALLOWED = new Set([
        'session.list',
        'session.attach',
        'session.detach',
        'session.getStats',
        'session.getEntries',
        'session.getHistory',
        'session.getTree',
        'session.getPins',
        'session.listSurfaces',
        'session.getSurface',
        // Checks a definition for a preview and changes nothing.
        'surface.validate',
        'session.subagents',
        'session.getSubagentEntries',
        'agent.getModels',
        'agent.getThinkingLevels',
        'agent.getCommands',
        'surface.getPreferences',
        'agent.abort',
        'agent.interrupt',
        // Like abort: stopping a runaway background agent is a safety control.
        'session.stopSubagent',
        'workspace.refresh',
        'workspace.getDiff',
        'workspace.listFiles',
        'workspace.readFile',
        'workspace.listBranches',
        'workspace.listWorktrees',
        'side.abort',
        'side.close',
        // Writes only to the daemon's own log: how a paired phone measures its launch (#227).
        'client.reportTimings'
      ]);

      // Additional commands permitted ONLY in 'control' mode
      const CONTROL_EXTRA = new Set([
        'agent.prompt',
        'agent.steer',
        'agent.followUp',
        'agent.clearQueue',
        'agent.compact',
        'agent.setContextWindowOverride',
        'agent.setCompactionReservePercent',
        'agent.setAutoCompaction',
        'agent.setAutoRetry',
        'agent.setSteeringMode',
        'agent.setFollowUpMode',
        'agent.setModel',
        'agent.setThinkingLevel',
        'ui.claim',
        'ui.respond',
        'session.create',
        'surface.setPreferences',
        // It reaches the running agent, so a view-only device may not send it.
        'surface.reportFailure',
        'session.saveSurface',
        'session.rename',
        'session.fork',
        'session.clone',
        'session.closeWorker',
        'session.pin',
        'session.unpin',
        'workspace.saveFile',
        'workspace.gitAction',
        'workspace.switchBranch',
        'workspace.repairWorktree',
        'side.open',
        'side.prompt'
      ]);

      if (cmd.type === 'session.open') {
        // session.open without continue is allowed in 'view'; with continue requires 'control'
        if (mode === 'view' && payload.continue === true) {
          throw Object.assign(new Error('Action blocked: continuing a session requires control mode permission.'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
      } else if (cmd.type === 'system.metrics.subscribe' || cmd.type === 'system.metrics.unsubscribe') {
        throw Object.assign(new Error(`Action blocked: command '${cmd.type}' is only available locally.`), {
          code: 'REMOTE_FORBIDDEN'
        });
      } else if (VIEW_ALLOWED.has(cmd.type)) {
        // Allowed in both view and control modes
      } else if (mode === 'control' && CONTROL_EXTRA.has(cmd.type)) {
        // Allowed in control mode
      } else {
        throw Object.assign(
          new Error(`Action blocked: command '${cmd.type}' is not permitted for remote connections in '${mode}' mode.`),
          { code: 'REMOTE_FORBIDDEN' }
        );
      }
    }

    if (sessionId && (sessionId.startsWith('side_') || this.sideManager.hasStream(sessionId))) {
      if (cmd.type === 'session.attach') {
        await this.sideManager.handleAttach(sessionId, conn, payload?.lastSeq, cmd.commandId);
        return { attached: true, sessionId };
      }
      if (cmd.type === 'session.detach') {
        this.sideManager.handleDetach(sessionId, conn);
        return { detached: true, sessionId };
      }
      if (cmd.type === 'side.prompt' || cmd.type === 'side.abort' || cmd.type === 'side.close') {
        const streamThread = this.sideManager.getSideByStreamId(sessionId) ?? this.sideManager.getSide(sessionId);
        const resolvedSideId = streamThread?.sideId ?? sessionId;
        if (!payload?.sideId || (payload.sideId !== sessionId && payload.sideId !== resolvedSideId)) {
          throw Object.assign(
            new Error(`Side conversation payload sideId '${payload?.sideId}' does not match stream '${sessionId}'`),
            { code: 'COMMAND_REJECTED' }
          );
        }
        // Allowed to proceed to switch (cmd.type)
      } else {
        throw Object.assign(new Error('Side conversation streams are read-only'), {
          code: 'SIDE_STREAM_READ_ONLY'
        });
      }
    }

    switch (cmd.type) {
      // -----------------------------------------------------------------------
      // Remote Access Management (LOCAL ONLY)
      // -----------------------------------------------------------------------
      case 'remote.getStatus': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.getStatus is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        if (!this.remoteManager) {
          return { enabled: false, state: 'stopped', devices: [], options: { defaultMode: 'view' } };
        }
        return this.remoteManager.getStatus();
      }

      case 'remote.start': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.start is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        return await this.remoteManager.start(payload as Parameters<RemoteManager['start']>[0]);
      }

      case 'remote.installCloudflared': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.installCloudflared is only available locally'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        return await this.remoteManager.installCloudflared();
      }

      case 'remote.installTailscale': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.installTailscale is only available locally'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        return await this.remoteManager.installTailscale();
      }

      case 'remote.setTailscaleHostname': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.setTailscaleHostname is only available locally'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        const hostname = String(payload.hostname || '');
        return this.remoteManager.setTailscaleHostname(hostname);
      }

      case 'remote.stop': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.stop is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        return await this.remoteManager.stop();
      }

      case 'remote.generatePairing': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.generatePairing is only available locally'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        return this.remoteManager.generatePairing(payload.ttlMs);
      }

      case 'remote.setDeviceMode': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.setDeviceMode is only available locally'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        const deviceId = String(payload.deviceId || '');
        const mode = payload.mode;
        if (!deviceId) throw Object.assign(new Error('Missing deviceId'), { code: 'COMMAND_REJECTED' });
        if (mode !== 'view' && mode !== 'control') {
          throw Object.assign(new Error('Invalid mode: must be view or control'), { code: 'COMMAND_REJECTED' });
        }
        const ok = this.remoteManager.setDeviceMode(deviceId, mode);
        return { ok, deviceId, mode };
      }

      case 'remote.revokeDevice': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.revokeDevice is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        const deviceId = String(payload.deviceId || '');
        if (!deviceId) throw Object.assign(new Error('Missing deviceId'), { code: 'COMMAND_REJECTED' });
        const ok = this.remoteManager.revokeDevice(deviceId);
        return { ok, deviceId };
      }

      case 'remote.revokeAll': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.revokeAll is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        this.remoteManager.revokeAll();
        return { ok: true };
      }

      case 'remote.setOptions': {
        if (conn.isRemote) {
          throw Object.assign(new Error('remote.setOptions is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        if (!this.remoteManager) {
          throw Object.assign(new Error('Remote manager is not initialized'), { code: 'COMMAND_REJECTED' });
        }
        return this.remoteManager.setOptions(payload as Parameters<RemoteManager['setOptions']>[0]);
      }

      // -----------------------------------------------------------------------
      // Pi Packages Management (LOCAL ONLY)
      // -----------------------------------------------------------------------
      case 'pi.packages.list':
        if (conn.isRemote) {
          throw Object.assign(new Error('pi.packages is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        return { packages: await this.piPackages.list(payload.checkUpdates === true) };

      case 'pi.packages.update':
        if (conn.isRemote) {
          throw Object.assign(new Error('pi.packages is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        return await this.piPackages.update(String(payload.source ?? ''));

      case 'pi.packages.remove':
        if (conn.isRemote) {
          throw Object.assign(new Error('pi.packages is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        return await this.piPackages.remove(String(payload.source ?? ''));

      case 'pi.packages.pin':
        if (conn.isRemote) {
          throw Object.assign(new Error('pi.packages is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        return await this.piPackages.pin(String(payload.source ?? ''), String(payload.version ?? ''));

      // -----------------------------------------------------------------------
      // Pi Subagents Management (LOCAL ONLY)
      // -----------------------------------------------------------------------
      case 'pi.agents.get': {
        if (conn.isRemote) {
          throw Object.assign(new Error('pi.agents is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        return await this.agentsService.getAgents(payload.cwd);
      }

      case 'pi.agents.update': {
        if (conn.isRemote) {
          throw Object.assign(new Error('pi.agents is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        return await this.agentsService.updateAgents(payload.changes, payload.cwd);
      }

      // -----------------------------------------------------------------------
      // Daemon configuration (LOCAL ONLY)
      // -----------------------------------------------------------------------
      case 'daemon.getConfig': {
        if (conn.isRemote) {
          throw Object.assign(new Error('daemon.getConfig is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        return loadConfig();
      }

      case 'daemon.setConfig': {
        if (conn.isRemote) {
          throw Object.assign(new Error('daemon.setConfig is only available locally'), { code: 'REMOTE_FORBIDDEN' });
        }
        const patch = payload;
        // Strictly prohibit modifying remote or web sections through generic daemon.setConfig
        if ('remote' in patch || 'web' in patch) {
          throw Object.assign(
            new Error('daemon.setConfig cannot modify "remote" or "web" sections. Use remote.* commands.'),
            { code: 'CONFIG_INVALID' }
          );
        }

        if (patch.workerIdleTimeoutMs !== undefined) {
          const ms = Number(patch.workerIdleTimeoutMs);
          if (isNaN(ms) || ms < 0 || ms > 86400000) {
            throw createCodedError('workerIdleTimeoutMs must be between 0 and 86400000 ms', 'CONFIG_INVALID');
          }
        }
        const updated = patchConfig(patch);
        this.registry.getSupervisor().updateIdleTimeout(updated.workerIdleTimeoutMs);

        // Broadcast to LOCAL connections ONLY
        this.connectionManager.broadcastLocal('@daemon', {
          protocol: 1,
          kind: 'event',
          id: `evt_${ulid()}`,
          ts: Date.now(),
          sessionId: '@daemon',
          seq: 0,
          type: 'daemon.configChanged',
          payload: { config: updated }
        } as PcpEvent);

        return updated;
      }

      // -----------------------------------------------------------------------
      // Client timings (#227): written to the daemon's local log, sent nowhere.
      // -----------------------------------------------------------------------
      case 'client.reportTimings': {
        reportClientTiming(formatClientTimings(parseClientTimings(payload), conn.isRemote));
        return {};
      }

      // -----------------------------------------------------------------------
      // System Metrics (LOCAL ONLY)
      // -----------------------------------------------------------------------
      case 'system.metrics.subscribe': {
        if (conn.isRemote) {
          throw Object.assign(new Error('system.metrics.subscribe is only available locally'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        if (payload && Object.keys(payload).length > 0) {
          throw Object.assign(new Error('system.metrics.subscribe payload must be empty'), {
            code: 'COMMAND_REJECTED'
          });
        }
        return await this.metricsService.subscribe(conn);
      }

      case 'system.metrics.unsubscribe': {
        if (conn.isRemote) {
          throw Object.assign(new Error('system.metrics.unsubscribe is only available locally'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        if (payload && Object.keys(payload).length > 0) {
          throw Object.assign(new Error('system.metrics.unsubscribe payload must be empty'), {
            code: 'COMMAND_REJECTED'
          });
        }
        this.metricsService.unsubscribe(conn.id);
        return {};
      }

      // -----------------------------------------------------------------------
      // Session Management
      // -----------------------------------------------------------------------
      case 'session.list': {
        const sessions = await this.registry.listSessions(
          payload?.query,
          payload?.limit,
          payload?.includeSubsessions === true,
          payload?.waitForInitialIndex === true
        );
        const activeSessionIds = this.registry
          .getAllSessions()
          .filter((session) => !session.readOnly)
          .map((session) => session.id);
        return { sessions, activeSessionIds };
      }

      case 'session.subagents': {
        if (!sessionId) throw new Error('sessionId is required for session.subagents');
        const subagents = await this.registry.getSubagents(sessionId);
        const runtime = this.registry.subagentRuntime(sessionId);
        // Whether anything still runs in the worker, so the app can settle
        // workflows without guessing from idle time.
        const live = runtime.live?.available
          ? { anyRunning: runtime.live.anyRunning, idleSince: runtime.live.idleSince, workerAlive: true }
          : { workerAlive: runtime.workerAlive, workerGone: runtime.workerGone };
        return { subagents, live };
      }

      case 'session.getSubagentEntries': {
        if (!sessionId) throw new Error('sessionId is required for session.getSubagentEntries');
        const childSessionId = String(payload?.childSessionId ?? '').trim();
        if (!childSessionId) throw new Error('childSessionId is required for session.getSubagentEntries');
        const entries = await this.registry.getSubagentEntries(sessionId, childSessionId);
        return { sessionId: childSessionId, entries: entries.map(SnapshotBuilder.sanitizeEntry) };
      }

      case 'session.stopSubagent': {
        if (!sessionId) throw new Error('sessionId is required for session.stopSubagent');
        const agentId = String(payload?.agentId ?? '').trim();
        if (!agentId) throw new Error('agentId is required for session.stopSubagent');
        return await this.registry.stopSubagent(sessionId, agentId);
      }

      case 'session.create': {
        const cwd = await this.validateSessionCwd(payload.cwd);
        const session = await this.registry.createSession({
          cwd,
          name: payload.name
        });
        // Start Pi now: its cold start takes seconds and would otherwise stall the first prompt.
        // A prompt that arrives meanwhile joins the same start; failures resurface on that prompt.
        void this.registry.ensureWorkerForSession(session.id).catch(() => {});
        return { session: session.getSessionMeta() };
      }

      case 'session.open': {
        if (!sessionId) throw new Error('sessionId is required for session.open');
        const cwd = payload.cwd ? await this.validateSessionCwd(payload.cwd) : undefined;
        const session =
          payload.continue === true
            ? await this.registry.continueSession(sessionId, payload.confirmed === true)
            : await this.registry.openSession(sessionId, cwd);
        if (
          !session.readOnly &&
          (session.status === 'worker_error' || !session.worker || !session.worker.health().alive)
        ) {
          await this.registry.getSupervisor().reconcileAndRespawn(session);
        }
        return { session: session.getSessionMeta() };
      }

      case 'session.attach': {
        return { attached: true, sessionId };
      }

      case 'session.detach': {
        return { detached: true, sessionId };
      }

      case 'session.getStats': {
        if (!sessionId) throw new Error('sessionId required for session.getStats');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({ command: 'get_session_stats' });
        const data = res && res.data ? { ...res.data } : {};
        const session = this.registry.getSession(sessionId);
        const state = (await worker.send({ command: 'get_state' })).data;
        const usage = state?.model?.piframeContextUsage;
        const window = session?.contextWindowOverride ?? physicalModel(state?.model)?.contextWindow;
        if (usage && typeof window === 'number' && window > 0) {
          const tokens = usage.tokens ?? session?.postCompactionTokens ?? null;
          data.contextUsage = {
            tokens,
            contextWindow: window,
            percent: typeof tokens === 'number' ? (tokens / window) * 100 : null
          };
        }
        const sessionFile = data.sessionFile || session?.sessionFile;
        if (sessionFile) {
          const meta = this.sessionIndex.extractSessionMetadata(
            sessionFile,
            await this.sessionIndex.readSessionText(sessionFile)
          );
          if (meta.usage?.byModel) {
            data.byModel = meta.usage.byModel;
            data.models = meta.usage.models;
          }
        }
        return data;
      }

      case 'session.getEntries': {
        if (!sessionId) throw new Error('sessionId required for session.getEntries');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'get_entries',
          arguments: payload.since ? { since: payload.since } : {}
        });
        return res.data;
      }

      case 'session.closeWorker': {
        if (!sessionId) throw new Error('sessionId is required for session.closeWorker');
        await this.sideManager.onParentSessionClosed(sessionId);
        await this.registry.closeWorker(sessionId);
        return { closed: true };
      }

      case 'session.delete': {
        if (!sessionId) throw new Error('sessionId is required for session.delete');
        await this.sideManager.onParentSessionClosed(sessionId);
        await this.registry.deleteSession(sessionId);
        deletePins(sessionId);
        return { deleted: true, sessionId };
      }

      // -----------------------------------------------------------------------
      // Side Conversation Commands
      // -----------------------------------------------------------------------
      case 'side.open': {
        return await this.sideManager.open({
          parentSessionId: payload.sessionId || sessionId,
          question: payload.question,
          conn
        });
      }

      case 'side.prompt': {
        if (!payload || typeof payload.text !== 'string' || payload.text.trim().length === 0) {
          throw Object.assign(new Error('Prompt text cannot be empty'), {
            code: 'COMMAND_REJECTED'
          });
        }
        return await this.sideManager.prompt(payload.sideId, payload.text);
      }

      case 'side.abort': {
        return await this.sideManager.abort(payload.sideId);
      }

      case 'side.close': {
        return await this.sideManager.close(payload.sideId, 'user');
      }

      // -----------------------------------------------------------------------
      // Agent Commands
      // -----------------------------------------------------------------------
      case 'agent.prompt': {
        if (!sessionId) throw new Error('sessionId required for agent.prompt');
        const session = this.registry.getSession(sessionId);
        if (!session) {
          const err = createCodedError(`Session ${sessionId} not found`, 'SESSION_NOT_FOUND');
          throw err;
        }

        const builtin = parsePiBuiltinCommand(String(payload.text ?? ''));
        if (builtin) {
          // /reload has a PiFrame runtime equivalent. Other native TUI commands are dispatched by the chat UI.
          if (builtin.name === 'reload' && !builtin.args && !payload.images?.length) {
            return this.reloadWorkerSession(sessionId);
          }
          const err = createCodedError(
            `/${builtin.name} is a Pi built-in command and cannot be sent as model text.`,
            'COMMAND_REJECTED',
            'Use the PiFrame slash-command action.'
          );
          throw err;
        }

        // A form submission is checked and accepted once before Pi sees it, and so are references to views.
        const deliver = (commit: () => void) => this.deliverPrompt(session, payload, commit);
        if (payload.surface !== undefined) return submitSurfaceOnce(session, payload, deliver);
        if (payload.referenceSubmissionId !== undefined) return sendReferencesOnce(session, payload, deliver);
        assertSurfaceReferences(session, payload.text);
        return this.deliverPrompt(session, payload);
      }

      case 'agent.steer': {
        if (!sessionId) throw new Error('sessionId required');
        assertSurfaceReferences(this.registry.getSession(sessionId), payload.text);
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'steer',
          arguments: { message: payload.text }
        });
        return res.data;
      }

      case 'agent.followUp': {
        if (!sessionId) throw new Error('sessionId required');
        assertSurfaceReferences(this.registry.getSession(sessionId), payload.text);
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'follow_up',
          arguments: { message: payload.text }
        });
        return res.data;
      }

      case 'agent.clearQueue': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const session = this.registry.getSession(sessionId);
        // Read before asking: Pi reports the emptied queue before it answers.
        const dropped = session ? [...session.queue.steering, ...session.queue.followUp] : [];
        const res = await worker.send({ command: 'clear_queue' });
        if (session) {
          forgetDroppedSubmissions(sessionId, dropped);
          session.queue = { steering: [], followUp: [] };
          session.emitCustomEvent('queue.changed', { steering: [], followUp: [] });
        }
        return res.data;
      }

      case 'agent.interrupt': {
        if (!sessionId) throw new Error('sessionId required');
        const session = this.registry.getSession(sessionId);
        let worker = session?.worker;
        if (!worker) {
          try {
            worker = await this.registry.ensureWorkerForSession(sessionId);
          } catch {}
        }

        session?.cancelRunVisuals();
        const dropped = session ? [...session.queue.steering, ...session.queue.followUp] : [];
        if (worker) {
          try {
            await worker.send({ command: 'clear_queue' });
          } catch {}
          // Pi resolves abort only after idle; match TUI Escape by not waiting here.
          void worker.send({ command: 'abort' }).catch(() => {});
        }

        if (session) {
          forgetDroppedSubmissions(sessionId, dropped);
          session.queue = { steering: [], followUp: [] };
          session.emitCustomEvent('queue.changed', { steering: [], followUp: [] });
          // Keep backend write guards active until Pi confirms the run settled.
        }

        return { interrupted: true, queue: { steering: [], followUp: [] } };
      }

      case 'agent.abort': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        this.registry.getSession(sessionId)?.cancelRunVisuals();
        const res = await worker.send({ command: 'abort' });
        return res.data;
      }

      case 'agent.compact': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({ command: 'compact' });
        return res.data;
      }

      case 'agent.setContextWindowOverride':
      case 'agent.setCompactionReservePercent': {
        if (!sessionId) throw new Error('sessionId required');
        const session = this.registry.getSession(sessionId);
        if (!session) throw new Error('Session not found');
        if (session.readOnly) throw Object.assign(new Error('Read-only session.'), { code: 'COMMAND_REJECTED' });
        if (session.isStreaming || session.isCompacting)
          throw Object.assign(new Error('Wait for the turn or the compaction to finish.'), {
            code: 'COMMAND_REJECTED'
          });
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const previous = {
          contextWindowOverride: session.contextWindowOverride,
          compactionReservePercent: session.compactionReservePercent
        };
        const next = {
          contextWindowOverride:
            cmd.type === 'agent.setContextWindowOverride'
              ? validateContextLimit(payload.limit, modelInfoOf(session.model)?.contextWindow)
              : previous.contextWindowOverride,
          compactionReservePercent:
            cmd.type === 'agent.setCompactionReservePercent'
              ? validateReservePercent(payload.percent)
              : previous.compactionReservePercent
        };
        try {
          const model = await applyContextPolicy(worker, next);
          writeContextPolicy(sessionId, next);
          Object.assign(session, next, { model });
        } catch (error) {
          // Never acknowledge an unapplied policy; restore the previous runtime limit.
          try {
            await applyContextPolicy(worker, previous);
          } catch {
            await this.registry.closeWorker(sessionId);
          }
          throw error;
        }
        return { success: true, ...next };
      }

      case 'agent.setAutoCompaction': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'set_auto_compaction',
          arguments: { enabled: payload.enabled }
        });
        const session = this.registry.getSession(sessionId);
        if (session) session.autoCompaction = !!payload.enabled;
        return res.data;
      }

      case 'agent.setAutoRetry': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'set_auto_retry',
          arguments: { enabled: payload.enabled }
        });
        return res.data;
      }

      case 'agent.setSteeringMode': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'set_steering_mode',
          arguments: { mode: payload.mode }
        });
        const session = this.registry.getSession(sessionId);
        if (session) session.steeringMode = payload.mode;
        return res.data;
      }

      case 'agent.setFollowUpMode': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'set_follow_up_mode',
          arguments: { mode: payload.mode }
        });
        const session = this.registry.getSession(sessionId);
        if (session) session.followUpMode = payload.mode;
        return res.data;
      }

      case 'agent.setModel': {
        if (!sessionId) throw new Error('sessionId required');
        const session = this.registry.getSession(sessionId);
        if (!session) throw new Error('Session not found');
        if (session.isStreaming || session.isCompacting)
          throw new Error('Wait for the turn or the compaction to finish.');
        if (payload.provider === 'github-copilot') {
          const entitlements = await getCopilotEntitlements();
          if (
            !entitlements.diagnostic.available ||
            typeof payload.modelId !== 'string' ||
            !entitlements.allowedModelIds.has(payload.modelId)
          ) {
            throw new Error('GitHub Copilot model is not verified as available.');
          }
        }
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const previousModel = session.model;
        const previousPolicy = {
          contextWindowOverride: session.contextWindowOverride,
          compactionReservePercent: session.compactionReservePercent
        };
        const res = await worker.send({
          command: 'set_model',
          arguments: { provider: payload.provider, modelId: payload.modelId }
        });
        const selectedModel = physicalModel(res.data);
        const previousInfo = modelInfoOf(previousModel);
        const modelChanged =
          previousInfo?.provider !== selectedModel?.provider || previousInfo?.id !== selectedModel?.id;
        // A context limit is chosen for one model: a different model starts from its own full window.
        // Carrying it over left e.g. Opus capped at Haiku's 100k and compacting in a loop.
        const nextPolicy = {
          ...previousPolicy,
          contextWindowOverride: modelChanged ? null : previousPolicy.contextWindowOverride
        };
        try {
          Object.assign(session, nextPolicy);
          let model = selectedModel;
          if (
            previousPolicy.contextWindowOverride !== null ||
            session.compactionReservePercent !== DEFAULT_COMPACTION_RESERVE_PERCENT
          ) {
            model = await applyContextPolicy(worker, session);
          }
          if (nextPolicy.contextWindowOverride !== previousPolicy.contextWindowOverride) {
            writeContextPolicy(sessionId, nextPolicy);
          }
          session.model = physicalModel(model);
          return session.model;
        } catch (error) {
          Object.assign(session, previousPolicy, { model: previousModel });
          try {
            if (previousInfo?.provider && previousInfo?.id) {
              await worker.send({
                command: 'set_model',
                arguments: { provider: previousInfo.provider, modelId: previousInfo.id }
              });
              if (
                previousPolicy.contextWindowOverride !== null ||
                previousPolicy.compactionReservePercent !== DEFAULT_COMPACTION_RESERVE_PERCENT
              ) {
                await applyContextPolicy(worker, session);
              }
            } else {
              await this.registry.closeWorker(sessionId);
            }
          } catch {
            await this.registry.closeWorker(sessionId);
          }
          throw error;
        }
      }

      case 'agent.authLogin': {
        if (!sessionId) throw new Error('sessionId required');
        await this.runPiAuthAction(conn, sessionId, 'login');
        return { started: true };
      }

      case 'agent.authLogout': {
        if (!sessionId) throw new Error('sessionId required');
        await this.runPiAuthAction(conn, sessionId, 'logout');
        return { started: true };
      }

      case 'agent.getModels': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({ command: 'get_available_models' });
        const models = Array.isArray(res.data?.models) ? res.data.models : [];
        const entitlements = await getCopilotEntitlements();
        const session = this.registry.getSession(sessionId);
        return {
          ...res.data,
          currentModel: session?.model,
          currentThinkingLevel: session?.thinkingLevel,
          copilotEntitlement: entitlements.diagnostic,
          warning:
            !entitlements.diagnostic.available &&
            models.some((model: Record<string, unknown>) => model.provider === 'github-copilot')
              ? `GitHub Copilot models hidden: ${entitlements.diagnostic.message}`
              : undefined,
          models: filterModelsByEnabledPatterns(
            models.filter(
              (model: Record<string, unknown>) =>
                model.provider !== 'github-copilot' ||
                (entitlements.diagnostic.available &&
                  typeof model.id === 'string' &&
                  entitlements.allowedModelIds.has(model.id))
            ),
            readEnabledModelPatterns()
          )
        };
      }

      case 'agent.setThinkingLevel': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({
          command: 'set_thinking_level',
          arguments: { level: payload.level }
        });
        const session = this.registry.getSession(sessionId);
        if (session) session.thinkingLevel = payload.level;
        return res.data;
      }

      case 'agent.getThinkingLevels': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({ command: 'get_available_thinking_levels' });
        return res.data;
      }

      case 'agent.getCommands': {
        if (!sessionId) throw new Error('sessionId required');
        const worker = await this.registry.ensureWorkerForSession(sessionId);
        const res = await worker.send({ command: 'get_commands' });
        const extensionCommands = withPromptTemplateBodies(Array.isArray(res.data?.commands) ? res.data.commands : []);
        const builtinNames = new Set(PI_BUILTIN_SLASH_COMMANDS.map(({ name }) => name));
        const commands = [
          ...PI_BUILTIN_SLASH_COMMANDS,
          ...extensionCommands.filter(
            (command: { name?: string }) =>
              !builtinNames.has(command.name ?? '') && !command.name?.startsWith('piframe-')
          )
        ];
        return { ...res.data, commands };
      }

      case 'surface.reportFailure': {
        if (!sessionId) throw new Error('sessionId required');
        return reportVisualFailure(this.registry.getSession(sessionId), payload);
      }

      // Shared by every client (PCP spec 4.8). Workers read the file, so a change needs no worker command.
      case 'surface.getPreferences':
        return readSurfacePreferences();

      case 'surface.setPreferences': {
        const preferences = writeSurfacePreferences(payload);
        this.connectionManager.broadcast('@daemon', {
          protocol: 1,
          kind: 'event',
          id: `evt_${ulid()}`,
          ts: Date.now(),
          sessionId: '@daemon',
          seq: 0,
          type: 'surface.preferencesChanged',
          payload: { ...preferences }
        });
        return preferences;
      }

      case 'ui.claim': {
        if (!sessionId) throw new Error('sessionId required for ui.claim');
        const session = this.registry.getSession(sessionId);
        if (!session) {
          const err = createCodedError(`Session ${sessionId} not found`, 'SESSION_NOT_FOUND');
          throw err;
        }
        if (conn.isRemote && session.uiBroker.isLocalOnly(payload.requestId)) {
          throw Object.assign(new Error('This UI request is available only in the local PiFrame app.'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        const claimRes = session.uiBroker.claimRequest(payload.requestId, conn.id);
        if (!claimRes.success) {
          const err = createCodedError(claimRes.reason || 'Failed to claim UI request', 'UI_REQUEST_NOT_CLAIMED');
          throw err;
        }
        return { claimed: true, requestId: payload.requestId };
      }

      case 'ui.respond': {
        if (!sessionId) throw new Error('sessionId required');
        const session = this.registry.getSession(sessionId);
        if (!session) {
          const err = createCodedError(`Session ${sessionId} not found`, 'SESSION_NOT_FOUND');
          throw err;
        }

        if (conn.isRemote && session.uiBroker.isLocalOnly(payload.requestId)) {
          throw Object.assign(new Error('This UI request is available only in the local PiFrame app.'), {
            code: 'REMOTE_FORBIDDEN'
          });
        }
        const resolveRes = session.uiBroker.resolveRequest(
          payload.requestId,
          conn.id,
          payload.cancelled ? 'cancelled' : payload.confirmed ? 'confirmed' : 'value'
        );
        if (!resolveRes.success) {
          const err = createCodedError(resolveRes.reason || 'Failed to resolve UI request', 'UI_REQUEST_NOT_CLAIMED');
          throw err;
        }

        if (session.worker) {
          const res = await session.worker.send({
            command: 'extension_ui_response',
            arguments: {
              id: payload.requestId,
              value: payload.value,
              confirmed: payload.confirmed,
              cancelled: payload.cancelled
            }
          });
          return res.data;
        }
        return { ok: true };
      }

      case 'workspace.refresh': {
        const session = await this.requireWorkspaceSession(sessionId);
        return this.workspaceService.getStatus(await this.workspaceFolder(session, payload), true);
      }

      case 'workspace.getDiff': {
        const session = await this.requireWorkspaceSession(sessionId);
        const diff = await this.workspaceService.getDiff(
          await this.workspaceFolder(session, payload),
          payload?.filePath
        );
        return { diff };
      }

      case 'workspace.listFiles': {
        const session = await this.requireWorkspaceSession(sessionId);
        return this.workspaceService.listFiles(await this.workspaceFolder(session, payload));
      }

      case 'workspace.readFile': {
        const session = await this.requireWorkspaceSession(sessionId);
        return this.workspaceService.readFile(await this.workspaceFolder(session, payload), payload.path);
      }

      case 'workspace.saveFile': {
        const session = await this.requireWorkspaceSession(sessionId);
        const assertCanWrite = () => this.assertWorkspaceWritable(session);
        return this.workspaceService.saveFile(
          await this.workspaceFolder(session, payload),
          payload.path,
          payload.content,
          payload.revision,
          assertCanWrite
        );
      }

      case 'workspace.gitAction': {
        const session = await this.requireWorkspaceSession(sessionId);
        const assertCanWrite = () => this.assertWorkspaceWritable(session);
        return this.workspaceService.gitAction(
          await this.workspaceFolder(session, payload),
          payload.action,
          payload.paths,
          payload.expectedStagedPaths,
          payload.message,
          assertCanWrite
        );
      }

      case 'workspace.listBranches': {
        const session = await this.requireWorkspaceSession(sessionId);
        return this.workspaceService.listBranches(await this.workspaceFolder(session, payload));
      }

      case 'workspace.switchBranch': {
        const session = await this.requireWorkspaceSession(sessionId);
        const assertCanWrite = () => this.assertWorkspaceWritable(session);
        return this.workspaceService.switchBranch(
          await this.workspaceFolder(session, payload),
          payload.branch,
          payload.onDirty,
          assertCanWrite,
          undefined,
          payload.pruneMissingWorktree
        );
      }

      case 'workspace.listWorktrees': {
        const session = await this.requireWorkspaceSession(sessionId);
        return this.workspaceService.listWorktrees(session.cwd);
      }

      case 'workspace.repairWorktree': {
        const session = await this.requireWorkspaceSession(sessionId);
        const assertCanWrite = () => this.assertWorkspaceWritable(session);
        return this.workspaceService.repairWorktree(session.cwd, payload.path, assertCanWrite);
      }

      case 'session.rename': {
        if (!sessionId) throw new Error('sessionId required');
        let session = this.registry.getSession(sessionId);
        if (!session) {
          try {
            session = await this.registry.openSession(sessionId);
          } catch (_) {}
        }
        if (!session) throw new Error(`Session ${sessionId} not found`);
        if (session.readOnly) throw new Error('External session is read-only. Duplicate it first.');
        session.name = payload.name;
        if (session.worker) {
          try {
            await session.worker.send({ command: 'set_session_name', arguments: { name: payload.name } });
          } catch (_) {}
        }
        return { name: session.name };
      }

      case 'session.fork': {
        if (!sessionId) throw new Error('sessionId required');
        const session = this.registry.getSession(sessionId);
        if (!session) throw new Error(`Session ${sessionId} not found`);
        const fork = await this.registry.cloneSession(sessionId, payload?.entryId);
        return { sessionId: fork.id };
      }

      case 'session.clone': {
        if (!sessionId) throw new Error('sessionId required');
        const session = this.registry.getSession(sessionId);
        if (!session) throw new Error(`Session ${sessionId} not found`);
        const clone = await this.registry.cloneSession(sessionId);
        return { sessionId: clone.id };
      }

      case 'session.getTree': {
        if (!sessionId) throw new Error('sessionId required');
        const session = this.registry.getSession(sessionId);
        if (!session) throw new Error(`Session ${sessionId} not found`);
        if (session.worker) {
          const res = await session.worker.send({ command: 'get_tree', arguments: {} });
          return res.data;
        }
        return { tree: [] };
      }

      case 'session.getPins': {
        const session = await this.requireWorkspaceSession(sessionId);
        return pinRail(session.entries, this.pinnedIds(session.id));
      }

      case 'session.pin':
      case 'session.unpin': {
        const session = await this.requireWorkspaceSession(sessionId);
        const entryId = payload.entryId;
        if (typeof entryId !== 'string' || !entryId) {
          throw createCodedError('entryId is required.', 'COMMAND_REJECTED');
        }
        const pin = cmd.type === 'session.pin';
        if (pin && !isPinnable(session.entries, entryId)) {
          throw createCodedError(
            'Only a user prompt or a final answer with a stored id can be pinned.',
            'COMMAND_REJECTED'
          );
        }
        setPinned(session.id, entryId, pin);
        const rail = pinRail(session.entries, this.pinnedIds(session.id));
        // Pins are not history: the change skips the journal, like workspace.changed; a client reads them on attach.
        this.connectionManager.broadcast(session.id, {
          protocol: 1,
          kind: 'event',
          id: `evt_${ulid()}`,
          ts: Date.now(),
          sessionId: session.id,
          seq: 0,
          type: 'session.pinsChanged',
          payload: { ...rail }
        });
        return rail;
      }

      case 'session.getHistory': {
        const session = await this.requireWorkspaceSession(sessionId);
        const beforeId = payload.beforeId as string | undefined;
        const limit = Math.min(Math.max(Number(payload.limit) || 250, 1), 1000);

        const allEntries = session.entries;
        if (payload.unit === 'message') {
          const messageLimit = Math.min(limit, TRANSCRIPT_MESSAGE_PAGE_SIZE);
          const page = transcriptMessagePage(allEntries, messageLimit, beforeId);
          return {
            ...page,
            sessionId: session.id,
            entries: page.entries.map(SnapshotBuilder.sanitizeEntry),
            totalEntries: allEntries.length
          };
        }

        let endIndex = allEntries.length;
        if (beforeId) {
          const idx = allEntries.findIndex((e) => e.id === beforeId);
          if (idx !== -1) {
            endIndex = idx;
          }
        }

        const startIndex = Math.max(0, endIndex - limit);
        const chunk = allEntries.slice(startIndex, endIndex);
        const hasMore = startIndex > 0;

        return {
          sessionId: session.id,
          entries: chunk.map(SnapshotBuilder.sanitizeEntry),
          hasMore,
          totalEntries: allEntries.length,
          startIndex,
          endIndex
        };
      }

      case 'session.listSurfaces': {
        const session = await this.requireWorkspaceSession(sessionId);
        // A subagent's session has no surfaces of its own.
        return listSurfaces(session.isSubsession ? [] : withSurfaceEdits(session.id, session.entries));
      }

      case 'session.getSurface': {
        const session = await this.requireWorkspaceSession(sessionId);
        const found =
          !session.isSubsession &&
          findSurface(withSurfaceEdits(session.id, session.entries), payload.toolCallId, payload.revision);
        if (!found) throw createCodedError('This session has no such surface revision.', 'COMMAND_REJECTED');
        return found;
      }

      case 'session.saveSurface': {
        const session = await this.requireWorkspaceSession(sessionId);
        const saved = await saveSurfaceEdit(session, payload);
        // A repeated save returns the revision it already announced.
        if (!session.announcedEdits.has(saved.toolCallId)) {
          session.announcedEdits.add(saved.toolCallId);
          session.emitCustomEvent('surface.edited', { ...saved });
        }
        return saved;
      }

      case 'surface.validate':
        return { error: await surfaceDefinitionError(payload.definition) };

      // Not dispatched by this switch: they fall through to the rejection below.
      case 'agent.abortRetry':
      case 'daemon.getStatus':
      case 'session.getForkPoints':
      default: {
        const err = createCodedError(`Unsupported command type: ${cmd.type}`, 'COMMAND_REJECTED');
        throw err;
      }
    }
  }
}
