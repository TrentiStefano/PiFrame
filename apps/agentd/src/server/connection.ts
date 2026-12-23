import { ulid } from 'ulid';
import type {
  ServerMessage,
  PcpEnvelope,
  PcpWelcomePayload,
  PcpError,
  PcpCommand,
  PcpMessage,
  ClientMessage
} from '@piframe/pcp-ts';
import { parseIncoming, encode } from '@piframe/pcp-ts';
import { timingSafeEqualStrings } from '../auth/auth.js';
import type { RemoteManager } from '../remote/RemoteManager.js';
import type { RemoteDeviceMode } from '../remote/types.js';
import { deferLargeVisuals, inlineVisualBytes } from './deferredSurfaces.js';

const MAX_FRAME_BYTES = 4 * 1024 * 1024;
const CHUNK_BYTES = 2 * 1024 * 1024;
const MAX_TRANSFER_BYTES = 24 * CHUNK_BYTES;

/** Split only after authorization, on the same connection. No content URL or lookup token exists. */
function chunkFrames(serialized: string) {
  const buffer = Buffer.from(serialized);
  const count = Math.ceil(buffer.length / CHUNK_BYTES);
  const transferId = ulid();
  return Array.from({ length: count }, (_, index) =>
    encode({
      protocol: 1,
      kind: 'chunk',
      id: ulid(),
      ts: Date.now(),
      type: 'connection.chunk',
      payload: {
        transferId,
        index,
        count,
        data: buffer.toString('base64', index * CHUNK_BYTES, (index + 1) * CHUNK_BYTES)
      }
    })
  );
}

export type ConnectionState = 'authenticating' | 'ready' | 'attached' | 'closed';

/** The socket operations a connection uses. A `ws` WebSocket satisfies it; tests supply a typed fake. */
export interface ConnectionSocket {
  readonly readyState: number;
  on(event: 'message', listener: (data: Buffer | string) => void): unknown;
  on(event: 'close' | 'error', listener: () => void): unknown;
  send(data: string, cb: () => void): void;
  close(code: number, reason: string): void;
}

export interface ConnectionOptions {
  ws: ConnectionSocket;
  expectedToken: string;
  daemonVersion: string;
  startedAt: number;
  piInfo: { path: string; version: string; supported: boolean };
  remoteManager?: RemoteManager;
  viaRemoteListener?: boolean;
  clientIp?: string;
  onCommand: (conn: Connection, cmd: PcpCommand) => Promise<void>;
  onAttach?: (conn: Connection, sessionId: string, lastSeq: number | null, commandId?: string) => Promise<void>;
  onDetach?: (conn: Connection, sessionId: string) => Promise<void>;
  onClose: (conn: Connection) => void;
}

// How long a new connection may take to send its hello before it is closed.
const HANDSHAKE_TIMEOUT_MS = 5000;

// How often the daemon sends a heartbeat ping to each connected client.
const HEARTBEAT_INTERVAL_MS = 15_000;

// How long the daemon waits for a heartbeat pong before it closes the connection.
const PONG_TIMEOUT_MS = 10_000;

export class Connection {
  public readonly id: string;
  public state: ConnectionState = 'authenticating';
  public authenticated = false;
  public isRemote = false;
  public deviceId?: string;
  public deviceMode?: RemoteDeviceMode;
  public readonly viaRemoteListener: boolean;
  public readonly clientIp: string;
  public authFailed = false;

  private cleanedUp = false;
  public attachedSessions = new Set<string>();

  private ws: ConnectionSocket;
  private expectedToken: string;
  private daemonVersion: string;
  private startedAt: number;
  private piInfo: { path: string; version: string; supported: boolean };
  private remoteManager?: RemoteManager;
  private onCommandCallback: (conn: Connection, cmd: PcpCommand) => Promise<void>;
  private onAttachCallback?: (
    conn: Connection,
    sessionId: string,
    lastSeq: number | null,
    commandId?: string
  ) => Promise<void>;
  private onDetachCallback?: (conn: Connection, sessionId: string) => Promise<void>;
  private onCloseCallback: (conn: Connection) => void;

  private handshakeTimer?: NodeJS.Timeout;
  private heartbeatInterval?: NodeJS.Timeout;
  private pongTimeout?: NodeJS.Timeout;

  private acceptsChunks = false;
  private defersSurfaces = false;
  // Bounded output queue
  private readonly maxQueueBytes = 64 * 1024 * 1024; // 64 MB
  private queuedBytes = 0;
  private hasEmittedGapWarning = false;

  // Rate limiting (max 200 commands/sec)
  private commandTimestamps: number[] = [];

  constructor(opts: ConnectionOptions) {
    this.id = `c_${ulid()}`;
    this.ws = opts.ws;
    this.expectedToken = opts.expectedToken;
    this.daemonVersion = opts.daemonVersion;
    this.startedAt = opts.startedAt;
    this.piInfo = opts.piInfo;
    this.remoteManager = opts.remoteManager;
    this.viaRemoteListener = Boolean(opts.viaRemoteListener);
    this.clientIp = opts.clientIp || 'unknown';
    this.onCommandCallback = opts.onCommand;
    this.onAttachCallback = opts.onAttach;
    this.onDetachCallback = opts.onDetach;
    this.onCloseCallback = opts.onClose;

    this.init();
  }

  private init(): void {
    // Handshake timeout: 5 seconds
    this.handshakeTimer = setTimeout(() => {
      // Decide after pending socket reads: a blocked event loop fires timers before a waiting hello is read.
      setImmediate(() => {
        if (this.state === 'authenticating') {
          this.authFailed = true;
          this.close(4001, 'Handshake timeout (no hello within 5s)');
        }
      });
    }, HANDSHAKE_TIMEOUT_MS);

    this.ws.on('message', (data: Buffer | string) => {
      this.handleIncoming(data.toString());
    });

    this.ws.on('close', () => {
      this.cleanup();
    });

    this.ws.on('error', () => {
      this.cleanup();
    });
  }

  private handleIncoming(raw: string): void {
    const parseResult = parseIncoming(raw);
    if (!parseResult.ok) {
      this.send(parseResult.error);
      return;
    }

    const msg = parseResult.value;

    if (this.state === 'authenticating') {
      if (msg.kind !== 'hello') {
        this.authFailed = true;
        this.close(4003, 'Expected hello frame');
        return;
      }
      this.handleHello(msg);
      return;
    }

    if (msg.kind === 'pong') {
      if (this.pongTimeout) {
        clearTimeout(this.pongTimeout);
        this.pongTimeout = undefined;
      }
      return;
    }

    if (msg.kind === 'command') {
      // Rate limiting: max 200 commands in a 1-second window
      const now = Date.now();
      this.commandTimestamps = this.commandTimestamps.filter((t) => now - t < 1000);
      if (this.commandTimestamps.length >= 200) {
        this.send({
          protocol: 1,
          kind: 'error',
          id: `err_${now}`,
          ts: now,
          commandId: msg.commandId,
          type: 'error',
          payload: {
            code: 'RATE_LIMITED',
            message: 'Command rate limit exceeded (max 200/sec)'
          }
        } as PcpError);
        return;
      }
      this.commandTimestamps.push(now);

      void this.executeCommand(msg).catch((error) => {
        this.send({
          protocol: 1,
          kind: 'error',
          id: `err_${ulid()}`,
          ts: Date.now(),
          commandId: msg.commandId,
          type: 'error',
          payload: { code: error.code || 'INTERNAL', message: error.message }
        } as PcpError);
      });
    }
  }

  private async executeCommand(msg: PcpCommand): Promise<void> {
    if (msg.type === 'session.attach') {
      if (!msg.sessionId) throw new Error('sessionId required');
      const lastSeq = typeof msg.payload?.lastSeq === 'number' ? msg.payload.lastSeq : null;
      await this.onAttachCallback?.(this, msg.sessionId, lastSeq, msg.commandId);
      this.attachedSessions.add(msg.sessionId);
    } else if (msg.type === 'session.detach' && msg.sessionId) {
      await this.onDetachCallback?.(this, msg.sessionId);
      this.attachedSessions.delete(msg.sessionId);
    }
    await this.onCommandCallback(this, msg);
  }

  private handleHello(msg: Extract<ClientMessage, { kind: 'hello' }>): void {
    if (this.handshakeTimer) {
      clearTimeout(this.handshakeTimer);
      this.handshakeTimer = undefined;
    }

    const token = msg.payload?.token;
    if (!token || typeof token !== 'string') {
      this.authFailed = true;
      this.close(4003, 'Authentication failed: missing token');
      return;
    }

    if (this.viaRemoteListener) {
      // MASTER TOKEN IS STRICTLY REJECTED ON THE REMOTE LISTENER (H2)
      // Only paired device tokens are accepted.
      if (!this.remoteManager) {
        this.authFailed = true;
        this.close(4003, 'Remote access not configured');
        return;
      }
      const matchedDevice = this.remoteManager.getAuthManager().verifyDeviceToken(token);
      if (!matchedDevice) {
        this.authFailed = true;
        this.close(4003, 'Authentication failed: invalid remote device token');
        return;
      }
      this.isRemote = true;
      this.deviceId = matchedDevice.deviceId;
      this.deviceMode = matchedDevice.mode;
    } else {
      // LOCAL LISTENER: accepts master token (desktop app) or device token
      const isMaster = timingSafeEqualStrings(token, this.expectedToken);
      const matchedDevice =
        !isMaster && this.remoteManager ? this.remoteManager.getAuthManager().verifyDeviceToken(token) : null;

      if (!isMaster && !matchedDevice) {
        this.authFailed = true;
        this.close(4003, 'Authentication failed');
        return;
      }

      if (matchedDevice) {
        this.isRemote = true;
        this.deviceId = matchedDevice.deviceId;
        this.deviceMode = matchedDevice.mode;
      } else {
        this.isRemote = false;
      }
    }

    this.acceptsChunks = Array.isArray(msg.payload.capabilities) && msg.payload.capabilities.includes('chunks.v1');
    this.defersSurfaces =
      Array.isArray(msg.payload.capabilities) && msg.payload.capabilities.includes('surfaces.deferred.v1');
    this.authenticated = true;
    this.state = 'ready';

    // Start 15s application heartbeat
    this.startHeartbeat();

    // Send welcome frame
    const welcomePayload: PcpWelcomePayload = {
      clientId: this.id,
      // A paired device learns its mode, to hide what view mode refuses (PCP spec 3.1).
      ...(this.isRemote && this.deviceMode ? { remoteMode: this.deviceMode } : {}),
      daemon: {
        version: this.daemonVersion,
        startedAt: this.startedAt,
        pid: process.pid
      },
      pi: this.piInfo,
      capabilities: ['replay.v1', 'ui.claim.v1', 'workspace.v1', 'system.metrics.v1', 'pi.agents.v1', 'chunks.v1'],
      limits: {
        maxFrameBytes: MAX_FRAME_BYTES,
        journalMaxEvents: 2000
      }
    };

    this.send({
      protocol: 1,
      kind: 'welcome',
      id: `wlc_${ulid()}`,
      ts: Date.now(),
      type: 'connection.welcome',
      payload: welcomePayload
    });
  }

  /** Records a paired device's new mode and tells the device, which hides or shows its control actions (PCP spec 5.4). */
  public setDeviceMode(mode: RemoteDeviceMode): void {
    this.deviceMode = mode;
    if (this.state !== 'ready') return;
    this.send({
      protocol: 1,
      kind: 'event',
      id: `ev_${ulid()}`,
      ts: Date.now(),
      sessionId: '@daemon',
      seq: 0,
      type: 'remote.modeChanged',
      payload: { mode }
    });
  }

  private startHeartbeat(): void {
    this.heartbeatInterval = setInterval(() => {
      if (this.state === 'closed') return;

      this.send({
        protocol: 1,
        kind: 'ping',
        id: `png_${ulid()}`,
        ts: Date.now(),
        type: 'heartbeat.ping',
        payload: {}
      });

      if (this.pongTimeout) clearTimeout(this.pongTimeout);
      const timer = setTimeout(() => {
        // Decide after pending socket reads: a blocked event loop fires timers before a waiting pong is read.
        setImmediate(() => {
          if (this.pongTimeout === timer) this.close(4008, 'Heartbeat timeout: no pong received within 10s');
        });
      }, PONG_TIMEOUT_MS);
      this.pongTimeout = timer;
    }, HEARTBEAT_INTERVAL_MS);
  }

  public send(msg: ServerMessage | PcpEnvelope<any>): boolean {
    if (this.state === 'closed' || this.ws.readyState !== 1) {
      return false;
    }

    let serialized = encode(msg as PcpMessage);
    let byteLength = Buffer.byteLength(serialized);
    if (this.defersSurfaces && byteLength > inlineVisualBytes) {
      serialized = JSON.stringify(msg, deferLargeVisuals);
      byteLength = Buffer.byteLength(serialized);
    }
    if (byteLength > MAX_FRAME_BYTES && (!this.acceptsChunks || byteLength > MAX_TRANSFER_BYTES)) {
      // Older clients can still read the tool result's text alternative.
      serialized = JSON.stringify(msg, (_key, value: unknown) => {
        if (
          typeof value === 'object' &&
          value !== null &&
          'schemaVersion' in value &&
          ('visual' in value ||
            ('message' in value &&
              typeof value.message === 'object' &&
              value.message !== null &&
              'createSurface' in value.message))
        )
          return {};
        return value;
      });
      byteLength = Buffer.byteLength(serialized);
      if (byteLength > MAX_FRAME_BYTES && (!this.acceptsChunks || byteLength > MAX_TRANSFER_BYTES)) {
        this.close(1009, 'Message exceeds negotiated transfer limit');
        return false;
      }
    }
    const frames = byteLength <= MAX_FRAME_BYTES ? [serialized] : chunkFrames(serialized);
    if (frames.length > 1) byteLength = frames.reduce((sum, frame) => sum + Buffer.byteLength(frame), 0);

    // Check backpressure buffer
    if (this.queuedBytes + byteLength > this.maxQueueBytes * 2) {
      // Exceeded double threshold -> terminate slow client
      this.close(4009, 'Client too slow (backpressure buffer exceeded 128MB)');
      return false;
    }

    if (this.queuedBytes + byteLength > this.maxQueueBytes) {
      // Exceeded single threshold -> drop delta events, signal gap
      if (!this.hasEmittedGapWarning && msg.kind === 'event') {
        this.hasEmittedGapWarning = true;
        this.send({
          protocol: 1,
          kind: 'event',
          id: `gap_${ulid()}`,
          ts: Date.now(),
          sessionId: msg.sessionId || '@daemon',
          seq: msg.seq || 0,
          type: 'journal.gap',
          payload: { reason: 'Client buffer overrun: re-attach required' }
        });
      }
      if (msg.kind === 'event' && (msg.type.endsWith('.delta') || msg.type.endsWith('.progress'))) {
        return false; // Drop non-essential delta during congestion
      }
    } else {
      this.hasEmittedGapWarning = false;
    }

    for (const frame of frames) {
      const size = frames.length === 1 ? byteLength : Buffer.byteLength(frame);
      this.queuedBytes += size;
      this.ws.send(frame, () => {
        this.queuedBytes -= size;
      });
    }

    return true;
  }

  public close(code: number, reason: string): void {
    if (this.state === 'closed') return;
    this.state = 'closed';
    try {
      this.ws.close(code, reason);
    } catch {}
    this.cleanup();
  }

  private cleanup(): void {
    if (this.cleanedUp) return;
    this.cleanedUp = true;
    this.state = 'closed';
    if (this.handshakeTimer) clearTimeout(this.handshakeTimer);
    if (this.heartbeatInterval) clearInterval(this.heartbeatInterval);
    if (this.pongTimeout) clearTimeout(this.pongTimeout);
    this.onCloseCallback(this);
  }
}
