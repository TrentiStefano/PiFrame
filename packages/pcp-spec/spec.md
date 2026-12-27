# PCP/1: PiFrame Communication Protocol Specification (Version 1)

This document is the normative specification of the PiFrame Communication Protocol (PCP/1).
PCP/1 defines the bidirectional, asynchronous, message-based protocol used between **pi-agentd** (the background daemon) and **PiFrame** clients (Flutter desktop and web).

---

## 1. Transport Layer

- **Underlying Protocol:** WebSocket (RFC 6455) over TCP loopback (`127.0.0.1`).
- **Endpoint:** `ws://127.0.0.1:<port>/api/ws`
- **Frame Format:** Text frames only (`opcode: 0x1`).
- **Framing Rule:** Exactly one valid JSON object per text frame.
- **Max Frame Size:** 4,194,304 bytes (4 MiB). Larger payloads (e.g. large images) use `POST /api/blobs`.
- **Heartbeat:** The daemon sends a ping message every 15 seconds; client must respond with pong within 10 seconds. Inactivity without pong causes disconnect with code `4008`.
- **Large server messages** use the optional `chunks.v1` capability. When the client advertises it, the daemon
  can send a snapshot, result or event over 4 MiB as consecutive `connection.chunk` envelopes (kind `chunk`).
  Each carries a transfer ID, zero-based index, count and base64 data for up to 2 MiB of UTF-8 bytes.
  At most 24 parts form one message. Decode UTF-8 only after joining the bytes. Discard an unfinished transfer
  on a disconnect, interleaved message or mismatched index, count or ID. Apply sequence and command handling
  once to the complete message. The chunks follow the original authorization on the same connection. No
  separate fetch or reusable access token exists. If the limit is exceeded or the peer lacks this capability,
  the daemon can omit surface definitions and retain tool summaries. A still oversized message closes with 1009.
- **Close Codes:**
  - `4001`: Handshake timeout (no valid `hello` within 5 seconds).
  - `4002`: Protocol version unsupported.
  - `4003`: Authentication failed (invalid or missing bearer token).
  - `4004`: Origin rejected (disallowed browser origin).
  - `4008`: Heartbeat timeout.
  - `4009`: Slow client / backpressure buffer exceeded.
  - `4010`: Daemon shutting down cleanly.

---

## 2. Common Envelope

Every message sent across the WebSocket conforms to the common envelope:

```json
{
  "protocol": 1,
  "kind": "event",
  "id": "evt_01HZ123456789ABCDEF0123456",
  "ts": 1726640000123,
  "sessionId": "s_01HZ987654321ABCDEF0123456",
  "seq": 481,
  "type": "text.delta",
  "payload": {}
}
```

### Fields
- `protocol` (integer, required): Always `1` for PCP/1.
- `kind` (string, required): One of:
  - `hello`, `welcome`
  - `command`, `ack`, `result`
  - `event`, `snapshot`, `error`
  - `ping`, `pong`
- `id` (string, required): Globally unique ULID/UUID assigned by sender.
- `ts` (integer, required): Unix timestamp in milliseconds assigned by sender.
- `sessionId` (string, optional): Required for session-scoped messages. Non-session messages (daemon health, index updates) use `"@daemon"` or omit this field.
- `seq` (integer, optional): Strictly monotonic per-session sequence integer assigned by the daemon event journal. Present on `kind="event"` and `kind="snapshot"`.
- `type` (string, required): Semantic message type.
- `payload` (object, required): Payload dictionary; never `null`.

### Invariants
1. **Extensibility:** Unknown `type` values must be safely logged and ignored by the receiver, never causing fatal deserialization errors.
2. **Monotonicity:** `seq` increases strictly by 1 per session. Clients discard duplicate `seq <= lastAppliedSeq` and trigger re-attach if `seq > lastAppliedSeq + 1`.

---

## 3. Handshake & Authentication

### 3.1 Handshake Flow
1. Client connects via WebSocket to `ws://127.0.0.1:<port>/api/ws`.
2. Within 5.0 seconds, client sends `kind: "hello"`:
   ```json
   {
     "protocol": 1,
     "kind": "hello",
     "id": "msg_01...",
     "ts": 1726640000000,
     "type": "connection.hello",
     "payload": {
       "token": "<256-bit base64url bearer token>",
       "client": { "name": "pi-frame", "version": "0.1.0", "platform": "windows" },
       "encoding": "json",
       "capabilities": ["replay.v1", "ui.claim.v1", "workspace.v1"]
     }
   }
   ```
3. Daemon verifies token in constant time and checks origin.
4. On success, daemon replies with `kind: "welcome"`:
   ```json
   {
     "protocol": 1,
     "kind": "welcome",
     "id": "msg_02...",
     "ts": 1726640000050,
     "type": "connection.welcome",
     "payload": {
       "clientId": "c_01...",
       "daemon": { "version": "0.1.0", "startedAt": 1726639000000, "pid": 1234 },
       "pi": { "path": "node .../cli.js", "version": "0.85.1", "supported": true },
       "capabilities": ["replay.v1", "ui.claim.v1", "workspace.v1"],
       "limits": { "maxFrameBytes": 4194304, "journalMaxEvents": 2000 }
     }
   }
   ```
5. A paired device (remote access) also gets `remoteMode`, `"view"` or `"control"`, in the welcome payload; the
   desktop app's own connection has none. When the device's mode changes while it is connected, the daemon sends that
   connection alone a `remote.modeChanged` event (section 5.4). A client uses the mode to hide actions that view mode
   refuses with `REMOTE_FORBIDDEN`; the daemon still enforces it.

---

## 4. Commands, Ack, and Results

Client sends:
```json
{
  "protocol": 1,
  "kind": "command",
  "id": "msg_cmd_01...",
  "ts": 1726640000100,
  "commandId": "cmd_01...",
  "sessionId": "s_01...",
  "type": "agent.prompt",
  "payload": { "message": "Refactor auth module" }
}
```

Daemon returns an `ack` immediately:
```json
{
  "protocol": 1,
  "kind": "ack",
  "id": "msg_ack_01...",
  "ts": 1726640000105,
  "commandId": "cmd_01...",
  "sessionId": "s_01...",
  "type": "command.ack",
  "payload": { "state": "accepted" }
}
```

Followed by `result`:
```json
{
  "protocol": 1,
  "kind": "result",
  "id": "msg_res_01...",
  "ts": 1726640000150,
  "commandId": "cmd_01...",
  "sessionId": "s_01...",
  "type": "command.result",
  "payload": { "state": "completed", "data": {} }
}
```

### Error Ordering Guarantee
When a command fails or is rejected, the daemon sends the detailed `kind: "error"` envelope (containing `code`, `message`, `hint`, and `details`) before sending the terminal `kind: "result"` envelope with `state: "failed"` or `state: "rejected"` for the same `commandId`. Because WebSocket delivery over a single connection is strictly ordered, clients observe the rich error details first, eliminating heuristic wait timers.

### Idempotency
- `commandId` is cached for 10 minutes.
- Re-sending an identical `commandId` returns `state: "deduplicated"` with original data without re-executing.

### Session history

A session snapshot includes recent transcript entries and may provide `olderMessageCount` and `beforeId`. The count covers older user messages and final agent replies. The cursor identifies the first raw entry of the returned page and is exclusive on the next request.

Committed native views belong to the session, stored Pi assistant entry and tool call. The daemon joins
successful `ui_render` results to calls on the active branch and restores the definition in the call arguments
for both snapshots and older history. Result text remains available when the definition is missing. Replaying
history performs no action. Deleting a session removes its saved definitions.

Send `session.getHistory` with `{unit:"message", beforeId?, limit?}` to read up to 20 older messages. The response includes `entries`, `olderMessageCount`, `beforeId` when available, and `hasMore`. Entries are oldest first and include associated intermediate steps. An interrupted run contributes only its user message to the count. Requests without `unit` keep the existing raw-entry pagination.

#### Listing a session's surfaces

A client loads history in pages, so it asks the daemon which surfaces exist. Both commands read the active branch of
`sessionId` only, never another branch, session, side conversation or subagent (a subagent's session lists nothing),
and change nothing. Remote view-only devices may send both.

- `session.listSurfaces` payload `{}` → `{ surfaces, truncated }`, newest publication first. Each surface has
  `surfaceId` (absent on views saved before ids, which are named by their call), the latest `title` (at most 200
  characters) and `revisions`, oldest first, each `{ revision, entryId, toolCallId }`, where `entryId` is the
  assistant entry that made the call. No definitions. The list holds the newest 200 surfaces and the newest 50
  revisions of each; `truncated` says that something was left out.
- `session.getSurface` payload `{ toolCallId, revision }` → `{ toolName, toolCallId, revision, definition }`, the
  definition as history sends it. A revision the active branch does not hold is rejected.

### 4.1 Workspace commands

Workspace commands require `sessionId`; daemon derives repository root from that registered session's cwd. Client-supplied cwd is not accepted. Paths are repository-relative and must not traverse outside the Git root.

- `workspace.listFiles` payload `{}` → `{rootPath, files:[{path,sizeBytes}], truncated}`.
- `workspace.readFile` payload `{path}` → `{rootPath,path,content,revision,sizeBytes}`. `revision` is SHA-256 of file bytes. Only UTF-8 text files up to 1 MiB are supported; binary and larger files return explicit errors.
- `workspace.saveFile` payload `{path,content,revision}` → `{path,revision}`. Revision is required and stale revisions are rejected; save uses an atomic same-directory replacement.
- `workspace.gitAction` payload `{action,paths,expectedStagedPaths?,message?}` → `{status}`. `action` is `stage`, `unstage`, `commit`, `discard`, or the remote actions `fetch`, `pull` (fast-forward only), `push` (sets upstream to `origin` when the branch has none) and `sync` (pull then push); remote actions take `paths: []`. Paths are explicit repository-relative paths. `commit` requires non-empty `message`, and both `paths` and `expectedStagedPaths` must exactly match current staged paths before commit.
- `workspace.listBranches` payload `{}` → `{branches:[{name,isCurrent,upstream,ahead,behind,lastCommitUnix,worktree}],currentBranch,detached,headShortSha}`. `worktree` is `{path,state}` when another worktree of the repository has the branch checked out, else `null`; `state` is `ok`, `brokenLinks` (the folder exists but Git cannot follow its links, for example paths written by Windows Git for a WSL repository) or `missing` (the folder is gone). Read-only command permitted in remote `view` mode. Branches are sorted with the current branch first, then by `lastCommitUnix` descending. Empty repositories return `branches: []` and retrieve `currentBranch` via `git symbolic-ref --short HEAD` when possible.
- `workspace.switchBranch` payload `{branch,onDirty?,pruneMissingWorktree?}` → `{currentBranch,stashed,stashMessage}`. Mutating command requiring local or remote `control` mode and rejected while the session is read-only or active/streaming (`assertWorkspaceWritable`). `branch` must be 1..255 characters, non-empty, without whitespace/control characters, not leading with `-`, not `'HEAD'`, and pass `git check-ref-format --branch`. `onDirty` defaults to `'block'`. If already on the target branch, returns cleanly with `stashed: false, stashMessage: null`. If dirty and `onDirty: 'block'`, rejects with `WORKSPACE_DIRTY` and details `{changedFiles, untrackedFiles}` without touching files. If `onDirty: 'stash'`, creates an untracked-inclusive stash (`piframe: before switching to <name> (<iso time>)`) and switches; upon switch failure, restores the stash via `git stash pop` (or reports `stashRetained: true, stashMessage` in `BRANCH_SWITCH_FAILED` details if pop fails). No automatic event is broadcast; client refreshes explicitly after mutation. If another worktree has the branch checked out, rejects with `BRANCH_IN_WORKTREE` and details `{worktreePath, worktreeState}`; with `pruneMissingWorktree: true` and a `missing` worktree, removes that worktree's record (`git worktree remove --force`) first and switches.
- `workspace.repairWorktree` payload `{path}` → `{path,state}`. Runs `git worktree repair` for one of the repository's linked worktrees (`path` as `listBranches` reports it) so its links point at its folder again; rejects with `COMMAND_REJECTED` for any other path. Mutating command with the same mode and writability rules as `switchBranch`.

- `workspace.listWorktrees` payload `{}` → `{folders:[{path,branch,state,isSessionFolder}]}`. The session folder's worktree comes first (`isSessionFolder: true`), then the repository's other worktrees as `git worktree list` reports them; `branch` is `null` for a detached HEAD and `state` is as in `listBranches`. Read-only command permitted in remote `view` mode.

Every workspace command except `listWorktrees` and `repairWorktree` takes an optional `folder` in its payload: the folder to act on instead of the session folder, as `listWorktrees` reports it. It must be the session folder or another worktree of the session's repository in state `ok`; any other folder is rejected with `COMMAND_REJECTED`. Without it, the command acts on the session folder.

Repository writes (`saveFile`, every Git action, and `switchBranch`) are rejected for read-only sessions or while the Pi worker is active/streaming. `workspace.refresh` keeps existing Git status fields and includes `staged` / `unstaged` flags with index/worktree status codes per path.

### 4.2 Pi package commands

These authenticated local-daemon commands operate on Pi's user-level package settings and invoke the discovered Pi CLI without a shell. They do not accept a caller-supplied package directory or project scope.

- `pi.packages.list` payload `{checkUpdates?:boolean}` → `{packages:[{source,name,version,pinnedVersion,latestVersion?,updateError?}]}`. With `checkUpdates:true`, npm targets are resolved from each configured source (latest, range or tag), excluding exact pins and project packages. Newer targets are checked with a script-free npm install dry run, including required dependencies; unsupported platforms are reported in `updateError` and are not installable updates. Registry failures are errors, not empty results. Ordinary lists can include the last check when the installed version still matches.
- `pi.packages.update` payload `{source}` → `{output,status,previousVersion,version}`. `status` is `updated`, `current` or `pinned`. Unpinned npm sources delegate to `pi update <source>` when a compatible newer version is available, prefer fresh npm metadata, and verify the installed manifest against the resolved target before reporting success. Exact pins are preserved; current or newer versions are not downgraded. Unsupported targets and unverified installations fail explicitly.
- `pi.packages.remove` payload `{source}` → `{output}`; delegates to `pi remove <source>`.
- `pi.packages.pin` payload `{source,version}` → `{output,source}`; accepts npm package sources only and delegates to `pi install npm:<name>@<semver>`.

Mutating package commands require explicit confirmation in the UI. Pi remains owner of package settings and installation directories. Package code can execute in Pi's process; removal, update and pin controls must show package identity and scope before confirmation. Project-local resources remain governed by Pi's project-trust policy and are not managed by these user-scope commands.

### 4.3 System metrics commands

System metrics commands allow local clients to observe real-time host resource utilization (CPU, memory, primary user volume storage, and GPU engine/memory metrics) on a 1-second cadence. Both commands are strictly local-only and rejected for remote connections with `REMOTE_FORBIDDEN`.

- `system.metrics.subscribe` target `sessionId: "@daemon"`, payload `{}` → `{ intervalMs: 1000 }`. Subscribes the current WebSocket connection to live periodic metric events (`system.metrics`). Sampling is started on the first subscriber. Idempotent per connection.
- `system.metrics.unsubscribe` payload `{}` → `{}`. Cancels metrics subscription for the calling connection. When the active subscriber set becomes empty, all periodic timers are cleared, sampling ceases, and any persistent GPU monitoring child processes are immediately terminated. Idempotent.

### 4.4 Pi agent settings commands

These authenticated local-daemon commands discover, inspect, and update subagent configurations, session defaults, and subagent context limits. Both commands target `sessionId: "@daemon"`, are strictly local-only, and are rejected for remote connections with `REMOTE_FORBIDDEN` (`capability: 'pi.agents.v1'`).

- `pi.agents.get` payload `{cwd?}` → `{packages, agents, subagentDefaults, sessionDefaults, thinkingLevels, availableModels, warnings}`.
- `pi.agents.update` payload `{changes: [...]}` → same shape as `pi.agents.get` (fresh). Updates subagent configurations, subagent defaults, and session defaults with Pi-compatible file locking and atomic writes. Rejects unreadable config (`AGENTS_CONFIG_UNREADABLE`), lock timeouts (`AGENTS_CONFIG_LOCKED`), uninstalled packages (`AGENTS_PACKAGE_NOT_INSTALLED`), and invalid changes (`AGENTS_VALIDATION_FAILED`).

### 4.5 Side conversation commands

Ephemeral, read-only side conversations allow the user to ask auxiliary questions against a snapshot of the active workspace session without altering session transcript, journals, or disk state.

- `side.open` payload `{sessionId, question?}` → `{sideId, streamId}`. Opens an ephemeral read-only side conversation for the given parent session. Requires control mode when remote. At most 1 active side thread per parent session and max 4 overall.
- `side.prompt` payload `{sideId, text}` → `{prompted: true}`. Submits a user question to an active side thread. Requires control mode when remote. A text whose last line is a `PiFrame references:` line is refused with `COMMAND_REJECTED`, as is such a `question` of `side.open`.
- `side.abort` payload `{sideId}` → `{aborted: true}`. Aborts any in-flight response generation in the side thread. Permitted in view and control modes.
- `side.close` payload `{sideId}` → `{closed: true}`. Terminates the side thread, kills worker, and cleans up temporary runtime context files. Permitted in view and control modes.

A side stream accepts `session.attach`, `session.detach` and these `side.*` commands; every other command for it is refused with `SIDE_STREAM_READ_ONLY`.

#### Views in a side conversation

A side worker has PiFrame's `ui_render`, `ui_update` and `ui_examples` beside `read`, `grep`, `find` and `ls`, and no other tool; a worker that reports another, or does not report, is stopped (`SIDE_UNSAFE_TOOLS`). Views are native only and follow the shared generation mode. They travel as ordinary tool events on the side stream and exist only in its buffer: no journal, snapshot, session file, `session.listSurfaces`, `session.getSurface`, saved edit, submission, reference or fork holds them, and `ui_update` reaches only views of its own conversation. A surface ID used there and in the main session names two unrelated views. A client draws them under the stream's ID, offers local exploration, copy and static export, and drops them when the conversation ends.

### 4.6 Client timing commands

A client reports how long it took to launch and how smooth its interactions were, so a slow phone can be measured from the daemon's machine. The daemon writes each report as one `timing` line to its local log (`runtime/daemon.log`) and sends it nowhere else (ADR 0016). Permitted for local connections and for remote connections in view and control modes.

- `client.reportTimings` target `sessionId: "@daemon"`, payload `{report, displayMode, viewport:{width,height,pixelRatio}, version, marks?, frames?}` → `{}`. `displayMode` is `standalone` (the home-screen app), `browser` or `desktop`; `viewport` is in logical pixels.
  - `report: "launch"` carries `marks`, each optional, in milliseconds since the page's time origin (on desktop, since the app started): `pageStart`, `bootstrapDone`, `firstFrame`, `sessionListUsable`, `sessionOpened`. Sent once per launch.
  - `report: "frames"` carries `frames: {interaction, count, dropped, worstMs, durationMs}` for one interaction, such as `paneSwitch`. A frame counts as dropped when it took longer than the display's frame budget. Sent only while the user has Nerd stats on.

### 4.7 Pinned message commands

The daemon keeps a session's pinned messages in its own file (`~/.piframe/pins/<sessionId>.json`), keyed by the session-file entry id, and never writes Pi's session file (ADR 0031). Each command returns the session's pin rail: `{messageCount, marks:[{entryId, role, position, excerpt, timestamp?, pinned}]}`, for the current branch only.

- `messageCount` counts the branch's user and assistant messages; `position` is a message's index among them, so a client can place a mark before it loads that part of the history.
- `marks` holds, in branch order, every user prompt and every pinned final answer. A final answer is the last assistant message with text before the next prompt; when it follows a text-less assistant message (tool calls only), it is named by that message's id, as the transcript merges the two. `excerpt` is the start of the message's text with whitespace collapsed.
- A pin whose entry is not on the current branch stays stored and is not listed.

Commands:

- `session.getPins` payload `{}` → the pin rail. Permitted in remote view mode.
- `session.pin` payload `{entryId}` → the pin rail. `entryId` must be a user prompt or a final answer of the session with a stored id; otherwise `COMMAND_REJECTED`. Control mode only for remote connections.
- `session.unpin` payload `{entryId}` → the pin rail. Unpinning a message that is not pinned changes nothing. Control mode only for remote connections.

After a change, the daemon sends `session.pinsChanged`, whose payload is the new pin rail, to every connection attached to the session. Like `workspace.changed`, it has `seq: 0` and is not journaled: a client reads the pins again with `session.getPins` when it attaches. Deleting a session deletes its pins; a fork or a clone starts with none.

---

With `waitForInitialIndex: true`, `session.list` waits for fast discovery when the cache is empty. Otherwise the bounded fallback still applies. Cached rows are returned immediately in either case.

The `session.list` result includes `sessions` and an optional `activeSessionIds` array of daemon-managed session IDs independent of the page and query. Clients use it to monitor live pinned sessions without opening saved histories. When multiple clients are connected, opening a previously inactive saved session emits `session.indexChanged` so peers refresh their activity information.

### 4.8 Generated-surface preference commands

The daemon keeps the preferences every client shares in `~/.piframe/surface-preferences.json`:
`{"generation": "automatic" | "onRequest" | "off", "automaticRepair": boolean}`, by default `automatic` and `true`.
How a client shows surfaces (script execution, reduced motion, inline height, rendering limits) stays on the device.

- `surface.getPreferences` payload `{}` → the preferences. Permitted in remote view mode.
- `surface.setPreferences` payload with `generation`, `automaticRepair` or both → the preferences. Any other field
  or value is `COMMAND_REJECTED`. Control mode only for remote connections.

After a change the daemon sends `surface.preferencesChanged` with the preferences to every connection, with
`sessionId: "@daemon"` and `seq: 0`. It is not journaled: a client reads them again when it connects.

Main workers read the stored mode before each run and each surface tool call. `off` registers or activates no
tool that draws and refuses such a call (`ui_inspect` only reads and stays). `onRequest` adds a system prompt section asking the model to generate only on an
explicit request, which is guidance. `automaticRepair` governs [Repair](#repair); workers read it before every
decision, so switching it off stops the attempts of a run already going.

## 5. Normalized Event Types

See Section 4.7 of the implementation plan for complete event catalogue:
- `session.status`, `run.started`, `run.ended`, `run.settled`, `turn.started`, `turn.ended`
- `message.started`, `message.completed`, `message.identified`, `text.started`, `text.delta`, `text.completed`
- `thinking.started`, `thinking.delta`, `thinking.completed`
- `toolcall.started`, `toolcall.argsDelta`, `toolcall.completed`
- `tool.started`, `tool.progress`, `tool.completed`
- `queue.changed`, `compaction.started`, `compaction.ended`, `retry.started`, `retry.ended`
- `ui.request`, `ui.claimed`, `ui.resolved`, `ui.notify`, `ui.status`, `ui.widget`, `ui.editorText`, `ui.title`, `auth.step`
- `workspace.changed`, `worker.diagnostic`, `worker.crashed`, `journal.gap`, `session.indexChanged`, `session.pinsChanged`, `surface.preferencesChanged`, `daemon.configChanged`, `remote.statusChanged`, `remote.modeChanged`, `system.metrics`, `side.opened`, `side.closed`

### 5.1 System Metrics Event (`system.metrics`)

Emitted exclusively to active subscriber connections on `sessionId: "@daemon"` with `seq: 0`. It is never written to session journals or transcript replays.

```json
{
  "protocol": 1,
  "kind": "event",
  "id": "evt_01...",
  "ts": 1726640000000,
  "sessionId": "@daemon",
  "seq": 0,
  "type": "system.metrics",
  "payload": {
    "sampledAt": 1726640000000,
    "cpu": { "percent": 24.5 },
    "memory": { "usedBytes": 8589934592, "totalBytes": 17179869184, "percent": 50.0 },
    "disk": { "usedBytes": 107374182400, "totalBytes": 536870912000, "percent": 20.0 },
    "gpu": {
      "percent": 32.1,
      "memoryUsedBytes": 2147483648,
      "memoryTotalBytes": 8589934592,
      "source": "nvidia-smi"
    }
  }
}
```

Field semantics:
- `sampledAt`: Unix timestamp in milliseconds when the resource metrics were sampled.
- `cpu`: CPU percentage (`0.0` - `100.0`, rounded to 1 decimal place) across all cores since the prior tick, or `null` if the first delta has not elapsed.
- `memory`: System RAM used, total bytes, and utilization percentage (`0.0` - `100.0`, rounded to 1 decimal place). On Linux, available memory accounts for `/proc/meminfo` `MemAvailable`.
- `disk`: Storage utilization of the filesystem volume containing `os.homedir()`. Paths are never exposed over the wire.
- `gpu`: GPU utilization percentage and VRAM bytes. If unsupported or metrics unavailable, `percent` is `null` (displaying "n/d" on client). `source` indicates the probing mechanism (`nvidia-smi`, `typeperf`, `sysfs`, `ioreg`, or `null`).

### 5.2 Workspace Changed Event (`workspace.changed`)

Sent to the connections attached to a session when the Git status of the session's repository changes on disk,
by the agent, the user or any other program. Like `system.metrics`, it has `seq: 0` and is never written to session
journals or replays: it tells the client to re-read the status with `workspace.refresh`, and carries no status itself.

```json
{
  "protocol": 1,
  "kind": "event",
  "id": "evt_01...",
  "ts": 1726640000000,
  "sessionId": "ses_01",
  "seq": 0,
  "type": "workspace.changed",
  "payload": { "rootPath": "/repo" }
}
```

- `rootPath`: the repository root whose status changed, as `workspace.refresh` reports it.

The daemon watches a repository while at least one connection is attached to one of its sessions. It reads the status
once per burst of file changes and sends the event only when the status, or a changed file's size or modification
time, differs from the last read. Where the tree cannot be watched cheaply (Linux, WSL paths), it polls instead.
See ADR 0028.

### 5.3 Message Identified Event (`message.identified`)

Pi's live `message_end` carries no id; the session file gives each message an entry id only when Pi writes it. A live
`message.completed` therefore carries a provisional id (`msg_<timestamp>`) and `provisional: true` on its message. When
a turn ends, the daemon reads the entries Pi wrote and sends one `message.identified` per message it can match, in the
session's journal like any other event, so a replay renames the same messages. From then on, the snapshot and history
pages carry the entry id too. A client renames the message and treats its id as stable (ADR 0031).

```json
{
  "protocol": 1,
  "kind": "event",
  "id": "evt_01...",
  "ts": 1726640000000,
  "sessionId": "ses_01",
  "seq": 42,
  "type": "message.identified",
  "payload": { "provisionalId": "msg_1726639999000", "entryId": "a1b2c3d4" }
}
```

- `provisionalId`: the id the live `message.completed` carried.
- `entryId`: the id of the message's entry in Pi's session file.

### 5.4 Remote Mode Changed Event (`remote.modeChanged`)

Sent to one connection, a paired device's, when its mode changes while it is connected. It is not journaled
(`seq: 0`) and goes to `@daemon`; a reconnect gets the current mode in the welcome instead (section 3.1).

```json
{
  "protocol": 1,
  "kind": "event",
  "id": "ev_01...",
  "ts": 1726640000000,
  "sessionId": "@daemon",
  "seq": 0,
  "type": "remote.modeChanged",
  "payload": { "mode": "control" }
}
```

- `mode`: `view` (read and stop only) or `control` (everything a local client can do).

### 5.5 Sign-in Step Event (`auth.step`)

What Pi reports while `agent.authLogin` or `agent.authLogout` runs. Sign-in addresses, codes and provider errors can
grant access to an account, so the daemon sends this event only to the connection that sent the command, which is
always local, and never journals, replays or logs it (`seq: 0`). A client that connects later does not get it.

```json
{
  "protocol": 1,
  "kind": "event",
  "id": "evt_01...",
  "ts": 1726640000000,
  "sessionId": "s_01...",
  "seq": 0,
  "type": "auth.step",
  "payload": { "step": "signIn", "url": "https://provider.example/authorize", "instructions": "Complete sign-in." }
}
```

- `signIn`: the provider's page (`url`, `https` only), to open in the browser now, and optional `instructions`.
- `deviceCode`: a `code` the user enters on the page at `url` (`https` only).
- `message`: text to show, for example progress or the result. An address that is not `https` arrives this way.
- `failed`: the login or logout failed; `message` says why.

When the command ends, the daemon resolves its remaining `ui.request` prompts as `cancelled`: a login the browser
completed no longer needs the pasted code.

---

## 6. Attachment, Replay & Snapshots

Execution timing uses Unix epoch milliseconds from the daemon, not client widget mount times. `run.started.payload.startedAt` and `tool.started.payload.startedAt` identify the observed execution start; replay must retain these values. Snapshots expose the same optional values in `runtime.runStartedAt` and each `activeTools[].startedAt`. `tool.completed.payload.durationMs` uses the executor's duration when available, otherwise elapsed daemon time since tool start. `runtime.runStartedAt` is null after `run.settled`. Older snapshots may omit timing; clients must not invent an execution start on mount.

Command timeouts are tool arguments, not a PCP turn deadline or the transport acknowledgement timeout. Clients must not infer units from magnitude or treat asynchronous wait parameters as execution limits.

When attaching to a session (`session.attach{ lastSeq }`):
1. `lastSeq == null`: Daemon sends full authoritative `snapshot` (seq = currentSeq), then live events.
2. `lastSeq >= journal.minSeq - 1 && lastSeq <= currentSeq`: Daemon sends `ack{ state: "resume" }` followed by replay events `lastSeq+1 ... currentSeq`, then live stream.
3. `lastSeq < journal.minSeq - 1`: Journal gap detected. Daemon sends `snapshot`, emits `journal.gap{ fromSeq, toSeq }`, then live stream.
4. `lastSeq > currentSeq`: Reset. Daemon sends `snapshot` and `journal.reset`.

## Generated surfaces

The [surface schema](schema/surface.schema.json) defines the arguments of a successful main-worker
`ui_render` call carried in existing PCP tool events and Pi history. Its wrapper version (`schemaVersion: 1`),
[A2UI message version](https://a2ui.org/specification/v1.0-a2ui/) (`1.0`) and PiFrame catalog identifier
(`piframe:1`) evolve independently. Each tool call scopes one self-contained `createSurface` message.
The tool result includes the searchable title and plain text alternative. [Examples](fixtures/surfaces.json)
cover supported and incompatible versions. Regenerate TypeScript and Dart with `pnpm run codegen`.
The CI parity check runs `node tools/codegen/generate.js` without writing files.

The tools do not declare this schema to the model, because a declaration travels in every request. `ui_render`
declares its top-level arguments and lists each component's fields, types and allowed values in a compact notation
generated from the schema; `ui_update` repeats no catalog; `ui_examples` returns the exact schema of named
components. All `ui_*` declarations stay within 12,000 characters. A declaration is only guidance: `execute` checks
every definition, replacement and patch against the whole schema before anything is stored or shown, and a refusal
names the component, the property and what it expects.

Components must form one tree rooted at `root` with unique IDs.

| Component | Fields beside `id` and `component` |
| --- | --- |
| `Column`, `Row`, `Grid` | `children` lists IDs in reading order. Rows wrap and grids reduce their column count when space is limited. |
| `Card` | `child` identifies the content inside the card. |
| `Divider` | No fields. Draws a horizontal rule. |
| `Tabs`, `Accordion` | `tabs` or `items` lists up to 12 ordered objects with `label` and `child`. The first tab starts selected and all accordion sections start collapsed. |
| `Disclosure` | `label` and `child` describe the prototype checkbox toggle, still understood in saved sessions. |
| `Text`, `Markdown` | `text` is literal text or PiFrame transcript Markdown. Markdown links and file references render as text. |
| `CodeBlock` | `code` and `language` display source text. Use `text` as the language for plain code. |
| `Badge` | `text` and `tone` show a short label. Tones are `neutral`, `info`, `success`, `warning` and `danger`. |
| `Icon` | `name` chooses a bundled icon (`info`, `warning`, `check`, `file`, `folder`, `branch`). `label` is visible text. |
| `TextField` | `label`, initial string `value`, boolean `required`, and `maxLength` from 1 to 2,000 code points. A required field must contain a non-whitespace character. |
| `Checkbox`, `Switch` | `label` and an initial boolean `value`. |
| `Select`, `MultiSelect` | `label` and up to 16 `options` with a unique ID-like `value` and a visible `label`. `value` selects one option ID for `Select`, or 0 to 16 distinct option IDs for `MultiSelect`. |
| `Slider` | `label`, integer `min` and `max` within -1,000 to 1,000, and an initial integer `value` within those bounds. `min` must be less than `max`. |
| `DatePicker`, `TimePicker` | `label` and an initial local `value` in `YYYY-MM-DD` (1900 through 2100) or 24-hour `HH:mm` format. |
| `Button` | `label` and an `action`: the local `validate` or `reset`, or `{ "type": "submit", "intent": "..." }` with an intent of 1 to 500 code points (see [Form submission](#form-submission)). |
| `ButtonGroup` | `children` holds 1 to 8 Button IDs in reading order. |
| `Image` | `png` contains canonical base64 for a static PNG, at most 65,536 characters and 512 by 512 pixels. Supply `alt` as the screen-reader description and the text shown if image decoding fails. |
| `Chart` | `kind` (`line`, `bar`, `area`), boolean `stacked`, `label`, `xLabel`, `yLabel`, up to 100 `categories` and 1 to 6 `series`, each a `label` and one `values` entry per category. An entry is a number or `null` for a missing value. |
| `PieChart` | `kind` (`pie`, `donut`), `label` and up to 8 `slices` with a `label` and a `value` of zero or more. |
| `ScatterChart` | `label`, `xLabel`, `yLabel` and 1 to 6 `series`, each a `label` and up to 200 `points` with numeric `x` and `y`. |
| `FileTree` | `label` and 1 to 200 `files`, each a `path` and a `status` of `added`, `modified`, `deleted`, `renamed` or `unchanged`. |
| `FileReference` | `label` and the `path` of one workspace file. |
| `Diff` | `path`, `diff` (the unified diff hunks of that file, at most 65,536 characters and 50 hunks) and boolean `truncated` when Pi left part of the change out. |
| `Checklist` | `label`, 1 to 50 `options` with a unique ID-like `value` and a `label`, the initially ticked option IDs in `value`, and boolean `disabled`. |
| `Flowchart` | `label`, `summary`, `direction` (`TB`, `BT`, `LR`, `RL`), 1 to 60 `nodes` (`id`, `label`, `detail`, `shape`: `box`, `rounded`, `diamond`, `circle`), up to 120 `edges` (`from`, `to`, `label`, `kind`: `arrow`, `line`, `dotted`, `thick`) and up to 8 `groups` (`id`, `label`, `nodes`). |
| `Timeline` | `label`, `summary` and 1 to 50 `entries` in order, each a `time`, `title`, `detail` and `status` (`none`, `done`, `current`, `upcoming`, `problem`). |
| `Mermaid` | `label`, `summary` and Mermaid `source` of at most 8,000 characters. See [Diagrams](#diagrams). |

Chart numbers lie within plus or minus 1e15, and series or slice labels are unique within a chart.
Only bar and area charts can be `stacked`. A stacked bar piles positive values up and negative values
down from zero. A stacked area takes no negative values and counts `null` as zero. Pie and donut
charts reject negative values. An unstacked line or area leaves a gap at `null`. Axis titles can be empty.

Reading a value, selecting and hiding a series are local to the client. A selection is a range of
categories or slices, or one scatter point, and names its series, position and value. It has no PCP
command and Pi does not receive it. Clients give every chart a text alternative listing its values.

Images accept embedded PNG bytes with palette, transparency and basic color or size metadata. The
worker and replaying client reject URLs, file paths, animated PNG and compressed metadata.

### Diagrams

Every diagram component carries a `summary`, its text alternative. Labels are literal text: node and group labels
have 1 to 120 code points, edge labels up to 60, and none holds a control or direction-changing character. Node IDs
are unique, as are group IDs; every edge end and group member is a node, and a node sits in at most one group.
Cycles, self-loops, repeated edges and unconnected nodes are valid. An empty `detail` or edge `label` means none.

Clients draw Mermaid source themselves and run no Mermaid JavaScript. The supported subset is one `flowchart` or
`graph` header with `TD`, `TB`, `BT`, `LR` or `RL`, then statements separated by newlines or `;`:

- nodes `id`, `id[box]`, `id(rounded)`, `id((circle))` and `id{diamond}`, with optional `"quoted"` labels. IDs are
  letters, digits and `_`;
- links `-->`, `---`, `-.->` and `==>`, chained, with an optional `|label|`, and `-- label -->` or `-- label ---`;
- flat `subgraph id [Title]` or `subgraph Title` blocks closed by `end`;
- `%%` comment lines.

The bounds of `Flowchart` apply. Everything else fails the whole source: other diagram types (including sequence
diagrams), other shapes and links, `&`, nested subgraphs, links to a subgraph, `direction`, front matter, `click`,
`href`, `style`, `classDef`, `class`, `linkStyle`, `:::`, `%%{init}%%` directives, HTML such as `<br/>`, entity codes
and Markdown labels. A worker does not reject such source: a client shows why it is not drawn, with the summary and the
source as selectable text, and never a partial diagram. Nothing in the source opens a link, runs or changes styling.

A client may refuse to draw a diagram whose layout would exceed its own bound, and then shows the summary and a list
of nodes and connections. Zoom, pan, selection and the list are local and have no PCP command.

### Review components

A `path` identifies a file, relative to the workspace folder with `/` separators, at most 512 code points. It cannot
start with `/`, contain a `\` or a `:` (so no drive letter, UNC path or URL), an empty, `.` or `..` segment, or a
control, zero-width or direction-changing character. A tree lists each path once, and no path as both a file and a
folder. `diff` starts with a hunk header (`@@ -1,2 +1,3 @@`), its other lines start with a space, `+`, `-` or `\`
(or are empty), and file header lines are left out. Direction-changing characters are rejected in it.

Trees, diffs and references draw only the supplied data. Showing, expanding or selecting an entry reads nothing and
changes nothing. File and hunk selections stay in the client, like table row selections: Pi receives the choices a
`Checklist` holds. Only the reader's explicit open action on a `FileReference` reads a file, through
`workspace.readFile` and its access checks, and reports a missing one. A client may draw a large diff in parts and
says when it does.

Individual form controls and buttons take a boolean `disabled`. Each editable value is bound to the
component ID in a client-local draft for that surface instance. A validation button reports missing
required text or exceeded length limits. Reset restores every field's initial value and clears
validation feedback. The draft stays with its mounted surface across rebuilds. These local actions have
no PCP command or Pi tool request.

Reject missing, repeated and unreachable references, cycles, unknown fields, unsupported versions and
unsupported bindings.
Allow up to 200 components, 20 levels including the root and 2 MiB of compact UTF-8 JSON per definition.
Existing transport limits still apply. The schema bounds individual strings in Unicode code points.
Both the worker and replaying client check the tree. Clients fall back to ordinary tool output on failure
and still understand four-field prototype calls saved in existing history.

### Custom visuals

A successful main-worker `ui_visualize` call publishes a [visual definition](schema/visual.schema.json):
`schemaVersion: 1`, `title`, `alternative` and `visual` (`surfaceId`, `kind`, `source`, `data`). `kind` is `canvas`
(a script for a worker that draws on an `OffscreenCanvas`) or `document` (one self-contained HTML document).
`source` is at most 1 MiB and `data`, a JSON object at most 32 levels deep, at most 2 MiB, both in UTF-8 bytes.
`source` holds no NUL or unpaired surrogate. The worker, the daemon and the client each check the bounds.

`visual.libraries` may name libraries the client ships: `d3`, `chartjs`, `mermaid`, `three`, `katex`, each once. It is
a closed list of names: no address and no version. A definition without the field has none. The client loads only the
named ones, from its own files, before the program, as the globals `d3`, `Chart`, `mermaid`, `THREE` and `katex`; the
renderer's policy allows loading nothing. `mermaid` and `katex` need a document, and the worker refuses them for a
`canvas`. KaTeX comes with its style sheet and fonts.

A visual shares the surface identity, revisions, placement, history and generation mode of the other surfaces:
calling `ui_visualize` again with a `surfaceId` publishes its next revision, `ui_update` can change one (see
[Surface revisions](#surface-revisions)), and it has no form submission. The worker refuses a call from a reply that ended in `length`, `aborted` or `error`.
`toolcall.started` announces one and its arguments are not streamed. A client shows it only from a successful,
numbered revision; otherwise it shows progress and then the ordinary tool output. A definition that makes a
message exceed 4 MiB travels in `connection.chunk` frames on the same connection, after the same authorization; a
client without `chunks.v1` gets the message without the definition.

#### Standalone export

A client may save a visual as one HTML document for use outside PiFrame, on the user's confirmation that it holds a
program that runs when the file is opened. It holds the title, summary, kind, source, data, theme and named libraries
with their licence notices, and no session, call or surface ID. The program runs in a frame that may only run script,
behind the Windows helper's own scripts, so it receives `start` and `resize` and, for a `canvas`, the
[Canvas input](#canvas-input) messages; what it sends is dropped. A content security policy lets the file load nothing.
It cannot stop WebRTC or preconnect from a `document`. A `canvas` that names a library which needs a document is not
exported.

#### Large custom visuals

A client may send the `surfaces.deferred.v1` capability in its hello. In every message to it, a numbered `toolCall`
block whose visual definition exceeds 64 KiB of JSON then carries `arguments` of
`{ "schemaVersion", "title", "alternative", "deferred": true, "visual": { "surfaceId" } }`, so snapshots and history
pages stay small. It asks `session.getSurface` for the definition when it shows the visual. Live tool events and the
events replayed after a reconnect carry complete definitions. Without the capability nothing is left out.

A client runs a visual only through a backend whose isolation is verified on its platform, and only when the device
allows custom scripts, which it does by default. Windows has a backend, verified on each device by a
self-test. Web and the iPhone home-screen app run `canvas` only, once the browser passes a check; a browser tab on an
iPhone has no backend. A `document` takes input itself on Windows; a `canvas` gets it from PiFrame (see below). The
bridge is closed:

| Direction | Message |
| --- | --- |
| To the visual | `{"type":"start","width","height","theme","data"}`, with `canvas` for `kind` `canvas`; then `{"type":"theme","theme"}` and `{"type":"resize","width","height"}`. `width` and `height` are logical (CSS) pixels; for `canvas`, `start` and `resize` also carry `pixelRatio`. `start` carries `state` when an earlier renderer of this revision kept one (see [Pause and state](#pause-and-state)) |
| To a `canvas` | the `pointer`, `key` and `wheel` messages of [Canvas input](#canvas-input) |
| From the visual | `{"type":"ready"}` within 5 seconds, with an optional boolean `wheel`, or `{"type":"error","message"}` of at most 500 characters; while running, `{"type":"propose","label","message","values"}` or `{"type":"state","state"}` |

`theme` is `dark` plus the CSS colors `background`, `text`, `muted`, `accent` and `border`, and `reducedMotion`, whether
the reader asked PiFrame or the system for less motion. It is sent again when any of them changes. A message from the visual
is at most 16 KiB and there are at most 30 per second. Anything else stops the renderer and shows the fallback; a
stopped visual is not started again for that revision. No message submits or prompts; a failure is only reported
as [Repair](#repair) describes.

#### Pause and state

A client may pause a running visual: off screen, or when the reader asks. PiFrame's own scripts around the program then
hold its timers, frames and `performance.now()`, and go on from there on resume; a frame already asked for is still
drawn, and a paused canvas gets no input. After a new `theme` or size the frames the program waits for are drawn once,
so that it never shows old colors. The program is not told. This saves work and is not a protection: a program
that keeps its thread busy is still ended by the deadline.

With reduced motion a client also pauses a visual that moves on its own once it is ready, until the reader resumes it.
It leaves alone a program whose source names `reducedMotion` or `prefers-reduced-motion`: that program should then show
a still picture and move only when the reader acts.

A client may also end a renderer that is off screen and start the program again later. A running program can keep its
place with `state`: one JSON object, within the message limits above, which replaces the one before. The client gives
it back as `state` in the next `start` of the same revision and to nothing else. It stays in the client's memory: it is
never sent to the daemon or to Pi, and is gone when the client closes or the reader resets the visual. A program that
sends none starts from the beginning.

#### Canvas input

PiFrame's own relay sends the input of a `canvas`: on Windows the fixed page around the worker, on the web the app,
over the frame's port. `x` and `y` are logical pixels inside the canvas, clamped to it.

| Message | Fields |
| --- | --- |
| `pointer` | `phase` (`down`, `move`, `up`, `cancel`), `x`, `y`, `button` (0 primary, 1 middle, 2 secondary), `buttons` (bit set of 1, 2, 4). At most one `move` per frame |
| `key` | `phase` (`down`, `up`), `key` (a browser key name of at most 16 characters), `shift`, `alt`, `repeat`. Only while the canvas has the focus. `Tab`, `Escape` and combinations with Ctrl or Meta are never sent |
| `wheel` | `x`, `y`, `deltaX`, `deltaY` (each within 1000). Only for a visual whose first `ready` had `wheel: true`, and only while its canvas has the focus; otherwise the wheel scrolls the chat |

`Esc` and `Tab` always return the keyboard to PiFrame. On the web a touch that scrolls the chat ends in `cancel`.

#### Proposals

A running visual may suggest one action. `label` is 1 to 60 code points on one line; `message` is 1 to 500 code points
in at most 8 lines; `values` is a flat object of at most 16 entries and 2 KiB of compact JSON, its keys like
`surfaceId` and each value a boolean, a number within plus or minus 1e15, a string of at most 500 code points or a
list of at most 16 strings of at most 64. No text holds a control character (a line break in `message` aside), a
format or direction-changing character, a line or paragraph separator, a private or unassigned code point, a blank
letter or more than four combining marks in a row. Anything else stops the renderer, as any other bad message does.

The client shows the label in its own row outside the visual, at most one change per second and the newest winning,
and ignores a press for a moment after it changed. A proposal belongs to the running instance: it is never stored or
replayed, and goes when the visual is stopped, released or replaced. The visual is told nothing about it. A press
opens the confirmation of [Form submission](#form-submission) with the proposal as it was at the press; only the
user's activation there sends it.

#### Web backend

The script of a `canvas` visual runs only in a worker inside an `iframe` with `sandbox="allow-scripts"`, an opaque
origin and `default-src 'none'`; the frame holds a fixed relay that draws nothing itself and evaluates nothing the
worker sends. The page and the relay talk over a private message port. The canvas is `width` by `height` pixels, and a script
that wants a sharp drawing sizes it by `pixelRatio`. The page pings
the worker and terminates one that does not answer within 2 seconds. `Worker` and `SharedWorker` are not available to
the script, and WebRTC does not exist in a worker. No browser limits the memory a worker allocates.

The daemon serves the client with `frame-src 'none'`. The backend counts as verified only in a desktop Chromium or
Firefox whose run-time check passes: the page refuses to load a frame, and a worker in the frame can draw on an
`OffscreenCanvas` and has no WebRTC, origin or network. Anything else shows the fallback.

### Repair

A run is what Pi does from one prompt until it settles; a new message of the user starts the counts afresh.

**Refused calls.** A `ui_render`, `ui_update` or `ui_visualize` call that fails answers Pi with the reason, followed by
whether it may try again. With `automaticRepair` on, a surface gets two repair attempts after its first failure;
further calls for it in the run are refused. With it off, the first failure ends them. All surfaceIds that have never
published share one count, so naming a surface anew does not renew it; publishing under an ID takes that ID's failures
out of the shared count. One run also stops after six failures in all. A call naming a stale `baseRevision` is a
conflict, not a repair: after three for one surface, `ui_update` is refused for it in that run. Calls whose arguments
Pi itself rejects count too; Pi is told to stop with a hidden entry at the next turn boundary.

**Rendering failures.** A client reports a custom visual that failed with `surface.reportFailure`:
`{"surfaceId", "revision", "toolCallId", "reason", "message"?}`, where `reason` is `error` (the visual's `error`
message, whose text is `message`), `notReady`, `unresponsive`, `exited` or `badMessage`. A renderer that could not be
started, one that was stopped and a visual that is unavailable on the device are not reported. The result is
`{"forwarded": boolean}`. The daemon forwards a report only when all of this holds: the session is not read-only or a
side conversation, `automaticRepair` is on, the run that published that `toolCallId` as the latest revision of the
surface has not settled or been aborted or interrupted, and no report of that revision was forwarded before. What a
restored or replayed transcript holds was published by no run. Remote connections need control mode.

`message` is untrusted. The daemon removes control, format and direction characters, replaces paths, addresses and
long tokens, and keeps 300 characters. It hands the report to the worker's extension, which counts it against the same
attempts and appends a hidden custom entry (`piframe-surface-repair`, `display: false`) that quotes the text as the
visual's own words, at the next turn boundary of that run. An aborted or ended run gets nothing. Pi before 0.87 has no
such boundary, so rendering failures are not returned to it.

**Explicit retry.** A client may offer the user a request to fix a failed custom visual where the user may send. It is
a [Form submission](#form-submission) of that revision, confirmed by the user, with the client's own wording and
`values` of `{"problem", "error"?}` within the bounds of a [proposal](#proposals): `problem` is the report's `reason`
and `error` the visual's cleaned text. It is a new user message, so it starts the repair counts afresh.

### Saved revisions, forks and versions

The daemon keeps one copy of each successful call's definition, keyed by session, Pi entry and tool call, and never
rewrites it or Pi's session files. A transcript restores only the calls of the branch it shows. Forking or cloning
copies the saved revisions on the new session's branch, so later updates to the parent, its other branches and its
deletion do not reach the fork, and two forks can each publish the same revision number. Deleting a session removes
only its own copies.

A definition is converted to the current `schemaVersion` each time the daemon reads it, one version at a time. Only
version 1 exists, so there are no conversions yet; the first one also has to serve `ui_update` in the worker. A
definition that cannot be converted (unknown or newer version, no `message.createSurface.surfaceId` or
`visual.surfaceId`, or over its size limits) is sent, for a visual of another version with a source of at most 1 MiB,
with `visual: { "surfaceId", "source" }` so that a client can show the text, and otherwise as `{ "schemaVersion", "title", "alternative", "message": { "createSurface": { "surfaceId",
"components": [] } } }`, with its original version number and, when it has none, no `surfaceId`. A client shows the
title and summary of any numbered revision it cannot draw, and accepts no submission from one.

### Form submission

A submit button never sends by itself. The client validates the form, composes a message from the view's
title, the intent and the enabled fields' labels and values, shows that whole message in its own
confirmation and sends it only on the user's activation there. Model and user text is quoted, and control and
direction-changing characters are escaped or replaced. The last line is `PiFrame data: ` followed by
`{ "surfaceId", "revision", "toolCallId", "values" }`, with `values` keyed by component ID: a string for
`TextField`, `Select` (the option ID), `DatePicker` and `TimePicker`, a boolean for `Checkbox` and `Switch`,
an integer for `Slider` and a list of option IDs for `MultiSelect` and `Checklist`. Disabled fields are left out.

A custom visual's proposal is sent the same way. Its message is quoted line by line under PiFrame's own heading, and
`values` in the last line and in `surface` are the proposal's. The daemon holds them to the bounds of
[Proposals](#proposals), since a visual declares no fields.

It is sent as `agent.prompt`, with the same `streamingBehavior` and permissions as any prompt. The payload
adds `surface`: those four fields, `submissionId`, a client-generated ID of up to 64 letters, digits, `_` or `-`,
and optionally `knownSubmissions` and `knownRevision`. Only `text` reaches Pi. The daemon rejects a new submission
when the session is read-only or a subagent's transcript, the call, surface and revision are not in its history, the values are not exactly the
enabled fields of that revision or do not fit them, images are attached, `text` starts with `/`, its last line
disagrees with `surface`, or `text` exceeds 128 KiB or `values` 64 KiB.

**Once.** A `submissionId` is accepted once per session. A repeat with the same `text` and values sends nothing and
returns the first successful result, even when a new submission would now be refused (a busy or read-only
session). A repeat that arrives while the first is still running shares its outcome, and the same ID with other
content is refused. A client resends an ID only to retry a send whose answer it never got. A new, deliberate send
takes a new ID. View-only remote devices are refused either way.

The daemon records the submission under its data directory immediately before it writes the prompt to Pi, and marks
it confirmed when Pi accepts. Nothing is recorded when the submission is refused before that or by Pi. If the daemon
or the worker stops in between, the record stays unconfirmed: a repeat succeeds when the transcript holds the
message, and is otherwise refused, never sent again. So the remaining window fails towards not sending. A message Pi
accepted into its queue and lost with its worker is still answered as sent. Removing queued messages
(`agent.clearQueue`, `agent.interrupt`) forgets their records. A session keeps its newest 100 records, deletes them
with itself, and a fork does not copy them: a retry names the session it was first sent to, and what a fork has
already sent is in its own history.

**Conflicts.** `knownSubmissions` (default 0) is how many submissions of this form revision (same `surfaceId`,
`revision` and `toolCallId`) the user had been told about. The daemon counts the recorded ones and those in the
session's messages and queue. `knownRevision` (default `revision`) is the newest revision of the surface the user had
been told about. A new submission is rejected with `COMMAND_REJECTED` when there are more submissions or a newer
revision than that. The error's `details` are `{ "surfaceConflict": { "submissions": n, "latestRevision": m } }`;
an unconfirmed repeat carries the same details and `"unconfirmed": true`. A client shows these in its own confirmation and, only if the user
goes ahead, sends a new `submissionId` with the numbers it showed. To send older values on purpose it keeps the older
`revision` and `toolCallId`, sends the newer `knownRevision` and says in `text` that the values are older.

Every client derives what was sent from the `PiFrame data` lines of the session's user messages and queue, so
it shows the same after a reconnect, a restart or in a fork.

### References

A message may name published views, or what the reader selected in them. It stays an ordinary `agent.prompt` (or
`agent.steer`, `agent.followUp`): PiFrame's section follows the user's text, quotes every word of the view as the
view's content with control and direction-changing characters escaped, and ends with one last line:

`PiFrame references: { "lines": n, "references": [ { "surfaceId", "revision", "toolCallId", "title", "type", "selection"? } ] }`

`lines` is how many lines of PiFrame's section precede it; a client hides them and shows the references. `type` is
`visual` for a custom visual and `native` otherwise. `surfaceId` is left out for a view saved before IDs. Without `selection` the whole
view is meant and no definition is sent: Pi reads it with `ui_inspect`. `selection` is
`[ { "component": id, <kind>: [items] } ]`, with each item exactly as the revision records it:

| Component | Kind | Item |
| :--- | :--- | :--- |
| `Table` | `rows` | `{ "id", "cells" }` |
| `Chart`, `PieChart`, `ScatterChart` | `points` | `{ "series", "at", "value" }`; a slice has `series: null`, a scatter point its x and y |
| `Flowchart` | `nodes` | `{ "id", "label" }` |
| `FileTree` | `files` | `{ "path", "status" }` |
| `Diff` | `hunks` | `{ "header", "lines" }` |

Nothing else can be selected; a custom visual is only referenced whole. A message carries 1 to 4 references, and the
encoded `selection` of one holds at most 8 KiB.

The daemon checks the last line of every such message, whoever composed it: the session is not read-only or a subagent's, `text` does
not start with `/`, each call published that revision on the session's active branch with that `surfaceId`, `title`
and `type`, and the recorded revision holds every selected item with those values. A revision the reader saved (`toolCallId` starting `edit_`) is checked in the same way. Anything else is refused with
`COMMAND_REJECTED` and nothing reaches Pi. To retry a send whose answer was lost, `agent.prompt` also takes
`referenceSubmissionId` (up to 64 letters, digits, `_` or `-`), which is accepted once exactly as a form's
`submissionId` is (see [Form submission](#form-submission)).

### Surface revisions

A surface's identity is its `surfaceId` within a session, on the active branch. Each successful `ui_render`
or `ui_update` publishes one immutable revision, numbered from 1. A `ui_render` that reuses an ID adds a
revision. A successful result's `details` is `{ "revision": n, "definition": {...} }`, where `definition`
matches the surface schema. History saved before revisions holds the bare definition; clients and the daemon
number such calls in order.

`ui_update` takes `surfaceId`, `baseRevision` and, for a `ui_render` surface, exactly one of these changes:

| Field | Effect |
| --- | --- |
| `data` | `[{ "id", "fields" }]` overwrites fields of existing components. It cannot change `id`, `component` or the child lists (`children`, `child`, `tabs`, `items`). |
| `components` | Whole components replace those with the same ID, or are added. Components the replacement leaves unused are removed. |
| `definition` | Regenerates the complete definition with the same `surfaceId`. |

For a custom visual it takes instead, together or alone, `edits` and `visualData`. `edits` is 1 to 50
`{ "oldText", "newText" }` applied in order to `source`; each `oldText` is not empty and occurs exactly once in the
source as the edits before it left it. `visualData` replaces `data`. Kind and libraries change only through a complete
`ui_visualize`.

`data`, `components`, `edits` and `visualData` may also set `title` and `alternative`. The whole resulting definition passes the
checks above before it is published. A stale `baseRevision`, an unknown surface or an invalid result is a
tool error that names the correction, and the last revision stays current. The worker reads the base from
Pi's recorded branch, so it survives a restart.

In history and snapshots, the daemon sets a successful call's `arguments` to the definition it published and
adds `surfaceRevision` to the tool call block. Live clients read both from the `tool.completed` result
details. Restoring never runs a tool, and Pi's session file keeps the original arguments.

Clients show one view per surface in each answer: an update in the same answer replaces it in place, and a
later answer gets its own. Earlier views keep their revision and are marked when a later one exists. Unsent
form edits are client-local. They carry to a later revision when the component with the same ID keeps its
type and still accepts the value.

### Saving an edited surface

A user can edit the definition of a published revision (for a custom visual, its program and data). The edit stays
in the client until the user saves it or sends it to Pi. Sending is an ordinary `agent.prompt` that the client
composes and the user confirms; PiFrame limits that message to 32 KiB of UTF-8.

`surface.validate` (payload `{definition}`, no session) answers `{error}`: null, or why `ui_render` or
`ui_visualize` would refuse the definition. It changes nothing and view-only devices may call it.

`session.saveSurface` (payload `{surfaceId, baseRevision, definition}`) saves the definition as the revision after
`baseRevision` and answers `{surfaceId, revision, toolCallId, entryId, title, alternative, custom}`. The daemon
validates the definition again. It refuses a read-only session, a side conversation, a view-only device, a different
surface ID or kind (native or custom), and any save while Pi's run is active. A base that is no longer the latest
revision is refused with `details.surfaceConflict.latestRevision`; checking and writing are one synchronous step, so
two clients get one revision each or a conflict and a number is never used twice. Repeating a save whose answer was
lost returns the saved revision again.

The daemon never edits Pi's session files. It keeps each edit in its own store, keyed by session ID and anchored to
the last recorded entry of the branch at the time of the save. An edit is part of a branch only when that entry is:
a fork from that entry or later copies it, an earlier fork does not, and deleting the session deletes it. `toolCallId`
is an `edit_` identifier that stands where a tool call ID names a published revision, in `session.listSurfaces`
(where the revision also carries `editedByUser: true`), `session.getSurface` and form submissions.

Clients learn of edits from the `surface.edited` event, whose payload is the answer above, and from the snapshot's
`surfaceEdits` array (absent when empty). No message is added to the transcript: the answer that published the
surface keeps its own revision and marks that a newer one exists.

Pi's worker reads the daemon's store on each use, so a worker that is already running sees a save without a restart.
`ui_inspect` and the context summary return the user's revision as the latest and mark it as edited by the user, a
system prompt section lists the surfaces whose latest revision is the user's (identifiers and numbers only), and
`ui_update` or `ui_visualize` on one is refused as stale until `ui_inspect` has returned that revision.

### Reading surfaces back

`ui_inspect` is a main-worker tool that reads Pi's active branch, with the revisions the user saved on it, and
nothing else. Its arguments are all optional.
Without `surfaceId` it lists each surface's ID, title, type (`native` or `custom`) and latest revision. With
`surfaceId` it returns one revision (`revision`, by default the latest): the definition (for a custom visual with its
source as written, then its data, and the `baseRevision` to change it with), or only the components
named in `componentIds`, and any values the user submitted from that revision. It never returns unsent edits,
another branch or session, or anything else of the daemon's store. One answer holds at most 24,000 characters of content;
a cut answer names the `offset` that continues it. It changes nothing, so it stays available when generation is
`off`.

In model requests (Pi's `context_with_system` hook, Pi 0.87.0 and later) a definition that a later call replaced
becomes a short summary that names `ui_inspect`. The same applies to a failed call that a later one made good, and
to repeated or outdated `ui_inspect` and `ui_examples` results. The latest complete definition of each surface and
the patches on it go out whole. Call and result IDs stay, and Pi's recorded history is not changed. Nothing is
replaced in the running turn, or before a signed thinking block that the request sends back, because providers can
reject such a change. Without the hook, or if it fails, the full context goes out. Measurements:
[model context research](../../docs/research/generated-surface-model-context.md).
