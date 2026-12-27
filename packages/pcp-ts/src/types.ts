/**
 * PCP/1 (PiFrame Communication Protocol) TypeScript Type Definitions
 * Normative contract for client-daemon communication.
 */

export type ProtocolVersion = 1;

export type ProtocolKind =
  'hello' | 'welcome' | 'command' | 'ack' | 'result' | 'event' | 'snapshot' | 'error' | 'ping' | 'pong' | 'chunk';

export interface PcpEnvelope<T = Record<string, unknown>> {
  protocol: ProtocolVersion;
  kind: ProtocolKind;
  id: string;
  ts: number;
  commandId?: string;
  sessionId?: string;
  seq?: number;
  type: string;
  payload: T;
}

// -----------------------------------------------------------------------------
// Handshake
// -----------------------------------------------------------------------------

export interface ClientInfo {
  name: string;
  version: string;
  platform: string;
}

export interface PcpHelloPayload {
  token: string;
  client: ClientInfo;
  encoding: 'json';
  capabilities: string[];
}

export type PcpHello = PcpEnvelope<PcpHelloPayload> & {
  kind: 'hello';
  type: 'connection.hello';
};

export interface DaemonInfo {
  version: string;
  startedAt: number;
  pid: number;
}

export interface PiInfo {
  path: string;
  version: string;
  supported: boolean;
}

export interface ProtocolLimits {
  maxFrameBytes: number;
  journalMaxEvents: number;
}

/** The remote-access mode of a paired device's connection (PCP spec 3.1). */
export type PcpRemoteMode = 'view' | 'control';

export interface PcpWelcomePayload {
  clientId: string;
  /** Present only on a paired device's connection. */
  remoteMode?: PcpRemoteMode;
  daemon: DaemonInfo;
  pi: PiInfo;
  capabilities: string[];
  limits: ProtocolLimits;
}

export type PcpWelcome = PcpEnvelope<PcpWelcomePayload> & {
  kind: 'welcome';
  type: 'connection.welcome';
};

// -----------------------------------------------------------------------------
// Commands
// -----------------------------------------------------------------------------

export type PcpCommandType =
  | 'pi.packages.list'
  | 'pi.packages.update'
  | 'pi.packages.remove'
  | 'pi.packages.pin'
  | 'pi.agents.get'
  | 'pi.agents.update'
  | 'daemon.getStatus'
  | 'daemon.getConfig'
  | 'daemon.setConfig'
  | 'session.list'
  | 'session.create'
  | 'session.open'
  | 'session.attach'
  | 'session.detach'
  | 'session.closeWorker'
  | 'session.delete'
  | 'session.rename'
  | 'session.fork'
  | 'session.clone'
  | 'session.getTree'
  | 'session.getEntries'
  | 'session.getHistory'
  | 'session.getPins'
  | 'surface.getPreferences'
  | 'surface.setPreferences'
  | 'surface.reportFailure'
  | 'session.pin'
  | 'session.unpin'
  | 'session.getStats'
  | 'session.getForkPoints'
  | 'session.subagents'
  | 'session.stopSubagent'
  | 'session.getSubagentEntries'
  | 'session.listSurfaces'
  | 'session.getSurface'
  | 'session.saveSurface'
  | 'surface.validate'
  | 'agent.prompt'
  | 'agent.steer'
  | 'agent.followUp'
  | 'agent.abort'
  | 'agent.clearQueue'
  | 'agent.interrupt'
  | 'agent.compact'
  | 'agent.setContextWindowOverride'
  | 'agent.setCompactionReservePercent'
  | 'agent.setAutoCompaction'
  | 'agent.setAutoRetry'
  | 'agent.abortRetry'
  | 'agent.setModel'
  | 'agent.authLogin'
  | 'agent.authLogout'
  | 'agent.getModels'
  | 'agent.setThinkingLevel'
  | 'agent.getThinkingLevels'
  | 'agent.setSteeringMode'
  | 'agent.setFollowUpMode'
  | 'agent.getCommands'
  | 'ui.claim'
  | 'ui.respond'
  | 'workspace.refresh'
  | 'workspace.getDiff'
  | 'workspace.listFiles'
  | 'workspace.readFile'
  | 'workspace.saveFile'
  | 'workspace.gitAction'
  | 'workspace.listBranches'
  | 'workspace.switchBranch'
  | 'workspace.repairWorktree'
  | 'workspace.listWorktrees'
  | 'remote.getStatus'
  | 'remote.start'
  | 'remote.stop'
  | 'remote.generatePairing'
  | 'remote.setDeviceMode'
  | 'remote.installCloudflared'
  | 'remote.installTailscale'
  | 'remote.setTailscaleHostname'
  | 'remote.revokeDevice'
  | 'remote.revokeAll'
  | 'remote.setOptions'
  | 'system.metrics.subscribe'
  | 'system.metrics.unsubscribe'
  | 'side.open'
  | 'side.prompt'
  | 'side.abort'
  | 'side.close'
  | 'client.reportTimings';

export interface PcpCommand<T = Record<string, unknown>> extends PcpEnvelope<T> {
  kind: 'command';
  commandId: string;
  type: PcpCommandType;
}

export interface PiPackageInfo {
  source: string;
  name: string;
  version: string | null;
  pinnedVersion: string | null;
}

export interface WorkspaceFileInfo {
  path: string;
  sizeBytes: number;
}

export interface WorkspaceListFilesResult {
  rootPath: string;
  files: WorkspaceFileInfo[];
  truncated: boolean;
}

export interface WorkspaceReadFileResult {
  rootPath: string;
  path: string;
  content: string;
  revision: string;
  sizeBytes: number;
}

export interface WorkspaceSaveFileRequest extends WorkspaceFolderPayload {
  path: string;
  content: string;
  revision: string;
}

export type WorkspaceGitAction = 'stage' | 'unstage' | 'commit' | 'discard' | 'fetch' | 'pull' | 'push' | 'sync';

export interface WorkspaceGitActionRequest extends WorkspaceFolderPayload {
  action: WorkspaceGitAction;
  paths: string[];
  expectedStagedPaths?: string[];
  message?: string;
}

export interface WorkspaceBranchInfo {
  name: string;
  isCurrent: boolean;
  upstream: string | null;
  ahead: number | null;
  behind: number | null;
  lastCommitUnix: number | null;
  /** The other worktree that has this branch checked out, or null. */
  worktree?: WorkspaceWorktreeInfo | null;
}

/**
 * A linked worktree: `ok`; `brokenLinks` when its folder exists but Git cannot follow its links (for example paths
 * written by Windows Git for a WSL repository); `missing` when its folder is gone.
 */
export interface WorkspaceWorktreeInfo {
  path: string;
  state: 'ok' | 'brokenLinks' | 'missing';
}

/**
 * A folder the workspace commands can act on (#176): the session folder, or another worktree of its repository.
 * `branch` is null for a detached HEAD.
 */
export interface WorkspaceFolderInfo {
  path: string;
  branch: string | null;
  state: 'ok' | 'brokenLinks' | 'missing';
  isSessionFolder: boolean;
}

export interface WorkspaceListWorktreesResult {
  folders: WorkspaceFolderInfo[];
}

/**
 * Optional on every workspace command: the folder to act on, the session folder or one of its repository's worktrees
 * in state `ok`. Absent means the session folder.
 */
export interface WorkspaceFolderPayload {
  folder?: string;
}

export interface WorkspaceListBranchesResult {
  branches: WorkspaceBranchInfo[];
  currentBranch: string | null;
  detached: boolean;
  headShortSha: string | null;
}

export interface WorkspaceSwitchBranchPayload extends WorkspaceFolderPayload {
  branch: string;
  onDirty?: 'block' | 'stash';
  /** Prune the stale record of a worktree whose folder is gone, when it holds the branch. */
  pruneMissingWorktree?: boolean;
}

export interface WorkspaceRepairWorktreePayload {
  path: string;
}

export interface WorkspaceSwitchBranchResult {
  currentBranch: string;
  stashed: boolean;
  stashMessage: string | null;
}

export interface WorkspaceDirtyDetails {
  changedFiles: number;
  untrackedFiles: number;
}

export interface BranchSwitchFailedDetails {
  stderr?: string;
  stashRetained?: boolean;
  stashMessage?: string | null;
}

// -----------------------------------------------------------------------------
// System Metrics
// -----------------------------------------------------------------------------

export interface SystemMetricsSubscribeResult {
  intervalMs: number;
}

export interface SystemCpuMetrics {
  percent: number;
}

export interface SystemMemoryMetrics {
  usedBytes: number;
  totalBytes: number;
  percent: number;
}

export interface SystemDiskMetrics {
  usedBytes: number;
  totalBytes: number;
  percent: number;
}

export type SystemGpuSource = 'nvidia-smi' | 'typeperf' | 'sysfs' | 'ioreg' | null;

export interface SystemGpuMetrics {
  percent: number | null;
  memoryUsedBytes: number | null;
  memoryTotalBytes: number | null;
  source: SystemGpuSource;
}

export interface SystemMetricsPayload {
  sampledAt: number;
  cpu: SystemCpuMetrics | null;
  memory: SystemMemoryMetrics | null;
  disk: SystemDiskMetrics | null;
  gpu: SystemGpuMetrics;
}

// -----------------------------------------------------------------------------
// Ack & Result
// -----------------------------------------------------------------------------

export type PcpAckState = 'accepted' | 'executing' | 'resume' | 'rejected' | 'deduplicated';

export interface PcpAckPayload {
  state: PcpAckState;
  reason?: string;
}

export interface PcpAck extends PcpEnvelope<PcpAckPayload> {
  kind: 'ack';
  commandId: string;
  type: 'command.ack';
}

export type PcpResultState = 'completed' | 'failed' | 'deduplicated' | 'rejected';

export interface PcpResultPayload<T = Record<string, unknown>> {
  state: PcpResultState;
  data?: T;
  error?: string;
}

export interface PcpResult<T = Record<string, unknown>> extends PcpEnvelope<PcpResultPayload<T>> {
  kind: 'result';
  commandId: string;
  type: 'command.result';
}

// -----------------------------------------------------------------------------
// Normalized Events
// -----------------------------------------------------------------------------

export type PcpEventType =
  | 'session.status'
  | 'run.started'
  | 'run.ended'
  | 'run.settled'
  | 'turn.started'
  | 'turn.ended'
  | 'message.started'
  | 'message.completed'
  | 'message.identified'
  | 'text.started'
  | 'text.delta'
  | 'text.completed'
  | 'thinking.started'
  | 'thinking.delta'
  | 'thinking.completed'
  | 'toolcall.started'
  | 'toolcall.argsDelta'
  | 'toolcall.completed'
  | 'usage.updated'
  | 'tool.started'
  | 'tool.progress'
  | 'tool.completed'
  | 'queue.changed'
  | 'compaction.started'
  | 'compaction.ended'
  | 'retry.started'
  | 'retry.ended'
  | 'summarization.retry'
  | 'bash.output'
  | 'extension.error'
  | 'ui.request'
  | 'ui.claimed'
  | 'ui.resolved'
  | 'ui.notify'
  | 'ui.status'
  | 'ui.widget'
  | 'ui.editorText'
  | 'ui.title'
  | 'auth.step'
  | 'workspace.changed'
  | 'worker.diagnostic'
  | 'worker.crashed'
  | 'journal.gap'
  | 'session.indexChanged'
  | 'session.pinsChanged'
  | 'surface.preferencesChanged'
  | 'surface.edited'
  | 'daemon.configChanged'
  | 'remote.statusChanged'
  | 'remote.modeChanged'
  | 'system.metrics'
  | 'side.opened'
  | 'side.closed';

export interface PcpEvent<T = Record<string, unknown>> extends PcpEnvelope<T> {
  kind: 'event';
  sessionId: string;
  seq: number;
  type: PcpEventType;
}

/** One mark of the pin rail: a user prompt, or a pinned message, on the session's current branch (PCP spec 4.7). */
export interface PinRailMark {
  entryId: string;
  role: 'user' | 'assistant';
  /** The message's index among the branch's user and assistant messages. */
  position: number;
  excerpt: string;
  timestamp?: number | null;
  pinned: boolean;
}

/** `session.getPins`, `session.pin` and `session.unpin` result, and the `session.pinsChanged` payload. */
export interface PinRailPayload {
  /** The number of user and assistant messages on the session's current branch. */
  messageCount: number;
  marks: PinRailMark[];
}

/** Who may start a visual: Pi on its own, Pi only when the user asks, or nobody (PCP spec 4.8). */
export type SurfaceGenerationMode = 'automatic' | 'onRequest' | 'off';

/** The preferences every client shares: the `surface.*Preferences` results and `surface.preferencesChanged`. */
export interface SurfacePreferences {
  generation: SurfaceGenerationMode;
  automaticRepair: boolean;
}

/** A revision the reader saved from an edit (PCP spec "Saving an edited surface"), without its definition. */
export interface SurfaceEditSummary {
  surfaceId: string;
  revision: number;
  /** Stands where a tool call id names a published revision, as in `session.getSurface`. */
  toolCallId: string;
  /** The Pi entry it was saved after: it belongs to the branches that hold it. */
  entryId: string;
  title: string;
  alternative: string;
  custom: boolean;
}

export type PcpSystemMetricsEvent = PcpEvent<SystemMetricsPayload> & {
  type: 'system.metrics';
};

/** `client.reportTimings` payload (PCP spec 4.6): one launch or one interaction, written to the daemon's local log. */
export interface ClientReportTimingsPayload {
  report: 'launch' | 'frames';
  displayMode: 'standalone' | 'browser' | 'desktop';
  viewport: { width: number; height: number; pixelRatio: number };
  version: string;
  marks?: Partial<Record<ClientLaunchMark, number>>;
  frames?: ClientFrameSummary;
}

/** The launch marks a client reports, in milliseconds since the page's time origin. */
export type ClientLaunchMark = 'pageStart' | 'bootstrapDone' | 'firstFrame' | 'sessionListUsable' | 'sessionOpened';

/** Frame times of one interaction, such as a pane switch. */
export interface ClientFrameSummary {
  interaction: string;
  count: number;
  dropped: number;
  worstMs: number;
  durationMs: number;
}

export interface SideOpenPayload {
  sessionId: string;
  question?: string;
}

export interface SidePromptPayload {
  sideId: string;
  text: string;
}

export interface SideAbortPayload {
  sideId: string;
}

export interface SideClosePayload {
  sideId: string;
}

export interface SideOpenedPayload {
  sideId: string;
  parentSessionId: string;
  model: unknown;
}

export interface SideClosedPayload {
  sideId: string;
  reason: 'user' | 'idle' | 'parentClosed' | 'error' | 'shutdown';
}

export type PcpSideOpenedEvent = PcpEvent<SideOpenedPayload> & {
  type: 'side.opened';
};

export type PcpSideClosedEvent = PcpEvent<SideClosedPayload> & {
  type: 'side.closed';
};

// -----------------------------------------------------------------------------
// Snapshots
// -----------------------------------------------------------------------------

export interface SessionMeta {
  id: string;
  name?: string;
  cwd: string;
  gitRoot?: string | null;
  sessionFile?: string | null;
  createdAt?: number;
  lastActivityAt?: number;
}

export interface RuntimeMeta {
  status: string;
  model?: Record<string, unknown> | null;
  thinkingLevel?: string | null;
  steeringMode?: string | null;
  followUpMode?: string | null;
  isStreaming: boolean;
  runStartedAt?: number | null;
  isCompacting: boolean;
  autoCompaction: boolean;
  queue: {
    steering: string[];
    followUp: string[];
  };
  contextWindowOverride?: number | null;
  compactionReservePercent?: number;
}

export interface TranscriptMeta {
  entries: Array<Record<string, unknown>>;
  leafId?: string | null;
  totalEntries?: number;
  olderMessageCount?: number;
  beforeId?: string;
  hasMore?: boolean;
}

export type RemoteDeviceMode = 'view' | 'control';

export interface RemoteDeviceRecord {
  deviceId: string;
  name: string;
  userAgent?: string;
  mode: RemoteDeviceMode;
  createdAt: number;
  lastUsedAt: number;
  expiresAt: number;
  remoteIp?: string;
}

export interface RemoteStatusPayload {
  enabled: boolean;
  state: 'stopped' | 'starting' | 'running' | 'error';
  url?: string;
  tunnelProvider: string;
  cloudflaredInstalled: boolean;
  cloudflaredPath?: string;
  tailscale?: {
    installed: boolean;
    running: boolean;
    hostname?: string;
    domain?: string;
    magicDnsSuffix?: string;
  };
  error?: string;
  localPort?: number;
  devices: RemoteDeviceRecord[];
  pairingPending?: {
    expiresAt: number;
    url?: string;
  };
  options: {
    defaultMode: RemoteDeviceMode;
  };
}

export interface PcpSnapshotPayload {
  session: SessionMeta;
  /** The saved edits of the active branch, oldest first. */
  surfaceEdits?: SurfaceEditSummary[];
  runtime: RuntimeMeta;
  transcript: TranscriptMeta;
  liveMessage?: Record<string, unknown> | null;
  activeTools: Array<Record<string, unknown>>;
  pendingUiRequests: Array<Record<string, unknown>>;
  usage: Record<string, unknown>;
  workspace: Record<string, unknown>;
}

export interface PcpSnapshot extends PcpEnvelope<PcpSnapshotPayload> {
  kind: 'snapshot';
  sessionId: string;
  seq: number;
  type: 'session.snapshot';
}

// -----------------------------------------------------------------------------
// Errors
// -----------------------------------------------------------------------------

/** Every error code the daemon can send; mirrors the code enum in packages/pcp-spec/schema/error.schema.json. */
export const PCP_ERROR_CODES = [
  'AUTH_FAILED',
  'PROTOCOL_VERSION_UNSUPPORTED',
  'INVALID_MESSAGE',
  'SESSION_NOT_FOUND',
  'SESSION_BUSY',
  'WORKER_UNAVAILABLE',
  'WORKER_CRASHED',
  'PI_NOT_FOUND',
  'PI_VERSION_UNSUPPORTED',
  'COMMAND_REJECTED',
  'COMMAND_TIMEOUT',
  'UI_REQUEST_NOT_CLAIMED',
  'UI_REQUEST_EXPIRED',
  'JOURNAL_GAP',
  'CONFIG_INVALID',
  'RATE_LIMITED',
  'INTERNAL',
  'REMOTE_FORBIDDEN',
  'BRANCH_INVALID_NAME',
  'BRANCH_NOT_FOUND',
  'WORKSPACE_DIRTY',
  'BRANCH_SWITCH_FAILED',
  'BRANCH_IN_WORKTREE',
  'AGENTS_VALIDATION_FAILED',
  'AGENTS_CONFIG_UNREADABLE',
  'AGENTS_CONFIG_LOCKED',
  'AGENTS_PACKAGE_NOT_INSTALLED',
  'GIT_FAILED',
  'INVALID_JSON',
  'INVALID_MODEL_CATALOG',
  'LISTENER_NOT_INITIALIZED',
  'MODEL_CATALOG_FAILED',
  'NO_CREDENTIALS',
  'PACKAGE_UPDATE_UNSUPPORTED_PLATFORM',
  'PAIRING_EXPIRED',
  'PAIRING_INVALID',
  'PAYLOAD_TOO_LARGE',
  'PI_EXECUTION_FAILED',
  'PI_VERSION_UNPARSEABLE',
  'REMOTE_DEVICE_LIMIT',
  'REMOTE_NOT_ACTIVE',
  'RESPONSE_TOO_LARGE',
  'SESSION_DIRECTORY_READ_FAILED',
  'SIDE_LIMIT_REACHED',
  'SIDE_NOT_FOUND',
  'SIDE_RPC_BLOCKED',
  'SIDE_STREAM_READ_ONLY',
  'SIDE_UNSAFE_TOOLS',
  'TOKEN_REFRESH_FAILED',
  'UNTRUSTED_ENDPOINT',
  'WORKSPACE_COMMIT_MESSAGE_REQUIRED',
  'WORKSPACE_FILE_NOT_FOUND',
  'WORKSPACE_FILE_TOO_LARGE',
  'WORKSPACE_GIT_ACTION_INVALID',
  'WORKSPACE_INVALID',
  'WORKSPACE_INVALID_CONTENT',
  'WORKSPACE_NOT_FOUND',
  'WORKSPACE_NOT_REPOSITORY',
  'WORKSPACE_PATH_INVALID',
  'WORKSPACE_REVISION_CONFLICT',
  'WORKSPACE_REVISION_REQUIRED',
  'WORKSPACE_STAGED_SET_MISMATCH',
  'WORKSPACE_STALE_STATUS',
  'WORKSPACE_UNSUPPORTED_FILE'
] as const;

export type PcpErrorCode = (typeof PCP_ERROR_CODES)[number];

/** True when a value is one of the protocol's error codes; narrows an unknown code without a cast. */
export function isPcpErrorCode(value: unknown): value is PcpErrorCode {
  const codes: ReadonlyArray<string> = PCP_ERROR_CODES;
  return typeof value === 'string' && codes.includes(value);
}

export interface PcpErrorPayload {
  code: PcpErrorCode;
  message: string;
  retryable?: boolean;
  details?: Record<string, unknown> | Array<unknown>;
  hint?: string;
}

export interface PcpError extends PcpEnvelope<PcpErrorPayload> {
  kind: 'error';
  type: 'error';
}

// -----------------------------------------------------------------------------
// Ping / Pong
// -----------------------------------------------------------------------------

export interface PcpPing extends PcpEnvelope<Record<string, unknown>> {
  kind: 'ping';
  type: 'heartbeat.ping';
}

export interface PcpPong extends PcpEnvelope<Record<string, unknown>> {
  kind: 'pong';
  type: 'heartbeat.pong';
}

// -----------------------------------------------------------------------------
// Agent Settings (pi.agents.*)
// -----------------------------------------------------------------------------

export type PiSubagentPackageId = 'pi-subagents' | '@tintinweb/pi-subagents';

export interface PiSubagentPackageInfo {
  id: PiSubagentPackageId;
  version: string | null;
  installed: boolean;
  configFile: string;
}

export interface PiAgentModelInfo {
  effective: string | null;
  origin: 'override' | 'frontmatter' | 'default' | 'none';
  available: boolean | null;
}

export interface PiAgentThinkingInfo {
  effective: string | null;
  origin: 'override' | 'frontmatter' | 'default' | 'none';
}

export interface PiAgentContextInfo {
  supported: boolean;
  limit: number | null;
  options: number[];
  modelContextWindow: number | null;
  /** Set when the installed subagent runtime cannot apply a per-agent context limit. */
  unsupportedReason?: string | null;
}

export interface PiAgentInfo {
  name: string;
  aliases?: string[];
  package: string | null;
  source: 'builtin' | 'user' | 'project' | 'package';
  description: string | null;
  editable: boolean;
  readOnlyReason: string | null;
  model: PiAgentModelInfo;
  thinking: PiAgentThinkingInfo;
  context: PiAgentContextInfo;
}

export interface PiSubagentDefaults {
  package: string | null;
  model: string | null;
  thinking: string | null;
  modelAvailable: boolean | null;
  fallbackAgent: string | null;
}

export interface PiSessionDefaults {
  provider: string | null;
  model: string | null;
  thinking: string | null;
  modelAvailable: boolean | null;
}

export interface PiAvailableModel {
  id: string;
  name: string;
  contextWindow: number;
  reasoning: boolean;
  tiers: number[];
}

export interface PiAgentsGetResult {
  packages: PiSubagentPackageInfo[];
  agents: PiAgentInfo[];
  subagentDefaults: PiSubagentDefaults;
  sessionDefaults: PiSessionDefaults;
  thinkingLevels: string[];
  availableModels: PiAvailableModel[];
  warnings: string[];
}

export type PiAgentChange =
  | {
      kind: 'agent';
      name: string;
      model?: string | null;
      thinking?: string | null;
      contextLimit?: number | null;
    }
  | {
      kind: 'subagentDefaults';
      model?: string | null;
      thinking?: string | null;
      fallbackAgent?: string | null;
    }
  | {
      kind: 'sessionDefaults';
      model?: string | null;
      thinking?: string | null;
    };

export interface PiAgentsUpdatePayload {
  changes: PiAgentChange[];
}

// -----------------------------------------------------------------------------
// Message Unions
// -----------------------------------------------------------------------------

export type ClientMessage = PcpHello | PcpCommand<any> | PcpPong;

export type ServerMessage = PcpWelcome | PcpAck | PcpResult<any> | PcpEvent<any> | PcpSnapshot | PcpError | PcpPing;

export type PcpChunk = PcpEnvelope<{ transferId: string; index: number; count: number; data: string }> & {
  kind: 'chunk';
  type: 'connection.chunk';
};

export type PcpMessage = ClientMessage | ServerMessage | PcpChunk;
