// Test doubles shared by the side conversation tests.
import { EventEmitter } from 'node:events';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

import { SideConversationManager } from '../SideConversationManager.js';
import { SessionRegistry } from '../../sessions/SessionRegistry.js';
import { ConnectionManager } from '../../server/wsServer.js';
import { Connection, type ConnectionSocket } from '../../server/connection.js';
import { Dispatcher } from '../../commands/Dispatcher.js';
import type { PiTransport } from '../../pi/PiTransport.js';
import type { PiCommand, PiResponse, PiEvent, TransportHealth, PiCapabilities, ExitInfo } from '../../pi/piCommands.js';

export class MockWebSocket extends EventEmitter implements ConnectionSocket {
  public readyState = 1;
  public sentMessages: string[] = [];
  public closedCode?: number;
  public closedReason?: string;

  public send(data: string | object, cb?: () => void): void {
    const str = typeof data === 'string' ? data : JSON.stringify(data);
    this.sentMessages.push(str);
    if (cb) cb();
  }

  public close(code: number, reason: string): void {
    this.readyState = 3;
    this.closedCode = code;
    this.closedReason = reason;
    this.emit('close');
  }
}

/** A real connection over an in-memory socket, with the id the test expects. */
export function namedConnection(id: string): Connection {
  const conn = new Connection({
    ws: new MockWebSocket(),
    expectedToken: 'test-token',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'node', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });
  return Object.assign(conn, { id });
}

export class FakePiTransport implements PiTransport {
  public lastStartOpts?: { cwd: string; args?: string[]; env?: Record<string, string> };
  public sentCommands: PiCommand[] = [];
  public stopCalls: Array<{ graceMs: number }> = [];
  public isAlive = true;
  public mockTools: string[] = ['read', 'grep', 'find', 'ls'];
  public mockModel = { id: 'claude-3-5-sonnet', provider: 'anthropic' };
  /** What the loaded side extension reports as registered; null for a worker that reports nothing. */
  public reportedTools: string[] | null = ['read', 'grep', 'find', 'ls', 'ui_render', 'ui_update', 'ui_examples'];
  public eventQueue: PiEvent[] = [];
  private eventWaiters: Array<(e: PiEvent | null) => void> = [];

  public async start(opts: { cwd: string; args?: string[]; env?: Record<string, string> }): Promise<void> {
    this.lastStartOpts = opts;
    this.isAlive = true;
    if (this.reportedTools)
      this.pushEvent({
        type: 'extension_ui_request',
        method: 'setStatus',
        statusKey: 'piframe-side-tools',
        statusText: JSON.stringify(this.reportedTools)
      } as PiEvent);
  }

  public pushEvent(event: PiEvent): void {
    const waiter = this.eventWaiters.shift();
    if (waiter) {
      waiter(event);
    } else {
      this.eventQueue.push(event);
    }
  }

  public async send(cmd: PiCommand): Promise<PiResponse> {
    this.sentCommands.push(cmd);

    if (cmd.command === 'get_state') {
      return {
        id: cmd.id!,
        type: 'response',
        command: 'get_state',
        success: true,
        data: {
          model: this.mockModel,
          tools: this.mockTools,
          isStreaming: false,
          isCompacting: false
        }
      };
    }

    if (cmd.command === 'get_messages') {
      return {
        id: cmd.id!,
        type: 'response',
        command: 'get_messages',
        success: true,
        data: {
          messages: [
            {
              role: 'user',
              content: [{ type: 'text', text: 'Hello main' }],
              timestamp: Date.now() - 5000
            },
            {
              role: 'assistant',
              content: [
                { type: 'text', text: 'Inspecting files...' },
                {
                  type: 'toolCall',
                  id: 'tc_1',
                  name: 'read',
                  arguments: { path: 'src/app.ts' }
                }
              ],
              timestamp: Date.now() - 3000
            },
            {
              role: 'toolResult',
              toolCallId: 'tc_1',
              toolName: 'read',
              content: [{ type: 'text', text: 'export const x = 1;' }],
              timestamp: Date.now() - 2000
            }
          ]
        }
      };
    }

    if (cmd.command === 'prompt') {
      // Pi reads the prompt text from the command's arguments (StdioPiTransport sends only those);
      // without it Pi answers with an error, as a real worker does.
      if (typeof cmd.arguments?.message !== 'string') {
        throw new Error('Pi rejected the prompt: message is required');
      }
      // Simulate streaming events
      setTimeout(() => {
        this.pushEvent({ type: 'agent_start' });
        this.pushEvent({ type: 'turn_start' });
        this.pushEvent({
          type: 'message_start',
          message: { id: 'msg_side_1', role: 'assistant', timestamp: Date.now() }
        });
        this.pushEvent({
          type: 'message_update',
          assistantMessageEvent: { type: 'text_delta', contentIndex: 0, delta: 'Side reply' }
        });
        this.pushEvent({
          type: 'message_end',
          message: { role: 'assistant', content: [{ type: 'text', text: 'Side reply' }] }
        });
        this.pushEvent({ type: 'turn_end' });
        this.pushEvent({ type: 'agent_end', willRetry: false });
        this.pushEvent({ type: 'agent_settled' });
      }, 5);

      return {
        id: cmd.id!,
        type: 'response',
        command: 'prompt',
        success: true,
        data: { disposition: 'started' }
      };
    }

    if (cmd.command === 'abort') {
      this.pushEvent({ type: 'agent_end', willRetry: false });
      this.pushEvent({ type: 'agent_settled' });
      return {
        id: cmd.id!,
        type: 'response',
        command: 'abort',
        success: true
      };
    }

    return {
      id: cmd.id!,
      type: 'response',
      command: cmd.command,
      success: true,
      data: {}
    };
  }

  public async *events(): AsyncIterable<PiEvent> {
    while (this.isAlive) {
      if (this.eventQueue.length > 0) {
        yield this.eventQueue.shift()!;
      } else {
        const ev = await new Promise<PiEvent | null>((resolve) => {
          this.eventWaiters.push(resolve);
        });
        if (ev === null) break;
        yield ev;
      }
    }
  }

  public health(): TransportHealth {
    return {
      alive: this.isAlive,
      pid: 1234,
      lastSeenMs: Date.now()
    };
  }

  public capabilities(): PiCapabilities {
    return {
      version: '0.85.1',
      supported: true,
      modes: ['rpc'],
      features: ['tools']
    };
  }

  public async stop(opts: { graceMs: number }): Promise<ExitInfo> {
    this.stopCalls.push(opts);
    this.isAlive = false;
    for (const waiter of this.eventWaiters) {
      waiter(null);
    }
    this.eventWaiters = [];
    return { exitCode: 0, signal: null, lastStderr: [] };
  }
}

export function createSideTestContext(
  options: { idleTimeoutMs?: number; reportedTools?: string[] | null; toolReportTimeoutMs?: number } = {}
) {
  const tmpBaseDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-side-test-'));
  const connManager = new ConnectionManager();
  const sessionRegistry = new SessionRegistry({
    piExecutablePath: 'node',
    capabilities: { version: '0.85.1', supported: true, modes: ['rpc'], features: [] },
    workerIdleTimeoutMs: 60000,
    connectionManager: connManager
  });

  const fakeTransports: FakePiTransport[] = [];
  const transportFactory = () => {
    const t = new FakePiTransport();
    if (options.reportedTools !== undefined) t.reportedTools = options.reportedTools;
    fakeTransports.push(t);
    return t;
  };

  const sideManager = new SideConversationManager({
    piExecutablePath: 'node',
    connectionManager: connManager,
    sessionRegistry,
    baseDir: tmpBaseDir,
    defaultIdleTimeoutMs: options.idleTimeoutMs ?? 10 * 60 * 1000,
    toolReportTimeoutMs: options.toolReportTimeoutMs,
    transportFactory
  });

  const dispatcher = new Dispatcher(
    sessionRegistry,
    connManager,
    undefined,
    undefined,
    undefined,
    undefined,
    sideManager
  );

  const ws = new MockWebSocket();
  const conn = new Connection({
    ws: ws,
    expectedToken: 'test-token',
    daemonVersion: '0.1.0',
    startedAt: Date.now(),
    piInfo: { path: 'node', version: '0.85.1', supported: true },
    onCommand: async () => {},
    onClose: () => {}
  });
  conn.state = 'ready';
  connManager.add(conn);

  const cleanup = () => {
    try {
      fs.rmSync(tmpBaseDir, { recursive: true, force: true });
    } catch {}
  };

  return {
    tmpBaseDir,
    connManager,
    sessionRegistry,
    sideManager,
    dispatcher,
    ws,
    conn,
    fakeTransports,
    cleanup
  };
}
